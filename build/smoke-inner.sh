#!/bin/bash
# Smoke-тест overlay ВНУТРИ чистого контейнера целевой системы. Аргументы: <TAG> <OVPN>
# Падает (а не только печатает), если пакет не встал, XOR нет или откат не
# вернул штатный бинарь: этот тест — шаг CI, а не ручной осмотр.
set -euo pipefail
TAG="$1"; OVPN="$2"
export DEBIAN_FRONTEND=noninteractive
DEB_FILE="/work/out/openvpn-xor_${OVPN}-$(cat /work/REVISION)~${TAG}_amd64.deb"

echo "### установка штатного openvpn (как делает Angristan через apt)"
apt-get update -qq
apt-get install -y -qq openvpn >/dev/null
echo "    stock: $(openvpn --version 2>&1 | head -1)"

echo "### dpkg -i нашего пакета"
apt-get install -y -qq "$DEB_FILE" >/dev/null
echo "--- divert ---"; dpkg-divert --list openvpn || true
ls -l /usr/sbin/openvpn /usr/sbin/openvpn.distrib 2>&1
echo "    active: $(openvpn --version 2>&1 | head -1)"
# Лицензия обязана приезжать с пакетом (GPLv2 §1, политика Debian). Ubuntu в
# контейнере вырезает /usr/share/doc, но copyright оставляет — проверка честная.
test -s /usr/share/doc/openvpn-xor/copyright \
  || { echo "    !!! нет /usr/share/doc/openvpn-xor/copyright"; exit 1; }
grep -q '^License: GPL-2 with OpenSSL' /usr/share/doc/openvpn-xor/copyright \
  || { echo "    !!! в copyright нет лицензии OpenVPN"; exit 1; }
if grep -aqiE 'scramble|xormask|obfuscate' /usr/sbin/openvpn; then
  echo "    XOR: PRESENT в активном /usr/sbin/openvpn"
else
  echo "    XOR: MISSING (!)"; exit 1
fi
# Бинарь должен запускаться: зависимости от библиотек системы сошлись.
# openvpn --version завершается с кодом 1 — проверяем строку, а не код.
ver="$(/usr/sbin/openvpn --version 2>&1 | head -1 || true)"
case "$ver" in "OpenVPN ${OVPN} "*) ;; *) echo "    !!! не запускается или не та версия: $ver"; exit 1 ;; esac

# scramble v2.1 без ключа — ошибка разбора опций (аудит П16). Раньше строка
# молча включала XOR с маской «v2.1»: сервер работал бы без защиты v2.1, а
# клиенты v2.1 не подключались, и причину пришлось бы искать по журналу.
# С верным ключом той же ошибки быть не должно. timeout — если опцию примут,
# openvpn пойдёт дальше и будет ждать.
# Только у сборок с v2.1 (метка в бинаре): ветка 2.7 собирается с одним XOR.
if grep -aq 'ivpn-scramble-v2.1' /usr/sbin/openvpn; then
  out="$(timeout 5 /usr/sbin/openvpn --dev null --scramble v2.1 2>&1 || true)"
  grep -q "scramble v2.1: expected one key" <<<"$out" \
    || { echo "    !!! scramble v2.1 без ключа принят: $out" | head -3; exit 1; }
  out="$(timeout 5 /usr/sbin/openvpn --dev null --scramble v2.1 AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA 2>&1 || true)"
  if grep -q "scramble v2.1: expected one key" <<<"$out"; then
    echo "    !!! верный ключ v2.1 отвергнут"; exit 1
  fi
  echo "    OK: scramble v2.1 без ключа отвергается"
fi

echo "### откат: dpkg -r openvpn-xor"
dpkg -r openvpn-xor
ls -l /usr/sbin/openvpn 2>&1
echo "    restored: $(openvpn --version 2>&1 | head -1)"
if grep -aqiE 'scramble|xormask|obfuscate' /usr/sbin/openvpn; then
  echo "    !!! после отката всё ещё XOR — diversion не снялся"; exit 1
else
  echo "    OK: вернулся штатный бинарь"
fi
