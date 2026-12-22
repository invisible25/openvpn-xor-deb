#!/bin/bash
# Проверка готовой прошивки: check.sh <рабочий каталог> <плата>
#
# Запускается на раннере (не в контейнере сборки) после build.sh и
# router/host-openvpn.sh <рабочий каталог>/host. Корневая файловая система
# достаётся из самого .trx, а не из trunk/romfs: проверяется то, что будет
# прошито. Она же служит SYSROOT — бинарь работает с libcrypto и uClibc прошивки.
# Нужны python3, squashfs-tools и qemu-user.
set -euo pipefail
[ $# = 2 ] || { echo "использование: check.sh <рабочий каталог> <плата>" >&2; exit 1; }
REPO="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(cd "$1" && pwd)"; BOARD="$2"
# shellcheck source=../build/sources.lock
. "$REPO/build/sources.lock"
VER="$V21_OVPNS"
REV="$(tr -d '[:space:]' < "$REPO/padavan/REVISION")"
OUT="$WORK/out/$BOARD"
TRX="$OUT/padavan-$BOARD-openvpn-$VER-ivpn$REV.trx"
ROOT="$WORK/rootfs-$BOARD"

# Образ — заголовок uImage (64 байта, вместо имени — версия и плата), ядро в
# lzma и сразу за ним squashfs. Плату веб-интерфейс сверяет по этому же полю:
# образ с чужой строкой роутер не примет.
offset="$(python3 -I - "$TRX" "$BOARD" <<'PY'
import struct, sys
data = open(sys.argv[1], 'rb').read()
if data[:4] != b'\x27\x05\x19\x56':
    sys.exit('не uImage')
if struct.unpack('>I', data[12:16])[0] + 64 != len(data):
    sys.exit('размер в заголовке не равен размеру файла')
board = data[36:59].split(b'\0')[0].decode('ascii', 'replace')
if board != sys.argv[2]:
    sys.exit(f'плата в заголовке — {board!r}')
found, pos = [], data.find(b'hsqs')
while pos != -1:
    # Четыре буквы встречаются и в сжатом ядре: сверяем версию формата и то, что
    # файловая система кончается вместе с файлом.
    if len(data) - pos >= 96:
        major, minor = struct.unpack('<HH', data[pos + 28:pos + 32])
        used = struct.unpack('<Q', data[pos + 40:pos + 48])[0]
        if (major, minor) == (4, 0) and 0 <= len(data) - pos - used < 4096:
            found.append(pos)
    pos = data.find(b'hsqs', pos + 1)
if len(found) != 1:
    sys.exit(f'squashfs в образе: {found}')
print(found[0])
PY
)"
echo "### $BOARD: squashfs со смещения $offset"
rm -rf "$ROOT"
unsquashfs -no-progress -no-xattrs -o "$offset" -d "$ROOT" "$TRX" > "$WORK/unsquashfs.log" 2>&1 \
  || { tail -30 "$WORK/unsquashfs.log"; exit 1; }

BIN="$ROOT/usr/sbin/openvpn" SYSROOT="$ROOT" QEMU=qemu-mipsel ENDIAN=little \
  HOST_DIR="$WORK/host/openvpn-$VER" VER="$VER" VECTORS="$OUT/test_scramble2" \
  bash "$REPO/router/check-target.sh"
