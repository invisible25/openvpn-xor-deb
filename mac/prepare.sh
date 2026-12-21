#!/bin/bash
# Подготовка дерева Tunnelblick к сборке Mac-клиента: проверка закреплённого
# коммита, только OpenVPN 2.6.23 с патчем scramble v2.1, без проверки обновлений,
# версия с хвостом -ivpn<ревизия>.
# Аргумент: каталог checkout'а Tunnelblick на TB_COMMIT.
set -euo pipefail
TB="$(cd "$1" && pwd)"
HERE="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=sources.lock
. "$HERE/mac/sources.lock"
REV="$(tr -d '[:space:]' < "$HERE/mac/REVISION")"
[[ "$REV" =~ ^[0-9]+$ ]] || { echo "mac/REVISION: ожидается число, а не '$REV'"; exit 1; }

[ "$(git -C "$TB" rev-parse HEAD)" = "$TB_COMMIT" ] \
  || { echo "Tunnelblick не на $TB_COMMIT ($TB_TAG передвинут?)"; exit 1; }

src="$TB/third_party/sources/openvpn"
echo "### OpenVPN: только 2.6.23"
# В приложение попадают все версии из sources/openvpn, и пользователь может
# выбрать любую; v2.1 есть только в 2.6 — остальные убираем, чтобы профиль v2.1 не
# запускался версией, которая его не понимает. Заодно сборка втрое короче.
for d in "$src"/*; do
  [ "$(basename "$d")" = openvpn-2.6.23 ] || { echo "убираю $(basename "$d")"; rm -rf "$d"; }
done
[ -d "$src/openvpn-2.6.23" ] || { echo 'в Tunnelblick нет openvpn-2.6.23'; exit 1; }

echo "### XOR Tunnelblick совпадает с нашим, патч v2.1"
# Патчи — те же, что у пакета нод (2.6.24): XOR-патчи Tunnelblick для 2.6.23 и
# 2.6.24 побайтно одинаковы, а v2.1 ложится на 2.6.23 со смещениями (fuzz 0
# ниже это проверяет). Одна копия патча v2.1 — иначе исправление, внесённое в
# одну, не доходило бы до другой.
P="$HERE/build/patches/2.6.24"
# Патч v2.1 написан поверх 02..06 из build/patches: если Tunnelblick их поменял,
# v2.1 мог бы лечь криво.
for p in "$P"/0[2-6]-*.diff; do
  cmp "$p" "$src/openvpn-2.6.23/patches/$(basename "$p")" \
    || { echo "XOR-патч Tunnelblick отличается: $(basename "$p")"; exit 1; }
done
# Из патча v2.1 убираем правку Makefile.am: make увидел бы Makefile.am новее
# Makefile.in и запустил automake-1.18 (им собран тарбол), а его в сборке
# Tunnelblick нет — OpenVPN не собирался вовсе. Вместо этого 51-й патч
# подключает scramble2.c в конец shaper.c (mac/patches).
awk '/^diff --git /{skip = ($0 ~ /src\/openvpn\/Makefile\.am/)} !skip' \
  "$P"/50-scramble-v2.1.diff > "$src/openvpn-2.6.23/patches/50-scramble-v2.1.diff"
! grep -q 'Makefile\.am' "$src/openvpn-2.6.23/patches/50-scramble-v2.1.diff" \
  || { echo 'Makefile.am остался в патче v2.1'; exit 1; }
grep -q '+++ b/src/openvpn/scramble2.c' "$src/openvpn-2.6.23/patches/50-scramble-v2.1.diff" \
  || { echo 'из патча v2.1 пропал scramble2.c'; exit 1; }
cp "$HERE"/mac/patches/51-*.diff "$src/openvpn-2.6.23/patches/"
# Makefile Tunnelblick на неналожившийся патч пишет «error:» и идёт дальше;
# проверим пробным наложением всей цепочки на тарбол здесь же.
t="$(mktemp -d)"
tar -xzf "$src/openvpn-2.6.23/openvpn-2.6.23.tar.gz" -C "$t"
for p in "$src"/openvpn-2.6.23/patches/*.diff; do
  f=(); [[ "$(basename "$p")" < 50 ]] || f=(--fuzz=0)
  patch -d "$t/openvpn-2.6.23" -p1 -N -s ${f[@]+"${f[@]}"} < "$p" || { echo "не наложился $(basename "$p")"; exit 1; }
done
rm -rf "$t"
ls "$src/openvpn-2.6.23/patches"

echo "### OpenVPN по умолчанию — 2.6"
b="$TB/tunnelblick/BuildAppsAndDmgs.sh"
sed -i.bak -E 's/^( *)default_openvpn_version_prefix="openvpn-2\.[0-9]+"$/\1default_openvpn_version_prefix="openvpn-2.6"/' "$b"
rm -f "$b.bak"
grep -q 'default_openvpn_version_prefix="openvpn-2.6"' "$b" || { echo 'не задал версию по умолчанию'; exit 1; }

echo "### без проверки обновлений"
# Без SUFeedURL у TBUpdater нет адреса — он сам выключает обновление
# (inhibitUpdating). Иначе Tunnelblick предложил бы официальную версию, и
# после «обновления» v2.1 пропал бы.
plist="$TB/tunnelblick/Info.plist"
perl -0pi -e 's{\s*<key>SUFeedURL</key>\s*<string>[^<]*</string>}{}' "$plist"
! grep -q SUFeedURL "$plist" || { echo 'SUFeedURL остался'; exit 1; }

echo "### версия"
v="$TB/tunnelblick/TBVersionString.txt"
base="$(tr -d '[:space:]' < "$v")"
printf '%s-ivpn%s' "$base" "$REV" > "$v"
cat "$v"; echo
