#!/bin/bash
# Сборка одной ячейки матрицы ВНУТРИ контейнера целевой системы.
# Аргументы: <TAG> <OVPN>, напр.: inner.sh deb12 2.6.24, inner.sh ubuntu22.04 2.6.24.
# TAG входит в версию пакета (2.6.24-1~deb12, 2.6.24-1~ubuntu22.04): по ней
# установщик ноды узнаёт, что стоит пакет именно под эту систему.
set -euo pipefail

TAG="$1"; OVPN="$2"
# Ревизия пакета — build/REVISION. Поднимается при смене содержимого без смены
# версии OpenVPN (новый патч): иначе пакет получил бы версию уже стоящего на
# ноде, и apt счёл бы его установленным.
REV="$(cat /work/REVISION)"
[[ "$REV" =~ ^[1-9][0-9]*$ ]] || { echo "build/REVISION: ожидается число, а не «$REV»" >&2; exit 2; }
case "$TAG" in
  deb[0-9]*|ubuntu[0-9][0-9].[0-9][0-9]) ;;
  *) echo "неизвестная цель $TAG" >&2; exit 2 ;;
esac
WORK=/work
OUT="$WORK/out"
BUILD="/tmp/build-${OVPN}-${TAG}"
STAGE="/tmp/stage-${OVPN}-${TAG}"
export DEBIAN_FRONTEND=noninteractive

echo "==================================================================="
echo "### BUILD ${TAG} / openvpn-${OVPN}"
echo "==================================================================="

echo "### [1/6] apt build-deps"
apt-get update -qq
apt-get install -y -qq --no-install-recommends \
  build-essential autoconf automake libtool autoconf-archive pkg-config \
  libssl-dev liblzo2-dev liblz4-dev libcap-ng-dev libsystemd-dev libpam0g-dev \
  ca-certificates xz-utils dpkg-dev fakeroot patch procps >/dev/null
echo "    ok"

echo "### [2/6] unpack"
rm -rf "$BUILD"; mkdir -p "$BUILD"
tar -xf "$WORK/src/openvpn-${OVPN}.tar.gz" -C "$BUILD"
SRC="$BUILD/openvpn-${OVPN}"
cd "$SRC"

echo "### [3/6] apply patches (XOR Tunnelblick 02..06, затем свои 50+)"
find . \( -name '*.am' -o -name 'configure.ac' -o -name 'configure.in' \) -print0 \
  | xargs -0 md5sum 2>/dev/null | sort > /tmp/am.before || true
# Порядок — по номеру в имени: свои патчи (50-scramble-v2.1 и далее; номера до 49 — за Tunnelblick) ложатся
# поверх XOR Tunnelblick и опираются на его поля connection_entry.
# Свои патчи (50+) — без подгонки (--fuzz=0): их переносят на новую версию
# руками, и хунк, легший не туда, иначе прошёл бы молча. Патчи Tunnelblick — как
# у него самого: они сделаны под эту версию, но, например, 2.7.10 требует fuzz.
for p in "$WORK"/patches/"$OVPN"/[0-9][0-9]-*.diff; do
  echo "    -> $(basename "$p")"
  fuzz=(); [[ "$(basename "$p")" < 50 ]] || fuzz=(--fuzz=0)
  patch -p1 --batch --forward "${fuzz[@]}" < "$p"
done
find . \( -name '*.am' -o -name 'configure.ac' -o -name 'configure.in' \) -print0 \
  | xargs -0 md5sum 2>/dev/null | sort > /tmp/am.after || true
if ! diff -q /tmp/am.before /tmp/am.after >/dev/null 2>&1; then
  echo "### [3b] autotools inputs changed -> autoreconf -fvi"
  autoreconf -fvi
fi

echo "### [4/6] configure + make"
# systemd: задаём флаги напрямую — PKG_CHECK_MODULES их примет без обращения к
# pkg-config (провайдер модуля 'systemd' разнится по версиям Debian). Заголовок
# sd-daemon.h и сама libsystemd.so приходят из libsystemd-dev.
export libsystemd_CFLAGS=" "
export libsystemd_LIBS="-lsystemd"
./configure \
  --prefix=/usr \
  --disable-dco \
  --disable-debug \
  --enable-systemd \
  --enable-lzo \
  --enable-lz4 \
  --disable-dependency-tracking \
  >/dev/null
make -j"$(nproc)" >/dev/null
echo "    built: $(./src/openvpn/openvpn --version 2>&1 | head -1 || true)"

