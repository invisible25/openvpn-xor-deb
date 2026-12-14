#!/bin/bash
# Проверка scramble v2 настоящим OpenVPN: сервер и клиент на 127.0.0.1, UDP и TCP.
# Аргумент: путь к собранному бинарю openvpn. Запускается в контейнере сборки
# (inner.sh) — tun не нужен (--dev null), root не нужен. Тот же скрипт гоняет
# Windows-сборку (windows.yml, Git Bash): на Windows у приёма и отправки TCP
# свой путь (overlapped I/O), и проверять его надо настоящим openvpn.exe.
#
# Что доказывает и чего нет:
#  - v2 с одним ключом проходит рукопожатие и держит канал (ping в обе стороны);
#  - клиент с чужим ключом, клиент XOR v1 и клиент без scramble не получают от
#    сервера ни байта (последнее ловит сборку, где маска v2 не накладывается
#    вовсе: свой с собой она бы связалась);
#  - ключ не попадает в журнал сервера ни при каком verb (проверяется verb 4:
#    на нём XOR Tunnelblick печатает свой ключ).
#  Совместимость с эталоном на Go — не здесь, а в test_scramble2 на общих векторах.
set -euo pipefail
# Git Bash переписывает аргументы, похожие на пути, перед запуском нативной
# программы: на раннере openssl.exe — нативный, и -subj /CN=ca доходил до него
# как 'C:/Program Files/Git/CN=ca'. Исключаем только такие аргументы:
# MSYS_NO_PATHCONV=1 выключил бы и разбор //F у taskkill. На Linux не действует.
export MSYS2_ARG_CONV_EXCL='/CN='
# Без этого set -e обрывал скрипт молча: вывод openssl уходит в /dev/null.
trap 'echo "!!! loopback.sh: ошибка в строке $LINENO"' ERR
OVPN="$(readlink -f "$1")"
D="$(mktemp -d)"
cd "$D"

# В Git Bash нет pkill, а openvpn.exe — не потомок оболочки в смысле POSIX:
# гасим по имени образа. На раннере Windows других openvpn.exe нет.
stop_all() {
  if [ "${OS:-}" = Windows_NT ]; then
    taskkill //F //T //IM openvpn.exe >/dev/null 2>&1 || true
  else
    pkill -P $$ 2>/dev/null || true
  fi
  sleep 1
}
trap 'stop_all; cd /; rm -rf "$D"' EXIT

fail() { echo "!!! $*"; for f in *.log; do echo "--- $f"; tail -25 "$f"; done; exit 1; }

# Сертификаты на один прогон: в sample-keys OpenVPN бывают просроченные.
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 2 \
  -subj /CN=ca -keyout ca.key -out ca.crt \
  -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign >/dev/null 2>&1
# Ключ сервера — RSA-4096, а не EC: с ним первая серия ответов сервера
# (сертификат + подпись ~1,6 КБ) режется на пакеты по tls-mtu ~1250 байт, как
# у настоящих серверов. С EC всё влезало в мелкие пакеты, и прогон не заметил
# сжатого до tailroom буфера приёма UDP на Windows (WSAEMSGSIZE).
for n in server client; do
  if [ $n = server ]; then kalg=(-newkey rsa:4096); else kalg=(-newkey ec -pkeyopt ec_paramgen_curve:prime256v1); fi
  openssl req "${kalg[@]}" -nodes \
    -subj "/CN=$n" -keyout $n.key -out $n.csr >/dev/null 2>&1
  if [ $n = server ]; then eku=serverAuth; else eku=clientAuth; fi
  printf 'basicConstraints=CA:FALSE\nkeyUsage=digitalSignature\nextendedKeyUsage=%s\n' $eku > $n.ext
  openssl x509 -req -in $n.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 2 \
    -extfile $n.ext -out $n.crt >/dev/null 2>&1
done

