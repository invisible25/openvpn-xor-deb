#!/bin/bash
# Сборка пакета внутри образа ghcr.io/openwrt/sdk. Запускает build.sh:
#   /in   — исходник, фид с пакетом, feeds.conf (только чтение)
#   /out  — результаты
# Окружение: ARCH VER REV BASE_COMMIT PACKAGES_COMMIT.
set -euo pipefail
: "${ARCH:?}" "${VER:?}" "${REV:?}" "${BASE_COMMIT:?}" "${PACKAGES_COMMIT:?}"
die() { echo "!!! $*" >&2; exit 1; }

cd /builder
[ "$(id -u)" != 0 ] || die "SDK нельзя запускать от root"
# Образ и коммиты фидов обновляются в sources.lock вместе; забытая половина видна тут.
grep -qF "packages.git^$PACKAGES_COMMIT" feeds.conf.default || {
  cat feeds.conf.default >&2
  die "SDK собран с другим коммитом packages, чем в sources.lock"
}

echo "--- фиды"
cp /in/feeds.conf feeds.conf
cp -R /in/ivpn /tmp/ivpn
fetched=""
for i in 1 2 3; do
  # С нуля: недокачанный клон feeds счёл бы готовым и остался бы не на том коммите.
  rm -rf feeds
  if ./scripts/feeds update -a \
     && [ "$(git -C feeds/base rev-parse HEAD)" = "$BASE_COMMIT" ] \
     && [ "$(git -C feeds/packages rev-parse HEAD)" = "$PACKAGES_COMMIT" ]; then
    fetched=1; break
  fi
  echo "попытка $i: фиды не скачались"; sleep $((i * 20))
done
[ -n "$fetched" ] || die "фиды не скачались"
./scripts/feeds install -p ivpn openvpn-xor
[ -f package/feeds/ivpn/openvpn-xor/Makefile ] || {
  cat logs/feeds/ivpn/openvpn-xor/dump.txt >&2 || true
  die "пакет openvpn-xor не установился из фида"
}

echo "--- исходник"
mkdir -p dl
cp "/in/dl/openvpn-xor-$VER.tar.gz" dl/
(cd dl && sha256sum -c /in/dl/SHA256SUMS)

echo "--- конфигурация"
# По умолчанию SDK собирает всё, что есть в фидах; нужен один пакет и его зависимости.
cat > .config <<'CONFIG'
# CONFIG_ALL is not set
# CONFIG_ALL_KMODS is not set
# CONFIG_ALL_NONSHARED is not set
# CONFIG_SIGNED_PACKAGES is not set
CONFIG_PACKAGE_openvpn-xor=m
CONFIG
make defconfig
grep -qx 'CONFIG_PACKAGE_openvpn-xor=m' .config || die "defconfig снял openvpn-xor: не сошлись зависимости"

echo "--- исходники зависимостей"
# Отдельно и с повторами: обрыв скачивания не должен выглядеть ошибкой сборки. Сбой
# здесь не фатален — сборка скачает недостающее сама или назовёт, чего нет.
for d in package/feeds/base/* package/feeds/packages/*; do
  [ -e "$d/Makefile" ] || continue
  for i in 1 2 3; do
    if make "$d/download" V=s > /tmp/download.log 2>&1; then echo "    $d"; break; fi
    echo "    $d: попытка $i не удалась"; tail -n 5 /tmp/download.log; sleep $((i * 10))
  done
done

echo "--- сборка"
if ! make package/feeds/ivpn/openvpn-xor/compile -j"$(nproc)" V=s > /out/build.log 2>&1; then
  echo "::group::строки с ошибками"
  grep -nE '(error|Error [0-9]+|undefined reference|No such file)' /out/build.log | tail -n 60 || true
  echo "::endgroup::"
  tail -n 150 /out/build.log
  die "сборка не удалась, полный журнал — build.log"
fi

echo "--- результат"
mkdir -p /out/pkg /out/root /out/sysroot/lib /out/sysroot/usr/lib
repo="bin/packages/$ARCH/ivpn"
ipk="$repo/openvpn-xor_$VER-r${REV}_$ARCH.ipk"
apk="$repo/openvpn-xor-$VER-r$REV.apk"
# Проверяется то, что получит роутер, поэтому распаковывается сам пакет, а не каталог
# сборки: strip и установка идут после компиляции.
if [ -f "$ipk" ]; then
  # .ipk в OpenWrt — tar.gz, а не ar, как .deb.
  mkdir /tmp/ipk
  tar -xzf "$ipk" -C /tmp/ipk
  tar -xzf /tmp/ipk/data.tar.gz -C /out/root
  tar -xzf /tmp/ipk/control.tar.gz -C /tmp/ipk
  cat /tmp/ipk/control > /out/package-info.txt
  grep -qx "Architecture: $ARCH" /out/package-info.txt || die "не та архитектура пакета"
  cp "$ipk" /out/pkg/
elif [ -f "$apk" ]; then
  # Подпись не проверяется: в 25.12 подписан индекс репозитория, а не пакет.
  ./staging_dir/host/bin/apk extract --allow-untrusted --destination /out/root "$apk"
  ./staging_dir/host/bin/apk adbdump --allow-untrusted "$apk" > /tmp/adbdump
  # Дальше идёт список файлов — для журнала хватит заголовка.
  sed '/^paths:/,$d' /tmp/adbdump > /out/package-info.txt
  grep -q "arch: $ARCH\$" /out/package-info.txt || { cat /out/package-info.txt; die "не та архитектура пакета"; }
  cp "$apk" /out/pkg/
else
  find bin -type f >&2
  die "пакет не найден в $repo"
fi

# Корень для qemu: загрузчик musl, библиотеки компилятора и зависимости пакета — тех
# версий, с которыми он слинкован.
one() { # единственный каталог по шаблону
  [ $# -eq 1 ] && [ -d "$1" ] || die "ожидался один каталог: $*"
  echo "$1"
}
tc="$(one staging_dir/toolchain-*)"
target="$(one staging_dir/target-*)"
readelf=("$tc"/bin/*-readelf)
interp="$("${readelf[0]}" -l /out/root/usr/sbin/openvpn | sed -nE 's/.*interpreter: (.*)\]/\1/p')"
[ -n "$interp" ] || die "у бинаря нет загрузчика"
# В musl загрузчик и libc — один файл; в тулчейне имя загрузчика — ссылка на
# абсолютный /lib/libc.so, поэтому копируется сам файл под обоими именами.
cp -L "$tc/lib/libc.so" /out/sysroot/lib/libc.so
cp -L "$tc/lib/libc.so" "/out/sysroot$interp"
chmod 0755 /out/sysroot/lib/*
for l in libgcc_s.so.1 libatomic.so.1; do
  # libatomic нужен OpenSSL только на 32-битных MIPS и ARM.
  if [ -e "$tc/lib/$l" ]; then cp -L "$tc/lib/$l" /out/sysroot/lib/; fi
done
cp -a "$target"/usr/lib/*.so* /out/sysroot/usr/lib/
cp ivpn-vectors/test_scramble2 /out/test_scramble2
ls -lR /out/sysroot
# Сам /out принадлежит раннеру, менять его права отсюда нельзя.
chmod -R a+rX /out/*
