#!/bin/bash
# Подготовить вход для сборки в контейнере Entware: prepare.sh <каталог>
#
# Кладёт в каталог:
#   feed/   фид с пакетом openvpn (рецепт из entware/openvpn с подставленными значениями)
#   dl/     пропатченный исходник, который этот рецепт ждёт
# и печатает версию OpenVPN последней строкой.
#
# Сумма в рецепте — сумма НАШЕГО тарбола, посчитанная здесь же: чужой исходник
# проверен раньше, по sources.lock и подписи OpenVPN (build/fetch-sources.sh).
set -euo pipefail

OUT="$1"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=../build/sources.lock
. "$REPO/build/sources.lock"
VER="$V21_OVPNS"
[[ "$VER" =~ ^[0-9.]+$ ]] || { echo "ожидалась одна версия в V21_OVPNS, а не «$VER»" >&2; exit 1; }
REV="$(cat "$REPO/entware/REVISION")"
[[ "$REV" =~ ^[1-9][0-9]*$ ]] || { echo "entware/REVISION: не номер — «$REV»" >&2; exit 1; }

[ -f "$REPO/build/src/openvpn-$VER.tar.gz" ] || OVPNS_OVERRIDE="$VER" bash "$REPO/build/fetch-sources.sh" >&2

rm -rf "${OUT:?}/feed" "${OUT:?}/dl"
PKG="$OUT/feed/net/openvpn"
mkdir -p "$PKG/files" "$PKG/src" "$OUT/dl"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT

tar -xzf "$REPO/build/src/openvpn-$VER.tar.gz" -C "$T"
bash "$REPO/router/apply-patches.sh" "$T/openvpn-$VER" "$VER" >&2
find "$T" -name '*.orig' -delete

# Время файлов — время коммита: тот же коммит даёт тот же тарбол, и сумму из
# журнала CI можно повторить у себя.
epoch="$(git -C "$REPO" log -1 --format=%ct)"
tarball="openvpn-$VER-ivpn$REV.tar.gz"
LC_ALL=C tar --sort=name --format=gnu --owner=0 --group=0 --numeric-owner \
  --mode='u+rwX,go+rX,go-w' --mtime="@$epoch" -C "$T" -cf - "openvpn-$VER" \
  | gzip -9n > "$OUT/dl/$tarball"
sum="$(sha256sum "$OUT/dl/$tarball" | cut -d' ' -f1)"
echo "$sum  $tarball" >&2

sed -e "s/@OVPN_VERSION@/$VER/g" -e "s/@IVPN_REVISION@/$REV/g" -e "s/@TARBALL_SHA256@/$sum/g" \
  "$REPO/entware/openvpn/Makefile" > "$PKG/Makefile"
if grep -nE '@[A-Z][A-Z0-9_]*@' "$PKG/Makefile" >&2; then
  echo "в рецепте остались неподставленные значения" >&2; exit 1
fi
cp "$REPO/entware/openvpn/files/S20openvpn" "$REPO/entware/openvpn/files/openvpn.upgrade" "$PKG/files/"
cp "$REPO/build/scramble2/test_scramble2.c" "$PKG/src/"
# Отсюда buildroot берёт дату сборки, если не нашёл git: без файла она менялась бы.
echo "$epoch" > "$PKG/version.date"
# Контейнер читает каталог под своим пользователем.
chmod -R u+rwX,go+rX "$OUT/feed" "$OUT/dl"
echo "$VER"