# Ключ — 32 байта base64url без '=': ровно та запись, что выдаёт панель.
# Через openssl, а не basenc: в coreutils Git for Windows basenc может не быть.
# \r срезаем тоже: нативный openssl.exe на раннере Windows пишет строки с CRLF.
newkey() { openssl rand -base64 32 | tr '+/' '-_' | tr -d '=\r\n'; }
KEY="$(newkey)"
OTHER="$(newkey)"
[ ${#KEY} -eq 43 ] || fail "ключ не 43 символа: $KEY"

common="--dev null --ca ca.crt --dh none --verb 4 --ping 1 --data-ciphers AES-256-GCM"
port=31194

server() { # proto-server, ключ, журнал
  "$OVPN" $common --tls-server --cert server.crt --key server.key --remote-cert-tls client \
    --proto "$1" --lport $port --ping-exit 40 --scramble v2 "$2" >"$3" 2>&1 &
  sleep 1
}
client() { # proto-client, scramble..., журнал (последним)
  local proto="$1"; shift; local log="${!#}"; set -- "${@:1:$(($#-1))}"
  timeout 25 "$OVPN" $common --tls-client --cert client.crt --key client.key \
    --remote-cert-tls server --remote 127.0.0.1 $port --proto "$proto" \
    --connect-retry-max 1 --server-poll-timeout 10 --hand-window 15 \
    --ping-exit 15 "$@" >"$log" 2>&1 &
}
wait_line() { # файл, строка, секунды
  for _ in $(seq 1 "$3"); do grep -q "$2" "$1" 2>/dev/null && return 0; sleep 1; done
  return 1
}
# Клиенты запущены через timeout: гасим всех разом (stop_all), без wait —
# set -e и код возврата убитых.

for p in udp tcp; do
  if [ $p = udp ]; then sp=udp; cp=udp; else sp=tcp-server; cp=tcp-client; fi
  echo "== scramble v2 / $p: свой ключ"
  server $sp "$KEY" srv-$p.log
  client $cp --scramble v2 "$KEY" cli-$p.log
  wait_line cli-$p.log 'Initialization Sequence Completed' 20 || fail "$p: клиент не подключился"
  wait_line srv-$p.log 'Initialization Sequence Completed' 5 || fail "$p: сервер не завершил подключение"
  # Несколько секунд пингов в обе стороны: маска потока не рассинхронизируется.
  sleep 4
  grep -qiE 'Inactivity timeout|AEAD Decrypt error|Authenticate/Decrypt packet error|Message too long|EMSGSIZE' cli-$p.log srv-$p.log \
    && fail "$p: ошибки расшифровки после подключения"
  grep -qF "$KEY" srv-$p.log cli-$p.log && fail "$p: ключ v2 попал в журнал (verb 4)"
  stop_all
  echo "   ok"

  for bad in "v2 $OTHER" "obfuscate $KEY" none; do
    echo "== scramble v2 / $p: клиент со 'scramble $bad' не проходит"
    server $sp "$KEY" srv-bad.log
    if [ "$bad" = none ]; then
      client $cp cli-bad.log
    else
      # shellcheck disable=SC2086
      client $cp --scramble $bad cli-bad.log
    fi
    sleep 12
    grep -q 'Initialization Sequence Completed' cli-bad.log && fail "$p: чужой клиент подключился"
    # Сервер молчит: до TLS дело не доходит. «TLS Error» не признак ответа —
    # мусор, случайно прошедший маску UDP, отбрасывает уже сам OpenVPN (3.2 спецификации).
    grep -qE 'TLS: Initial packet|Peer Connection Initiated' srv-bad.log \
      && fail "$p: сервер ответил чужому клиенту"
    stop_all
    echo "   ok"
  done
done

echo "== неверный ключ в конфиге отвергается"
for k in "${KEY:0:42}" "${KEY}=" "${KEY:0:42}1"; do
  # timeout: если ключ вдруг принят, OpenVPN без --remote ждал бы вечно
  if timeout 5 "$OVPN" --dev null --scramble v2 "$k" --verb 1 >bad-key.log 2>&1; then fail "принят ключ '$k'"; fi
  grep -q 'scramble v2: key must be' bad-key.log || fail "нет понятной ошибки для '$k'"
  grep -qF "$k" bad-key.log && fail "текст неверного ключа попал в журнал"
done
echo "   ok"
echo "### scramble v2 loopback: OK"
