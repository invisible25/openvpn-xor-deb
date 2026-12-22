#!/bin/bash
# Собрать пакет внутри образа entware-toolchain. Запускает entware.yml:
#
#   docker run -e ARCH=… -e VER=… -e REV=… -v …:/ivpn:ro -v …:/out <образ> \
#     bash /ivpn/build-in-container.sh
#
# /ivpn — результат prepare.sh и этот файл. В /out кладёт:
#   openvpn-openssl_<версия>-<N>_<арх>.ipk   пакет, как его сделал buildroot
#   sysroot.tar                              библиотеки цели (opt/lib) для qemu-user
#   test_scramble2                           проверка векторов v2.1 под цель
#   build.log                                полный журнал
set -euo pipefail

: "${ARCH:?}" "${VER:?}" "${REV:?}"
die() { echo "!!! $*" >&2; exit 1; }
cd /home/me/Entware

cp /ivpn/dl/*.tar.gz dl/

# src-cpy, а не src-link: по ссылке buildroot видел бы путь вне своего дерева и
# записал бы его в поле Source пакета.
echo 'src-cpy ivpn /ivpn/feed' >> feeds.conf
./scripts/feeds update ivpn > /out/build.log 2>&1 || { tail -n 50 /out/build.log; die "фид ivpn не подключился"; }
# В закреплённом фиде packages есть свой openvpn (2.7), поэтому -p обязателен.
./scripts/feeds install -p ivpn openvpn-openssl 2>&1 | tee -a /out/build.log
cmp package/feeds/ivpn/openvpn/Makefile /ivpn/feed/net/openvpn/Makefile || die "в дереве не наш рецепт openvpn"

echo "=== сборка"
target=package/feeds/ivpn/openvpn/compile
if ! make -j"$(nproc)" "$target" V=s >> /out/build.log 2>&1; then
  # Второй проход в один поток: в параллельном выводе ошибка теряется.
  echo "    не вышло, повтор в один поток"
  make -j1 "$target" V=s > /out/build-j1.log 2>&1 || { tail -n 250 /out/build-j1.log; die "сборка openvpn"; }
fi

mapfile -t ipk < <(find bin -type f -name "openvpn-openssl_$VER-${REV}_$ARCH.ipk")
[ "${#ipk[@]}" = 1 ] || { find bin -name '*.ipk'; die "ожидался один openvpn-openssl_$VER-${REV}_$ARCH.ipk, найдено ${#ipk[@]}"; }
cp "${ipk[0]}" /out/

mapfile -t t < <(find build_dir -type f -path "*/openvpn-$VER/test_scramble2")
[ "${#t[@]}" = 1 ] || die "ожидался один test_scramble2, найдено ${#t[@]}"
cp "${t[0]}" /out/

# Сюда buildroot складывает содержимое собранных пакетов — то, что opkg поставил бы
# в /opt/lib роутера. Архивом, а не каталогом: ссылки и права переживут монтирование.
mapfile -t root < <(find staging_dir -mindepth 2 -maxdepth 2 -type d -name "root-$ARCH")
[ "${#root[@]}" = 1 ] || die "ожидался один root-$ARCH, найдено ${#root[@]}"
tar -C "${root[0]}" --exclude='*.a' -cf /out/sysroot.tar opt/lib
ls -l /out
