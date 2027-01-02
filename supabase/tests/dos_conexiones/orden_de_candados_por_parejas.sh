#!/usr/bin/env bash
# Prueba con DOS CONEXIONES A LA VEZ del ORDEN ÚNICO DE CANDADOS (docs/modulos-y-turnos.md, "Un solo orden de candados").
# Cruza, de a dos y en el mismo instante, todas las puertas que escriben sitios, puestos, asignaciones y turnos: cada una
# contra cada otra y contra sí misma, sobre un mismo sitio. No mira quién gana (eso lo prueban las demás): mira que
# NUNCA se esperen entre sí. Un "deadlock detected" le sale a una persona como error técnico y su cambio se pierde.
# Cuenta dos cosas: lo que recibió cada persona y el contador de la propia base (pg_stat_database.deadlocks), que ve
# también los choques que un disparador atrapa y solo anota.
# Casos de docs/disenos/candado-del-puesto.md: C117 (la matriz), C118 (una puerta nueva que falte), C132 y C137 (el latido que marca una
# llegada, con su resultado) y C141; C22 de docs/disenos/numero-de-caso.md (las que chocaban por el número de caso); y C16 de
# docs/disenos/el-latido-se-guarda-primero.md (el latido contra recibir, entregar, "Llegué" y el reloj que termina los pendientes).
# C34 de docs/disenos/la-puerta-del-cuaderno.md: la acción "cuaderno" es la puerta que recibe lo guardado en el teléfono, contra todas las demás. La acción "aplica"
# es lo que no entró solo y lo aplica otra persona (docs/disenos/aplicar-lo-que-no-entro.md): toma los mismos candados con otra sesión.
# C66 de docs/disenos/la-app-sube-por-la-puerta.md: "arrastra" es quien se va con un cambio todavía por revisar (la base entrega por él el puesto que dejó) y
# "no_entra", el aviso de quien llegó y no puede recibir.
# Uso: orden_de_candados_por_parejas.sh <url de la base de pruebas>
#   CRUCES=40     cruces por pareja (por defecto 6; las parejas de la lista SENALADAS llevan siempre 40)
#   SOLO="a:b c:d"  solo esas parejas (a:b:40 = con 40 cruces; a:b:40:estricto = con inicio de turno estricto;
#                   a:b:40:numera = con la alerta sin número todavía, que es cuando "Subir", "Abrir caso" y "Cerrar" se lo piden)
# ESTRICTAS se cruzan otra vez con el inicio de turno estricto encendido: ahí mandar a un guarda escribe además su permiso
# temporal en guard_sites, y el reloj lo encuentra vencido y lo quita.
# La matriz completa se reparte en 10 copias de la base, a la vez: el contador de choques es por base, así que cada una cuenta
# los suyos. De corrido, tantas parejas no caben en el tope de 20 minutos por prueba; por eso además va en dos mitades: este archivo
# cruza las parejas pares y orden_de_candados_por_parejas_2.sh las impares. Entre las dos, todas, una vez cada una.
#   MITAD=1|2     cuál de las dos mitades (por defecto 1)
# Escribe datos de verdad: SOLO en la réplica local de pruebas, nunca en staging ni en la base real.
set -u
DB="${1:?falta la url de la base}"
CRUCES="${CRUCES:-6}"
MITAD="${MITAD:-1}"; [[ "$MITAD" = [12] ]] || { echo "INFORME: FALLA MITAD es 1 o 2, no $MITAD"; exit 1; }
COMUN="$(cd "$(dirname "$0")" && pwd)/comun"; RAIZ="$(cd "$COMUN/../../../.." && pwd)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
q() { psql "$DB" -qAt -v ON_ERROR_STOP=1 "$@" 2>&1; }

