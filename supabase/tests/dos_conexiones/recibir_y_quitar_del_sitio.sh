#!/usr/bin/env bash
# Prueba con DOS CONEXIONES A LA VEZ del candado "con un puesto en la mano no se le quita el sitio ni se apaga el sitio"
# (docs/alertas-y-panico.md, N1 y N2; turnos R20; falla 2 de la revisión independiente del PR 225).
# El guarda toca "Recibir" en el mismo instante en que el administrador lo quita del sitio o apaga el sitio. Antes se
# aceptaban los dos toques y quedaba el guarda en un puesto de un sitio al que ya no estaba asignado (o apagado).
# Ahora los dos toman el mismo candado (las filas de los puestos del sitio) antes de mirar: el segundo espera al primero
# y ve lo que dejó. Nunca queda el guarda fantasma: o se acepta uno solo, o entra porque su turno le abre el sitio (V3).
# También (W1 a W6): el "Llegué" de quien fue a cubrir, a la vez que lo quitan del sitio o apagan el sitio.
# Uso: recibir_y_quitar_del_sitio.sh <url de la base de pruebas>   (la llama supabase/tests/replica/correr_todo.sh al final).
# Escribe datos de verdad: SOLO en la réplica local de pruebas, nunca en staging ni en la base real.
set -u
DB="${1:?falta la url de la base}"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
q() { psql "$DB" -qAt -v ON_ERROR_STOP=1 "$@" 2>&1; }
r=""; t() { if [ "$2" = "1" ]; then r="$r"$'\n'"$1: ok"; else r="$r"$'\n'"$1: FALLA"; fi; }

