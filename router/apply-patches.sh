#!/bin/bash
# Наложить патчи нод на распакованный OpenVPN: apply-patches.sh <каталог исходника> <версия>
#
# Роутерные сборки берут ровно те патчи, что стоят на нодах
# (build/patches/<версия>/), а не свои копии: разошедшаяся копия v2.1 молча
# отрезала бы роутеры от нод. Правило подгонки — то же, что в build/inner.sh:
# патчи Tunnelblick (до 49) — как у него самого, свои (от 50) — с --fuzz=0.
#
# Системы сборки OpenWrt, Entware и Padavan накладывают патчи сами и с
# подгонкой, поэтому им отдаётся уже пропатченное дерево либо патчи после
# прогона этого скрипта на чистом исходнике.
set -euo pipefail

SRC="$1"; VER="$2"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
DIR="$REPO/build/patches/$VER"
[ -d "$DIR" ] || { echo "нет патчей для OpenVPN $VER: $DIR" >&2; exit 1; }

for p in "$DIR"/[0-9][0-9]-*.diff; do
  fuzz=(); [[ "$(basename "$p")" < 50 ]] || fuzz=(--fuzz=0)
  echo "    -> $(basename "$p")"
  patch -d "$SRC" -p1 --batch --forward "${fuzz[@]}" -s < "$p"
done

grep -q 'streq(p\[0\], "scramble")\|streq (p\[0\], "scramble")' "$SRC/src/openvpn/options.c" \
  || { echo "в options.c нет разбора scramble — патчи XOR не легли" >&2; exit 1; }
# Версии вне V21_OVPNS — только XOR (вариант прошивки Padavan).
# shellcheck source=../build/sources.lock
. "$REPO/build/sources.lock"
if [[ " $V21_OVPNS " == *" $VER "* ]]; then
  [ -f "$SRC/src/openvpn/scramble2.c" ] \
    || { echo "нет scramble2.c — патч v2.1 не лёг" >&2; exit 1; }
fi
