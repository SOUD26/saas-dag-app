#!/usr/bin/env bash
# Deja en una carpeta el Android simulado que usan las pruebas de Kotlin (Robolectric, dos archivos, unos 350 MB),
# comprobado por su huella. Las pruebas lo leen de ahí y no salen a la red (android/app/build.gradle.kts, ROBOLECTRIC_DIR).
#
# Por qué: Robolectric lo bajaba solo, en medio de las pruebas y en cada corrida. Maven Central pone un límite por
# dirección a las máquinas compartidas de GitHub (429 o 404, con espera de horas): 34 pruebas caían sin que nadie hubiera
# tocado Android (PR 224, 2026-12-24). Esperar no quita ese límite, por eso hay una segunda fuente: la copia de Maven
# Central que mantiene Google. La huella es la misma venga de donde venga.
#
# Si no se puede bajar, termina en error y lo dice: ninguna prueba se salta.
# Al subir la versión de Robolectric o el `sdk` de las pruebas (@Config), cambiar ARCHIVOS en el mismo PR: si falta uno,
# las pruebas fallan con "Path is not a file: ..." y el nombre que hay que poner aquí.
#
# Uso: ci/android-simulado.sh CARPETA
set -euo pipefail

# "versión huella-sha256", uno por renglón. Robolectric 4.14.1 pide dos: el del `sdk` de las pruebas (34) y siempre el
# más nuevo que conoce (35), de donde saca los recursos.
ARCHIVOS="${ANDROID_SIMULADO_ARCHIVOS:-
14-robolectric-10818077-i7 3fdac2d463f431c6b8d83b9d0ca739e795de75fffedee648c6761bd4bd864701
15-robolectric-12650502-i7 33c2d7cc4186d4605269d5d411fa1818972c5b30a9f70bfbbd3d430b076af52f}"
FUENTES="${ANDROID_SIMULADO_FUENTES:-https://repo1.maven.org/maven2 https://maven-central.storage-download.googleapis.com/maven2}"
VUELTAS=3
ESPERA="${ANDROID_SIMULADO_ESPERA:-20}" # segundos entre vueltas; las variables ANDROID_SIMULADO_* son para su prueba

carpeta="${1:?Falta la carpeta de destino}"
mkdir -p "$carpeta"
bajando="$carpeta/bajando"
trap 'rm -f "$bajando"' EXIT

es_el_bueno() { [ -f "$1" ] && [ "$(sha256sum "$1" | cut -d' ' -f1)" = "$2" ]; } # archivo huella

traer() { # versión huella
  local archivo="android-all-instrumented-$1.jar" vuelta fuente
  if es_el_bueno "$carpeta/$archivo" "$2"; then
    echo "$archivo: ya estaba (caché), huella correcta."
    return 0
  fi
  for vuelta in $(seq "$VUELTAS"); do
    for fuente in $FUENTES; do
      if ! curl -fsSL --connect-timeout 15 --max-time 180 -o "$bajando" \
           "$fuente/org/robolectric/android-all-instrumented/$1/$archivo"; then
        echo "$archivo, vuelta $vuelta: $fuente no lo entregó."
      elif ! es_el_bueno "$bajando" "$2"; then
        echo "$archivo, vuelta $vuelta: lo que entregó $fuente no tiene la huella esperada; se descarta."
      else
        mv "$bajando" "$carpeta/$archivo"
        echo "$archivo: bajado de $fuente, huella correcta."
        return 0
      fi
    done
    [ "$vuelta" = "$VUELTAS" ] || sleep "$ESPERA"
  done
  echo "::error::No se pudo bajar el Android simulado ($archivo) de ninguna fuente. Es la descarga, no el código del PR: las pruebas de Kotlin NO corrieron. Repite el trabajo (Re-run failed jobs)."
  return 1
}

while read -r version huella; do
  [ -z "$version" ] || traer "$version" "$huella" || exit 1
done <<<"$ARCHIVOS"
