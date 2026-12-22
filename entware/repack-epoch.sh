#!/bin/bash
# Поставить пакету epoch и проверить, что получилось:
#
#   repack-epoch.sh <ipk от buildroot> <каталог для готового ipk> <каталог распаковки> \
#     <арх> <версия OpenVPN> <N>
#
# Зачем epoch. Пакет называется как штатный openvpn-openssl — чтобы заменить его, а
# не лежать рядом. Но в Entware уже 2.7.x, и первый же `opkg upgrade` заменил бы
# наш 2.6.24 штатным, без XOR и v2.1. С версией 1:2.6.24-N opkg считает наш пакет
# новее любого штатного. Задать epoch в рецепте нельзя: buildroot кладёт версию
# в имя файла, и двоеточие ломает его правила make.
#
# Всё проверяется по ГОТОВОМУ пакету: распаковка остаётся в <каталог>/data, оттуда
# берёт бинарь router/check-target.sh.
set -euo pipefail

SRC="$(readlink -f "$1")"; DEST="$2"; WORK="$3"; ARCH="$4"; VER="$5"; REV="$6"
die() { echo "!!! $*" >&2; exit 1; }
field() { sed -n "s/^$1: *//p" "$WORK/control/control"; }

unpack() { # ipk — это tar.gz из трёх файлов, а не ar, как .deb
  rm -rf "${WORK:?}"
  mkdir -p "$WORK/ipk" "$WORK/control" "$WORK/data"
  tar -xzf "$1" -C "$WORK/ipk"
  tar -xzf "$WORK/ipk/control.tar.gz" -C "$WORK/control"
  tar -xzf "$WORK/ipk/data.tar.gz" -C "$WORK/data"
}

unpack "$SRC"
[ "$(field Version)" = "$VER-$REV" ] || die "версия «$(field Version)», ожидалась $VER-$REV"
epoch="$(field SourceDateEpoch)"
[[ "$epoch" =~ ^[0-9]+$ ]] || die "нет SourceDateEpoch в control"

sed -i "s/^Version: .*/Version: 1:$VER-$REV/" "$WORK/control/control"
pack() { LC_ALL=C tar --format=gnu --numeric-owner --owner=0 --group=0 --sort=name --mtime="@$epoch" -cf - "$@" | gzip -n; }
( cd "$WORK/control" && pack . ) > "$WORK/ipk/control.tar.gz"
mkdir -p "$DEST"
OUT="$(cd "$DEST" && pwd)/openvpn-openssl_$VER-${REV}_$ARCH.ipk"
# Порядок файлов — как у ipkg-build самого Entware.
( cd "$WORK/ipk" && pack ./debian-binary ./data.tar.gz ./control.tar.gz ) > "$OUT"

echo "### готовый пакет: $OUT"
unpack "$OUT"
cat "$WORK/control/control"
[ "$(cat "$WORK/ipk/debian-binary")" = 2.0 ] || die "debian-binary не 2.0"
[ "$(field Package)" = openvpn-openssl ] || die "не то имя пакета"
[ "$(field Version)" = "1:$VER-$REV" ] || die "epoch не записан"
[ "$(field Architecture)" = "$ARCH" ] || die "не та архитектура"
# Зависимости — дословно как у штатного пакета: лишняя не нашлась бы в opkg.
[ "$(field Depends)" = "libc, libssp, librt, libpthread, libcap-ng, liblzo, liblz4, libopenssl" ] \
  || die "зависимости разошлись со штатными: $(field Depends)"
[[ ", $(field Provides), " == *", openvpn, "* ]] || die "пакет не предоставляет openvpn: $(field Provides)"

tar --numeric-owner -tvzf "$WORK/ipk/data.tar.gz" > "$WORK/list"
if awk '$2 != "0/0" { print; bad = 1 } END { exit !bad }' "$WORK/list"; then die "файлы не от root"; fi
( cd "$WORK/data" && find . -type f | LC_ALL=C sort ) > "$WORK/files"
diff - "$WORK/files" <<'LIST' || die "состав пакета разошёлся со штатным 2.6.x"
./opt/etc/init.d/S20openvpn
./opt/lib/upgrade/keep.d/openvpn
./opt/lib/upgrade/keep.d/openvpn-openssl
./opt/sbin/openvpn
LIST
[ -d "$WORK/data/opt/etc/openvpn" ] || die "нет каталога /opt/etc/openvpn"
# Права — по архиву, а не по распакованным файлам: opkg возьмёт их оттуда же.
for f in opt/sbin/openvpn opt/etc/init.d/S20openvpn; do
  grep -qE "^-rwxr-xr-x .* \./$f\$" "$WORK/list" || die "$f: права не 755"
done

# Загрузчик и библиотеки Entware живут в /opt/lib. Без этого пути бинарь взял бы
# библиотеки прошивки: на Keenetic это другая libc.
bin="$WORK/data/opt/sbin/openvpn"
readelf -l "$bin" > "$WORK/elf"
grep -qE 'interpreter: /opt/lib/ld' "$WORK/elf" || die "загрузчик не в /opt/lib"
readelf -d "$bin" > "$WORK/elf"
grep -qE '(RPATH|RUNPATH).*\[/opt/lib' "$WORK/elf" || die "в бинаре нет rpath /opt/lib"
echo "### пакет в порядке"
