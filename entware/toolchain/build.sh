#!/bin/bash
# Собрать тулчейн Entware внутри Dockerfile: build.sh <архитектура>
#
# Архитектура — имя файла из configs/ Entware (mipsel-3.4, mips-3.4, aarch64-3.10).
set -euo pipefail

ARCH="$1"
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=sources.lock
. "$HERE/sources.lock"
LOG=/tmp/entware-build.log

die() { echo "!!! $*" >&2; exit 1; }

# Сборка тянет десятки архивов с чужих серверов: одна оборванная загрузка не
# должна стоить часа работы. Скачанное и собранное не теряется, повтор
# продолжает с места остановки. Последняя попытка — в один поток с полным
# журналом: при параллельной настоящая ошибка тонет среди чужих строк.
mk() {
  local start=$SECONDS
  echo "=== make $1"
  if ! make -j"$(nproc)" "$1" > "$LOG" 2>&1; then
    echo "    не вышло, повтор:"; tail -n 20 "$LOG"
    sleep 30
    if ! make -j"$(nproc)" "$1" > "$LOG" 2>&1; then
      echo "    не вышло снова, в один поток:"
      make -j1 V=s "$1" > "$LOG" 2>&1 || { tail -n 250 "$LOG"; die "make $1"; }
    fi
  fi
  echo "    готово за $(( (SECONDS - start) / 60 )) мин"
}

git init -q Entware
cd Entware
git remote add origin "$ENTWARE_REPO"
for i in 1 2 3; do
  git fetch -q --depth 1 origin "$ENTWARE_COMMIT" && break
  [ "$i" != 3 ] || die "не скачан $ENTWARE_REPO"
  sleep 20
done
git checkout -q --detach FETCH_HEAD
[ "$(git rev-parse HEAD)" = "$ENTWARE_COMMIT" ] || die "дерево Entware не на закреплённом коммите"

[ -f "configs/$ARCH.config" ] || die "в Entware нет configs/$ARCH.config"
cp "configs/$ARCH.config" .config

# Штатный feeds.conf — семь фидов на движущихся ветках. Нам нужен один, и на
# закреплённом коммите: иначе тот же тег образа означал бы разное содержимое.
echo "src-git packages $PACKAGES_REPO^$PACKAGES_COMMIT" > feeds.conf
for i in 1 2 3; do
  ./scripts/feeds update packages > "$LOG" 2>&1 || true
  # Коду возврата не верим: scripts/feeds может напечатать ошибку и пойти дальше.
  [ "$(git -C feeds/packages rev-parse HEAD 2>/dev/null || true)" != "$PACKAGES_COMMIT" ] || break
  tail -n 20 "$LOG"
  [ "$i" != 3 ] || die "фид packages не на закреплённом коммите"
  rm -rf feeds/packages feeds/packages.tmp
  sleep 20
done

# Buildroot решает, пересобирать ли пакет, по времени изменения его файлов с
# долями секунды, а слой Docker хранит целые. Без округления все библиотеки
# пересобирались бы при каждом запуске образа.
epoch="$(git log -1 --format=%ct)"
find . \( -name .git -o -name '*.tmp' -o -path ./tmp -o -path ./staging_dir \) -prune \
  -o -type f -exec touch -d "@$epoch" {} +

./scripts/feeds install -p packages libcap-ng liblzo liblz4
for p in libcap-ng lzo liblz4; do
  [ -f "package/feeds/packages/$p/Makefile" ] || die "фид не поставил $p"
done

mk tools/install
mk toolchain/install
mk target/compile

# Библиотеки — тоже в образ: сборка OpenVPN потом не ходит в сеть вовсе.
mk package/libs/toolchain/compile
mk package/libs/zlib/compile
mk package/libs/openssl/compile
mk package/feeds/packages/libcap-ng/compile
mk package/feeds/packages/lzo/compile
mk package/feeds/packages/liblz4/compile

# Удаляем только каталоги сборки самих tools и toolchain — гигабайты, которые
# больше не нужны. dl/ и build_dir/target-* остаются: по ним buildroot видит, что
# библиотеки уже собраны; а исходники в dl/ — ещё и то, чего требует GPL, если
# образ станет открытым.
rm -rf build_dir/toolchain-* build_dir/host "$LOG"
du -sh bin build_dir dl feeds staging_dir
