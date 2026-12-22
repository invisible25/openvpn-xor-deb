#!/bin/bash
# Проверенный исходник и сервер для проверки: host-openvpn.sh <рабочий каталог>
#
# Кладёт в рабочий каталог:
#   openvpn-<версия>/            пропатченное дерево, собранное под x86
#   openvpn-<версия>/src/openvpn/openvpn   сервер, как на нодах
# и печатает версию последней строкой.
#
# Роутерный бинарь проверяется клиентом против ЭТОГО сервера: совместимость с
# нодами доказывает только такой прогон, а «сам с собой» не заметил бы ошибки,
# одинаковой на обеих сторонах (например, порядка байт на MIPS).
set -euo pipefail

# Полный путь: ниже есть cd, а журнал пишется относительно него.
mkdir -p "$1"
WORK="$(cd "$1" && pwd)"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=../build/sources.lock
. "$REPO/build/sources.lock"
# Роутерам нужна версия со scramble v2.1; пока такая одна.
VER="$V21_OVPNS"
[[ "$VER" =~ ^[0-9.]+$ ]] || { echo "ожидалась одна версия в V21_OVPNS, а не «$VER»" >&2; exit 1; }

# SHA-256 и подпись OpenVPN — тем же скриптом, что у пакета нод.
[ -f "$REPO/build/src/openvpn-$VER.tar.gz" ] || OVPNS_OVERRIDE="$VER" bash "$REPO/build/fetch-sources.sh" >&2

rm -rf "${WORK:?}/openvpn-$VER"
tar -xzf "$REPO/build/src/openvpn-$VER.tar.gz" -C "$WORK"
cd "$WORK/openvpn-$VER"
bash "$REPO/router/apply-patches.sh" . "$VER" >&2
{
  autoreconf -fi
  ./configure --disable-dco --disable-plugin-auth-pam --disable-plugin-down-root
  make -j"$(nproc)"
} > "$WORK/host-build.log" 2>&1 || { tail -60 "$WORK/host-build.log" >&2; exit 1; }
./src/openvpn/openvpn --version | head -1 >&2
echo "$VER"