# Las puertas. Una puerta nueva que tome el sitio o un puesto se agrega aquí, en cruces.hace (comun/montaje.sql) y en CUBRE. Si falta, la prueba lo
# dice sola: saca de la propia base todas las que llegan a private.cover_lock o private.posts_lock y las compara con CUBRE.
# Las del caso (cerrar, responder, escribir, subir, abrir) no toman ni el sitio ni el puesto: están para vigilar que siga así. Reabrir sí, y antes que la alerta.
PUERTAS="ficha apagar aprobar orden cliente guardas quitar supervisores guarda_sitios supervisor_sitios manda abre llega no_llega atrasa cierra_aviso recibe entrega rota cierra_turno desactiva alta_turno cambia_turno relojes se_va cambia_sitio inicia latido relevo panico panico_suelto devolver qr encuesta modo cierra_caso responde escribe_caso sube_caso abre_caso reabre_caso visto latido_cubre reloj_fuera ausente desactiva_dos recibe_otro recorrido marcas contorno cuaderno aplica mueve arrastra no_entra"
# Qué función de la base (o qué tabla que la app escribe directo) prueba cada puerta. Dos nombres en una puerta = entran por la misma.
CUBRE="ficha=public.save_site apagar=tabla:sites desactiva=tabla:profiles guardas=public.set_site_guards supervisores=public.set_site_supervisors
guarda_sitios=public.set_guard_sites supervisor_sitios=public.set_supervisor_sites manda=public.shift_cover abre=public.site_cover_open
llega=public.shift_cover_arrive no_llega=public.cover_cant_arrive atrasa=public.cover_delay cierra_aviso=public.my_cover_off_close recibe=public.record_handover recibe=public.submit_handover rota=public.rotate_post
cierra_turno=public.duty_close_by_admin reabre_caso=public.case_reopen se_va=public.shift_cover_leave inicia=public.record_verification inicia=public.register_verification
latido=public.guard_beat latido=public.guard_beat_ticket relevo=public.relief_decide relojes=private.cover_arrival_tick relojes=private.relief_tick
relojes=private.shift_rules_tick relojes=private.alert_ladder_tick relojes=private.beat_finish visto=public.relief_ack desactiva=public.deactivate_unit_member desactiva=public.unit_move_out recorrido=public.save_patrol_points marcas=public.save_site_marks contorno=public.save_site_outline cuaderno=public.note_send aplica=public.note_apply mueve=public.post_move arrastra=public.note_send no_entra=public.guard_no_entry"
# Parejas que alguna revisión vio chocar: 40 cruces siempre.
SENALADAS="orden:orden cliente:orden ficha:apagar ficha:manda ficha:abre ficha:recibe ficha:alta_turno quitar:manda guardas:abre apagar:manda apagar:llega quitar:llega se_va:recibe se_va:rota cambia_sitio:recibe cambia_sitio:rota visto:visto visto:relevo visto:relojes desactiva_dos:recibe_otro desactiva_dos:recibe reloj_fuera:se_va reloj_fuera:recibe ausente:cierra_turno latido_cubre:cambia_sitio"

# Puertas que tocan el permiso temporal: contra todas, también en modo estricto.
ESTRICTAS="manda abre relevo relojes"
# Las que le ponen número a una alerta: entre ellas y con las que escriben en ese caso, con la alerta todavía sin número.
NUMERAN="sube_caso:sube_caso sube_caso:abre_caso sube_caso:cierra_caso abre_caso:abre_caso abre_caso:cierra_caso cierra_caso:cierra_caso
abre_caso:responde abre_caso:escribe_caso abre_caso:reabre_caso sube_caso:reabre_caso cierra_caso:reabre_caso"

# Las que chocaban cuando el número de caso se pedía a mitad de la acción y el puesto tenía dos alertas abiertas, y las de "Marcar
# llegada" cuando anotaba antes de cerrar la tardanza (docs/disenos/numero-de-caso.md, C22). Ya no son excepción: un choque es rojo.
# numera = va en camino un guarda; numera_sup = va en camino una supervisora, y su ida tiene que terminar; resumen = llegó tarde.
DEL_NUMERO="sube_caso:llega:40:numera cierra_caso:llega:40:numera sube_caso:latido:40:numera cierra_caso:latido:40:numera
sube_caso:recibe:40:numera_sup cierra_caso:recibe:40:numera_sup abre_caso:recibe:40:numera_sup
marca:recibe:40:resumen marca:cierra_tarde:40:resumen marca:inicia_tarde:40:resumen"

