#!/usr/bin/env bash
# EL SOS NUNCA ESPERA (docs/disenos/candado-del-puesto.md, C129 y C140; docs/alertas-y-panico.md).
# Mientras otra persona o un reloj está a medio guardar (1,2 s sin confirmar), cuatro personas aprietan el SOS: el guarda que
# está en su puesto, el que no ha recibido, el que no tiene ningún sitio y el supervisor. Los cuatro se aceptan en menos de 300 ms
# y le suenan a alguien. Las acciones son las de la matriz (orden_de_candados_por_parejas.sh, que se queja si falta una); los relojes
# se leen de la base, donde los dejan programados las migraciones: uno nuevo entra solo.
# Uso: sos_nunca_espera.sh <url de la base de pruebas>. Escribe datos de verdad: SOLO en la réplica local de pruebas.
#   SOLO="recibe private.relief_tick"  solo esos
set -u
DB="${1:?falta la url de la base}"
. "$(dirname "$0")/comun/preparar.sh"
. "$COMUN/dos_a_la_vez.sh"
ACCIONES="$(sed -n 's/^PUERTAS="\(.*\)"$/\1/p' "$(dirname "$0")/orden_de_candados_por_parejas.sh" | tr ' ' '\n' | grep -v '^panico')"
RELOJES="$(SOLO_RELOJES=1 python3 "$COMUN/orden_de_candados.py" "$DB" "$RAIZ")"
# Un reloj se corre con "select reloj()": lo que lleva datos no es un reloj de verdad. private.beat_finish es un procedimiento, que guarda
# latido por latido: se prueba aparte con lo que hace por cada uno, que es lo más largo que retiene algo.
RELOJES="$(for x in $RELOJES; do [ "$(q -c "select count(*) from pg_proc p where p.oid = '$x'::regproc and p.prokind = 'f' and p.pronargs - p.pronargdefaults = 0")" = 1 ] && echo "$x"; done)"
# C15 de docs/disenos/relojes-que-comparten-conexion.md: juntar relojes no le quita al SOS ninguna prueba. Son los que había antes de juntarlos.
SIEMPRE="alert_ladder_tick alert_number_tick app_errors_cleanup cover_arrival_tick cron_history_cleanup cron_watch emergency_gap_tick location_marks_tick monitor_gap_tick
  overstay_tick panic_admin_tick panic_finish_tick panic_help_tick patrol_tick photo_cleanup_tick photo_tick presence_tick push_tick relief_tick shift_rules_tick start_tick supervisor_idle_tick"
faltan="$(for x in $SIEMPRE; do grep -qx "private.$x" <<<"$RELOJES" || echo "$x"; done)"
t "C15 están todos los relojes que se probaban antes de que compartieran conexión $faltan" "$([ -z "$faltan" ] && echo 1)"
t "C129 hay acciones y relojes que probar ($(wc -w <<<"$ACCIONES") y $(wc -w <<<"$RELOJES"))" "$([ "$(wc -w <<<"$ACCIONES")" -ge 40 ] && [ "$(wc -w <<<"$RELOJES")" -ge 20 ] && echo 1)"

