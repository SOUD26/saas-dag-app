#!/usr/bin/env bash
# Arma el APK de la vista de prueba (docs/disenos/vista-apk.md) en build/vista-de-prueba.apk. Es una sola pantalla sin
# librerías, así que basta con las herramientas del SDK de Android: sin Gradle, sin descargas y sin tocar android/.
#   VISTA_URL      página que abre (por defecto, la publicada). Con http:// solo sirve para probar en el emulador.
#   VERSION        número de versión, siempre mayor que el anterior para que se instale encima.
#   ANDROID_KEYSTORE_PATH, ANDROID_KEYSTORE_PASSWORD, ANDROID_KEY_ALIAS   firma. Sin ellas usa una llave de un solo uso.
set -euo pipefail
cd "$(dirname "$0")/.."
URL="${VISTA_URL:-https://saas-dag-vista.pages.dev/}"
VERSION="${VERSION:-1}"
SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:?Falta ANDROID_HOME}}"
BT="$SDK/build-tools/$(ls "$SDK/build-tools" | grep -E '^[0-9.]+$' | sort -V | tail -1)"
JAR="$SDK/platforms/android-36/android.jar"
SALIDA="$PWD/build/vista-de-prueba.apk"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
mkdir -p build "$T/gen/com/saasdag/vista" "$T/clases"

MANIFIESTO=vista_android/AndroidManifest.xml
if [[ "$URL" == http://* ]]; then
  sed 's/<application/<application android:usesCleartextTraffic="true" android:debuggable="true"/' "$MANIFIESTO" > "$T/AndroidManifest.xml"
  MANIFIESTO="$T/AndroidManifest.xml"
fi
echo "package com.saasdag.vista; final class Direccion { static final String URL = \"$URL\"; }" > "$T/gen/com/saasdag/vista/Direccion.java"

"$BT/aapt2" compile --dir vista_android/res -o "$T/res.zip"
"$BT/aapt2" link -I "$JAR" --manifest "$MANIFIESTO" --java "$T/gen" --min-sdk-version 26 --target-sdk-version 36 \
  --version-code "$VERSION" --version-name "$VERSION" -o "$T/base.apk" "$T/res.zip"
javac -nowarn -Xlint:-options --release 11 -cp "$JAR" -d "$T/clases" $(find vista_android/src "$T/gen" -name '*.java')
"$BT/d8" --release --min-api 26 --lib "$JAR" --output "$T" $(find "$T/clases" -name '*.class')
(cd "$T" && zip -q base.apk classes.dex)
"$BT/zipalign" -f 4 "$T/base.apk" "$T/alineado.apk"

if [ -z "${ANDROID_KEYSTORE_PATH:-}" ]; then
  export ANDROID_KEYSTORE_PATH="$T/prueba.jks" ANDROID_KEYSTORE_PASSWORD=de-un-solo-uso ANDROID_KEY_ALIAS=prueba
  keytool -genkeypair -keystore "$ANDROID_KEYSTORE_PATH" -storepass:env ANDROID_KEYSTORE_PASSWORD -alias prueba \
    -keyalg RSA -keysize 2048 -validity 30 -dname CN=prueba 2>/dev/null
fi
"$BT/apksigner" sign --ks "$ANDROID_KEYSTORE_PATH" --ks-pass env:ANDROID_KEYSTORE_PASSWORD --ks-key-alias "$ANDROID_KEY_ALIAS" \
  --out "$SALIDA" "$T/alineado.apk"

# Lo que no puede cambiar sin que alguien lo decida: otro paquete que la app real, un solo permiso y ningún servicio.
DICE="$("$BT/aapt2" dump badging "$SALIDA")"
ARBOL="$("$BT/aapt2" dump xmltree --file AndroidManifest.xml "$SALIDA")"
grep -q "^package: name='com.saasdag.vista' versionCode='$VERSION'" <<< "$DICE"
[ "$(grep -oE "^uses-permission[^ ]*: name='[^']+'" <<< "$DICE")" = "uses-permission: name='android.permission.INTERNET'" ]
if grep -E "E: (service|receiver|provider)" <<< "$ARBOL"; then echo "::error::El APK de la vista no puede traer servicios."; exit 1; fi
if [[ "$URL" == https://* ]] && grep -q "^application-debuggable" <<< "$DICE"; then echo "::error::El APK que se publica no puede ser depurable."; exit 1; fi
ls -l "$SALIDA"
