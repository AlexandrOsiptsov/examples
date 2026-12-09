#!/usr/bin/env bash
#
# clang-tidy по всем лабам — тот же «simple»-режим, что и build.sh: никаких
# build-систем и compile_commands.json. Каждый .c/.cpp прогоняется через
# clang-tidy с теми же флагами, с которыми его реально компилирует build.sh,
# поэтому поведения «в CI» и «локально» совпадают.
#
# Настройки проверок — в .clang-tidy в корне репозитория (clang-tidy находит
# его сам). Файл предназначен для преподавателя: состав проверок легко
# подкрутить под курс, не трогая скрипты.
#
#   .github/ci/tidy.sh                  # проверить все лабы (как в CI)
#   .github/ci/tidy.sh src/lab-01       # проверить одну директорию
#
# Переменные окружения: STD_C, STD_CXX, TIDY (аналогично build.sh).
set -uo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

collect_targets "$@"

echo ""
declare -a FAILED=()
for lab in "${LABS[@]}"; do
    dir=$(lab_dir_abs "$lab")
    lab_includes "$dir"

    echo "==================== $lab ===================="
    while IFS= read -r f; do
        if [[ $f == *.c ]]; then
            std=$STD_C
        else
            std=$STD_CXX
        fi
        # --quiet: не печатать список активных проверок на каждый файл
        if ! "$TIDY_BIN" --quiet "$f" -- "-std=$std" "${WARN[@]}" "${INCLUDES[@]}"; then
            FAILED+=("${f#"$REPO_ROOT/"}")
        fi
    done < <(lab_sources "$dir")
    echo ""
done

if [ ${#FAILED[@]} -gt 0 ]; then
    echo "clang-tidy не прошёл: ${#FAILED[@]} файл(ов)"
    printf '  FAIL: %s\n' "${FAILED[@]}"
    exit 1
fi
echo "clang-tidy: замечаний нет"
