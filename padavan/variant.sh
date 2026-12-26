# Вариант прошивки. Подключается из prepare.sh, build.sh и check.sh после
# build/sources.lock.
#
#   XOR_VERSION пусто      — основная: OpenVPN из V21_OVPNS, XOR и v2.1, WireGuard;
#   XOR_VERSION=<версия>   — «только XOR»: указанный OpenVPN с патчами Tunnelblick,
#                            без scramble v2.1 и без WireGuard. Темы — в обоих.
#
# Имя файла у варианта своё: версии 2.6.x у вариантов могут совпасть, а по имени
# должно быть видно, что v2.1-профиль на этой прошивке не заработает.
XOR_VERSION="${XOR_VERSION:-}"
VER="${XOR_VERSION:-$V21_OVPNS}"
[[ "$VER" =~ ^[0-9.]+$ ]] || { echo "ожидалась одна версия OpenVPN, а не «$VER»" >&2; exit 1; }
FW_SUFFIX=""
if [ -n "$XOR_VERSION" ]; then
  # Каталог патчей такой версии содержит 50-scramble-v2.1.diff.
  [[ " $V21_OVPNS " != *" $VER "* ]] || { echo "$VER собирается с v2.1 — варианта «только XOR» у неё нет" >&2; exit 1; }
  FW_SUFFIX="-xor"
fi
