#!/bin/bash
# Проверка роутерного openvpn без роутера, под qemu-user.
#
# Окружение:
#   BIN       бинарь, вынутый ИЗ ГОТОВОГО пакета или прошивки, а не из каталога сборки
#   SYSROOT   корень с библиотеками цели (загрузчик и libcrypto): qemu -L
#   QEMU      qemu-mipsel, qemu-mips, qemu-aarch64, qemu-arm; пусто — бинарь x86_64
#             запускается загрузчиком из SYSROOT
#   HOST_DIR  дерево от host-openvpn.sh (openvpn-<версия>, собрано под x86)
#   VER       ожидаемая версия OpenVPN
#   ENDIAN    little или big — сверяется с заголовком ELF
#   VECTORS   необязательно: test_scramble2, собранный тулчейном цели
#   XOR_ONLY  1 — сборка без v2.1: метки v2.1 быть не должно, loopback без её режимов
#
# Что доказывает:
#  - в пакет попал именно наш openvpn (версия, OpenSSL, метки XOR и v2.1);
#  - ядро v2.1 на процессоре цели даёт те же байты, что эталон (VECTORS) —
#    главное для big-endian MIPS, на котором остальной CI ничего не запускает;
#  - бинарь подключается к серверу нод в обычном режиме, XOR и v2.1 по UDP и TCP
#    (build/scramble2/loopback.sh, tun не нужен).
# Чего не доказывает: работу tun и маршрутов на самом роутере.
set -euo pipefail

: "${BIN:?}" "${SYSROOT:?}" "${HOST_DIR:?}" "${VER:?}" "${ENDIAN:?}"
QEMU="${QEMU:-}"; VECTORS="${VECTORS:-}"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$(readlink -f "$BIN")"; SYSROOT="$(readlink -f "$SYSROOT")"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
die() { echo "!!! $*" >&2; exit 1; }

echo "### файл"
file "$BIN"
hdr="$(readelf -h "$BIN")"
grep -q "Data:.*$ENDIAN endian" <<<"$hdr" || die "порядок байт не $ENDIAN"
readelf -d "$BIN" | grep NEEDED || true
echo "    размер: $(stat -c %s "$BIN") байт"
# DCO обходит наш код обмена пакетами: с ним scramble не работал бы.
dyn="$(readelf -d "$BIN")"   # не конвейером: с pipefail ранний выход grep -q скрыл бы находку
if grep -q libnl <<<"$dyn"; then die "бинарь собран с DCO (libnl)"; fi
grep -aqiE 'scramble|xormask' "$BIN" || die "нет меток XOR"
if [ "${XOR_ONLY:-}" = 1 ]; then
  if grep -aq 'ivpn-scramble-v2' "$BIN"; then die "в сборке «только XOR» есть scramble v2.1"; fi
else
  grep -aq 'ivpn-scramble-v2.1 udp' "$BIN" || die "нет метки scramble v2.1"
fi

# Обёртка, а не binfmt: не зависит от регистрации на раннере. exec обязателен —
# loopback.sh гасит клиента сигналом, и лишняя оболочка его бы проглотила.
wrap() { # программа, обёртка
  if [ -n "$QEMU" ]; then
    printf '#!/bin/sh\nexec %q -L %q %q "$@"\n' "$(command -v "$QEMU")" "$SYSROOT" "$1" > "$2"
  else
    local ld; ld="$(readelf -l "$1" | sed -nE 's/.*interpreter: (.*)\]/\1/p')"
    printf '#!/bin/sh\nexec %q --library-path %q %q "$@"\n' \
      "$SYSROOT$ld" "$SYSROOT/lib:$SYSROOT/usr/lib" "$1" > "$2"
  fi
  chmod +x "$2"
}

if [ -n "$VECTORS" ]; then
  echo "### векторы v2.1 на процессоре цели"
  wrap "$(readlink -f "$VECTORS")" "$T/vectors"
  "$T/vectors" "$REPO/build/scramble2/scramble-v2.1.json"
fi

echo "### версия"
wrap "$BIN" "$T/openvpn-target"
# Код выхода --version у разных веток OpenVPN разный — смотрим только на текст.
"$T/openvpn-target" --version > "$T/version" 2>&1 || true
head -2 "$T/version"
grep -q "^OpenVPN ${VER//./\\.} " "$T/version" || die "версия не $VER"
grep -q 'SSL (OpenSSL)' "$T/version" || die "собран не с OpenSSL"

echo "### loopback: сервер нод, клиент — роутер"
XOR_ONLY="${XOR_ONLY:-}" bash "$REPO/build/scramble2/loopback.sh" "$HOST_DIR/src/openvpn/openvpn" "$T/openvpn-target"
