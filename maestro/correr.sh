#!/usr/bin/env bash
# Corre los flujos del guarda dentro del emulador (lo llama el flujo de GitHub).
set -uo pipefail
OUT="$PWD/maestro-out"
mkdir -p "$OUT"
APK=$(ls build/app/outputs/flutter-apk/app-release.apk)
APP=com.saasdag.saas_dag_app

# El emulador de GitHub es lento: sin esto Android muestra "no responde" encima de la app.
adb shell settings put global hide_error_dialogs 1 || true
adb shell settings put global show_first_crash_dialog 0 || true
adb install -r "$APK"
# Permisos y GPS fijo (el emulador no tiene GPS real: se simula un punto en Ciudad de Guatemala).
adb shell pm grant $APP android.permission.ACCESS_FINE_LOCATION || true
adb shell pm grant $APP android.permission.ACCESS_COARSE_LOCATION || true
adb shell pm grant $APP android.permission.POST_NOTIFICATIONS || true
# Pantalla "Preparar este teléfono": se dan por adb los permisos que pide (batería, No molestar, pantalla completa).
adb shell dumpsys deviceidle whitelist +$APP || true
adb shell cmd notification allow_dnd $APP || true
adb shell appops set $APP USE_FULL_SCREEN_INTENT allow || true
adb shell appops set $APP SYSTEM_ALERT_WINDOW allow || true
adb shell settings put secure location_mode 3 || true
adb emu geo fix -90.5069 14.6349 || true

# Video de toda la corrida (el límite de adb es 180 s por archivo: se parte en trozos).
# Registro continuo del teléfono (si el emulador muere, queda lo anterior) y memoria del runner.
adb logcat -c 2>/dev/null || true
( adb logcat -v time > "$OUT/logcat-continuo.txt" 2>/dev/null ) &
LOGP=$!
( while true; do date -u +%T; free -m | sed -n 2p; sleep 15; done > "$OUT/memoria.txt" ) &
MEMP=$!
( i=0; while true; do timeout 200 adb shell screenrecord --time-limit 170 /sdcard/rec$i.mp4 2>/dev/null; i=$((i+1)); done ) &
REC=$!

fallo=0
M="maestro test -e E2E_PASSWORD=$E2E_PASSWORD -e CODIGO_EMPRESA=$CODIGO_EMPRESA"

# Corre un flujo (con tope de tiempo) y deja captura y árbol de la pantalla para ver dónde quedó si falla.
correr() {
  local n="$1" f="$2"
  echo "=== $n ==="
  # Si el emulador se cayó, no tiene sentido seguir: se marca la falla y se salta.
  if ! timeout 20 adb get-state >/dev/null 2>&1; then echo "El emulador ya no responde: se salta $n"; fallo=1; return; fi
  timeout 600 $M --format junit --output "$OUT/$n.xml" --debug-output "$OUT/debug-$n" "$f" || fallo=1
  timeout 30 adb exec-out screencap -p > "$OUT/$n-final.png" 2>/dev/null || true
  timeout 60 maestro hierarchy > "$OUT/$n-final.json" 2>/dev/null || true
}

# Cada flujo empieza con el guarda sin puesto recibido y con un turno nuevo (el servidor guarda lo del flujo anterior).
preparar() { timeout 120 node maestro/preparar-sitio.js || true; }

# Señal del emulador: se apaga wifi y datos (no el modo avión, que desconecta a adb).
# Sin señal también se quita el permiso de SMS: en el emulador el SMS de respaldo del pánico tumba al emulador
# (en un teléfono real sí se prueba; ver README).
# Sin permiso de SMS desde el inicio (panico/a): quitarlo aquí con pm revoke cierra la app.
sin_senal() { adb shell svc wifi disable; adb shell svc data disable; sleep 5; }
con_senal() { timeout 20 adb shell svc wifi enable; timeout 20 adb shell svc data enable; sleep 8; }

# ---------- Flujo 7: lo que el guarda le hace al teléfono, con la app quitada de recientes ----------
# El modo avión se programa DENTRO del emulador: mientras dura, adb puede quedar desconectado.
abrir_recientes_y_quitar() {
  adb shell input keyevent KEYCODE_HOME; sleep 3
  local t; t=$(adb shell dumpsys activity recents | tr -d '\r' | grep -E "Task\{.*$APP" | grep -oE '#[0-9]+' | head -1 | tr -d '#')
  [ -n "$t" ] && adb shell am stack remove "$t"
  sleep 3
}
modo_avion() { adb shell "nohup sh -c 'cmd connectivity airplane-mode enable; sleep $1; cmd connectivity airplane-mode disable' >/dev/null 2>&1 &"; }
volvio_adb() { timeout 120 adb wait-for-device || true; sleep 5; }
turno_en_barra() { adb shell dumpsys notification --noredact | grep -q "Turno activo en"; }
mirar() { timeout 700 node maestro/telefono.js "$1" 2>&1 | tee -a "$OUT/07-telefono.txt"; [ "${PIPESTATUS[0]}" = 0 ] || fallo=1; }
anotar() { echo "$1" | tee -a "$OUT/07-telefono.txt"; }