[ -n "${YA_PREPARADA:-}" ] || q -f "$COMUN/montaje.sql" || { echo "INFORME: FALLA no se pudo preparar"; exit 1; }

# Un lado de la pareja: a cada tantos milisegundos, en el mismo instante que el otro lado, toca su puerta en el caso i.
lado() {  # pareja, puerta, cruces, inicio
  { echo "set deadlock_timeout = '100ms'; set cruces.lado = '${5:-a}';"
    for ((i = 1; i <= $3; i++)); do
      echo "begin;"
      if [[ "$2" != reloj* && "$2" != ausente ]]; then
        echo "select cruces.soy(cruces.quien(c, '$2')) from cruces.caso c where pareja = '$1' and i = $i;"
        echo "set local role authenticated;"
      fi
      echo "set local lock_timeout = '15s';"
      echo "select pg_sleep(greatest(0, $4 + $i * 0.15 + random() * $([[ "$1" =~ ^(numera_sup|resumen): ]] && echo 0.06 || echo 0.012) - extract(epoch from clock_timestamp())));"
      echo "select cruces.hace(c, '$2') from cruces.caso c where pareja = '$1' and i = $i;"
      echo "commit;"
    done; } | psql "$DB" -qAt 2>&1 | grep -E "ERROR" | sed -E 's/^.*ERROR: +//' | cut -c1-90
}
choques() { q -c "select pg_stat_force_next_flush()" -c "select deadlocks from pg_stat_database where datname = current_database()" | tail -1; }

r=""; malas=0; hechas=0; cruces_total=0
# ── ¿Falta alguna puerta en la lista? Se le pregunta a la base ──
# Sigue las llamadas entre funciones y los disparadores que despierta cada escritura, y dice qué puertas llegan a
# private.cover_lock o private.posts_lock: lo que la app puede llamar, los relojes (funciones que nadie más llama) y las tablas
# que la app escribe directo. Un disparador de "quitar" solo cuenta para quien quita: escribir active = true no lo despierta.
cat > "$TMP/puertas.sql" <<'SQL'
create temp table fn as
  select n.nspname || '.' || p.proname f, n.nspname ns, p.proname nm, p.prorettype = 'trigger'::regtype trg,
         has_function_privilege('authenticated', p.oid, 'execute') app, lower(regexp_replace(p.prosrc, '--[^\n]*', '', 'g')) s
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public', 'private') and p.prokind in ('f', 'p');
create temp table escribe as
  select f, m[2] tab, case left(m[1], 3) when 'ins' then 4 when 'del' then 8 else 16 end op, m[3] txt
    from fn, lateral regexp_matches(s, '(insert into|update|delete from)\s+(?:only\s+)?((?:public|private)\.\w+)([^;]*)', 'g') m
  union all  -- "insert … on conflict do update" también es un cambio
  select f, m[1], 16, m[2] from fn, lateral regexp_matches(s, 'insert into\s+((?:public|private)\.\w+)[^;]*?on conflict[^;]*?do update([^;]*)', 'g') m;
create temp table disp as
  select t.tgrelid::regclass::oid rel, cn.nspname || '.' || c.relname tab, pn.nspname || '.' || p.proname f, t.tgtype::int tipo,
         array(select a.attname::text from unnest(t.tgattr::int2[]) k join pg_attribute a on a.attrelid = t.tgrelid and a.attnum = k) cols
    from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace cn on cn.oid = c.relnamespace
    join pg_proc p on p.oid = t.tgfoid join pg_namespace pn on pn.oid = p.pronamespace
   where not t.tgisinternal and t.tgenabled <> 'D' and cn.nspname in ('public', 'private');