# scramble v2.1 — только где лежит его патч. Сначала ядро на общих векторах
# (совместимость с эталоном на Go и клиентами), затем настоящий OpenVPN на
# 127.0.0.1. Пакет, не прошедший их, не собирается: несовместимый формат на нодах
# молча отрезал бы клиентов.
if [ -f src/openvpn/scramble2.c ]; then
  echo "### [4b] scramble v2.1: векторы"
  cc -O2 -Wall -Wextra -Werror -Isrc/openvpn -o /tmp/test_scramble2 \
    "$WORK"/scramble2/test_scramble2.c src/openvpn/scramble2.c -lcrypto
  /tmp/test_scramble2 "$WORK"/scramble2/scramble-v2.1.json
  # То же под санитайзерами: ядро разбирает байты из сети до всякой проверки подлинности.
  cc -O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all -Isrc/openvpn -o /tmp/test_scramble2_san \
    "$WORK"/scramble2/test_scramble2.c src/openvpn/scramble2.c -lcrypto
  ASAN_OPTIONS=detect_leaks=0 /tmp/test_scramble2_san "$WORK"/scramble2/scramble-v2.1.json
  echo "### [4c] scramble v2.1: loopback UDP/TCP"
  bash "$WORK"/scramble2/loopback.sh src/openvpn/openvpn
fi

echo "### [5/6] stage + XOR check"
rm -rf "$STAGE"
install -D -m0755 src/openvpn/openvpn "$STAGE/usr/sbin/openvpn"
strip "$STAGE/usr/sbin/openvpn"
if grep -aoiE 'scramble|xormask|obfuscate' "$STAGE/usr/sbin/openvpn" | sort -u | grep -q .; then
  echo "    XOR markers: PRESENT ($(grep -aoiE 'scramble|xormask|obfuscate' "$STAGE/usr/sbin/openvpn" | sort -uf | tr '\n' ' '))"
else
  echo "    !!! XOR markers MISSING — aborting"; exit 3
fi

echo "### [6/6] package (.deb)"
# shared-lib deps через dpkg-shlibdeps (точно под эту систему, включая t64)
mkdir -p debian
printf 'Source: openvpn-xor\nPackage: openvpn-xor\nArchitecture: amd64\n' > debian/control
SHLIBS="$(dpkg-shlibdeps -O --ignore-missing-info "$STAGE/usr/sbin/openvpn" 2>/dev/null \
          | sed -n 's/^shlibs:Depends=//p' || true)"
if [ -z "$SHLIBS" ]; then
  SHLIBS="libc6, libssl3 | libssl1.1 | libssl3t64, liblzo2-2, liblz4-1, libcap-ng0, libsystemd0 | libsystemd0t64, libpam0g"
  echo "    (shlibdeps fallback used)"
fi
DEPENDS="openvpn (>= 2.4), ${SHLIBS}"

# scramble v2.1 есть только там, где лёг её патч (тот же признак, что у [4b]):
# описание и copyright не должны обещать того, чего в бинаре нет.
if [ -f src/openvpn/scramble2.c ]; then
  PKG_SUMMARY="Tunnelblick XOR and scramble v2.1"
  V21_DESC=$'\n Also supports "scramble v2.1", a keyed obfuscation mode of this project.'
else
  PKG_SUMMARY="Tunnelblick XOR scramble patch"
  V21_DESC=""
fi

# Maintainer — noreply-адрес GitHub: поле видно любому, кто скачал пакет
# (dpkg -s), а личный адрес в публичном пакете не нужен. Homepage — этот
# репозиторий: там исходники, патчи и журнал сборки, а не у Tunnelblick.
mkdir -p "$STAGE/DEBIAN"
cat > "$STAGE/DEBIAN/control" <<EOF
Package: openvpn-xor
Version: ${OVPN}-${REV}~${TAG}
Architecture: amd64
Maintainer: invisible25 <invisible25@users.noreply.github.com>
Depends: ${DEPENDS}
Section: net
Priority: optional
Homepage: https://github.com/invisible25/openvpn-xor-deb
Description: OpenVPN ${OVPN} with ${PKG_SUMMARY} (binary overlay)
 Drop-in replacement for /usr/sbin/openvpn built with the Tunnelblick XOR
 scramble patches ("scramble obfuscate", DPI obfuscation), with DCO disabled.${V21_DESC}
 Installed via dpkg-divert: the stock binary is kept as
 /usr/sbin/openvpn.distrib and restored on removal. Units, configs and
 plugins come from the stock openvpn package, which is a dependency.
EOF

