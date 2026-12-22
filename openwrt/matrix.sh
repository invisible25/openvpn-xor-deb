#!/bin/bash
# Клетки сборки для workflow: matrix.sh [клетка]
#
# Печатает JSON-список {branch, arch} из sources.lock. С аргументом (например,
# 24.10-mipsel_24kc) — только её: полный прогон — десять сборок SDK, и гонять их
# все ради правки под одну архитектуру незачем.
set -euo pipefail

ONLY="${1:-}"
# shellcheck source=sources.lock
. "$(cd "$(dirname "$0")" && pwd)/sources.lock"

cells=()
for b in $BRANCHES; do
  for a in $ARCHES; do
    if [ -z "$ONLY" ] || [ "$ONLY" = "$b-$a" ]; then
      cells+=("{\"branch\":\"$b\",\"arch\":\"$a\"}")
    fi
  done
done
# Пустая матрица в Actions — непонятная ошибка; опечатку в имени называем сразу.
if [ "${#cells[@]}" -eq 0 ]; then
  echo "нет такой клетки; вид — <ветка>-<архитектура>, ветки: $BRANCHES; архитектуры: $ARCHES" >&2
  exit 1
fi
(IFS=,; echo "[${cells[*]}]")
