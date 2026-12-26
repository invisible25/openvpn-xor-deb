#!/bin/bash
# Дерево Padavan с нашим OpenVPN: prepare.sh <рабочий каталог>
#
# Кладёт в рабочий каталог padavan-ng/ — закреплённое дерево с тулчейном, темами и
# подменённым OpenVPN. Вся сеть — здесь: сама сборка (build.sh) идёт без сети,
# поэтому ничего незакреплённого в прошивку попасть не может.
set -euo pipefail
[ $# = 1 ] || { echo "использование: prepare.sh <рабочий каталог>" >&2; exit 1; }
REPO="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$1"
WORK="$(cd "$1" && pwd)"
NG="$WORK/padavan-ng"
# shellcheck source=../build/sources.lock
. "$REPO/build/sources.lock"
# shellcheck source=sources.lock
. "$REPO/padavan/sources.lock"
# shellcheck source=variant.sh
. "$REPO/padavan/variant.sh"
die() { echo "!!! $*" >&2; exit 1; }

# Один коммит без истории: полный клон дерева качается больше минуты. Повторы —
# gitlab.com ограничивает частоту запросов, а ячейки матрицы стартуют разом.
checkout() { # репозиторий, коммит, каталог
  local i
  rm -rf "$3"
  git init -q "$3"
  git -C "$3" remote add origin "$1"
  for i in 1 2 3 4; do
    if git -C "$3" fetch -q --depth 1 origin "$2"; then break; fi
    [ "$i" -lt 4 ] || die "не скачался коммит $2 из $1"
    sleep $((i * 20))
  done
  # Ветка, а не detached HEAD: сборка miniupnpd пишет в бинарь имя ветки и коммит.
  git -C "$3" checkout -q -B master FETCH_HEAD
  [ "$(git -C "$3" rev-parse HEAD)" = "$2" ] || die "$3 не на коммите $2"
}

# Адресов может быть несколько через пробел: берётся первый, что отдал файл с нужной
# суммой. --retry-max-time обязателен: на превышение лимита gitlab.com отвечает 429 с
# Retry-After: 3600, и curl послушно проспал бы час, до таймаута задания.
download() { # URL…, SHA-256, файл
  local url
  for url in $1; do
    if ! curl -fsSL --retry 5 --retry-all-errors --retry-delay 10 --retry-max-time 180 -o "$3" "$url"; then
      echo "не скачалось: $url" >&2; continue
    fi
    if echo "$2  $3" | sha256sum -c --status; then return 0; fi
    echo "SHA-256 не совпадает: $url ($(sha256sum "$3" | cut -d' ' -f1))" >&2
  done
  die "нет файла с суммой $2"
}

echo "### дерево padavan-ng"
checkout "$PADAVAN_REPO" "$PADAVAN_COMMIT" "$NG"
# Коммит входит в версию прошивки (versions.inc); без этого длина сокращения
# зависела бы от глубины клона.
git -C "$NG" config core.abbrev 10

echo "### тулчейн"
download "$PADAVAN_TOOLCHAIN_URLS" "$PADAVAN_TOOLCHAIN_SHA256" "$WORK/toolchain.tzst"
tar -C "$NG" --zstd -xf "$WORK/toolchain.tzst"
rm -f "$WORK/toolchain.tzst"
[ -x "$NG/toolchain/out/bin/mipsel-linux-uclibc-gcc" ] || die "в архиве тулчейна нет mipsel-linux-uclibc-gcc"

echo "### темы"
checkout "$PADAVAN_THEMES_REPO" "$PADAVAN_THEMES_COMMIT" "$WORK/themes"
www="$NG/trunk/user/www/n56u_ribbon_fixed"
cp -r "$WORK/themes/common-theme" "$WORK/themes/jquery.js" "$www/"
for t in $PADAVAN_THEMES; do cp -r "$WORK/themes/$t-theme" "$www/"; done

echo "### список DNSCrypt"
dc="$NG/trunk/user/dnscrypt-proxy"
download "$DNSCRYPT_CSV_URL" "$DNSCRYPT_CSV_SHA256" "$dc/dnscrypt-resolvers.pinned.csv"
# Имя другое, потому что clean дерева удаляет dnscrypt-resolvers.csv.
sed -i -E 's|^\twget -O dnscrypt-resolvers\.csv .*$|\tcp dnscrypt-resolvers.pinned.csv dnscrypt-resolvers.csv|' "$dc/Makefile"
grep -q 'cp dnscrypt-resolvers.pinned.csv' "$dc/Makefile" || die "строка wget в dnscrypt-proxy/Makefile изменилась"

echo "### OpenVPN $VER"
OVPNS_OVERRIDE="$VER" bash "$REPO/build/fetch-sources.sh"
ov="$NG/trunk/user/openvpn"
# Прежняя версия лежит в дереве и архивом, и распакованной: убираем обе, чтобы
# ни один путь Makefile не вернулся к ней.
find "$ov" -maxdepth 1 -name 'openvpn-[0-9]*' -exec rm -rf {} +
rm -f "$ov/config_done"
# Архив рядом нужен Makefile (без него он пошёл бы качать), а распакованный
# каталог — чтобы его extract_test ничего не делал: он накладывает патчи с
# подгонкой, а наш 50-й обязан ложиться точно.
cp "$REPO/build/src/openvpn-$VER.tar.gz" "$ov/"
tar -xzf "$ov/openvpn-$VER.tar.gz" -C "$ov"
bash "$REPO/router/apply-patches.sh" "$ov/openvpn-$VER" "$VER"
# То же, что openvpn-orig.patch дерева (без sample, doc и tests: под mipsel они не
# собираются): из extract_test он теперь не наложится, а на 2.7 не ложится вовсе — в
# строке SUBDIRS там нет build.
sed -i -E '/^SUBDIRS = /s/ sample doc tests$//' "$ov/openvpn-$VER/Makefile.am"
grep -qxE 'SUBDIRS = (build )?distro include src' "$ov/openvpn-$VER/Makefile.am" \
  || die "SUBDIRS в Makefile.am не такой, как ожидалось"
sed -i -E \
  -e "s|^SRC_NAME=.*|SRC_NAME=openvpn-$VER|" \
  -e "s|^SRC_URL=.*|SRC_URL=https://github.com/OpenVPN/openvpn/releases/download/v$VER/openvpn-$VER.tar.gz|" \
  "$ov/Makefile"
grep -qx "SRC_NAME=openvpn-$VER" "$ov/Makefile" || die "SRC_NAME в openvpn/Makefile не встал"
# DCO обходит наш код обмена пакетами; autoreconf нужен 50-му патчу — он добавляет
# файл в Makefile.am. Сейчас в Makefile дерева есть и то и другое.
grep -q -- '--disable-dco' "$ov/Makefile" || die "в openvpn/Makefile нет --disable-dco"
grep -q 'autoreconf -fi' "$ov/Makefile" || die "в openvpn/Makefile нет autoreconf"
echo "### дерево готово: $NG"