# copyright — политика Debian и GPLv2 §1 (копия лицензии при раздаче). Полный
# текст GPL-2 есть на любой целевой системе (base-files), исключения OpenVPN
# для OpenSSL и Apache-2.0 приводятся целиком: их в common-licenses нет.
# Блок scramble2 — только у сборок с v2.1, как и описание.
install -d -m0755 "$STAGE/usr/share/doc/openvpn-xor"
{
  cat <<'EOF'
Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
Upstream-Name: openvpn
Upstream-Contact: OpenVPN Inc <sales@openvpn.net>
Source: https://github.com/invisible25/openvpn-xor-deb
Comment: Binary overlay of OpenVPN built from the signed upstream release
 tarball (https://github.com/OpenVPN/openvpn/releases) with patches from
 build/patches/<version>/ of the repository above. Every release of the
 package (tag v*) carries the complete corresponding source as
 openvpn-xor-source-<tag>.tar.gz: the repository at that tag together with
 the upstream tarballs.
 .
 The XOR obfuscation patches (02..06, "scramble obfuscate") are taken
 unchanged from Tunnelblick (https://github.com/Tunnelblick/Tunnelblick,
 third_party/sources/openvpn), which based them on openvpn_xorpatch
 (https://github.com/clayface/openvpn_xorpatch). They modify OpenVPN
 source files and are distributed under the OpenVPN license below.
 .
 "OpenVPN" is a trademark of OpenVPN Inc.

Files: *
EOF
  # Годы — из COPYING самого тарбола: у каждой версии OpenVPN свои.
  up="$(sed -nE '/^Copyright \(C\) .*OpenVPN Inc/{s/^Copyright \(C\) //p;q}' COPYING)"
  [ -n "$up" ] || { echo "в COPYING openvpn-${OVPN} нет строки Copyright" >&2; exit 3; }
  echo "Copyright: $up"
  echo "License: GPL-2 with OpenSSL and Apache-2.0 exceptions"
  if [ -f src/openvpn/scramble2.c ]; then
    cat <<'EOF'

Files: src/openvpn/scramble2.c src/openvpn/scramble2.h
Copyright: 2026 invisible25
License: GPL-2 with OpenSSL and Apache-2.0 exceptions
Comment: scramble v2.1, added by build/patches/<version>/50-scramble-v2.1.diff.
EOF
  fi
  cat <<'EOF'

License: GPL-2 with OpenSSL and Apache-2.0 exceptions
 This program is free software; you can redistribute it and/or modify
 it under the terms of the GNU General Public License version 2
 as published by the Free Software Foundation.
 .
 This program is distributed in the hope that it will be useful,
 but WITHOUT ANY WARRANTY; without even the implied warranty of
 MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 GNU General Public License for more details.
 .
 On Debian systems the full text of the GNU General Public License
 version 2 can be found in /usr/share/common-licenses/GPL-2.
 .
 Special exception for linking OpenVPN with OpenSSL:
 .
 In addition, as a special exception, OpenVPN Inc gives
 permission to link the code of this program with the OpenSSL
 library (or with modified versions of OpenSSL that use the same
 license as OpenSSL), and distribute linked combinations including
 the two.  You must obey the GNU General Public License in all
 respects for all of the code used other than OpenSSL.  If you modify
 this file, you may extend this exception to your version of the
 file, but you are not obligated to do so.  If you do not wish to
 do so, delete this exception statement from your version.
 .
 Apache2 linking exception:
 .
 In addition, as a special exception, OpenVPN Inc and the
 contributors give permission to link the code of this program to
 libraries (the "Libraries") licensed under the Apache License
 version 2.0 (this work and any linked library the "Combined Work")
 and copy and distribute the Combined Work without an obligation to
 license the Libraries under the GNU General Public License v2
 (GPL-2.0) as required by Section 2 of the GPL-2.0, and without an
 obligation to refrain from imposing any additional restrictions in
 the Apache License version 2 that are not in the GPL-2.0, as
 required by Section 6 of the GPL-2.0.  You must comply with the
 GPL-2.0 in all other respects for the Combined Work, including
 the obligation to provide source code.  If you modify this file, you
 may extend this exception to your version of the file, but you are
 not obligated to do so.  If you do not wish to do so, delete this
 exception statement from your version.
EOF
} > "$STAGE/usr/share/doc/openvpn-xor/copyright"
chmod 0644 "$STAGE/usr/share/doc/openvpn-xor/copyright"

install -m0755 "$WORK/debian-tmpl/preinst"  "$STAGE/DEBIAN/preinst"
install -m0755 "$WORK/debian-tmpl/postrm"   "$STAGE/DEBIAN/postrm"
install -m0755 "$WORK/debian-tmpl/postinst" "$STAGE/DEBIAN/postinst"

mkdir -p "$OUT"
DEBFILE="$OUT/openvpn-xor_${OVPN}-${REV}~${TAG}_amd64.deb"
dpkg-deb --build --root-owner-group "$STAGE" "$DEBFILE"
echo "### DONE: $DEBFILE"
dpkg-deb -I "$DEBFILE" | sed 's/^/    /'
echo "    contents:"; dpkg-deb -c "$DEBFILE" | sed 's/^/    /'
