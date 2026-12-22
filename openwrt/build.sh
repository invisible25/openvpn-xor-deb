#!/bin/bash
# Собрать openvpn-xor для OpenWrt: build.sh <ветка> <архитектура> <рабочий каталог>
#   например: build.sh 24.10 mipsel_24kc /tmp/owrt
#
# Нужны Docker, curl, gpg и patch. SDK — официальный образ OpenWrt, закреплённый по
# digest; внутри работает in-sdk.sh.
#
# В рабочем каталоге остаётся:
#   dist/          готовый пакет под именем для релиза
#   out/root/      содержимое ГОТОВОГО пакета (бинарь для проверки берётся отсюда)
#   out/sysroot/   загрузчик и библиотеки цели для qemu
#   out/test_scramble2   проверка векторов, собранная тулчейном цели
#   out/build.log  полный журнал сборки
set -euo pipefail

[ $# -eq 3 ] || { echo "использование: build.sh <ветка> <архитектура> <рабочий каталог>" >&2; exit 1; }
BRANCH="$1"; ARCH="$2"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=../build/sources.lock
. "$REPO/build/sources.lock"
# shellcheck source=sources.lock
. "$REPO/openwrt/sources.lock"
die() { echo "!!! $*" >&2; exit 1; }

[[ " $BRANCHES " == *" $BRANCH "* ]] || die "нет ветки $BRANCH (есть: $BRANCHES)"
[[ " $ARCHES " == *" $ARCH "* ]] || die "нет архитектуры $ARCH (есть: $ARCHES)"
VER="$V21_OVPNS"
[[ "$VER" =~ ^[0-9.]+$ ]] || die "ожидалась одна версия в V21_OVPNS, а не «$VER»"
REV="$(tr -d '[:space:]' < "$REPO/openwrt/REVISION")"
[[ "$REV" =~ ^[1-9][0-9]*$ ]] || die "в openwrt/REVISION не число: «$REV»"

b="${BRANCH//./_}"; a="${ARCH//-/_}"
sdk="SDK_${b}_$a"; base="BASE_$b"; packages="PACKAGES_$b"; sha="SHA256_${VER//./_}"
for v in "$sdk" "$base" "$packages" "$sha"; do
  [ -n "${!v:-}" ] || die "в sources.lock нет $v"
done

mkdir -p "$3"
WORK="$(cd "$3" && pwd)"
IN="$WORK/in"; OUT="$WORK/out"; DIST="$WORK/dist"
rm -rf "$IN" "$OUT" "$DIST" "$WORK/src"
mkdir -p "$IN/dl" "$OUT" "$DIST" "$WORK/src"

echo "== исходник: OpenVPN $VER с патчами нод =="
TARBALL="$REPO/build/src/openvpn-$VER.tar.gz"
[ -f "$TARBALL" ] || OVPNS_OVERRIDE="$VER" bash "$REPO/build/fetch-sources.sh"
# Повторно, даже если архив уже лежал: собирать можно только сверенное.
echo "${!sha}  $TARBALL" | sha256sum -c -
tar -xzf "$TARBALL" -C "$WORK/src"
epoch="$(stat -c %Y "$WORK/src/openvpn-$VER/configure.ac")"
bash "$REPO/router/apply-patches.sh" "$WORK/src/openvpn-$VER" "$VER"
find "$WORK/src" -name '*.orig' -delete
# Имя каталога — то, которое OpenWrt ждёт по умолчанию: <PKG_NAME>-<PKG_VERSION>.
SRC="openvpn-xor-$VER"
mv "$WORK/src/openvpn-$VER" "$WORK/src/$SRC"
# Архив одинаковый при каждой сборке: порядок, владелец и время закреплены.
tar --sort=name --owner=0 --group=0 --numeric-owner --mtime="@$epoch" \
  -cf - -C "$WORK/src" "$SRC" | gzip -9n > "$IN/dl/$SRC.tar.gz"
(cd "$IN/dl" && sha256sum "$SRC.tar.gz" | tee SHA256SUMS)

echo "== фид с пакетом =="
mkdir -p "$IN/ivpn"
cp -R "$REPO/openwrt/package/openvpn-xor" "$IN/ivpn/"
printf 'PKG_VERSION:=%s\nPKG_RELEASE:=%s\n' "$VER" "$REV" > "$IN/ivpn/openvpn-xor/version.mk"
mkdir "$IN/ivpn/openvpn-xor/vectors"
cp "$REPO/build/scramble2/test_scramble2.c" "$IN/ivpn/openvpn-xor/vectors/"
cp "$REPO/openwrt/in-sdk.sh" "$IN/"

# Фид base обязателен: в SDK нет заголовков OpenSSL цели, и configure нашёл бы
# чужие («OpenSSL version too old» — ложный след). Начиная с 25.12 base описывается с
# --root=package, скрипт feeds из 24.10 этого ключа не понимает.
root=""; [ "$BRANCH" = "24.10" ] || root="--root=package "
{
  echo "src-git ${root}base https://github.com/openwrt/openwrt.git^${!base}"
  echo "src-git packages https://github.com/openwrt/packages.git^${!packages}"
  # Копия, а не ссылка: сборочная система выводит имя пакета из пути внутри SDK.
  echo "src-cpy ivpn /tmp/ivpn"
} | tee "$IN/feeds.conf"

echo "== сборка в SDK $BRANCH ($ARCH) =="
image="ghcr.io/openwrt/sdk@${!sdk}"
for i in 1 2 3; do
  if docker pull -q "$image"; then break; fi
  [ "$i" -lt 3 ] || die "не скачался образ SDK"
  sleep $((i * 20))
done
# В образе всё работает от buildbot (сборка от root в OpenWrt запрещена), а его uid
# не совпадает с uid раннера — поэтому каталог результатов открыт на запись.
chmod -R a+rX "$IN"
chmod 0777 "$OUT"
docker run --rm -v "$IN:/in:ro" -v "$OUT:/out" \
  -e ARCH="$ARCH" -e VER="$VER" -e REV="$REV" -e PACKAGES_COMMIT="${!packages}" \
  -e BASE_COMMIT="${!base}" "$image" bash /in/in-sdk.sh

echo "== готовый пакет =="
shopt -s nullglob
built=("$OUT"/pkg/*.ipk "$OUT"/pkg/*.apk)
[ "${#built[@]}" -eq 1 ] || die "ожидался один пакет, а не ${#built[@]}"
ext="${built[0]##*.}"
cat "$OUT/package-info.txt"
for f in usr/sbin/openvpn etc/init.d/openvpn etc/config/openvpn etc/openvpn.user \
         usr/libexec/openvpn-hotplug lib/functions/openvpn.sh usr/share/openvpn/openvpn.options; do
  [ -f "$OUT/root/$f" ] || die "в пакете нет $f"
done
for f in usr/sbin/openvpn etc/init.d/openvpn usr/libexec/openvpn-hotplug; do
  [ -x "$OUT/root/$f" ] || die "$f в пакете не исполняемый"
done
# На Mi Router 4A и 4C свободно 2–3 МБ. Штатный пакет — около 200 КБ; порог ловит
# случайно включённую опцию или неотстриженные символы, а не рост на пару килобайт.
size="$(stat -c %s "${built[0]}")"
echo "    размер пакета: $size байт"
[ "$size" -le $((400 * 1024)) ] || die "пакет больше 400 КБ: проверьте strip и флаги configure"

# Имя для релиза говорит ветку и архитектуру; менеджерам пакетов имя файла не важно.
cp "${built[0]}" "$DIST/openvpn-xor_$VER-r${REV}_openwrt-${BRANCH}_$ARCH.$ext"
(cd "$DIST" && sha256sum -- *)
