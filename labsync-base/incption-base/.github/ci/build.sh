#!/usr/bin/env bash
#
# Сборка студенческих лаб по C/C++ — простой-режим, без build-систем.
#
# Студент кладёт .c/.h/.cpp/.hpp в директорию лабы src/<название>/
# (можно и в её поддиректории, собирается рекурсивно).
# Скрипт находит исходники, компилирует каждый независимо (ошибка в одном
# файле не скрывает ошибки в остальных), затем линкует все объекты.

# Запуск локально
#   .github/ci/build.sh                 # собрать все лабы
#   .github/ci/build.sh src/lab-01      # собрать одну директорию
#
# Переменные окружения:
#   STD_C=gnu17 STD_CXX=gnu++20   стандарты
#   CC=gcc CXX=g++                компиляторы
#   KEEP_BINARIES=1               не удалять артефакты после сборки
#
set -uo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

BUILD_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/labsync-build.XXXXXX")
trap 'rm -rf "$BUILD_ROOT"' EXIT

collect_targets "$@"


# Сборка конкретной лабы
# Возвращает 0 — собралась; 1 — ошибки компиляции/линковки (

build_lab() { # $1 = lab (src/<название>)
    local lab=$1
    local dir
    dir=$(lab_dir_abs "$lab")
    local out="$BUILD_ROOT/${lab//\//_}"
    local objs=()
    local f base o bin std ok=1

    mkdir -p "$out" || return 1
    lab_includes "$dir"

    while IFS= read -r f; do
        base=${f#"$dir"/}
        base=${base//\//_}
        o="$out/${base%.*}.o"
        if [[ $f == *.c ]]; then
            bin=$CC_BIN
            std=$STD_C
        else
            bin=$CXX_BIN
            std=$STD_CXX
        fi
        echo "--- compile: ${f#"$REPO_ROOT/"} ($std)"
        if ! "$bin" -std="$std" "${WARN[@]}" "${INCLUDES[@]}" -c "$f" -o "$o"; then
            ok=0
            continue
        fi
        objs+=("$o")
    done < <(lab_sources "$dir")

    if [ $ok -eq 0 ]; then
        return 1
    fi

    echo "--- link: $lab"
    if ! "$CXX_BIN" "${objs[@]}" -o "$out/a.out" 2>"$out/link.log"; then
        sed 's/^/    /' "$out/link.log"
        if grep -q "undefined reference to .main." "$out/link.log"; then
            ci_error "$lab" "нет точки входа: добавьте int main() — ровно в одном .c/.cpp этой лабы (все исходники лабы линкуются вместе)"
        elif grep -q "multiple definition of .main." "$out/link.log"; then
            ci_error "$lab" "main() определена в нескольких файлах этой лабы — оставьте её ровно в одном .c/.cpp"
        elif find "$dir" -name '*.c' | grep -q . && find "$dir" -name '*.cpp' | grep -q . \
            && grep -q "undefined reference" "$out/link.log"; then
            ci_error "$lab" "линковка не нашла символы из C++-файлов: если .cpp вызывает функции из .c, объявляйте их в заголовке с extern \"C\" (или пиши всю лабу на одном языке)"
        fi
        return 1
    fi
    return 0
}

echo ""
declare -a FAILED=()
for lab in "${LABS[@]}"; do
    echo "==================== $lab ===================="
    if build_lab "$lab"; then
        echo "OK: $lab"
    else
        echo "FAIL: $lab"
        FAILED+=("$lab")
    fi
    echo ""
done

if [ "${KEEP_BINARIES:-0}" = "1" ]; then
    echo "Артефакты сохранены: $BUILD_ROOT"
    trap - EXIT
fi

if [ ${#FAILED[@]} -gt 0 ]; then
    echo "Не собрались: ${#FAILED[@]} из ${#LABS[@]}"
    printf '  FAIL: %s\n' "${FAILED[@]}"
    exit 1
fi
echo "Собрались все лабы: ${#LABS[@]}"
