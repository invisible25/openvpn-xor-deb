#!/bin/bash
# Проверка scramble v2.1 настоящим OpenVPN: сервер и клиент на 127.0.0.1, UDP и TCP.
# Аргумент: путь к собранному бинарю openvpn. Запускается в контейнере сборки
# (inner.sh) — tun не нужен (--dev null), root не нужен. Тот же скрипт гоняет
# Windows-сборку (windows.yml, Git Bash): на Windows у приёма и отправки TCP
# свой путь (overlapped I/O), и проверять его надо настоящим openvpn.exe.
#
# Что доказывает и чего нет:
#  - обычный OpenVPN и XOR v1 (scramble obfuscate) подключаются по UDP и TCP —
#    патч трогает общий путь сокета, ломать старые режимы он не вправе;
#  - сертификат сервера RSA-4096: ответы сервера идут пакетами ~1250 байт,
#    как у настоящих серверов, а не мелкими, как с EC;
#  - v2.1 с одним ключом проходит рукопожатие, держит канал (ping в обе стороны) и
#    переживает обновление ключей, в том числе с политикой, заданной на сервере;
#  - один профиль с блоками <connection> разных режимов подключается тем, который
#    понимает сервер;
#  - чужое TCP-соединение (мусор или тишина) не получает ни байта и закрывается
#    по таймеру в один и тот же срок 20–55 с;
#  - клиент с чужим ключом, клиент XOR v1 и клиент без scramble не получают от
#    сервера ни байта (последнее ловит сборку, где маска не накладывается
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
# Второй аргумент — другой бинарь для клиентов: так Android-сборка (OpenVPN
# 2.8 форка ics-openvpn) проверяется против сервера 2.6, который стоит на
# нодах, а не только сама с собой. Без него клиент тот же, что и сервер.
OVPN_CLI="$(readlink -f "${2:-$1}")"
D="$(mktemp -d)"
cd "$D"

# В Git Bash нет pkill, а openvpn.exe — не потомок оболочки в смысле POSIX:
# гасим по имени образа — именно проверяемого бинаря: на рабочей машине так
# можно гонять копию под другим именем, не задевая подключённый openvpn.exe.
stop_all() {
  if [ "${OS:-}" = Windows_NT ]; then
    taskkill //F //T //IM "$(basename "$OVPN")" >/dev/null 2>&1 || true
    taskkill //F //T //IM "$(basename "$OVPN_CLI")" >/dev/null 2>&1 || true
  else
    pkill -P $$ 2>/dev/null || true
  fi
  sleep 1
}
# Код возврата сохраняем явно: bash 3.2 (macOS) после ошибки set -u отдавал
# код последней команды ловушки (rm — 0), и упавшая проверка считалась прошедшей.
trap 'rc=$?; stop_all; cd /; rm -rf "$D"; exit $rc' EXIT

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

