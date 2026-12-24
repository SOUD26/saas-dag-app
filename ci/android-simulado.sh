#!/usr/bin/env bash
# Deja en una carpeta el Android simulado que usan las pruebas de Kotlin (Robolectric, unos 150 MB), comprobado por su
# huella. Las pruebas lo leen de ahí y no salen a la red (android/app/build.gradle.kts, ROBOLECTRIC_DIR).
#
# Por qué: Robolectric lo bajaba solo, en medio de las pruebas y en cada corrida. Maven Central pone un límite por
# dirección a las máquinas compartidas de GitHub (429 o 404, con espera de horas): 34 pruebas caían sin que nadie hubiera
# tocado Android (PR 224, 2026-12-24). Esperar no quita ese límite, por eso hay una segunda fuente: la copia de Maven
# Central que mantiene Google. La huella es la misma venga de donde venga.
#
# Si no se puede bajar, termina en error y lo dice: ninguna prueba se salta.
# Al subir la versión de Robolectric o el `sdk` de las pruebas (@Config), cambiar VERSION y HUELLA en el mismo PR.
#
# Uso: ci/android-simulado.sh CARPETA
set -euo pipefail

VERSION="14-robolectric-10818077-i7" # la que pide Robolectric 4.14.1 para sdk 34
HUELLA="${ANDROID_SIMULADO_HUELLA:-3fdac2d463f431c6b8d83b9d0ca739e795de75fffedee648c6761bd4bd864701}"
FUENTES="${ANDROID_SIMULADO_FUENTES:-https://repo1.maven.org/maven2 https://maven-central.storage-download.googleapis.com/maven2}"
VUELTAS=3
ESPERA="${ANDROID_SIMULADO_ESPERA:-20}" # segundos entre vueltas; las variables ANDROID_SIMULADO_* son para su prueba

carpeta="${1:?Falta la carpeta de destino}"
archivo="android-all-instrumented-$VERSION.jar"
destino="$carpeta/$archivo"

es_el_bueno() { [ -f "$1" ] && [ "$(sha256sum "$1" | cut -d' ' -f1)" = "$HUELLA" ]; }

if es_el_bueno "$destino"; then
  echo "Android simulado: ya estaba (caché), huella correcta."
  exit 0
fi

mkdir -p "$carpeta"
bajando="$destino.bajando"
trap 'rm -f "$bajando"' EXIT
for vuelta in $(seq "$VUELTAS"); do
  for fuente in $FUENTES; do
    if ! curl -fsSL --connect-timeout 15 --max-time 180 -o "$bajando" \
         "$fuente/org/robolectric/android-all-instrumented/$VERSION/$archivo"; then
      echo "Vuelta $vuelta: $fuente no lo entregó."
    elif ! es_el_bueno "$bajando"; then
      echo "Vuelta $vuelta: lo que entregó $fuente no tiene la huella esperada; se descarta."
    else
      mv "$bajando" "$destino"
      echo "Android simulado: bajado de $fuente, huella correcta."
      exit 0
    fi
  done
  [ "$vuelta" = "$VUELTAS" ] || sleep "$ESPERA"
done
echo "::error::No se pudo bajar el Android simulado (Robolectric) de ninguna fuente. Es la descarga, no el código del PR: las pruebas de Kotlin NO corrieron. Repite el trabajo (Re-run failed jobs)."
exit 1