-- Los que solo actúan cuando algo se apaga o se quita: su código empieza saliendo si no es eso.
create temp table apaga as select f from fn where trg and s ~ 'not \(old\.active and (not new\.active|\(not new\.active)' or f = 'private.trg_supervisor_site_keep_post';
create temp table arista as
  select distinct a.f, b.f g from fn a join (select distinct f, ns, nm from fn where not trg) b on a.f <> b.f and a.s ~ ('\m' || b.ns || '\.' || b.nm || '\s*\(')
  union
  select e.f, d.f from escribe e join disp d on d.tab = e.tab and d.tipo & e.op > 0
   where not (e.op = 16 and cardinality(d.cols) > 0 and not exists (select 1 from unnest(d.cols) c where e.txt ~ ('\m' || c || '\s*=')))
     and not (d.f in (select f from apaga) and (e.op = 4 or e.op = 16 and (e.txt !~ '\mactive\s*=' or e.txt ~ '\mactive\s*=\s*true')));
-- private.alert_commit sirve para una alerta sola ("Entendido", una llamada, soltar un "voy") y para quien va a un puesto. Solo lo
-- segundo toma el sitio, y siempre dice con qué envío (p_event): quien la llama sin decirlo no llega al candado por ahí.
create temp table sin_envio as
  select f from fn a where s ~ '\mprivate\.alert_commit\s*\(' and f <> 'private.alert_commit'
     and not exists (select 1 from regexp_matches(a.s, 'private\.alert_commit\s*\(([^;]*);', 'g') m where m[1] ~ '\mp_event\s*=>' or m[1] !~ '^\s*(''\w+''|case .* end)\s*,\s*[\w.]+\s*(,\s*p_\w+\s*=>|\))');
insert into arista select f, 'sin envío' from sin_envio;
insert into arista select 'sin envío', g from arista where f = 'private.alert_commit' and g not in ('private.cover_lock', 'private.post_empty_check', 'private.cover_failed_open');
delete from arista where g = 'private.alert_commit' and f in (select f from sin_envio);
create temp table llega as
  with recursive r(f, g) as (select distinct f, f from fn union select r.f, x.g from r join arista x on x.f = r.g)
  select distinct f from r where g in ('private.cover_lock', 'private.posts_lock');
select f from (
  select distinct f from fn where f in (select f from llega) and not trg and f not in ('private.cover_lock', 'private.posts_lock')
     and (ns = 'public' and app or not exists (select 1 from arista x where x.g = fn.f))
  union select 'tabla:' || replace(d.tab, 'public.', '') from disp d where d.f in (select f from llega)
     and (d.tipo & 4 > 0 and has_any_column_privilege('authenticated', d.rel, 'insert')
          or d.tipo & 16 > 0 and has_any_column_privilege('authenticated', d.rel, 'update')
          or d.tipo & 8 > 0 and has_table_privilege('authenticated', d.rel, 'delete'))) x order by 1;
