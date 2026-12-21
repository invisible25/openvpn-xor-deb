#!/bin/bash
# Полная матрица целей x OpenVPN (или подмножество через env TARGETS /
# OVPNS_OVERRIDE). Цели — как у build-one.sh: 12 / 13 (Debian) и ubuntuXX.YY;
# по умолчанию — те же, что в матрице build.yml. Прежнее имя переменной DEBS
# по-прежнему принимается.
# Версии OpenVPN по умолчанию берутся из sources.lock, а не прописываются здесь:
# иначе при обновлении их пришлось бы менять в двух местах, и рано или поздно
# скрипты разошлись бы.
# Логи в logs/, готовые .deb в out/.
set -uo pipefail
BASE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=sources.lock
. "$BASE/sources.lock"

TARGETS="${TARGETS:-${DEBS:-12 13 ubuntu22.04 ubuntu24.04 ubuntu26.04}}"
OVPNS="${OVPNS_OVERRIDE:-$OVPNS}"

# Сборка начинается только с подтверждённых исходников.
OVPNS_OVERRIDE="$OVPNS" bash "$BASE/fetch-sources.sh" || { echo "исходники не подтверждены — сборка остановлена"; exit 2; }

mkdir -p "$BASE/out" "$BASE/logs"
SUMMARY=""
FAILED=0
for d in $TARGETS; do
  # Имя цели — как в версии пакета (build-one.sh): ubuntu* как есть, Debian — deb<N>.
  case "$d" in ubuntu*) t="$d" ;; *) t="deb$d" ;; esac
  for v in $OVPNS; do
    log="$BASE/logs/${t}-ovpn${v}.log"
    printf '>>> %s / openvpn-%s ... ' "$t" "$v"
    if bash "$BASE/build-one.sh" "$d" "$v" >"$log" 2>&1; then
      echo "OK"; SUMMARY="${SUMMARY}OK    ${t} openvpn-${v}\n"
    else
      echo "FAIL (см. $log)"; SUMMARY="${SUMMARY}FAIL  ${t} openvpn-${v}  -> $log\n"
      FAILED=$((FAILED + 1))
    fi
  done
done
echo "==================== SUMMARY ===================="
printf "%b" "$SUMMARY"
echo "------------------------------------------------"
ls -la "$BASE/out"

# Контрольные суммы готовых пакетов — те, что публикуются в SHA256SUMS.txt.
( cd "$BASE/out" && sha256sum ./*.deb > SHA256SUMS.txt ) 2>/dev/null || true
[ "$FAILED" -eq 0 ] || exit 1