server() { # proto-server, журнал, scramble... (пусто — без обфускации)
  local proto="$1" log="$2"; shift 2
  "$OVPN" $common --tls-server --cert server.crt --key server.key --remote-cert-tls client \
    --proto "$proto" --lport $port --ping-exit 40 "$@" >"$log" 2>&1 &
  sleep 1
}
client() { # proto-client, scramble..., журнал (последним)
  local proto="$1"; shift; local log="${!#}"; set -- "${@:1:$(($#-1))}"
  timeout 25 "$OVPN_CLI" $common --tls-client --cert client.crt --key client.key \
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

ok_tunnel() { # proto, журнал клиента, журнал сервера
  wait_line "$2" 'Initialization Sequence Completed' 20 || fail "$1: клиент не подключился"
  wait_line "$3" 'Initialization Sequence Completed' 5 || fail "$1: сервер не завершил подключение"
  # Несколько секунд пингов в обе стороны: маска потока не рассинхронизируется.
  sleep 4
  grep -qiE 'Inactivity timeout|AEAD Decrypt error|Authenticate/Decrypt packet error|Message too long|EMSGSIZE' "$2" "$3" \
    && fail "$1: ошибки приёма или расшифровки после подключения"
  return 0
}

# Сначала то, чем пользуются все клиенты сейчас: обычный OpenVPN и XOR v1.
# Патч v2.1 трогает общий путь приёма и отправки (на Windows — overlapped I/O),
# и сборка, где v2 работала, а обычный UDP — нет, уже уходила к людям (ivpn1).
for p in udp tcp; do
  if [ $p = udp ]; then sp=udp; cp=udp; else sp=tcp-server; cp=tcp-client; fi
  for mode in none obfuscate; do
    echo "== $mode / $p: подключается"
    if [ $mode = none ]; then sargs=(); else sargs=(--scramble obfuscate "$KEY"); fi
    # ${a[@]+"${a[@]}"}: пустой массив при set -u в bash 3.2 (macOS) — «unbound variable».
    server $sp srv-$mode-$p.log ${sargs[@]+"${sargs[@]}"}
    client $cp ${sargs[@]+"${sargs[@]}"} cli-$mode-$p.log
    ok_tunnel "$mode/$p" cli-$mode-$p.log srv-$mode-$p.log
    stop_all
    echo "   ok"
  done
done

# Клиент без v2.1 (вариант прошивки «только XOR»): остальные проверки — о v2.1.
# Вместо них — что маска вообще наложена: с чужим ключом подключения быть не должно.
if [ "${XOR_ONLY:-}" = 1 ]; then
  for p in udp tcp; do
    if [ $p = udp ]; then sp=udp; cp=udp; else sp=tcp-server; cp=tcp-client; fi
    echo "== obfuscate / $p: чужой ключ не проходит"
    server $sp srv-bad.log --scramble obfuscate "$KEY"
    client $cp --scramble obfuscate "$OTHER" cli-bad.log
    sleep 12
    grep -q 'Initialization Sequence Completed' cli-bad.log && fail "$p: чужой клиент подключился"
    stop_all
    echo "   ok"
  done
  echo "### XOR loopback: OK"
  exit 0
fi

for p in udp tcp; do
  if [ $p = udp ]; then sp=udp; cp=udp; else sp=tcp-server; cp=tcp-client; fi
  for policy in "" "300 600 700 30 60"; do
    echo "== scramble v2.1 / $p: свой ключ, обновление ключей${policy:+, политика $policy}"
    pargs=()
    # shellcheck disable=SC2206
    if [ -n "$policy" ]; then pargs=(--scramble-policy $policy); fi
    server $sp srv-$p.log --scramble v2.1 "$KEY" ${pargs[@]+"${pargs[@]}"}
    client $cp --scramble v2.1 "$KEY" --reneg-sec 4 cli-$p.log
    ok_tunnel "v2.1/$p" cli-$p.log srv-$p.log
    sleep 4
    grep -q 'TLS: soft reset' cli-$p.log || fail "v2.1/$p: ключи не обновлялись"
    grep -qE 'TLS Error|Connection reset' cli-$p.log srv-$p.log && fail "v2.1/$p: обновление ключей сорвалось"
    grep -qF "$KEY" srv-$p.log cli-$p.log && fail "$p: ключ v2.1 попал в журнал (verb 4)"
    stop_all
    echo "   ok"
  done

  for bad in "v2.1 $OTHER" "obfuscate $KEY" none; do
    echo "== scramble v2.1 / $p: клиент со 'scramble ${bad%% *}' и чужим ключом не проходит"
    server $sp srv-bad.log --scramble v2.1 "$KEY"
    if [ "$bad" = none ]; then
      client $cp cli-bad.log
    else
      # shellcheck disable=SC2086
      client $cp --scramble $bad cli-bad.log
    fi
    sleep 12
    grep -q 'Initialization Sequence Completed' cli-bad.log && fail "$p: чужой клиент подключился"
    # Сервер молчит: до TLS дело не доходит. «TLS Error» не признак ответа —
    # мусор, случайно прошедший маску UDP, отбрасывает уже сам OpenVPN (раздел 4.2 спецификации).
    grep -qE 'TLS: Initial packet|Peer Connection Initiated' srv-bad.log \
      && fail "$p: сервер ответил чужому клиенту"
    stop_all
    echo "   ok"
  done
done

# Один профиль, три режима: первым идёт адрес, который сервер не понимает,
# последним — тот, что понимает. Так выглядит профиль, где XOR — запасной.
# tls-crypt — как в профилях панели. Без него сервер XOR принимал бы примерно
# одну случайную датаграмму v2.1 из 32 за начало соединения и отвечал на неё.
echo "== смешанный профиль"
"$OVPN" --genkey tls-crypt tc.key >/dev/null
for mode in v21 obfuscate none; do
  case $mode in
    v21)       sargs=(--scramble v2.1 "$KEY");      order="none obfuscate v21" ;;
    obfuscate) sargs=(--scramble obfuscate "$KEY"); order="none v21 obfuscate" ;;
    none)      sargs=();                            order="obfuscate v21 none" ;;
  esac
  {
    for m in $order; do
      echo '<connection>'
      echo "remote 127.0.0.1 $port udp"
      case $m in
        v21) echo "scramble v2.1 $KEY" ;;
        obfuscate) echo "scramble obfuscate $KEY" ;;
      esac
      echo '</connection>'
    done
  } > mixed.ovpn
  server udp srv-mix-$mode.log --tls-crypt tc.key ${sargs[@]+"${sargs[@]}"}
  # shellcheck disable=SC2086
  timeout 60 "$OVPN_CLI" $common --tls-client --cert client.crt --key client.key \
    --remote-cert-tls server --connect-retry 1 1 --server-poll-timeout 4 --hand-window 5 \
    --ping-exit 40 --nobind --tls-crypt tc.key --config mixed.ovpn >cli-mix-$mode.log 2>&1 &
  wait_line cli-mix-$mode.log 'Initialization Sequence Completed' 35 || fail "смешанный профиль: $mode не подключился"
  stop_all
  echo "   сервер $mode — ok"
