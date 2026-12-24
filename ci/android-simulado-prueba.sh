#!/usr/bin/env bash
# Prueba de ci/android-simulado.sh sin red: las fuentes son carpetas (file://).
# Uso: bash ci/android-simulado-prueba.sh
set -uo pipefail
cd "$(dirname "$0")/.."
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
mal=0
nombre=$(sed -n 's/^VERSION="\([^"]*\)".*/\1/p' ci/android-simulado.sh)
jar="android-all-instrumented-$nombre.jar"
ruta="org/robolectric/android-all-instrumented/$nombre"
mkdir -p "$t/buena/$ruta" "$t/alterada/$ruta"
echo "android simulado" > "$t/buena/$ruta/$jar"
echo "otra cosa" > "$t/alterada/$ruta/$jar"
export ANDROID_SIMULADO_ESPERA=0
ANDROID_SIMULADO_HUELLA=$(sha256sum "$t/buena/$ruta/$jar" | cut -d' ' -f1); export ANDROID_SIMULADO_HUELLA

# caso "nombre" código-esperado "texto esperado" "fuentes" carpeta
caso() {
  local salida codigo
  salida=$(ANDROID_SIMULADO_FUENTES="$4" bash ci/android-simulado.sh "$t/$5" 2>&1); codigo=$?
  if [ "$codigo" = "$2" ] && grep -qF -- "$3" <<<"$salida"; then echo "ok   $1"
  else echo "MAL  $1 (salió $codigo): $salida"; mal=1; fi
}
no="file://$t/no-existe"; buena="file://$t/buena"; alterada="file://$t/alterada"
caso "la primera fuente contesta"                   0 "bajado de $buena" "$buena $no" a
caso "ya está en la caché: no sale a la red"        0 "ya estaba"        "$no"        a
caso "la primera no contesta: usa la segunda"       0 "bajado de $buena" "$no $buena" b
caso "archivo alterado: se descarta, usa la otra"   0 "bajado de $buena" "$alterada $buena" c
caso "ninguna contesta: falla y lo dice"            1 "NO corrieron"     "$no $no"    d
caso "solo hay uno alterado: falla"                 1 "NO corrieron"     "$alterada"  e
[ -z "$(ls "$t/d" "$t/e" | grep jar)" ] && echo "ok   si falla no deja un archivo a medias" || { echo "MAL  dejó un archivo malo"; mal=1; }
echo "roto" > "$t/a/$jar"
caso "caché dañada: la vuelve a bajar"              0 "bajado de $buena" "$buena"     a
exit "$mal"
