#!/bin/bash
# Сборка прошивки одной платы: build.sh <рабочий каталог> <плата>
#
# Запускается от root в контейнере PADAVAN_IMAGE без сети (docker --network none),
# после prepare.sh. Рабочий каталог должен быть смонтирован по тому же пути, что
# на хосте: configure запоминает абсолютные пути.
#
# В <рабочий каталог>/out/<плата>/ остаются прошивка, её конфиг, журнал сборки и
# test_scramble2 — тест векторов, собранный тулчейном цели.
set -euo pipefail
[ $# = 2 ] || { echo "использование: build.sh <рабочий каталог> <плата>" >&2; exit 1; }
REPO="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(cd "$1" && pwd)"; BOARD="$2"
# shellcheck source=../build/sources.lock
. "$REPO/build/sources.lock"
# shellcheck source=variant.sh
. "$REPO/padavan/variant.sh"
REV="$(tr -d '[:space:]' < "$REPO/padavan/REVISION")"
die() { echo "!!! $*" >&2; exit 1; }
[[ "$REV" =~ ^[0-9]+$ ]] || die "padavan/REVISION: ожидается число, а не «$REV»"
CFG="$REPO/padavan/configs/$BOARD.config"
[ -f "$CFG" ] || die "нет конфига $CFG"

OUT="$WORK/out/$BOARD"
rm -rf "$OUT"; mkdir -p "$OUT"

# Дерево скачано пользователем раннера, а здесь root: без этого git молча
# отказался бы назвать коммит, и он пропал бы из версии прошивки.
git config --global --add safe.directory '*'

cd "$WORK/padavan-ng/trunk"
# Конфиг платы один на оба варианта: копия с выключенным WireGuard со временем
# разошлась бы с основной.
if [ -n "$XOR_VERSION" ]; then
  sed -E 's/^(CONFIG_FIRMWARE_INCLUDE_(WIREGUARD|AMNEZIAWG))=y/#\1=y/' "$CFG" > "$OUT/$BOARD.config"
  if grep -qE '^CONFIG_FIRMWARE_INCLUDE_(WIREGUARD|AMNEZIAWG)=y' "$OUT/$BOARD.config"; then die "WireGuard не выключился"; fi
else
  cp "$CFG" "$OUT/$BOARD.config"
fi
CFG="$OUT/$BOARD.config"
cp "$CFG" .config
# Переменные платы — ещё и в окружение: так собирал прежний workflow, давший
# рабочие образы, а часть вложенных Makefile своего include .config не имеет.
set -a
# shellcheck disable=SC1090
. "$CFG"
set +a
[ "$CONFIG_FIRMWARE_PRODUCT_ID" = "$BOARD" ] || die "в $BOARD.config плата $CONFIG_FIRMWARE_PRODUCT_ID"
[ "${CONFIG_FIRMWARE_INCLUDE_OPENVPN:-}" = y ] || die "в $BOARD.config выключен OpenVPN"

LOG="$OUT/build.log"
echo "### сборка $BOARD (журнал — 35 тысяч строк, здесь только итог)"
if ! { ./clear_tree.sh && ./build_firmware.sh; } > "$LOG" 2>&1; then
  # Сборка параллельная: строка с ошибкой бывает далеко от конца журнала.
  echo "--- строки с ошибками"
  grep -nE '(^|[^a-zA-Z_-])(fatal )?error:|Error [0-9]+|undefined reference|No space left' "$LOG" | tail -40 || true
  echo "--- конец журнала"
  tail -n 150 "$LOG"
  die "сборка $BOARD не прошла"
fi
# Незакреплённая загрузка с запасным вариантом без сети не роняет сборку, а
# молча меняет состав прошивки.
if grep -nE 'unable to resolve host|Could not resolve host' "$LOG"; then
  echo "::warning::$BOARD: сборка пыталась что-то скачать — закрепить это в prepare.sh"
fi

mapfile -t imgs < <(find images -maxdepth 1 -type f \( -name '*.trx' -o -name '*.bin' \))
[ "${#imgs[@]}" = 1 ] || { ls -l images; tail -n 60 "$LOG"; die "ожидался один образ, найдено ${#imgs[@]}"; }

# Больший раздела образ веб-интерфейс отвергнет, а загрузчик затёр бы им
# соседний раздел (/etc/storage с настройками).
parts="configs/boards/$CONFIG_VENDOR/$BOARD/partitions.config"
max="$(gawk '/"Firmware"/ { getline; getline; sub(/,$/, ""); print strtonum($2); exit }' "$parts")"
size="$(stat -c %s "${imgs[0]}")"
[[ "$max" =~ ^[1-9][0-9]*$ ]] || die "не разобран размер раздела Firmware в $parts"
echo "### ${imgs[0]##*/}: $size байт из $max"
[ "$size" -le "$max" ] || die "образ больше раздела Firmware"
cp "${imgs[0]}" "$OUT/padavan-$BOARD-openvpn-$VER$FW_SUFFIX-ivpn$REV.trx"

[ -z "$XOR_VERSION" ] || exit 0   # векторы — только для v2.1
echo "### test_scramble2 тулчейном цели"
make -s -C "user/openvpn/openvpn-$VER/src/openvpn" -f Makefile -f "$REPO/padavan/vectors.mk" \
  VEC_SRC="$REPO/build/scramble2/test_scramble2.c" VEC_OUT="$OUT/test_scramble2" ivpn-vectors