flujo_telefono() {
  rm -f /tmp/telefono.json
  preparar
  correr 07a-turno-iniciado maestro/telefono/a-turno-iniciado.yaml
  mirar latido
  if turno_en_barra; then anotar "✅ la barra dice \"Turno activo\""; else anotar "❌ falta \"Turno activo\" en la barra"; fallo=1; fi
  abrir_recientes_y_quitar
  adb shell settings put secure location_mode 0; mirar sin-ubicacion
  adb shell settings put secure location_mode 3; adb emu geo fix -90.5069 14.6349 || true; mirar con-ubicacion
  adb shell dumpsys battery unplug; adb shell settings put global low_power 1; mirar ahorro
  adb shell settings put global low_power 0; adb shell dumpsys battery reset
  mirar latido
  modo_avion 540; mirar sin-senal; sleep 60; volvio_adb
  # El plazo del modo avión puede no haber vencido todavía: la orden siguiente espera hasta 5 min.
  mirar corte-a-mano
  correr 07b-que-paso maestro/telefono/b-que-paso.yaml
  mirar no-coincide; mirar cerrar-caso
  # PR 195: se vuelve a apagar enseguida y tiene que nacer otra, sin esperar 30 min.
  abrir_recientes_y_quitar; mirar latido
  modo_avion 540; mirar sin-senal; sleep 60; volvio_adb; mirar corte-a-mano; mirar latido
  # PR 194: la administración cierra el turno con la app quitada de recientes; la notificación se va sola.
  mirar cerrar-turno
  local t0=$SECONDS
  while turno_en_barra && [ $((SECONDS - t0)) -lt 480 ]; do sleep 5; done
  if turno_en_barra; then anotar "❌ a los 8 min la barra sigue diciendo \"Turno activo\""; fallo=1
  elif [ $((SECONDS - t0)) -gt 390 ]; then anotar "❌ \"Turno activo\" se fue a los $((SECONDS - t0)) s (más de 6 min)"; fallo=1
  else anotar "✅ \"Turno activo\" se fue sola a los $((SECONDS - t0)) s"; fi
  correr 07c-turno-cerrado maestro/telefono/c-turno-cerrado.yaml
}

if [ "${SOLO:-}" != "telefono" ]; then
for f in maestro/guarda/[0-9]*.yaml; do
  preparar
  correr "$(basename "$f" .yaml)" "$f"
done

# Flujo 4 (pedir foto): el administrador pide la foto por la misma puerta que su pantalla, con el guarda ya en turno.
preparar
correr 04a-turno-iniciado maestro/foto/a-turno-iniciado.yaml
timeout 60 node maestro/pedir-foto.js || fallo=1
correr 04b-guarda-responde maestro/foto/b-guarda-responde.yaml

# Flujo 3 (pánico sin señal): APAGADO por defecto. En el emulador de GitHub, apretar SOS tumba el emulador
# entero (sin error de la app ni falta de memoria; visto 3 veces el 2026-12-16). El pánico se prueba en teléfono real.
# Para intentarlo: correr el workflow a mano con "probar_panico" marcado.
if [ "${CORRER_PANICO:-false}" = "true" ]; then
  preparar
  correr 03a-turno-iniciado maestro/panico/a-turno-iniciado.yaml
  sin_senal
  correr 03b-panico-sin-senal maestro/panico/b-panico-sin-senal.yaml
  con_senal
  correr 03c-sale-al-volver maestro/panico/c-sale-al-volver.yaml
fi

fi # SOLO
flujo_telefono

# Se cierra con Ctrl+C (SIGINT) para que el video quede completo.
timeout 20 adb shell pkill -2 screenrecord 2>/dev/null || true
kill $REC 2>/dev/null; sleep 4
for i in 0 1 2 3 4 5 6 7; do timeout 60 adb pull /sdcard/rec$i.mp4 "$OUT/" 2>/dev/null || true; done
timeout 60 adb logcat -d -s flutter:V AndroidRuntime:E > "$OUT/logcat.txt" 2>/dev/null || true
kill $MEMP $LOGP 2>/dev/null || true
pkill -f 'adb logcat -v time' || true
exit $fallo
