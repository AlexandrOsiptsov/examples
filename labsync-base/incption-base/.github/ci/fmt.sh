#!/usr/bin/env bash
#
# Проверка форматирования C/C++ clang-format'ом.
#
# Проверяются ВСЕ C/C++-файлы (включая заголовки .h/.hpp) внутри директорий
# лаб src/<название>/ — ровно тех же, что находит build.sh/tidy.sh. Файлы
# вне директорий лаб не форматируются и не проверяются.
#
#   .github/ci/fmt.sh                  # проверить все лабы (как в CI)
#   .github/ci/fmt.sh src/lab-01       # проверить одну лабу
#   FIX=1 .github/ci/fmt.sh [папки]    # не проверять, а отформатировать
#
# Настройки стиля — .clang-format в корне репозитория (clang-format находит
# его сам). Переменные окружения: CLANG_FORMAT=clang-format
set -uo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

collect_targets "$@"

FIX=${FIX:-0}

echo ""
declare -a FAILED=()
for lab in "${LABS[@]}"; do
    dir=$(lab_dir_abs "$lab")
    mapfile -t files < <(lab_format_files "$dir")
    if [ ${#files[@]} -eq 0 ]; then
        continue
    fi

    echo "==================== $lab ===================="
    if [ "$FIX" = "1" ]; then
        marker=$(mktemp)
        if ! "$FMT_BIN" -i "${files[@]}"; then
            FAILED+=("$lab")
        else
            for f in "${files[@]}"; do
                if [ "$f" -nt "$marker" ]; then
                    echo "    отформатирован: ${f#"$REPO_ROOT/"}"
                fi
            done
        fi
        rm -f "$marker"
    elif ! "$FMT_BIN" --dry-run --Werror "${files[@]}"; then
        FAILED+=("$lab")
    fi
    echo ""
done

if [ ${#FAILED[@]} -gt 0 ]; then
    if [ "$FIX" = "1" ]; then
        echo "clang-format завершился с ошибками в: ${FAILED[*]}"
    else
        echo "clang-format: не по формату в ${#FAILED[@]} лаб(ах): ${FAILED[*]}"
        echo "Исправь локально:"
        echo "  FIX=1 ./.github/ci/fmt.sh"
    fi
    exit 1
fi

if [ "$FIX" = "1" ]; then
    echo "clang-format: форматирование завершено"
else
    echo "clang-format: все файлы по формату"
fi
