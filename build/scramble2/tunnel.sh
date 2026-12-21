#!/bin/bash
# Настоящий туннель с данными: сервер (--mode server) и клиент OpenVPN в разных
# сетевых пространствах, между ними узкий канал, 16 МБ случайных данных в обе
# стороны, сверка SHA-256. Аргументы: путь к openvpn и, если клиент другой (2.8 из
# Android), путь к нему. Нужны root, iproute2, python3, strace.
#
# Зачем при живом loopback.sh: там --dev null и одни пинги. Здесь буфер сокета
# TCP переполняется, ядро принимает запись не целиком, и неверно сохранённый
# остаток рассинхронизировал бы маску потока. Заодно — сервер с несколькими
# экземплярами клиентов (--mode server), как на ноде: у него свой путь таймеров
# и общий на всех сокет UDP.
set -euo pipefail
trap 'echo "!!! tunnel.sh: ошибка в строке $LINENO"' ERR
OVPN="$(readlink -f "$1")"
OVPN_CLI="$(readlink -f "${2:-$1}")"
HERE="$(cd "$(dirname "$0")" && pwd)"
D="$(mktemp -d)"
cd "$D"
# Случайные числа на пакет у сервера (randcount.c): регрессия 2.1.1 — до шести
# вызовов RAND_bytes на пакет — не видна по скорости за netem, а по счётчику —
# всегда. С пулом в scramble2.c законно одно пополнение на сотни пакетов.
RAND_PER_PKT_MAX="${RAND_PER_PKT_MAX:-0.2}"
cc -shared -fPIC -O2 -o randcount.so "$HERE/randcount.c" -ldl
S=ivpn-ts C=ivpn-tc
cleanup() {
  rc=$?
  pkill -F srv.pid 2>/dev/null || true
  pkill -F cli.pid 2>/dev/null || true
  sleep 1
  ip netns del $S 2>/dev/null || true
  ip netns del $C 2>/dev/null || true
  cd /; rm -rf "$D"
  exit $rc
}
trap cleanup EXIT
fail() { echo "!!! $*"; for f in *.log; do echo "--- $f"; tail -40 "$f"; done; exit 1; }

ip netns add $S; ip netns add $C
ip link add vs netns $S type veth peer name vc netns $C
ip -n $S addr add 10.99.0.1/24 dev vs; ip -n $C addr add 10.99.0.2/24 dev vc
for n in $S $C; do ip -n $n link set lo up; done
ip -n $S link set vs up; ip -n $C link set vc up
# Узкий и медленный канал: иначе буфер сокета не заполнить.
tc -n $S qdisc add dev vs root netem rate 40mbit delay 15ms
tc -n $C qdisc add dev vc root netem rate 40mbit delay 15ms

openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 2 -subj /CN=ca \
  -keyout ca.key -out ca.crt -addext basicConstraints=critical,CA:TRUE >/dev/null 2>&1
for n in server client; do
  openssl req -newkey rsa:2048 -nodes -subj "/CN=$n" -keyout $n.key -out $n.csr >/dev/null 2>&1
  printf 'keyUsage=digitalSignature\nextendedKeyUsage=%sAuth\n' $n > $n.ext
  openssl x509 -req -in $n.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 2 \
    -extfile $n.ext -out $n.crt >/dev/null 2>&1
done
KEY="$(openssl rand -base64 32 | tr '+/' '-_' | tr -d '=\n')"

cat > xfer.py <<'PY'
# Сервер отдаёт файл и одновременно принимает такой же; клиент — наоборот.
import hashlib, socket, sys, threading
role, host = sys.argv[1:]
data = open('data', 'rb').read()
if role == 'server':
    l = socket.create_server((host, 5201)); c, _ = l.accept()
else:
    c = socket.create_connection((host, 5201), 20)
c.settimeout(90)
t = threading.Thread(target=lambda: (c.sendall(data), c.shutdown(socket.SHUT_WR)))
t.start()
h, n = hashlib.sha256(), 0
while True:
    b = c.recv(65536)
    if not b:
        break
    h.update(b); n += len(b)
t.join()
print(h.hexdigest(), n)
sys.exit(0 if n == len(data) and h.digest() == hashlib.sha256(data).digest() else 1)
PY

# Пакеты сервера на внешнем интерфейсе, в обе стороны.
pkts() {
  echo $(( $(ip netns exec $S cat /sys/class/net/vs/statistics/tx_packets) \
    + $(ip netns exec $S cat /sys/class/net/vs/statistics/rx_packets) ))
}

