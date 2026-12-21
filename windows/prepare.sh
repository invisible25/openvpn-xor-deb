#!/bin/bash
# Подготовка дерева openvpn-build к сборке Windows-клиента: проверка закреплённых
# коммитов, патчи XOR Tunnelblick и scramble v2.1, версия MSI.
# Аргумент: каталог checkout'а OpenVPN/openvpn-build (с подмодулями).
# Запускается в windows.yml из Git Bash.
set -euo pipefail
OB="$(cd "$1" && pwd)"
HERE="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=sources.lock
. "$HERE/windows/sources.lock"
REV="$(tr -d '[:space:]' < "$HERE/windows/REVISION")"
[[ "$REV" =~ ^[0-9]+$ ]] || { echo "windows/REVISION: ожидается число, а не '$REV'"; exit 1; }

head_of() { git -C "$1" rev-parse HEAD; }
[ "$(head_of "$OB")" = "$OPENVPN_BUILD_COMMIT" ] \
  || { echo "openvpn-build не на $OPENVPN_BUILD_COMMIT ($OPENVPN_BUILD_TAG передвинут?)"; exit 1; }
[ "$(head_of "$OB/src/openvpn")" = "$OPENVPN_COMMIT" ] \
  || { echo "src/openvpn не на v$OPENVPN_VERSION ($OPENVPN_COMMIT)"; exit 1; }

echo "### патчи build/patches/$OPENVPN_VERSION (XOR Tunnelblick 02..06, затем свои 50+)"
cd "$OB/src/openvpn"
for p in "$HERE"/build/patches/"$OPENVPN_VERSION"/[0-9][0-9]-*.diff; do
  echo "--- $(basename "$p")"
  # Свои патчи (50+) — без подгонки: их переносят на новую версию руками.
  fuzz=(); [[ "$(basename "$p")" < 50 ]] || fuzz=(--fuzz=0)
  patch -p1 --batch --forward "${fuzz[@]}" < "$p"
done
# Метка, по которой агент ноды узнаёт v2.1 в бинаре; здесь — защита от сборки, где
# патч v2.1 молча не лёг.
grep -q 'ivpn-scramble-v2.1 udp' src/openvpn/scramble2.c || { echo 'нет патча scramble v2.1'; exit 1; }

echo "### версия MSI"
# Имя — по схеме XOR-сборок samanajd2 (OpenVPN-2.6.24-I001-XOR-amd64.msi), с
# хвостом -ivpn<ревизия>: пользователи узнают привычный установщик, а наш
# отличается от его по имени файла и в «Программах и компонентах».
# Имя продукта и коды обновления — штатные OpenVPN: установщик заменяет на месте
# официальный OpenVPN и XOR-сборки других авторов (те же службы, каталог и
# настройки GUI), а не ставит второй OpenVPN рядом.
# PRODUCT_VERSION — 2.6.4xxxx: MSI сравнивает три первых поля. Официальный
# 2.6.24 — 2.6.2401, сборка samanajd2 — 2.6.241, CI-сборки openvpn-build —
# 2.6.1xxxx (10000 + номер прогона); с меньшим номером наш установщик
# отказался бы их обновлять как «более новые». Поэтому windows/REVISION при
# смене версии OpenVPN не сбрасывается, а только растёт: ivpn1 после ivpn4
# MSI счёл бы откатом и не поставил поверх.
code="$(python -c 'import uuid; print(str(uuid.uuid4()).upper())')"
m4="$OB/windows-msi/version.m4"
sed -i -E \
  -e "s/^define\(\[PACKAGE_VERSION\], \[[^]]*\]\)/define([PACKAGE_VERSION], [${OPENVPN_BUILD_TAG#OpenVPN-}-XOR-ivpn${REV}])/" \
  -e "s/^define\(\[PRODUCT_VERSION\], \[[^]]*\]\)/define([PRODUCT_VERSION], [2.6.$((40000 + REV))])/" \
  -e "s/^define\(\[PRODUCT_CODE\], \[\{[^}]*\}\]\)/define([PRODUCT_CODE], [{${code}}])/" \
  "$m4"
grep -E '^define\(\[(PACKAGE_VERSION|PRODUCT_VERSION|PRODUCT_CODE)\]' "$m4"
grep -q "ivpn${REV}" "$m4" || { echo 'version.m4 не изменился'; exit 1; }