done

# Чужое TCP-соединение: ни байта в ответ, закрытие по таймеру, срок одинаков.
echo "== чужое TCP-соединение"
server tcp-server srv-foreign.log --scramble v2.1 "$KEY" --ping-exit 300
times=""
for kind in garbage silent; do
  start=$(date +%s)
  got=$( {
    exec 3<>"/dev/tcp/127.0.0.1/$port"
    if [ $kind = garbage ]; then openssl rand 200 >&3; fi
    # Под Windows сервер может закрыть соединение сбросом, и cat вернёт ошибку.
    # Серверы у нас на Linux: там обязан быть обычный FIN, и ошибка роняет тест.
    { timeout 70 cat <&3 || [ "${OS:-}" = Windows_NT ]; } | wc -c
  } 2>/dev/null | tr -d ' \r\n')
  took=$(($(date +%s) - start))
  [ "$got" = 0 ] || fail "чужому ($kind) ответили: «$got» байт"
  # Срок — 20–55 с от ключа, но OpenVPN отсчитывает его от кэшированного now,
  # отставшего на 1–2 с: при выпавших 20 соединение закрывается на 18-й секунде.
  { [ $took -ge 17 ] && [ $took -le 58 ]; } || fail "чужое соединение ($kind) закрыто через $took с"
  times="$times $took"
  echo "   $kind: 0 байт, закрыто через $took с"
  sleep 3
done
# shellcheck disable=SC2086
set -- $times
# Допуск 2 с — на Linux, где работают наши серверы: там разница выдала бы режим
# наблюдателю. Под Windows (сборка x86 под WOW64 на общем раннере) таймер того же
# кода расходился на 3 с между прогонами (53/54, затем 51/48) — это шум раннера,
# а не поведение сервера, поэтому там допуск 4 с.
tol=2; [ "${OS:-}" = Windows_NT ] && tol=4
d=$(($1 - $2)); [ ${d#-} -le $tol ] || fail "сроки закрытия разные: $times"
stop_all

echo "== неверные строки в конфиге отвергаются"
reject() { # что искать в журнале, аргументы...
  local want="$1"; shift
  # timeout: если строка вдруг принята, OpenVPN без --remote ждал бы вечно
  for bin in "$OVPN" "$OVPN_CLI"; do
    if timeout 5 "$bin" --dev null "$@" --verb 1 >bad-key.log 2>&1; then fail "принято: $*"; fi
    grep -q "$want" bad-key.log || fail "нет понятной ошибки для '$*'"
  done
}
for k in "${KEY:0:42}" "${KEY}=" "${KEY:0:42}1"; do
  reject 'scramble v2.1: expected one key' --scramble v2.1 "$k"
  grep -qF "$k" bad-key.log && fail "текст неверного ключа попал в журнал"
done
# Без ключа и с лишним аргументом — ошибка, а не XOR с маской «v2.1» (аудит П16).
reject 'scramble v2.1: expected one key' --scramble v2.1
reject 'scramble v2.1: expected one key' --scramble v2.1 "$KEY" extra
reject "No recognized 'scramble' method" --scramble v2 "$KEY"
reject 'scramble-policy: expected' --scramble-policy 200 1200 255 60 130
reject 'scramble-policy: expected' --scramble-policy 500 70000 255 60 130
echo "   ok"
echo "### scramble v2.1 loopback: OK"