run() { # режим, proto, аргументы scramble и прочее...
  local name="$1" proto="$2"; shift 2
  head -c "${SIZE:-16000000}" /dev/urandom > data
  local sp=udp cp=udp
  [ "$proto" = udp ] || { sp=tcp-server; cp=tcp-client; }
  echo "== $name / $proto"
  local pk0
  pk0="$(pkts)"
  rm -f rc.txt
  ip netns exec $S env LD_PRELOAD="$D/randcount.so" RANDCOUNT_FILE="$D/rc.txt" "$OVPN" --dev tun9 --mode server --tls-server --topology subnet \
    --ifconfig 10.98.0.1 255.255.255.0 --ifconfig-pool 10.98.0.10 10.98.0.20 \
    --push 'topology subnet' --push 'route-gateway 10.98.0.1' --keepalive 2 20 \
    --ca ca.crt --cert server.crt --key server.key --dh none --proto $sp --lport 1194 \
    --data-ciphers AES-256-GCM --verb 3 --writepid srv.pid "$@" > "srv-$name-$proto.log" 2>&1 &
  sleep 1
  # shellcheck disable=SC2086
  ip netns exec $C ${TRACE:-} "$OVPN_CLI" --dev tun9 --client --nobind --remote 10.99.0.1 1194 --proto $cp \
    --ca ca.crt --cert client.crt --key client.key --remote-cert-tls server --reneg-sec 15 \
    --data-ciphers AES-256-GCM --verb 3 --writepid cli.pid "$@" > "cli-$name-$proto.log" 2>&1 &
  for _ in $(seq 1 25); do
    grep -q 'Initialization Sequence Completed' "cli-$name-$proto.log" && break; sleep 1
  done
  grep -q 'Initialization Sequence Completed' "cli-$name-$proto.log" || fail "$name/$proto: не подключился"
  ip netns exec $S timeout 120 python3 xfer.py server 10.98.0.1 > xs.txt 2>&1 & local xs=$!
  sleep 1
  ip netns exec $C timeout 120 python3 xfer.py client 10.98.0.1 > xc.txt 2>&1 || { cat xc.txt xs.txt; fail "$name/$proto: передача клиентом"; }
  wait $xs || { cat xc.txt xs.txt; fail "$name/$proto: передача сервером"; }
  # за прогон должно пройти и обновление ключей (--reneg-sec 15)
  sleep 12
  grep -q 'soft reset' "cli-$name-$proto.log" || fail "$name/$proto: ключи не обновлялись"
  grep -qE 'TLS Error|Connection reset|Inactivity|decrypt error|Non-OpenVPN|Bad encapsulated|cannot build' \
    "cli-$name-$proto.log" "srv-$name-$proto.log" && fail "$name/$proto: ошибки в журнале"
  pkill -F cli.pid; pkill -F srv.pid; sleep 2
  [ -s rc.txt ] || fail "$name/$proto: счётчик RAND_bytes не записан"
  local calls n
  calls="$(cat rc.txt)"; n=$(( $(pkts) - pk0 ))
  echo "   RAND_bytes у сервера: $calls на $n пакетов"
  awk -v c="$calls" -v n="$n" -v m="$RAND_PER_PKT_MAX" 'BEGIN { exit !(n > 0 && c / n <= m) }' \
    || fail "$name/$proto: $calls вызовов RAND_bytes на $n пакетов — больше $RAND_PER_PKT_MAX на пакет"
  echo "   ok: $(stat -c %s data) байт в обе стороны"
}

for p in udp tcp; do
  run v21 $p --scramble v2.1 "$KEY"
done
# Пакет больше буфера отправки: ядро принимает запись не целиком. strace доказывает,
# что такие записи были, — без них прогон не проверял бы сохранение остатка.
SIZE=600000 TRACE="strace -f -qq -e trace=sendto -s 0 -o trace.txt" \
  run v21-smallbuf tcp --scramble v2.1 "$KEY" --sndbuf 4096 --rcvbuf 8192 --tun-mtu 9000 --mssfix 0
part="$(awk -F'[ ,)=]+' '/sendto\(/ && / = [0-9]+$/ {n=$(NF); for (i=1;i<=NF;i++) if ($i ~ /^"/) {w=$(i+1); if (w ~ /^\./) w=$(i+2); break} if (n+0 < w+0) c++} END {print c+0}' trace.txt)"
echo "   неполных записей: $part из $(grep -c 'sendto(' trace.txt)"
[ "$part" -gt 0 ] || { head -5 trace.txt; fail "неполных записей не было — остаток не проверен"; }
run xor tcp --scramble obfuscate "$KEY"
run plain udp
echo "### scramble v2.1 tunnel: OK"
