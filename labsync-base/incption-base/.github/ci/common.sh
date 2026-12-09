#!/usr/bin/env bash
#
# Общая часть скриптов .github/ci/ (build.sh, tidy.sh): поиск лаб, флаги
# компиляции, сообщения об ошибках. Напрямую не запускать — он «источится»
# остальными скриптами:
#
#   source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
#
set -uo pipefail

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$REPO_ROOT" || exit 1

# Стандарты и компиляторы. gnu-варианты, а не чистые iso: студентам разрешены
# расширения, которые gcc/g++ дают по умолчанию (например, M_PI в math.h).
STD_C=${STD_C:-gnu17}
STD_CXX=${STD_CXX:-gnu++20}
CC_BIN=${CC:-gcc}
CXX_BIN=${CXX:-g++}
TIDY_BIN=${TIDY:-clang-tidy}
FMT_BIN=${CLANG_FORMAT:-clang-format}

# Предупреждения компилятора. -Werror сознательно нет: на первых лабах он
# превращает вывод в стену текста, и студенты учатся отключать проверки, а не
# читать их. При желании список можно расширить:
#   -Wshadow -Wconversion -Wsign-conversion -Wdouble-promotion -Wformat=2
WARN=(-Wall -Wextra)

# ---------------------------------------------------------------------------
# Сообщения об ошибках: в GitHub Actions — аннотации (::error), локально —
# обычный текст.
# ---------------------------------------------------------------------------
ci_error() { # $1 = файл/путь, $2.. = текст
    local where=$1
    shift
    if [ "${GITHUB_ACTIONS:-}" = "true" ]; then
        printf '::error file=%s::%s\n' "$where" "$*"
    else
        printf 'error [%s]: %s\n' "$where" "$*"
    fi
}

# ---------------------------------------------------------------------------
# Определение лабы.
#
# Лаба — это директория src/<название>, в которой есть .c/.cpp (рекурсивно,
# включая любые вложенные директории). Внутри лабы студент волен организовывать
# код как угодно: все найденные рекурсивно исходники компилируются и линкуются
# вместе как одна лаба.
#
# Исходники за пределами lab-директорий (то есть просто вне src/...) сборка
# считает ошибкой: код, который молча не попал в проверку, — источник
# непонимания «почему зелёное, если не собралось».
# ---------------------------------------------------------------------------
LABS=()

lab_has_sources() { # $1 = директория
    find "$1" \( -name '*.c' -o -name '*.cpp' \) 2>/dev/null | grep -q .
}

all_sources() { # все .c/.cpp репозитория, минуя скрытые директории
    find "$REPO_ROOT" -mindepth 1 -name '.*' -prune -o \
        -type f \( -name '*.c' -o -name '*.cpp' \) -print | sort
}

orphan_sources() { # исходники вне lab-директорий (вне src/<что-то>/...)
    local rel
    while IFS= read -r f; do
        rel=${f#"$REPO_ROOT/"}
        case "$rel" in
            src/*/*) ;;
            *) printf '%s\n' "$rel" ;;
        esac
    done < <(all_sources)
}

collect_all_labs() { # найти все лабы (прямые дети src/ с исходниками)
    local d name
    LABS=()
    for d in "$REPO_ROOT"/src/*/; do
        [ -d "$d" ] || continue
        name=${d%/}
        name=${name##*/}
        case "$name" in
            .*) continue ;;
        esac
        if lab_has_sources "$d"; then
            LABS+=("src/$name")
        fi
    done
}

collect_targets() { # вызывается из скриптов: collect_targets "$@"
    if [ $# -eq 0 ]; then
        collect_all_labs
        local orphans
        orphans=$(orphan_sources)
        if [ -n "$orphans" ]; then
            while IFS= read -r f; do
                echo "    исходник вне lab-директории: $f"
            done <<< "$orphans"
            ci_error "src/" "исходники должны лежать внутри директорий лаб src/<название>/ — перенеси перечисленные файлы"
            exit 1
        fi
    else
        LABS=()
        local arg abs rel rest lab
        for arg in "$@"; do
            arg=${arg%/}
            abs=$(cd "$arg" 2>/dev/null && pwd)
            [ -n "$abs" ] || { ci_error "$arg" "директория не найдена"; exit 1; }
            case "$abs" in
                "$REPO_ROOT") rel="" ;;
                "$REPO_ROOT"/*) rel=${abs#"$REPO_ROOT/"} ;;
                *) ci_error "$arg" "директория вне репозитория"; exit 1 ;;
            esac
            case "$rel" in
                "" | src)
                    collect_all_labs
                    ;;
                src/*)
                    # любая директория внутри src/<X>/... относится к лабе src/<X>
                    rest=${rel#src/}
                    lab="src/${rest%%/*}"
                    if [ ! -d "$REPO_ROOT/$lab" ] || ! lab_has_sources "$REPO_ROOT/$lab"; then
                        ci_error "$arg" "в $lab нет исходников C/C++"
                        exit 1
                    fi
                    LABS+=("$lab")
                    ;;
                *)
                    ci_error "$arg" "лаба — это директория вида src/<название>/ (или её поддиректория)"
                    exit 1
                    ;;
            esac
        done
        # аргументы могли пересекаться (src/X и src/X/utils) — убираем дубли
        mapfile -t LABS < <(printf '%s\n' "${LABS[@]}" | sort -u)
    fi

    if [ ${#LABS[@]} -eq 0 ]; then
        echo "Исходников C/C++ нет — нечего собирать и нечего проверять"
        exit 0
    fi
    echo "Найдено лаб: ${#LABS[@]}"
    printf '  • %s\n' "${LABS[@]}"
}

lab_dir_abs() { # $1 = lab (src/<название>) -> абсолютный путь
    printf '%s' "$REPO_ROOT/$1"
}

# ---------------------------------------------------------------------------
# Заголовки: -I корня, lab-директории, всех её поддиректорий и родительских
# директорий (общие заголовки курса обычно лежат на уровень выше лабы).
# ---------------------------------------------------------------------------
INCLUDES=()
lab_includes() { # $1 = абсолютная директория лабы
    local dir=$1 up d
    INCLUDES=(-I "$REPO_ROOT" -I "$dir")
    up=$dir
    while [ "$up" != "$REPO_ROOT" ]; do
        up=$(dirname "$up")
        INCLUDES+=(-I "$up")
    done
    while IFS= read -r d; do
        INCLUDES+=(-I "$d")
    done < <(find "$dir" -mindepth 1 -type d | sort)
}

# Все исходники лабы (рекурсивно).
lab_sources() { # $1 = директория лабы; печатает .c/.cpp (абсолютные пути)
    find "$1" -type f \( -name '*.c' -o -name '*.cpp' \) 2>/dev/null | sort
}

# Все C/C++-файлы лабы (рекурсивно), подлежащие форматированию: исходники
# плюс заголовки — расширений больше, чем у lab_sources, специально.
lab_format_files() { # $1 = директория лабы
    find "$1" -type f \( \
        -name '*.c' -o -name '*.h' -o \
        -name '*.cpp' -o -name '*.hpp' -o \
        -name '*.cc' -o -name '*.hh' \
    \) 2>/dev/null | sort
}