SQL
puertas_que_faltan() {  # lo que la base dice que toma el candado y CUBRE no nombra
  q -f "$TMP/puertas.sql" > "$TMP/llegan" || { echo "no se pudo leer la base: $(head -c 200 "$TMP/llegan")"; return; }
  [ "$(wc -l < "$TMP/llegan")" -ge 20 ] || { echo "la lista salió corta: $(tr '\n' ' ' < "$TMP/llegan")"; return; }
  tr ' ' '\n' <<<"$CUBRE" | sed 's/^[^=]*=//' | sort -u > "$TMP/cubre"
  sort -u "$TMP/llegan" | comm -23 - "$TMP/cubre" | while read -r x; do
    # Una tabla que el permiso deja escribir directo, pero que ni la app ni las funciones de servidor escriben (guardan con su
    # función), no es una puerta. Se mira en el código, no se da por sabido: el día que alguien la escriba, sale aquí.
    if [[ "$x" == tabla:* ]] && ! la_app_escribe "${x#tabla:}"; then continue; fi
    printf '%s ' "$x"
  done
}
la_app_escribe() { [ -d "$RAIZ/lib" ] || return 0
  find "$RAIZ/lib" "$RAIZ/supabase/functions" \( -name '*.dart' -o -name '*.ts' \) -print0 | xargs -0 perl -0ne "\$n++ while /from\(\s*['\"]$1['\"]\s*\)\s*\.(insert|update|upsert|delete)\b/g; END { exit(\$n ? 0 : 1) }"
}
if [ -z "${YA_PREPARADA:-}" ]; then
  for x in $CUBRE; do case " $PUERTAS " in *" ${x%%=*} "*) ;; *) r="$r"$'\n'"CUBRE nombra ${x%%=*}, que no está en PUERTAS: FALLA"; malas=$((malas+1));; esac; done
  f="$(puertas_que_faltan)"
  if [ -z "$f" ]; then r="$r"$'\n'"todas las puertas que toman el sitio o un puesto están en la lista ($(sort -u "$TMP/llegan" | wc -l)): ok"
  else r="$r"$'\n'"toman el sitio o un puesto y nadie las cruza (agréguelas a PUERTAS y CUBRE): $f: FALLA"; malas=$((malas+1)); fi
  if la_app_escribe sites && la_app_escribe profiles; then r="$r"$'\n'"la búsqueda en el código de la app ve las tablas que sí escribe directo: ok"
  else r="$r"$'\n'"la búsqueda en el código de la app ve las tablas que sí escribe directo: FALLA"; malas=$((malas+1)); fi
  # Y la búsqueda de verdad encuentra: una puerta nueva, directa o por un disparador, sale en la lista.
  q -c "create function public.zz_directa(p uuid) returns void language plpgsql as \$\$ begin perform private.cover_lock(p); end \$\$" \
    -c "create function public.zz_por_disparador(p uuid) returns void language plpgsql as \$\$ begin update public.guard_sites set active = false where guard_id = p; end \$\$" >/dev/null
  f="$(puertas_que_faltan)"
  q -c "drop function public.zz_directa(uuid)" -c "drop function public.zz_por_disparador(uuid)" >/dev/null
  if [[ "$f" == *public.zz_directa* && "$f" == *public.zz_por_disparador* ]]; then r="$r"$'\n'"una puerta nueva que falte en la lista se descubre sola: ok"
  else r="$r"$'\n'"una puerta nueva que falte en la lista se descubre sola [$f]: FALLA"; malas=$((malas+1)); fi
  [ -n "${SOLO_LISTA:-}" ] && { echo "INFORME:$r"; cat "$TMP/llegan"; exit "$malas"; }