# Los cuatro SOS, uno tras otro, cada uno en su propia operación.
sos() {  # archivo
  local x s; { for x in titular ana sin_sitio sup; do
    s="c.s"; [ $x = sin_sitio ] && s="null"
    echo "begin; select cruces.soy($([ $x = sin_sitio ] && echo "$SIN" || echo "c.$x")) $(DE); set local role authenticated;"
    echo "\\echo SOS $x"; echo "\\timing on"; echo "select public.trigger_panic(gen_random_uuid(), $s, null, 14.6, -90.5) is not null $(DE);"; echo "\\timing off"; echo "commit;"
  done; } | psql "$DB" -qAt > "$1" 2>&1
}
# Alguien sin ningún sitio y sin turno.
SIN="(select id from public.profiles where company_id = c.co and full_name = 'Suelto')"
mira() {  # nombre, quién (o nada), qué toca, montaje, (opcional) lo que se hace antes de tocar
  local f="$TMP/$BASHPID" x ms malos="" lento=0 n; rm -f "$f".*
  monta "$4"; q -c "select cruces.persona(c.co, 'guard', 'Suelto') $(DE)" >/dev/null
  lado "$2" "$3" "$f.a" 1.2 "$f.listo" "${5:-}" &
  while [ ! -e "$f.listo" ]; do sleep 0.02; done
  sos "$f.b"
  local fin=si; kill -0 $! 2>/dev/null || fin=no   # si el otro ya guardó, no se probó nada
  wait $!
  for x in titular ana sin_sitio sup; do
    ms="$(sed -n "/^SOS $x\$/,/^SOS /p" "$f.b" | sed -nE 's/^Time: ([0-9]+).*/\1/p' | head -1)"; ms="${ms:-9999}"; [ "$ms" -gt "$lento" ] && lento="$ms"
    [ "$(sed -n "/^SOS $x\$/{n;p}" "$f.b")" = t ] && [ "$ms" -lt 300 ] || malos="$malos $x (${ms} ms $(sed -n "/^SOS $x\$/,/^SOS /p" "$f.b" | grep -m1 ERROR))"
  done
  # Cada uno le suena a alguien que no es él.
  n="$(v "(select count(*) from public.panic_events e where e.company_id = c.co and exists (select 1 from public.push_outbox o where o.data ->> 'event_id' = e.id::text and o.user_id <> e.sender_id))")"
  if grep -q ERROR "$f.a"; then echo "C129 $1 [no se pudo hacer: $(grep -m1 ERROR "$f.a" | cut -c1-160)]: FALLA"
  elif [ "$fin" = no ]; then echo "C129 $1 [terminó antes de los SOS: no se probó]: FALLA"
  elif [ -z "$malos" ] && [ "$n" = 4 ]; then echo "${6:-C129} SOS mientras $1: los cuatro entran sin esperar (el más lento, $lento ms) y suenan: ok"
  else echo "${6:-C129} SOS mientras $1 [$malos; sonaron $n de 4]: FALLA"; fi
}
n=0; TODO=""
corre() { n=$((n+1)); local k; k="$(printf %03d $n)"; TODO="$TODO $k"; (trap - EXIT; mira "$@") > "$TMP/caso.$k" 2>&1 & [ $((n % 3)) = 0 ] && wait; }
for x in ${SOLO:-$ACCIONES $RELOJES}; do
  case "$x" in
    private.*) corre "$x" "" "select $x() is not null" "x:sos";;
    relojes|reloj_fuera|ausente) corre "$x" "" "$(hace "$x")" "$x:sos";;
    *) corre "$x" "$(printf "cruces.quien(c, '%s')" "$x")" "$(hace "$x")" "$x:sos";;
  esac
done
[ -n "${SOLO:-}" ] || corre "el reloj termina un latido pendiente" "" "select private.beat_settle((select b.id from public.guard_beats b where b.company_id = c.co and not b.settled), false) is null" "pendiente:sos"
wait
for x in $TODO; do r="$r"$'\n'"$(cat "$TMP/caso.$x")"; [ -s "$TMP/caso.$x" ] || r="$r"$'\n'"$x no contestó: FALLA"; done

# ── C140: otra tarea tiene la numeración de casos ──
[ -n "${SOLO:-}" ] && { echo "INFORME:$r"; exit; }
r="$r"$'\n'"$(mira "otra tarea tiene la numeración de casos" "" "select private.next_case_no(c.co)" "x:sos" "" C140)"
P="$(q -c "select pareja from cruces.caso where pareja like 'x:sos:%' order by (select max(created_at) from public.panic_events e where e.company_id = co) desc nulls last limit 1")"
sin="(select count(*) from public.alerts a where a.company_id = c.co and a.source = 'panic' and a.case_no is null)"
antes="$(v "$sin")"; # El reloj termina 20 SOS por vuelta, los que llevan más tiempo primero: aquí hay cientos, de todas las parejas de arriba.
for i in $(seq 40); do [ "$(v "$sin")" = 0 ] && break; q -c "select private.panic_finish_tick()" >/dev/null; done
t "C140 esos SOS nacieron sin número ($antes) y se los pone el reloj" "$([ "$antes" -ge 1 ] && [ "$(v "$sin")" = 0 ] && echo 1)"
monta latido:numeros; dos "" "select private.next_case_no(c.co)" c.beto "$(hace latido)"
t "C140 un latido con la numeración ocupada queda guardado [$B, $MB ms]" "$([ "$A$B" = okok ] && [ "$(v "(select count(*) from public.guard_presence g where g.guard_id = c.beto and g.last_beat_at > now() - interval '1 minute')")" = 1 ] && echo 1)"
echo "INFORME:$r"