CO="$(q -c "select gen_random_uuid()")"
ADM="$(q -c "select gen_random_uuid()")"
persona() {  # id, rol, nombre
  q -c "insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
        values ('$1', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', '$1@prueba.invalid', '', now(), now(), now(), '{}', '{}')" \
    -c "insert into public.profiles (id, company_id, role, full_name, username, email)
        values ('$1', '$CO', '$2', '$3', case when '$2' = 'guard' then 'ry' || left(replace('$1', '-', ''), 12) end,
                case when '$2' <> 'guard' then '$1@prueba.invalid' end)" >/dev/null
}
q -c "insert into public.companies (id, name) values ('$CO', 'Empresa Recibir Y Quitar')" >/dev/null
persona "$ADM" company_admin "Admin Vez"

# Un sitio nuevo con Garita y un guarda asignado que todavía no recibe. Deja S, GARITA y G.
sitio() {
  S="$(q -c "select gen_random_uuid()")"; GARITA="$(q -c "select gen_random_uuid()")"; G="$(q -c "select gen_random_uuid()")"
  persona "$G" guard "Beto"
  q -c "insert into public.sites (id, company_id, name, lat, lng, radius_m) values ('$S', '$CO', 'Portal ' || left('$S', 4), 14.6, -90.5, 100)" \
    -c "insert into public.site_posts (id, company_id, site_id, name, guards_required) values ('$GARITA', '$CO', '$S', 'Garita', 1)" \
    -c "insert into public.guard_sites (guard_id, site_id, company_id) values ('$G', '$S', '$CO')" >/dev/null
  # Entra quien tiene turno: Beto tiene el suyo en Garita.
  q -c "insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values ('$CO', '$S', '$GARITA', '$G', now() - interval '10 minutes', now() + interval '8 hours')" >/dev/null
}
# Una acción como una persona, en su propia conexión: la hace, espera $3 segundos sin confirmar y confirma.
# Imprime "ok" o el mensaje del rechazo.
como() {  # quién, orden, espera
  psql "$DB" -qAt 2>&1 <<SQL | grep -E "^ok$|ERROR" | head -1
    begin;
    select set_config('request.jwt.claims', json_build_object('sub', '$1', 'role', 'authenticated')::text, true);
    set local role authenticated;
    set local lock_timeout = '15s';
    $2
    select pg_sleep($3);
    commit;
    select 'ok';
SQL
}
recibir() { echo "select public.record_handover(gen_random_uuid(), '$GARITA', 'reception', '[]'::jsonb) is not null;"; }
quitar() { echo "select public.set_site_guards('$S', '[]'::jsonb) is not null;"; }
apagar() { echo "update public.sites set active = false where id = '$S';"; }
# ¿Quedó el guarda contando en Garita sin la asignación activa o con el sitio apagado?
fantasma() {
  q -c "select count(*) from private.post_guards('$GARITA') g
         where g.guard_id = '$G'
           and not coalesce((select gs.active and s.active from public.guard_sites gs join public.sites s on s.id = gs.site_id
                              where gs.guard_id = '$G' and gs.site_id = '$S'), false)"
}

# $1 = quién toca primero (recibir | admin), $2 = qué hace el administrador (quitar | apagar)
carrera() {
  sitio
  local primero segundo qp qs
  if [ "$1" = "recibir" ]; then primero="$(recibir)"; qp="$G"; segundo="$($2)"; qs="$ADM"
  else primero="$($2)"; qp="$ADM"; segundo="$(recibir)"; qs="$G"; fi
  como "$qp" "$primero" 2 > "$TMP/a" &
  sleep 0.7
  como "$qs" "$segundo" 0 > "$TMP/b"
  wait
  local a b f
  # A quien tiene turno en un sitio que no es de los suyos se lo abre el reloj de cada minuto (private.temp_assign_tick).
  [ "$1$2" = adminquitar ] && q -c "select private.temp_assign_tick()" >/dev/null
  a="$(cat "$TMP/a")"; b="$(cat "$TMP/b")"; f="$(fantasma)"
  # El primero entra; el segundo esperó, vio lo que dejó el primero y se rechazó con un mensaje que se entiende.
  local bien=0
  if [ "$a" = "ok" ] && [ "$f" = "0" ]; then
    if [ "$1" = "recibir" ]; then echo "$b" | grep -q "Beto está en Garita" && bien=1
    # Su turno le abre el sitio: quitarlo de la lista no se lo cancela. Lo que importa es que no quede adentro sin asignación.
    elif [ "$2" = quitar ]; then [ "$b" = ok ] && bien=1
    else echo "$b" | grep -qE "El sitio .+ fue desactivado\. Llame a su supervisor para recibir nuevas instrucciones\." && bien=1; fi
  fi
  t "$3 [primero: $a | segundo: $(echo "$b" | cut -c1-110) | fantasmas: $f]" "$bien"
}

carrera recibir quitar "V1 recibe el puesto y, a la vez, lo quitan del sitio: entra la recepción y el quitar se rechaza"
carrera recibir apagar "V2 recibe el puesto y, a la vez, apagan el sitio: entra la recepción y el apagado se rechaza"
carrera admin quitar "V3 lo quitan del sitio y, a la vez, recibe el puesto: su turno sigue cargado, así que entra y el sitio le queda abierto"
carrera admin apagar "V4 apagan el sitio y, a la vez, recibe el puesto: entra el apagado y la recepción se rechaza"

# ── "Llegué" de quien fue a cubrir, a la vez que lo quitan del sitio o apagan el sitio (revisión del PR 225, 3.ª vuelta) ──
# Quitar o apagar termina la ida de quien va en camino (private.cover_end_without_site) y los dos toques toman el mismo
# candado (private.cover_lock): o llegó antes (y entonces no se le puede quitar el sitio ni apagarlo) o llegó después y
# lee "Usted no está cubriendo este turno". Nunca queda contando en un puesto de un sitio que no es suyo o está apagado.
SUP="$(q -c "select gen_random_uuid()")"
persona "$SUP" supervisor "Sahir"
# El guarda enviado es de otro sitio: aquí tiene el permiso temporal que da el inicio estricto (hasta que el PR 224 lo dé siempre).
q -c "insert into public.company_shift_rules (company_id, strict_start, strict_end) values ('$CO', true, true) on conflict (company_id) do update set strict_start = true" >/dev/null
# Un sitio nuevo con Garita, el turno de un guarda que no llegó y alguien en camino a cubrirlo ($1 = guard | sup). Deja S, GARITA, SH y W.
cubre() {
  S="$(q -c "select gen_random_uuid()")"; GARITA="$(q -c "select gen_random_uuid()")"; SH="$(q -c "select gen_random_uuid()")"
  local titular; titular="$(q -c "select gen_random_uuid()")"; persona "$titular" guard "Titular"
  if [ "$1" = "guard" ]; then W="$(q -c "select gen_random_uuid()")"; persona "$W" guard "Beto"; else W="$SUP"; fi
  q -c "insert into public.sites (id, company_id, name, lat, lng, radius_m) values ('$S', '$CO', 'Portal ' || left('$S', 4), 14.6, -90.5, 100)" \
    -c "insert into public.site_posts (id, company_id, site_id, name, guards_required) values ('$GARITA', '$CO', '$S', 'Garita', 1)" \
    -c "insert into public.supervisor_sites (supervisor_id, site_id, company_id) values ('$SUP', '$S', '$CO')" \
    -c "insert into public.guard_sites (guard_id, site_id, company_id) values ('$titular', '$S', '$CO')" \
    -c "insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at) values ('$SH', '$CO', '$S', '$GARITA', '$titular', now() - interval '1 hour', now() + interval '7 hours')" \
    -c "insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail, kind) values ('$CO', '$S', '$GARITA', '$titular', 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'prueba', 'puesto_sin_guarda')" >/dev/null
  TIT="$titular"
  como "$SUP" "select public.shift_cover('$SH', '$W', null, 'voy', now() + interval '10 minutes') is null;" 0 >/dev/null
}
llegar() { echo "select public.shift_cover_arrive('$SH', 14.6, -90.5) is not null;"; }
quitar_a_quien_cubre() { echo "select public.set_site_guards('$S', '[{\"guard_id\": \"$TIT\", \"post_id\": null}]'::jsonb) is not null;"; }
# ¿Quedó contando en Garita sin asignación activa (si es guarda) o con el sitio apagado?
fantasma_que_cubre() {
  q -c "select count(*) from private.post_guards('$GARITA') g
         where g.guard_id = '$W'
           and (not (select s.active from public.sites s where s.id = '$S')
                or (select p.role = 'guard' from public.profiles p where p.id = '$W')
                   and not exists (select 1 from public.guard_sites gs where gs.guard_id = '$W' and gs.site_id = '$S' and gs.active))"
}
# $1 = quién cubre (guard | sup), $2 = quién toca primero (llegar | admin), $3 = qué hace el administrador
carrera_cubre() {
  cubre "$1"
  local primero segundo qp qs
  if [ "$2" = "llegar" ]; then primero="$(llegar)"; qp="$W"; segundo="$($3)"; qs="$ADM"
  else primero="$($3)"; qp="$ADM"; segundo="$(llegar)"; qs="$W"; fi
  como "$qp" "$primero" 2 > "$TMP/a" &
  sleep 0.7
  como "$qs" "$segundo" 0 > "$TMP/b"
  wait
  local a b f
  a="$(cat "$TMP/a")"; b="$(cat "$TMP/b")"; f="$(fantasma_que_cubre)"
  local bien=0
  if [ "$a" = "ok" ] && [ "$f" = "0" ]; then
    if [ "$2" = "llegar" ]; then echo "$b" | grep -Eq "llegó a cubrir Garita|está cubriendo Garita" && bien=1
    else echo "$b" | grep -q "Usted no está cubriendo este turno" && bien=1; fi
  fi
  t "$4 [primero: $a | segundo: $(echo "$b" | cut -c1-110) | fantasmas: $f]" "$bien"
}
carrera_cubre guard llegar quitar_a_quien_cubre "W1 el guarda enviado toca Llegué y, a la vez, lo quitan del sitio: entra la llegada y el quitar se rechaza"
carrera_cubre guard llegar apagar "W2 el guarda enviado toca Llegué y, a la vez, apagan el sitio: entra la llegada y el apagado se rechaza"
carrera_cubre guard admin quitar_a_quien_cubre "W3 lo quitan del sitio y, a la vez, toca Llegué: entra el quitar y la llegada no se marca"
carrera_cubre guard admin apagar "W4 apagan el sitio y, a la vez, el guarda enviado toca Llegué: entra el apagado y la llegada no se marca"
carrera_cubre sup llegar apagar "W5 el supervisor toca Llegué y, a la vez, apagan el sitio: entra la llegada y el apagado se rechaza"
carrera_cubre sup admin apagar "W6 apagan el sitio y, a la vez, el supervisor toca Llegué: entra el apagado y la llegada no se marca"

q -c "update public.company_shift_rules set strict_start = false where company_id = '$CO'" >/dev/null  # lo demás, apagado como Seguridad Guatemala

# ── Mandar a cubrir a la vez que guardan los guardas del sitio o lo apagan (revisión del PR 225, 4.ª vuelta) ──
# X1 y X2: guardar los guardas tomaba la fila de la asignación y después el candado del sitio; mandar a cubrir, al revés:
# se esperaban entre sí y al administrador le salía "deadlock detected". Ahora los dos toman primero el sitio.
# X3 y X4: mandar a cubrir miraba si el sitio estaba encendido antes de esperar el candado y no volvía a mirar: la
# persona quedaba en camino a un sitio apagado. Ahora vuelve a mirar con el candado en la mano.
# Muchos cruces casi simultáneos: el choque dependía del instante exacto.
CRUCES="${CRUCES:-40}"
# Un sitio con Garita sin guarda (alerta abierta), Viejo y Beto asignados y un supervisor nuevo (sin otra cobertura a
# esa hora). Deja S, GARITA, VIEJO, BETO y SUPL.
libre() {
  S="$(q -c "select gen_random_uuid()")"; GARITA="$(q -c "select gen_random_uuid()")"
  VIEJO="$(q -c "select gen_random_uuid()")"; BETO="$(q -c "select gen_random_uuid()")"
  SUPL="$(q -c "select gen_random_uuid()")"
  persona "$VIEJO" guard "Viejo"; persona "$BETO" guard "Beto"; persona "$SUPL" supervisor "Sahir"
  q -c "insert into public.sites (id, company_id, name, lat, lng, radius_m) values ('$S', '$CO', 'Portal ' || left('$S', 4), 14.6, -90.5, 100)" \
    -c "insert into public.site_posts (id, company_id, site_id, name, guards_required) values ('$GARITA', '$CO', '$S', 'Garita', 1)" \
    -c "insert into public.supervisor_sites (supervisor_id, site_id, company_id) values ('$SUPL', '$S', '$CO')" \
    -c "insert into public.guard_sites (guard_id, site_id, company_id) values ('$VIEJO', '$S', '$CO'), ('$BETO', '$S', '$CO')" \
    -c "insert into public.alerts (company_id, site_id, post_id, source, source_id, severity, title, detail, kind) values ('$CO', '$S', '$GARITA', 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'prueba', 'puesto_sin_guarda')" >/dev/null
}
# Una orden como esa persona, tras una espera de centésimas, en su propia conexión. Sale "ok" o el error.
ya() {  # quién, orden
  { echo "select set_config('request.jwt.claims', json_build_object('sub', '$1', 'role', 'authenticated')::text, false) \gset z_"
    echo "set role authenticated;"; echo "select pg_sleep(0.0$((RANDOM % 2))$((RANDOM % 10))) \gset z_"; echo "$2"; } \
    | psql "$DB" -qAt -v ON_ERROR_STOP=1 2>&1 | grep -E "ERROR" | head -1 | grep . || echo ok
}
manda() { echo "select public.site_cover_open('$S', '$1', now() + interval '3 hours', 'voy', now() + interval '10 minutes', '$GARITA') \gset z_"; }
deja() { echo "select public.set_site_guards('$S', '[{\"guard_id\": \"$1\", \"post_id\": null}]'::jsonb) \gset z_"; }
# ¿Alguien va en camino o cubre en un sitio apagado?
en_apagado() { q -c "select count(*) from public.shift_events ev join public.sites s on s.id = ev.site_id where ev.site_id = '$S' and ev.event = 'covered' and private.cover_open(ev.id) and not s.active"; }
cruces() {  # nombre, orden del administrador (función y argumento), a quién mandan (BETO | SUP), qué se mira
  local tec=0 mal=0 raro="" i a b w
  for i in $(seq "$CRUCES"); do
    libre
    if [ "$4" = "SUP" ]; then w="$SUPL"; else w="$BETO"; fi
    case "$2" in deja_a_viejo) a="$(deja "$VIEJO")";; deja_a_beto) a="$(deja "$BETO")";; apagar) a="$(apagar)";; esac
    ya "$ADM" "$a" > "$TMP/a" & ya "$SUPL" "$(manda "$w")" > "$TMP/b"; wait
    a="$(cat "$TMP/a")"; b="$(cat "$TMP/b")"
    if echo "$a$b" | grep -q "deadlock"; then tec=$((tec + 1)); fi
    if [ "$a" != "ok" ]; then mal=$((mal + 1)); raro="[$(echo "$a" | cut -c1-80)]"; fi
    if [ "$3" = "apagado" ]; then
      [ "$(en_apagado)" = "0" ] || { mal=$((mal + 1)); raro="[quedó en camino a un sitio apagado]"; }
      [ "$b" = "ok" ] || echo "$b" | grep -Eq "sitio está apagado|no autorizado" || { mal=$((mal + 1)); raro="[$(echo "$b" | cut -c1-80)]"; }
    else
      [ "$b" = "ok" ] || { mal=$((mal + 1)); raro="[$(echo "$b" | cut -c1-80)]"; }
    fi
  done
  t "$1 [errores técnicos: $tec | cruces mal: $mal] $raro" "$([ "$tec" = 0 ] && [ "$mal" = 0 ] && echo 1)"
}
cruces "X1 $CRUCES veces quitan a Beto del sitio a la vez que lo mandan a cubrir Garita: los dos toques entran, sin error técnico" deja_a_viejo quitar BETO
cruces "X2 $CRUCES veces quitan a Viejo del sitio a la vez que mandan a Beto a cubrir Garita: los dos toques entran, sin error técnico" deja_a_beto quitar BETO
cruces "X3 $CRUCES veces apagan el sitio a la vez que mandan a Beto a cubrir Garita: nunca queda en camino a un sitio apagado" apagar apagado BETO
cruces "X4 $CRUCES veces apagan el sitio a la vez que el supervisor dice que va a cubrir Garita: nunca queda en camino a un sitio apagado" apagar apagado SUP

echo "INFORME:$r"
