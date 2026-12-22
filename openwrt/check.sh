#!/bin/bash
# Проверить собранный пакет без роутера: check.sh <архитектура> <рабочий каталог> <каталог сервера>
#
# Рабочий каталог — от build.sh, каталог сервера — openvpn-<версия> от
# router/host-openvpn.sh. Сами проверки — в router/check-target.sh, общие для всех
# роутерных сборок; здесь только соответствие архитектур OpenWrt и qemu.
set -euo pipefail

ARCH="$1"; WORK="$2"; HOST_DIR="$3"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=../build/sources.lock
. "$REPO/build/sources.lock"

ENDIAN=little
case "$ARCH" in
  mipsel_24kc) QEMU=qemu-mipsel ;;
  mips_24kc)   QEMU=qemu-mips; ENDIAN=big ;;
  aarch64_*)   QEMU=qemu-aarch64 ;;
  arm_*)       QEMU=qemu-arm ;;
  x86_64)      QEMU="" ;;
  *) echo "нет соответствия qemu для $ARCH" >&2; exit 1 ;;
esac

export QEMU ENDIAN HOST_DIR
export VER="$V21_OVPNS"
export BIN="$WORK/out/root/usr/sbin/openvpn"
export SYSROOT="$WORK/out/sysroot"
export VECTORS="$WORK/out/test_scramble2"
exec bash "$REPO/router/check-target.sh"
