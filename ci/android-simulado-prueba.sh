#!/usr/bin/env bash
# Prueba de ci/android-simulado.sh sin red: las fuentes son carpetas (file://).
# Uso: bash ci/android-simulado-prueba.sh
set -uo pipefail
cd "$(dirname "$0")/.."
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
mal=0
export ANDROID_SIMULADO_ESPERA=0 ANDROID_SIMULADO_ARCHIVOS=""
for v in uno dos; do
  for f in buena alterada; do
    mkdir -p "$t/$f/org/robolectric/android-all-instrumented/$v"
    echo "$f $v" > "$t/$f/org/robolectric/android-all-instrumented/$v/android-all-instrumented-$v.jar"
  done
  ANDROID_SIMULADO_ARCHIVOS+=$'\n'"$v $(echo "buena $v" | sha256sum | cut -d' ' -f1)"
done
# Una fuente que solo tiene el primero de los dos.
mkdir -p "$t/media/org/robolectric/android-all-instrumented"
cp -r "$t/buena/org/robolectric/android-all-instrumented/uno" "$t/media/org/robolectric/android-all-instrumented/"

# caso "nombre" código-esperado "texto esperado" "fuentes" carpeta archivos-que-deben-quedar
caso() {
  local salida codigo quedan
  salida=$(ANDROID_SIMULADO_FUENTES="$4" bash ci/android-simulado.sh "$t/$5" 2>&1); codigo=$?
  quedan=$(ls "$t/$5" | wc -l)
  if [ "$codigo" = "$2" ] && grep -qF -- "$3" <<<"$salida" && [ "$quedan" = "$6" ]; then echo "ok   $1"
  else echo "MAL  $1 (salió $codigo, quedan $quedan archivos): $salida"; mal=1; fi
}
no="file://$t/no-existe"; buena="file://$t/buena"; alterada="file://$t/alterada"; media="file://$t/media"
caso "la primera fuente contesta: baja los dos"     0 "dos.jar: bajado de $buena" "$buena $no"        a 2
caso "ya están en la caché: no sale a la red"       0 "dos.jar: ya estaba"        "$no"               a 2
caso "la primera no contesta: usa la segunda"       0 "uno.jar: bajado de $buena" "$no $buena"        b 2
caso "archivo alterado: se descarta, usa la otra"   0 "se descarta"               "$alterada $buena"  c 2
caso "ninguna contesta: falla y lo dice"            1 "NO corrieron"              "$no $no"           d 0
caso "solo hay alterados: falla y no deja nada"     1 "NO corrieron"              "$alterada"         e 0
caso "falta el segundo: falla y dice cuál"          1 "(android-all-instrumented-dos.jar)" "$media"   f 1
echo "roto" > "$t/a/android-all-instrumented-uno.jar"
caso "caché dañada: lo vuelve a bajar"              0 "uno.jar: bajado de $buena" "$buena"            a 2
exit "$mal"