fi
pareja() {  # a, b, cruces, estricto (vacío = apagado)
  local p="${4:+$4:}$1:$2" n="$3" antes desp ini d s
  q -c "select cruces.montar('$p', $n)" >/dev/null || { r="$r"$'\n'"$p: FALLA no se pudo montar"; malas=$((malas+1)); return; }
  antes="$(choques)"; ini="$(q -c "select extract(epoch from clock_timestamp()) + 0.35")"
  lado "$p" "$1" "$n" "$ini" > "$TMP/a" & lado "$p" "$2" "$n" "$ini" b > "$TMP/b"; wait
  sleep 0.1; desp="$(choques)"; d=$((desp - antes)); s="$(cat "$TMP/a" "$TMP/b" | grep -cE "deadlock|lock timeout|permission denied|could not serialize|duplicate key|violates")"
  hechas=$((hechas+1)); cruces_total=$((cruces_total+n))
  if [ "${4:-}" = numera_sup ]; then
    local v; v="$(q -c "select count(*) from public.shift_events e join cruces.caso c on c.s = e.site_id and c.pareja = '$p' and c.sup2 = e.covered_by where e.event = 'covered' and private.cover_open(e.id)")"
    [ "$v" = 0 ] || { malas=$((malas+1)); r="$r"$'\n'"C22 $p: en $v la supervisora sigue en camino con el puesto ya recibido: FALLA"; }
  fi
  [ -n "${DETALLE:-}" ] && { echo "-- $p: choques $d"; sort "$TMP/a" | uniq -c | sed "s/^/   $1: /"; sort "$TMP/b" | uniq -c | sed "s/^/   $2: /"; }
  if [ "$d" != 0 ] || [ "$s" != 0 ]; then malas=$((malas+1)); r="$r"$'\n'"$p: FALLA $d choques en $n cruces ($s los recibió una persona)"; fi
  # C132 y C137: además de no chocar, el resultado. Quien reporta su ubicación queda en un solo puesto o en ninguno, y el latido se guardó.
  local caso=""; case "$1:$2:${4:-}" in cambia_sitio:latido_cubre:|se_va:latido_cubre:) caso=C132;; manda:latido:|apagar:latido:) caso=C137;; recibe:latido:|entrega:latido:|llega:latido:|relojes:latido:) caso="C16 C137";; esac
  if [ -n "$caso" ]; then
    local dobles sin=0
    dobles="$(q -c "select count(*) from (select c.i, g.guard_id from cruces.caso c join public.site_posts sp on sp.site_id in (c.s, c.s2) cross join lateral private.post_guards(sp.id) g where c.pareja = '$p' and g.counts and g.guard_id in (c.sup, c.beto) group by 1, 2 having count(*) > 1) x")"
    [ "$caso" = C132 ] || sin="$(q -c "select count(*) from cruces.caso c where c.pareja = '$p' and (not exists (select 1 from public.guard_presence g where g.guard_id = c.beto and g.last_beat_at > now() - interval '5 minutes')
        or exists (select 1 from public.guard_beats b where b.guard_id = c.beto and not b.settled))")"
    if [ "$dobles$sin" = 00 ]; then r="$r"$'\n'"$caso $p: nadie queda en dos puestos$([ "$caso" = C132 ] || echo " y los $n latidos quedan guardados y terminados"): ok"
    else malas=$((malas+1)); r="$r"$'\n'"$caso $p: en dos puestos $dobles, latidos perdidos o a medias $sin: FALLA"; fi
  fi
  # Los casos usados se apagan, para que los relojes de la pareja siguiente no los recorran.
  q -c "set session_replication_role = replica" -c "update public.sites set active = false where company_id in (select co from cruces.caso where pareja = '$p')" \
    -c "update public.shifts set cancelled = true where company_id in (select co from cruces.caso where pareja = '$p')" \
    -c "update public.guard_sites set active = false where company_id in (select co from cruces.caso where pareja = '$p')" \
    -c "update public.alerts set case_state = 'closed', resolved_at = coalesce(resolved_at, now()) where case_state <> 'closed' and company_id in (select co from cruces.caso where pareja = '$p')" >/dev/null
}
if [ -n "${SOLO:-}" ]; then
  for x in $SOLO; do IFS=: read -r a b n e <<<"$x"; pareja "$a" "$b" "${n:-$CRUCES}" "${e:-}"; done
