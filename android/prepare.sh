#!/bin/bash
# Подготовка дерева ics-openvpn к сборке Android-клиента: проверка закреплённого
# коммита, патчи (scramble v2.1 на OpenVPN 2.8, applicationId), имя пакета,
# название и версия приложения.
# Аргумент: каталог checkout'а android/sources.lock:ICS_REPO на ICS_COMMIT.
set -euo pipefail
ICS="$(cd "$1" && pwd)"
HERE="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=sources.lock
. "$HERE/android/sources.lock"
REV="$(tr -d '[:space:]' < "$HERE/android/REVISION")"
[[ "$REV" =~ ^[0-9]+$ ]] || { echo "android/REVISION: ожидается число, а не '$REV'"; exit 1; }

[ "$(git -C "$ICS" rev-parse HEAD)" = "$ICS_COMMIT" ] \
  || { echo "ics-openvpn не на $ICS_COMMIT"; exit 1; }

echo "### патчи android/patches"
for p in "$HERE"/android/patches/[0-9][0-9]-*.diff; do
  echo "--- $(basename "$p")"
  git -C "$ICS" apply --whitespace=nowarn "$p"
done
# Метка, по которой агент ноды узнаёт v2.1 в бинаре; здесь — защита от сборки,
# где патч v2.1 молча не лёг.
grep -q 'ivpn-scramble-v2.1 udp' "$ICS/main/src/main/cpp/openvpn/src/openvpn/scramble2.c" \
  || { echo 'нет патча scramble v2.1'; exit 1; }

echo "### без gradle-versions-plugin"
# Плагин нужен upstream только для задачи dependencyUpdates (проверка новых
# версий), сборке он не нужен. Но он тянет kotlin-bom с Maven Central, а тот
# отвечает раннерам GitHub 429 Too Many Requests — сборка дважды подряд падала
# ещё до компиляции. Убираем и подключение в settings, и блок с его классом
# в корневом build.gradle.kts (без плагина там не найдётся DependencyUpdatesTask).
sed -i '/io\.github\.ben-manes\.versions/d' "$ICS/settings.gradle.kts"
# Корневой файл переписывается целиком: сверяем, что кроме плагина версий
# в нём были только эти два alias (на ICS_COMMIT так и есть), иначе при
# смене upstream молча потеряли бы новые строки.
[ "$(grep -cE '^\s*(alias|id|kotlin|classpath)\(' "$ICS/build.gradle.kts")" = 2 ] \
  || { echo 'корневой build.gradle.kts изменился в upstream — пересмотреть'; exit 1; }
cat > "$ICS/build.gradle.kts" <<'EOF'
plugins {
    alias(libs.plugins.android.application) apply false
    alias(libs.plugins.kotlin.android) apply false
}
EOF
if grep -rq 'ben-manes\|benmanes' "$ICS/settings.gradle.kts" "$ICS/build.gradle.kts"; then
  echo 'gradle-versions-plugin не убран'; exit 1
fi

echo "### имя пакета, название, версия"
gradle="$ICS/main/build.gradle.kts"
# versionCode — код upstream * 100 + ревизия: растёт и с ревизией, и при
# переходе на новый upstream (иначе Android откажется ставить обновление).
code="$(sed -nE 's/^ *versionCode = ([0-9]+)$/\1/p' "$gradle")"
name="$(sed -nE 's/^ *versionName = "([^"]+)"$/\1/p' "$gradle")"
[ -n "$code" ] && [ -n "$name" ] || { echo 'не нашёл versionCode/versionName'; exit 1; }
# namespace остаётся de.blinkt.openvpn: это пакет классов Java, а не имя
# приложения; меняем только applicationId.
sed -i -E \
  -e "s/^( *)defaultConfig \{$/\1defaultConfig {\n\1    applicationId = \"$APP_ID\"/" \
  -e "s/^( *)versionCode = [0-9]+$/\1versionCode = $((code * 100 + REV))/" \
  -e "s/^( *)versionName = \"[^\"]+\"$/\1versionName = \"$name-ivpn$REV\"/" \
  "$gradle"
grep -E 'applicationId|versionCode|versionName' "$gradle"
grep -q "applicationId = \"$APP_ID\"" "$gradle" || { echo 'applicationId не встал'; exit 1; }

strings="$ICS/main/src/main/res/values/strings.xml"
sed -i -E "s|<string name=\"app\">[^<]*</string>|<string name=\"app\">$APP_NAME</string>|" "$strings"
grep -q "<string name=\"app\">$APP_NAME</string>" "$strings" || { echo 'название не встало'; exit 1; }
# Переводы названия не держат (проверено на ICS_COMMIT); если появятся — в
# других языках осталось бы «OpenVPN for Android».
if grep -rl '<string name="app">' "$ICS"/main/src/main/res/values-*/ 2>/dev/null | grep -q .; then
  echo 'название переведено в values-*: заменить и там'; exit 1
fi
