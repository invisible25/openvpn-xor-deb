#!/bin/sh
# Установка по УСТАНОВКА.md в чистом OpenWrt: test-install.sh <пакет> <версия OpenVPN>
#
# Запускается от root в образе ghcr.io/openwrt/rootfs (x86_64). Проверяет то, чего не
# видно по содержимому пакета: замену штатного openvpn-openssl с сохранением настроек,
# запуск .ovpn со scramble через init-скрипт и возврат на штатный. Команды — те же,
# что в инструкции: меняется здесь — менять и там.
#
# procd в контейнере нет, поэтому службы не стартуют, и строки «Failed to connect to
# ubus» в журнале — не ошибка.
set -eu

PKG="$1"; VER="$2"
OVPN=/etc/openvpn/myvpn.ovpn
die() { echo "!!! $*" >&2; exit 1; }
retry() {
  for n in 1 2 3; do
    if "$@"; then return 0; fi
    echo "попытка $n не удалась: $*"; sleep $((n * 10))
  done
  return 1
}
# Понимает ли установленный openvpn строку scramble. До сети дело не доходит: без
# сертификатов он завершится сам, важно только, на чём именно споткнулся.
knows_scramble() {
  /usr/sbin/openvpn --cd /etc/openvpn --config myvpn.ovpn > /tmp/parse 2>&1 || true
  cat /tmp/parse
  [ -s /tmp/parse ] || die "openvpn ничего не напечатал"
  if grep -q 'Unrecognized option.*scramble' /tmp/parse; then return 1; fi
  return 0
}

# Их создаёт загрузка системы, которой в контейнере не было.
mkdir -p /var/lock /var/log /var/run

if command -v apk > /dev/null; then MGR=apk; else MGR=opkg; fi
echo "### штатный пакет ($MGR)"
if [ "$MGR" = apk ]; then
  retry apk update
  retry apk add openvpn-openssl
else
  retry opkg update
  retry opkg install openvpn-openssl
fi

echo "### настройки владельца"
cat > "$OVPN" <<'CONF'
client
dev tun
proto udp
remote 192.0.2.1 1194
scramble obfuscate test
CONF
cat >> /etc/config/openvpn <<'CONF'

config openvpn 'myvpn'
	option enabled '1'
	option config '/etc/openvpn/myvpn.ovpn'
CONF
cp /etc/config/openvpn /tmp/config.before
if knows_scramble; then die "штатный openvpn принял scramble: проверка ничего не доказывает"; fi

echo "### замена на openvpn-xor"
mkdir -p /root/openvpn-backup
cp -a /etc/config/openvpn /root/openvpn-backup/config
cp -a /etc/openvpn /root/openvpn-backup/etc-openvpn
cp -a /etc/openvpn.user /root/openvpn-backup/
if [ "$MGR" = apk ]; then
  apk add --allow-untrusted "$PKG" '!openvpn-openssl'
else
  opkg remove openvpn-openssl
  opkg install "$PKG"
fi
if cmp -s /tmp/config.before /etc/config/openvpn; then
  echo "    менеджер пакетов оставил настройки на месте"
else
  echo "    менеджер пакетов настройки заменил — без копии они пропали бы"
fi
cp -a /root/openvpn-backup/config /etc/config/openvpn
cp -a /root/openvpn-backup/etc-openvpn/. /etc/openvpn/
cp -a /root/openvpn-backup/openvpn.user /etc/openvpn.user

# Код выхода --version у разных веток OpenVPN разный — смотрим только на текст.
/usr/sbin/openvpn --version > /tmp/version 2>&1 || true
head -n 2 /tmp/version
grep -q "^OpenVPN $VER " /tmp/version || die "не та версия"
knows_scramble || die "openvpn-xor не понял scramble"

echo "### запуск .ovpn init-скриптом"
[ -x /etc/init.d/openvpn ] || die "нет init-скрипта"
/etc/init.d/openvpn enabled || die "служба не включена после установки"
# С PROCD_DEBUG init-скрипт печатает описание службы, которое отдаёт procd: видно, что
# файл уходит в openvpn как есть, а не пересобирается из известных скрипту опций.
PROCD_DEBUG=1 /etc/init.d/openvpn start > /tmp/start 2>&1 || true
cat /tmp/start
grep -q 'myvpn\.ovpn' /tmp/start || die "init-скрипт не передал myvpn.ovpn"
grep -q '^scramble obfuscate test$' "$OVPN" || die "myvpn.ovpn изменился"

echo "### возврат на штатный"
if [ "$MGR" = apk ]; then
  retry apk add openvpn-openssl '!openvpn-xor'
else
  opkg remove openvpn-xor
  retry opkg install openvpn-openssl
fi
cp -a /root/openvpn-backup/config /etc/config/openvpn
if knows_scramble; then die "после возврата остался openvpn-xor"; fi
echo "### установка, запуск и возврат — в порядке"