else
  L=($PUERTAS); k=0; todas=0; lista=("" "" "" "" "" "" "" "" "" "")
  # Cada pareja de la matriz completa pasa por aquí: la mitad que no toca la cruza el otro archivo.
  pon() { if [ $((todas % 2 + 1)) = "$MITAD" ]; then lista[k % 10]+=" $1"; k=$((k+1)); fi; todas=$((todas+1)); }
  for ((a = 0; a < ${#L[@]}; a++)); do for ((b = a; b < ${#L[@]}; b++)); do
    n="$CRUCES"
    case " $SENALADAS " in *" ${L[a]}:${L[b]} "*|*" ${L[b]}:${L[a]} "*) [ "$n" -lt 40 ] && n=40;; esac
    pon "${L[a]}:${L[b]}:$n"
  done; done
  for a in $ESTRICTAS; do for b in "${L[@]}"; do pon "$a:$b:$CRUCES:estricto"; done; done
  # Dos supervisores que se cambian de sitio en el mismo instante: cada llegada termina la cobertura del otro sitio.
  for a in $NUMERAN; do pon "$a:40:numera"; done
  for a in $DEL_NUMERO; do pon "$a"; done
  pon "cambia_sitio:cruza:40"
  [ -n "${SOLO_REPARTO:-}" ] && { printf '%s\n' ${lista[*]}; exit 0; }
  ADM="${DB%/*}/postgres"; pids=()
  for j in 0 1 2 3 4 5 6 7 8 9; do
    psql "$ADM" -qAt -v ON_ERROR_STOP=1 -c "drop database if exists cruces_$j with (force)" -c "create database cruces_$j template \"${DB##*/}\"" >/dev/null 2>&1 || { echo "INFORME: FALLA no se pudo copiar la base"; exit 1; }
  done
  for j in 0 1 2 3 4 5 6 7 8 9; do YA_PREPARADA=1 SOLO="${lista[j]}" bash "$0" "${DB%/*}/cruces_$j" > "$TMP/parte$j" 2>&1 & pids+=($!); done
  wait "${pids[@]}"
  for j in 0 1 2 3 4 5 6 7 8 9; do
    psql "$ADM" -qAt -c "drop database if exists cruces_$j with (force)" >/dev/null 2>&1
    r="$r$(grep -E ": FALLA|^C[12][0-9]+ |^-- |^   " "$TMP/parte$j" | sed '1s/^/\n/')"
    read -r h c m <<<"$(sed -n 's/^HECHAS //p' "$TMP/parte$j")"
    # Una parte que no llegó a su final cuenta como falla: nunca un verde por parejas que no se cruzaron.
    [ -n "${m:-}" ] || { r="$r"$'\n'"parte $j: FALLA no terminó"; h=0; c=0; m=1; }
    hechas=$((hechas+h)); cruces_total=$((cruces_total+c)); malas=$((malas+m))
  done
  [ "$hechas" = "$k" ] || { r="$r"$'\n'"FALLA se cruzaron $hechas parejas de $k"; malas=$((malas+1)); }
fi
# Orden fijo, sin azar: otra conexión tiene el candado del sitio; una puerta llega primero y se queda esperando, y 0,3 s
# después llega la otra. Así falla siempre (no una de cada tantas) si las dos piden los candados en orden contrario.
puerta() { { echo "set deadlock_timeout = '100ms'; begin; select cruces.soy(cruces.quien(c, '$2')) from cruces.caso c where pareja = '$1' and i = $3;"
  echo "set local role authenticated; select cruces.hace(c, '$2') from cruces.caso c where pareja = '$1' and i = $3; commit;"; } | psql "$DB" -qAt 2>&1 | grep -E "ERROR"; }
fijo() {  # primera, segunda
  local p="fijo:$1:$2" antes desp d i
  # La matriz ya usó esa pareja: sus casos se apartan con otro nombre antes de montar los de aquí.
  q -c "update cruces.caso set pareja = 'ya:' || pareja where pareja = '$1:$2'" -c "select cruces.montar('$1:$2', 3)" -c "update cruces.caso set pareja = '$p' where pareja = '$1:$2'" >/dev/null || { r="$r"$'\n'"$p: FALLA no se pudo montar"; malas=$((malas+1)); return; }
  antes="$(choques)"
  for i in 1 2 3; do
    { psql "$DB" -qAt -c "begin; select private.cover_lock(s) from cruces.caso where pareja = '$p' and i = $i; select pg_sleep(1.2); commit;" >/dev/null &
      sleep 0.3; puerta "$p" "$1" "$i" & sleep 0.3; puerta "$p" "$2" "$i" & wait; } > "$TMP/f$i" 2>&1 &
  done; wait
  sleep 0.1; desp="$(choques)"; d=$((desp - antes))
  if [ "$d" = 0 ] && ! grep -qE "deadlock|permission denied" "$TMP"/f[123]; then r="$r"$'\n'"orden fijo, primero $1 y después $2 (3 cruces): ok"
  else malas=$((malas+1)); r="$r"$'\n'"orden fijo, primero $1 y después $2: FALLA $d choques en 3 cruces"; fi
}
if [ -z "${SOLO:-}" ] || [ -n "${FIJO:-}" ]; then fijo ficha apagar; fijo apagar ficha; fi
[ -n "${SOLO:-}" ] || r="$r"$'\n'"mitad $MITAD de 2: $k de las $todas parejas de la matriz"
echo "INFORME:$r"
[ -n "${YA_PREPARADA:-}" ] && echo "HECHAS $hechas $cruces_total $malas"
[ "$malas" = 0 ] && echo "$hechas parejas de puertas a la vez, $cruces_total cruces, ningún choque de candados: ok" || echo "$malas de $hechas parejas chocan: FALLA"
