-- Una sola escalera para todas las alertas: a quién le suena, cuándo sube y qué la calla (docs/disenos/una-alerta-no-se-calla-gratis.md).
-- Los números C1 a C98 son los de ese diseño. Lo del puesto vacío, de quien va en camino y de la causa que termina está en sus archivos.
-- Se corre desde la raíz del repositorio, sobre una copia de la réplica. Se deshace sola (INFORME). Esperado: todo "ok".
-- El sitio de prueba y las órdenes son los de hecho_antes_y_despues.sql: se leen de ahí, no se copian.
\set ON_ERROR_STOP on
\o /dev/null
begin;
\set sitio `sed -n '/^-- >>> SITIO DE PRUEBA/,/^-- <<< SITIO DE PRUEBA/p' supabase/tests/hecho_antes_y_despues.sql`
:sitio

\ir dos_conexiones/comun/turnos.sql
-- >>> ÓRDENES DE ALERTAS (las usan también los demás archivos escalera_*.sql)
create function pg_temp.t(r text, nombre text, cond boolean, sale text default null) returns text language sql as $f$
  select r || E'\n' || nombre || case when not coalesce(cond, false) and sale is not null then ' [' || sale || ']' else '' end || ': '
         || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
-- Nace una alerta. Contesta su código.
create function pg_temp.nace(p_kind text, p_color text, p_sitio text default 'garita-sitio', p_guarda text default null, p_puesto text default null,
                             p_fuente text default 'other', p_turno uuid default null) returns uuid language sql as $f$
  select (private.alert_open(p_kind => p_kind, p_company_id => prueba.u('empresa'), p_source => p_fuente, p_source_id => gen_random_uuid(), p_severity => p_color,
    p_title => coalesce((select split_part(k.title, ' (', 1) from private.alert_kinds k where k.kind = p_kind), 'Prueba'), p_detail => 'Detalle de la prueba',
    p_site_id => prueba.u(p_sitio), p_post_id => prueba.u(p_puesto), p_guard_id => prueba.u(p_guarda), p_shift_id => p_turno)).id $f$;
-- A quiénes les sonó desde la última vez que se preguntó, sin repetir. Los avisos que no son la alerta sonando no cuentan.
create table prueba.oidos (id uuid primary key) with (autovacuum_enabled = false);
create function pg_temp.suena(p uuid default null) returns text language plpgsql as $f$
declare v text;
begin
  select string_agg(distinct n.nombre, ' ' order by n.nombre) into v from public.push_outbox o join prueba.nombres n on n.id = o.user_id
   where o.kind = 'alert' and o.data ? 'ring' and (p is null or o.data ->> 'alert_id' = p::text) and not exists (select 1 from prueba.oidos x where x.id = o.id);
  insert into prueba.oidos select o.id from public.push_outbox o where p is null or o.data ->> 'alert_id' = p::text on conflict do nothing;
  return coalesce(v, 'nadie');
end $f$;
-- Pasan los minutos de uno en uno, con el reloj en cada uno. Dice en qué minuto le sonó a cada quien por primera vez en ese rato.
create function pg_temp.corre(p uuid, p_min int, p_desde int default 0) returns text language plpgsql as $f$
declare v text; o jsonb := '{}'; n text; i int;
begin
  for i in (case when p_desde = 0 then 0 else 1 end)..p_min loop
    if i > 0 then perform prueba.pasa(1); perform private.alert_ladder_tick(); end if;
    v := pg_temp.suena(p);
    if v <> 'nadie' then
      foreach n in array string_to_array(v, ' ') loop if not o ? n then o := o || jsonb_build_object(n, p_desde + i); end if; end loop;
    end if;
  end loop;
  select string_agg(q.m || ' ' || q.quien, ' · ' order by q.m) into v
    from (select value::int as m, string_agg(key, ' ' order by key) as quien from jsonb_each_text(o) group by value::int) q;
  return coalesce(v, 'nadie');
end $f$;
create function pg_temp.dijo() returns text language sql stable as $f$ select contesta from prueba.pasos order by n desc limit 1 $f$;
create function pg_temp.haz(p text) returns text language plpgsql as $f$ begin perform prueba.haz(p); return pg_temp.dijo(); end $f$;
create function pg_temp.al(p uuid) returns public.alerts language sql stable as $f$ select a from public.alerts a where a.id = p $f$;
create function pg_temp.voy(quien text, a uuid, p_min int default null, nota text default null) returns text language sql as $f$
  select pg_temp.haz(format('%s: select public.alert_respond(%L, ''on_way'', %L, %s)', quien, a, nota, coalesce('now() + interval ''' || p_min || ' minutes''', 'null'))) $f$;
create function pg_temp.toca(quien text, a uuid, que text, nota text default null, p_min int default null) returns text language sql as $f$
  select pg_temp.haz(format('%s: select public.alert_respond(%L, %L, %L, %s)', quien, a, que, nota, coalesce('now() + interval ''' || p_min || ' minutes''', 'null'))) $f$;
create function pg_temp.sin_oido(variadic p text[]) returns void language sql as $f$
  delete from public.device_tokens d where d.user_id in (select prueba.u(x) from unnest(p) x) $f$;
create function pg_temp.con_oido(p text) returns void language sql as $f$
  insert into public.device_tokens (user_id, company_id, token, session_id) values (prueba.u(p), prueba.u('empresa'), 'otra-' || p, prueba.u(p)) $f$;
create function pg_temp.historia(a uuid, p text) returns boolean language sql stable as $f$
  select exists (select 1 from public.alert_messages m where m.alert_id = a and m.body like p) $f$;

-- Lo del puesto vacío y de quien va a cubrirlo. El primer guarda entrega la Garita y nadie más la tiene.
create function pg_temp.entrega(quien text default 'g1', puesto text default 'garita') returns text language sql as $f$
  select pg_temp.haz(quien || ': ' || prueba.recibe(puesto, 'entrega-' || quien || (select count(*) from prueba.nombres), 'delivery')) $f$;
-- Recibe un puesto. Quien manda le da antes el turno (dos_conexiones/comun/turnos.sql): sin turno nadie recibe.
create function pg_temp.recibe(quien text, puesto text default 'garita') returns text language sql as $f$
  select pg_temp.dale_turno(prueba.u(quien), prueba.u(puesto));
  select pg_temp.haz(quien || ': ' || prueba.recibe(puesto, 'recibe-' || quien || (select count(*) from prueba.nombres))) $f$;
-- El turno que alguien va a cubrir, y mandar a alguien (o cambiarlo) para dentro de tantos minutos.
create function pg_temp.ida(p_puesto text default 'garita') returns uuid language sql stable as $f$
  select e.shift_id from public.shift_events e where e.event = 'covered' and private.shift_post(e.shift_id) = prueba.u(p_puesto) order by e.created_at desc, e.id desc limit 1 $f$;
create function pg_temp.manda(quien text, a_quien text, p_min int, nota text default 'Lo mando yo', p_puesto text default 'garita') returns text language sql as $f$
  select pg_temp.haz(case when not exists (select 1 from public.shifts h where h.id = pg_temp.ida(p_puesto) and not h.cancelled)
    then format('%s: select public.site_cover_open(p_site => prueba.u(%L), p_covered_by => prueba.u(%L), p_until => now() + interval ''10 hours'', p_note => %L, p_post => prueba.u(%L), p_eta => now() + interval ''%s minutes'')',
                quien, p_puesto || '-sitio', a_quien, nota, p_puesto, p_min)
    else format('%s: select public.shift_cover(%L, prueba.u(%L), null, %L, now() + interval ''%s minutes'', true)', quien, pg_temp.ida(p_puesto), a_quien, nota, p_min) end) $f$;
create function pg_temp.atrasa(quien text, p_min int, nota text default 'Hay tráfico') returns text language sql as $f$
  select pg_temp.haz(format('%s: select public.cover_delay(gen_random_uuid(), %L, now() + interval ''%s minutes'', %L)', quien, pg_temp.ida(), p_min, nota)) $f$;
create function pg_temp.no_puede(quien text) returns text language sql as $f$
  select pg_temp.haz(format('%s: select public.cover_cant_arrive(%L, ''averia'')', quien, pg_temp.ida())) $f$;
create function pg_temp.llega(quien text) returns text language sql as $f$
  select pg_temp.haz(format('%s: select public.shift_cover_arrive(%L, 14.6, -90.5)', quien, pg_temp.ida())) $f$;
create function pg_temp.cierra(quien text, a uuid) returns text language sql as $f$
  select pg_temp.haz(format('%s: select public.case_close(%L, ''justified'', null, ''Ya lo vi'')', quien, a)) $f$;
create function pg_temp.reabre(a uuid) returns text language sql as $f$
  select pg_temp.haz(format('adm: select public.case_reopen(%L, ''Falta revisar'')', a)) $f$;
-- La alerta más nueva del puesto, y la del puesto que sigue abierta.
create function pg_temp.ultima(p_puesto text default 'garita') returns public.alerts language sql stable as $f$
  select a from public.alerts a where a.post_id = prueba.u(p_puesto) and a.source <> 'panic' order by a.created_at desc, a.id limit 1 $f$;
create function pg_temp.abiertas(p_puesto text default 'garita') returns int language sql stable as $f$
  select count(*)::int from public.alerts a where a.post_id = prueba.u(p_puesto) and a.source <> 'panic' and private.relief_case_open(a) $f$;
-- Pasan los minutos con los relojes del puesto, y dice en qué minuto le sonó a cada quien por primera vez, sea de la alerta que sea.
create function pg_temp.minutos(p_min int) returns text language plpgsql as $f$
declare v text; o jsonb := '{}'; n text; i int;
begin
  for i in 0..p_min loop
    if i > 0 then
      perform prueba.pasa(1);
      update public.supervisor_activity set last_seen_at = now(); update public.guard_presence set last_beat_at = now(), happened_at = now() where inside_site;
      perform private.presence_tick(); perform private.start_tick(); perform private.relief_tick(); perform private.shift_rules_tick(); perform private.cover_arrival_tick(); perform private.alert_ladder_tick();
      set constraints all immediate; set constraints all deferred;
    end if;
    v := pg_temp.suena();
    if v <> 'nadie' then
      foreach n in array string_to_array(v, ' ') loop if not o ? n then o := o || jsonb_build_object(n, i); end if; end loop;
    end if;
  end loop;
  select string_agg(q.m || ' ' || q.quien, ' · ' order by q.m) into v
    from (select value::int as m, string_agg(key, ' ' order by key) as quien from jsonb_each_text(o) group by value::int) q;
  return coalesce(v, 'nadie');
end $f$;
-- Los avisos "Ya no vaya" que le llegaron a alguien.
create function pg_temp.ya_no(quien text) returns int language sql stable as $f$
  select count(*)::int from public.push_outbox o where o.user_id = prueba.u(quien) and o.title like '%Ya no vaya%' $f$;
-- Quien va corre su hora con "Me atraso"; los demás, volviendo a mandar a la misma persona a otra hora.
create function pg_temp.otra_hora(quien text, p_min int, va text default 'g2') returns text language sql as $f$
  select case when quien = va then pg_temp.atrasa(quien, p_min) else pg_temp.manda(quien, va, p_min, 'Me dice que se atrasa') end $f$;
-- Un solo reloj. La prueba es una transacción: now() queda quieto y el tiempo lo corre prueba.pasa, pero las funciones que miran el reloj de
-- verdad (clock_timestamp) verían pasar además lo que tarda la prueba, y en una máquina lenta un puesto se entregaría "más tarde" de lo que
-- la prueba dice. Aquí todas leen la hora de la prueba, que avanza un poquito en cada lectura para que nada empate.
create sequence prueba.tic;
create function prueba.reloj() returns timestamptz language sql volatile security definer as $f$ select now() + nextval('prueba.tic') * interval '1 microsecond' $f$;
do $$ declare f record; begin
  for f in select p.oid from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public', 'private') and p.prosrc ~ 'clock_timestamp\(\)' loop
    execute replace(pg_get_functiondef(f.oid), 'clock_timestamp()', 'prueba.reloj()');
  end loop;
end $$;
-- El puesto quedó vacío y ya sonó su alerta. Contesta su código.
create function pg_temp.vacia() returns uuid language plpgsql as $f$
begin perform pg_temp.entrega(); perform pg_temp.minutos(6); return (pg_temp.ultima()).id; end $f$;
-- Garita pide dos guardas y solo está uno: ya salió "Falta un guarda en el puesto". Después se usa pg_temp.corre, no minutos: la llave de esa
-- alerta lleva la hora, y al correr las horas shift_rules_tick la vería como otra.
create function pg_temp.de_dos() returns void language plpgsql as $f$
begin
  update public.site_posts set guards_on_duty = 2, guards_required = 2 where id = prueba.u('garita');
  perform private.shift_rules_tick(); perform prueba.pasa(11); perform private.shift_rules_tick(); perform pg_temp.suena();
end $f$;
-- "Me atraso" tocado hace unos minutos, sin señal, que entra ahora.
create function pg_temp.tarde(quien text, id text, p_min int, hace int) returns text language sql as $f$
  select pg_temp.haz(format('%s: select public.cover_delay(prueba.n(%L), %L, now() + interval ''%s minutes'', ''Hay tráfico'', now() - interval ''%s minutes'')', quien, id, pg_temp.ida(), p_min, hace)) $f$;
-- El teléfono de un guarda durante unos minutos, con un latido y los relojes en cada uno: 'dentro', 'lejos', 'sin gps' o 'callado'. Dice en
-- qué minuto le sonó a cada quien por primera vez.
create function pg_temp.lleva(p_min int, donde text, quien text default 'g1') returns text language plpgsql as $f$
declare v text; o jsonb := '{}'; n text; i int;
begin
  for i in 1..p_min loop
    perform prueba.pasa(1); update public.supervisor_activity set last_seen_at = now();
    if donde <> 'callado' then
      perform prueba.haz(quien || ': ' || prueba.late('late-' || quien || (select count(*) from prueba.nombres), donde, 'tel-' || quien));
      if pg_temp.dijo() ~ 'ERROR' then raise exception 'latido: %', pg_temp.dijo(); end if;
    end if;
    -- La llave de una alerta de presencia lleva la hora en segundos, y aquí now() no avanza: sin esto la nueva choca con la ya cerrada o reportada.
    update public.alerts set source_id = gen_random_uuid() where source = 'presence' and (case_state = 'closed' or resolved_at is not null);
    perform private.presence_tick(); perform private.relief_tick(); perform private.alert_ladder_tick();
    set constraints all immediate; set constraints all deferred;
    v := pg_temp.suena();
    if v <> 'nadie' then
      foreach n in array string_to_array(v, ' ') loop if not o ? n then o := o || jsonb_build_object(n, i); end if; end loop;
    end if;
  end loop;
  select string_agg(q.m || ' ' || q.quien, ' · ' order by q.m) into v
    from (select value::int as m, string_agg(key, ' ' order by key) as quien from jsonb_each_text(o) group by value::int) q;
  return coalesce(v, 'nadie');
end $f$;
-- La alerta más nueva de un guarda, de ese hecho o de cualquiera.
create function pg_temp.del(p_kind text, quien text default 'g1') returns public.alerts language sql stable as $f$
  select a from public.alerts a where a.guard_id = prueba.u(quien) and (p_kind is null or a.kind = p_kind) order by a.created_at desc, a.id limit 1 $f$;
-- Un dato de la tarjeta de una alerta, como lo lee esa persona; y quién va a Garita, como lo ve al mandar a alguien.
create function pg_temp.tarjeta(quien text, a uuid, dato text) returns text language sql as $f$
  select pg_temp.haz(format('%s: select x.alert_card ->> %L as v from (select public.alert_card(z) from public.alerts z where z.id = %L) x', quien, dato, a))::jsonb -> 0 ->> 'v' $f$;
create function pg_temp.va(quien text) returns jsonb language sql as $f$
  select pg_temp.haz(format('%s: select p -> ''on_way'' as v from jsonb_array_elements(public.site_cover_options(prueba.u(''garita-sitio'')) -> ''posts'') p where p ->> ''name'' = ''Garita''', quien))::jsonb -> 0 -> 'v' $f$;
-- <<< ÓRDENES DE ALERTAS

-- Lo que la migración hace una sola vez al publicar: se lee de ella, no se copia.
\set al_publicar `cat supabase/migrations/*una_alerta_no_se_calla*.sql | sed -n '/^create function private.alert_settled/,/^\$\$;/p; /^create function private.alert_old_settle/,/^end \$\$;/p; /^create function pg_temp.sitios_con_su_tiempo/,/^end \$\$;/p; /^create function pg_temp.abiertas_en_su_paso/,/^end \$\$;/p' | sed 's/^create function private/create or replace function private/'`
:al_publicar

do $$
declare
  r text := ''; a uuid; b uuid; x public.alerts; y public.alerts; q text; v text; w text; n int; i int; j jsonb;
begin
  perform prueba.mundo();

  -- ══ 1. Los pasos ══

  begin
    select md5(string_agg(md5(p.prosrc), '' order by p.oid)) into v from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public', 'private');
    insert into public.alert_rules (kind, label, seen_by, alarm, enabled, level, can_disable, sort) values ('zz_inventado', 'Tipo inventado', '{supervisor,monitoreo,admin}', true, true, 'red', true, 50);
    insert into private.alert_kinds (kind, rule, title, problem_of) values ('zz_inventado', 'zz_inventado', 'Hecho inventado', 'alerta');
    a := pg_temp.nace('zz_inventado', 'red');
    w := pg_temp.corre(a, 19);
    r := pg_temp.t(r, 'C1 un tipo inventado, con sus dos filas y sin pasos: supervisor, a los 8 monitoreo y a los 18 administración', w = '0 sup sup2 · 8 mon · 18 adm', w);
    a := pg_temp.nace('zz_inventado', 'red'); perform pg_temp.suena();
    w := pg_temp.voy('sup', a, 10); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C1 ... se calla con nombre y hora', x.attend_name = 'Supervisor Uno' and x.attend_eta = now() + interval '10 minutes' and pg_temp.corre(a, 9) = 'nadie', w);
    w := pg_temp.corre(a, 1);
    r := pg_temp.t(r, 'C1 ... y si no cumple vuelve a sonar', w = '0 nadie' or w = '1 mon sup sup2', w);
    select md5(string_agg(md5(p.prosrc), '' order by p.oid)) into w from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public', 'private');
    r := pg_temp.t(r, 'C1 ... y ninguna función de la base cambió', v = w);
    insert into public.alert_alarm_steps (kind, step, audience, minutes) values ('zz_inventado', 1, 'supervisor', 3), ('zz_inventado', 2, 'monitoreo', 4), ('zz_inventado', 3, 'admin', null);
    a := pg_temp.nace('zz_inventado', 'red');
    w := pg_temp.corre(a, 8);
    r := pg_temp.t(r, 'C3 el tipo inventado con pasos propios usa los suyos y no los de su color', w = '0 sup sup2 · 3 mon · 7 adm', w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    perform prueba.como('adm');
    select string_agg(s.kind || ' ' || coalesce(s.first_who, '?') || case when s.changeable then ' ' || s.at_monitoreo || '/' || s.at_admin else '' end, ', ' order by s.kind collate "C") into v
      from public.site_alert_steps(prueba.u('garita-sitio')) s where not s.own or not s.changeable or s.kind in ('roja', 'naranja', 'guarda_no_responde');
    perform prueba.como(null);
    w := 'foto_no_tomada supervisor 16/36, fuera_del_puesto supervisor 16/36, guarda_no_responde supervisor 2/5, incidente supervisor 16/36, justificaciones_repetidas admin, '
      || 'llegada_por_revisar admin, naranja supervisor 16/36, no_inicio_turno supervisor 16/36, puesto_incompleto supervisor 16/36, puesto_sigue_sin_guarda supervisor 8/18, '
      || 'puesto_sin_guarda supervisor 8/18, puesto_sin_turno admin, registro_no_aceptado supervisor 16/36, relevo_no_llego supervisor 8/18, relevo_sin_entrega supervisor 16/36, '
      || 'roja supervisor 8/18, sin_monitoreo admin, sin_senales supervisor 16/36, sin_ubicacion supervisor 16/36, sitio_sin_emergencia admin, sitio_sin_guarda supervisor 8/18, '
      || 'supervisor_sin_actividad supervisor,monitoreo,admin, verificacion_inicio supervisor 16/36';
    r := pg_temp.t(r, 'C4 los pasos de cada tipo dan los minutos de la tabla del diseño', v = w, v);
    select string_agg(k.kind, ', ') into v from private.alert_kinds k left join public.alert_rules q on q.kind = k.rule
     where q.kind is null or (q.alarm and not exists (select 1 from public.alert_alarm_steps s where s.kind in (q.kind, case q.level when 'red' then 'roja' else 'naranja' end)));
    r := pg_temp.t(r, 'C4 ningún hecho queda sin fila o sin pasos', v is null, v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.nace('puesto_sin_guarda', 'red', 'porton-sitio', null, null, 'relief'); w := pg_temp.corre(a, 19);
    r := pg_temp.t(r, 'C5 una roja que nadie toma: supervisor 0, monitoreo 8, administración 18', w = '0 sup sup2 · 8 mon · 18 adm', w);
    x := pg_temp.al(a);
    r := pg_temp.t(r, 'C47 al llegar a administración está "con administración" y con número', x.step = 3 and x.case_state = 'escalated' and x.escalated_auto, x.step || ' ' || x.case_state);
    set constraints all immediate; set constraints all deferred;
    r := pg_temp.t(r, 'C47 ... el número lo recibe al guardar', (pg_temp.al(a)).case_no is not null);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.nace('ronda_incompleta', 'orange'); w := pg_temp.corre(a, 35);
    set constraints all immediate; set constraints all deferred; x := pg_temp.al(a);
    r := pg_temp.t(r, 'C6 una naranja que nadie toma: supervisor 0, monitoreo 16', w = '0 sup sup2 · 16 mon', w);
    r := pg_temp.t(r, 'C47 con el supervisor y con monitoreo no sale "con administración" ni recibe número por subir', x.step = 2 and x.case_state = 'open' and x.case_no is null, x.step || ' ' || x.case_state);
    w := pg_temp.corre(a, 2, 35);
    r := pg_temp.t(r, 'C6 ... y administración a los 36', w = '36 adm mon sup sup2', w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.nace('ubicacion_imprecisa', 'yellow'); w := pg_temp.corre(a, 40); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C7 una amarilla no suena ni sube', w = 'nadie' and x.step is null and x.case_state = 'open', w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    delete from public.supervisor_sites where site_id = prueba.u('porton-sitio');
    a := pg_temp.nace('ronda_incompleta', 'red', 'porton-sitio'); w := pg_temp.corre(a, 11);
    r := pg_temp.t(r, 'C8 sin supervisor asignado: suena a monitoreo desde el minuto 0 y a administración a los 10', w = '0 mon · 10 adm', w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    perform pg_temp.sin_oido('sup', 'sup2');
    a := pg_temp.nace('ronda_incompleta', 'red'); w := pg_temp.suena(a);
    r := pg_temp.t(r, 'C9 supervisores sin teléfono ni página abierta: suena a monitoreo desde el minuto 0', w ~ '\mmon\M' and w !~ 'adm' and (pg_temp.al(a)).step = 2, w);
    perform pg_temp.sin_oido('mon');
    a := pg_temp.nace('ronda_incompleta', 'red'); w := pg_temp.suena(a); x := pg_temp.al(a);
    set constraints all immediate; set constraints all deferred;
    r := pg_temp.t(r, 'C9 ... y si monitoreo tampoco oye, a administración', w ~ '\madm\M' and x.step = 3, w);
    r := pg_temp.t(r, 'C47 ... y nace con administración y con número', x.case_state = 'escalated' and (pg_temp.al(a)).case_no is not null, x.case_state);
    perform pg_temp.sin_oido('adm');
    a := pg_temp.nace('ronda_incompleta', 'red'); w := pg_temp.corre(a, 3); x := pg_temp.al(a);
    select count(*) into n from public.alert_messages m where m.alert_id = a and m.body like 'Nadie tiene dónde recibir esta alerta%';
    r := pg_temp.t(r, 'C10 nadie puede oír: sigue abierta y el caso lo dice una vez', w = 'nadie' and x.case_state = 'open' and x.step is null and n = 1, w || ' ' || n);
    perform pg_temp.con_oido('sup'); perform prueba.pasa(1); perform private.alert_ladder_tick(); w := pg_temp.suena(a);
    r := pg_temp.t(r, 'C10 ... y suena cuando alguien se conecta', w ~ '\msup\M' and (pg_temp.al(a)).step = 1, w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.nace('ronda_incompleta', 'red'); perform pg_temp.suena();
    perform prueba.pasa(13); perform private.alert_ladder_tick(); w := pg_temp.suena(a);
    r := pg_temp.t(r, 'C11 el reloj pasó 5 minutos tarde: sube un solo paso', w = 'mon sup sup2' and (pg_temp.al(a)).step = 2, w);
    w := pg_temp.corre(a, 5);
    r := pg_temp.t(r, 'C11 ... y administración igual oye a los 18, no a los 23', w ~ '5 adm', w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.nace('ronda_incompleta', 'red');
    perform pg_temp.sin_oido('mon', 'adm'); perform prueba.pasa(780); perform private.alert_ladder_tick(); perform pg_temp.suena();
    perform pg_temp.con_oido('mon'); perform prueba.pasa(1); perform private.alert_ladder_tick(); w := pg_temp.suena(a);
    r := pg_temp.t(r, 'C12 una roja con 13 horas abierta sigue subiendo', w ~ 'mon' and (pg_temp.al(a)).step = 2, w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ══ 2. Qué la calla ══

  begin
    foreach q in array array['ack', 'calling', 'help', 'text'] loop
      a := pg_temp.nace('ronda_incompleta', 'red'); perform pg_temp.suena();
      perform prueba.pasa(1); w := pg_temp.toca('sup', a, q, case when q = 'text' then 'Un texto' end);
      v := pg_temp.corre(a, 6);
      r := pg_temp.t(r, 'C13 "' || q || '" del supervisor calla solo su teléfono', v !~ '\msup\M' and v ~ 'sup2' and v !~ 'mon', w || ' → ' || v);
      v := pg_temp.corre(a, 1, 7);
      r := pg_temp.t(r, 'C13 ... y la alerta sube a su hora, y a él le vuelve a sonar', v = '8 mon sup sup2', v);
    end loop;
    perform prueba.pasa(1); v := pg_temp.voy('mon', a, 10); w := pg_temp.corre(a, 8, 9);
    r := pg_temp.t(r, 'C13 el "voy" de monitoreo calla solo su teléfono', w !~ 'mon' and w ~ 'sup' and (pg_temp.al(a)).attend_state is null, v || ' → ' || w);
    w := pg_temp.corre(a, 1, 17);
    r := pg_temp.t(r, 'C13 ... y a administración le suena a los 18', w = '18 adm mon sup sup2', w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.nace('sin_ubicacion', 'orange', 'garita-sitio', 'g1', null, 'presence'); perform pg_temp.suena();
    perform prueba.pasa(5); v := pg_temp.voy('sup', a, 20); w := pg_temp.corre(a, 19); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C14 "Voy en camino" con hora: no suena ni sube para nadie hasta esa hora', w = 'nadie' and x.step = 1 and x.attend_how = 'va', v || ' → ' || w);
    r := pg_temp.t(r, 'C14 ... y le dice qué pasa si no cumple', v like '%Queda a su nombre hasta las %. Si a esa hora no cumplió, vuelve a sonar y sube a monitoreo.%', v);
    w := pg_temp.corre(a, 1, 25);
    r := pg_temp.t(r, 'C15 llegó la hora y no cumplió, en el supervisor: suena a supervisor y monitoreo', w = '26 mon sup sup2' and pg_temp.historia(a, 'Supervisor Uno se hizo cargo hasta las % y la alerta sigue. Le toca a monitoreo.'), w);
    w := pg_temp.corre(a, 20);
    r := pg_temp.t(r, 'C15 ... y a administración cuando pasan los minutos de monitoreo (20 en una naranja)', w ~ '20 adm', w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.nace('ronda_incompleta', 'red'); perform pg_temp.suena();
    v := pg_temp.voy('sup', a, 5); perform pg_temp.corre(a, 5);
    w := pg_temp.corre(a, 10);
    r := pg_temp.t(r, 'C15 una roja: no cumplió y a administración le suena 10 minutos después', w ~ '10 adm', w);
    a := pg_temp.nace('ronda_incompleta', 'red'); perform pg_temp.corre(a, 8);
    v := pg_temp.voy('sup', a, 5); w := pg_temp.corre(a, 5);
    r := pg_temp.t(r, 'C16 no cumplió y la alerta ya iba con monitoreo: suena a administración de una vez', w = '5 adm mon sup sup2', v || ' → ' || w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.nace('sin_ubicacion', 'red', 'garita-sitio', 'g1', null, 'presence'); perform pg_temp.suena();
    v := pg_temp.voy('sup', a, 40);
    perform pg_temp.corre(a, 30);
    v := pg_temp.voy('sup', a, 35);
    r := pg_temp.t(r, 'C18 correr la hora sin motivo se rechaza y dice qué escribir', v like 'ERROR 22023 Escriba por qué llega más tarde.', v);
    v := pg_temp.voy('sup', a, 35, 'Tráfico'); w := pg_temp.corre(a, 34); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C18 la primera vez, con motivo: calla hasta la hora nueva, también pasados 45 minutos, y sigue en su paso', w = 'nadie' and x.step = 1 and x.attend_moved and x.attend_note = 'Tráfico', v || ' → ' || w);
    w := pg_temp.corre(a, 1);
    r := pg_temp.t(r, 'C18 ... y si no cumple, suena y sube', w = '1 mon sup sup2', w);
    a := pg_temp.nace('ronda_incompleta', 'red'); perform pg_temp.suena();
    v := pg_temp.voy('sup', a, 20); v := pg_temp.voy('sup', a, 10); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C18 adelantarla no gasta la vez', not x.attend_moved and x.attend_eta = now() + interval '10 minutes', v);
    v := pg_temp.voy('sup', a, 15, 'Tráfico'); w := pg_temp.suena(a);
    r := pg_temp.t(r, 'C18 ... y la primera más tarde se acepta callada', w = 'nadie' and (pg_temp.al(a)).attend_moved, v || ' → ' || w);
    v := pg_temp.voy('sup2', a, 25, 'Voy yo mejor'); w := pg_temp.suena(a); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C79 otra persona la corre por segunda vez en la misma alerta: suena y sube', w = 'mon sup sup2' and x.step = 2, v || ' → ' || w);
    r := pg_temp.t(r, 'C79 ... y a quien lo pidió se le dice quién decide', v like '%La hora ya se cambió una vez. Ahora decide monitoreo%', v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.nace('sin_ubicacion', 'red', 'garita-sitio', 'g1', null, 'presence'); perform pg_temp.suena();
    v := pg_temp.voy('sup', a, 5); v := pg_temp.haz(format('sup: select public.alert_arrive(%L, 14.6, -90.5)', a)); x := pg_temp.al(a);
    w := pg_temp.corre(a, 10);
    r := pg_temp.t(r, 'C21 llegó: 15 minutos para resolver, callada', x.attend_state = 'en_sitio' and w = 'nadie', v || ' → ' || w);
    v := pg_temp.voy('sup2', a, 4); v := pg_temp.haz(format('sup2: select public.alert_arrive(%L, 14.6, -90.5)', a));
    w := pg_temp.corre(a, 5, 10);
    r := pg_temp.t(r, 'C21 sigue sin resolver a los 15: vuelve a sonar y sube; que llegue otra persona no da 15 más', w ~ 'mon' and (pg_temp.al(a)).step = 2 and pg_temp.historia(a, '%llegó al sitio y a las % la alerta sigue sin resolver.%'), v || ' → ' || w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.nace('puesto_sin_guarda', 'red', 'porton-sitio', null, null, 'relief');
    v := pg_temp.voy('sup', a, 10);
    r := pg_temp.t(r, 'C22 "Voy en camino" en un puesto vacío: se rechaza y dice qué tocar', v = 'ERROR 22023 Este puesto está sin guarda. Toque "Voy a cubrir" o mande a alguien.' and (pg_temp.al(a)).attend_state is null, v);
    a := pg_temp.nace('relevo_no_llego', 'red', 'porton-sitio', 'g2', null, 'relief'); perform pg_temp.suena();
    v := pg_temp.voy('sup', a, 10); w := pg_temp.corre(a, 2); x := pg_temp.al(a);
    perform private.alert_fact(a, 'puesto_sin_guarda', 'Puesto sin guarda', 'Portón está sin guarda.');
    v := pg_temp.suena(a);
    r := pg_temp.t(r, 'C23 atendían "El relevo no llegó" y el puesto queda vacío: suena de una vez y ese "voy" ya no la calla',
      x.attend_state is not null and w = 'nadie' and v ~ 'sup' and (pg_temp.al(a)).attend_state is null and private.alert_hold(pg_temp.al(a)) is null, w || ' → ' || v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.nace('no_inicio_turno', 'orange', 'porton-sitio', 'g2', null, 'late_start'); perform pg_temp.corre(a, 6);
    perform private.alert_fact(a, 'no_inicio_turno', 'El guarda no ha iniciado su turno', null, 'red');
    w := pg_temp.suena(a); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C25 una naranja pasa a roja a los 6 minutos: suena y sigue en su paso', w = 'sup sup2' and x.step = 1, w);
    w := pg_temp.corre(a, 2, 6);
    r := pg_temp.t(r, 'C25 ... con los 8 minutos de la roja contados desde que entró en él', w = '8 mon sup sup2' or w = '8 mon', w);
    a := pg_temp.nace('no_inicio_turno', 'orange', 'porton-sitio', 'g3', null, 'late_start'); perform pg_temp.corre(a, 10);
    perform private.alert_fact(a, 'no_inicio_turno', 'El guarda no ha iniciado su turno', null, 'red'); x := pg_temp.al(a); w := pg_temp.suena(a);
    r := pg_temp.t(r, 'C25 ... y si ya se habían cumplido, sube ahí mismo', x.step = 2 and w ~ 'mon', x.step || ' ' || w);
    a := pg_temp.nace('ronda_incompleta', 'orange'); perform pg_temp.suena(); v := pg_temp.voy('sup', a, 20);
    perform private.alert_fact(a, 'ronda_incompleta', 'Ronda incompleta', null, 'red'); w := pg_temp.suena(a);
    r := pg_temp.t(r, 'C25 ... y si alguien la lleva, no suena', w = 'nadie' and (pg_temp.al(a)).attend_state is not null, w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.nace('sin_senales', 'orange', 'garita-sitio', 'g1', null, 'presence'); perform pg_temp.suena();
    v := pg_temp.toca('sup', a, 'call_no_data', 'Le recargan el saldo', 60); w := pg_temp.corre(a, 59);
    r := pg_temp.t(r, 'C26 llamada que confirma en "Sin señales", 60 minutos con comentario: calla hasta esa hora', w = 'nadie', v || ' → ' || w);
    w := pg_temp.corre(a, 1);
    r := pg_temp.t(r, 'C26 ... y después suena y sube', w ~ 'mon' and pg_temp.historia(a, 'Supervisor Uno confirmó por llamada hasta las % y la alerta sigue.%'), w);
    v := pg_temp.toca('mon', a, 'call_no_data', null, 30);
    r := pg_temp.t(r, 'C26 sin comentario se rechaza', v = 'ERROR 22023 Escriba qué le dijo el guarda y qué acordaron.', v);
    v := pg_temp.toca('mon', a, 'call_no_data', 'Más', 70);
    r := pg_temp.t(r, 'C26 con más de 60 se rechaza', v = 'ERROR 22023 Elija cuánto esperar: hasta 60 minutos.', v);
    b := pg_temp.nace('fuera_del_puesto', 'orange', 'garita-sitio', 'g1', null, 'presence');
    v := pg_temp.toca('sup', b, 'call_no_data', 'Sin internet', 10);
    r := pg_temp.t(r, 'C26 "sin internet" fuera de "Sin señales" se rechaza', v = 'ERROR 22023 El motivo "sin internet" solo vale en "Sin señales del guarda".', v);
    b := pg_temp.nace('ronda_incompleta', 'orange', 'garita-sitio', 'g1');
    v := pg_temp.toca('sup', b, 'call_ok', 'Hablé', 10);
    r := pg_temp.t(r, 'C26 en un tipo donde no aplica se rechaza', v = 'ERROR 22023 Esta alerta no se confirma por llamada.', v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ══ 3. Los minutos de un sitio ══

  begin
    v := pg_temp.haz('adm: select public.set_site_alert_steps(prueba.u(''garita-sitio''), ''roja'', 5, 6)');
    r := pg_temp.t(r, 'C28 el administrador cambia los minutos de un sitio y lee cómo queda', v like '%suena al supervisor de inmediato, a monitoreo a los 5 min y a la administración a los 11.%', v);
    a := pg_temp.nace('ronda_incompleta', 'red'); w := pg_temp.corre(a, 12);
    r := pg_temp.t(r, 'C28 ... y ahí valen', w = '0 sup sup2 · 5 mon · 11 adm', w);
    a := pg_temp.nace('ronda_incompleta', 'red', 'porton-sitio'); w := pg_temp.corre(a, 18);
    r := pg_temp.t(r, 'C28 ... y no en otro sitio de la empresa', w = '0 sup sup2 · 8 mon · 18 adm', w);
    insert into public.alert_rules (kind, label, seen_by, alarm, enabled, level, can_disable, sort) values ('zz_nuevo', 'Tipo nuevo', '{supervisor,monitoreo,admin}', true, true, 'red', true, 50);
    insert into private.alert_kinds (kind, rule, title, problem_of) values ('zz_nuevo', 'zz_nuevo', 'Hecho nuevo', 'alerta');
    a := pg_temp.nace('zz_nuevo', 'red'); w := pg_temp.corre(a, 12);
    r := pg_temp.t(r, 'C28 ... y un tipo agregado después también los usa', w = '0 sup sup2 · 5 mon · 11 adm', w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    n := (select count(*) from public.audit_log where action = 'site_alert_steps');
    v := pg_temp.haz('adm: select public.set_site_alert_steps(prueba.u(''garita-sitio''), ''roja'', 4, 10)');
    r := pg_temp.t(r, 'C29 menos de 5 se rechaza', v = 'ERROR 22023 El supervisor debe tener entre 5 y 60 minutos antes de que suba.', v);
    v := pg_temp.haz('adm: select public.set_site_alert_steps(prueba.u(''garita-sitio''), ''roja'', 8, 61)');
    r := pg_temp.t(r, 'C29 más de 60 se rechaza', v = 'ERROR 22023 Monitoreo debe tener entre 5 y 60 minutos antes de que suba.', v);
    v := pg_temp.haz('adm: select public.set_site_alert_steps(prueba.u(''garita-sitio''), ''panic'', 8, 10)');
    r := pg_temp.t(r, 'C29 los del pánico se rechazan', v like 'ERROR 22023 Los tiempos del pánico son fijos%', v);
    foreach q in array array['sup', 'mon', 'g1'] loop
      v := pg_temp.haz(q || ': select public.set_site_alert_steps(prueba.u(''garita-sitio''), ''roja'', 8, 10)');
      r := pg_temp.t(r, 'C29 ' || q || ' no puede cambiarlos', v like 'ERROR 42501%', v);
    end loop;
    insert into public.companies (id, name) values (prueba.u('otra'), 'Otra empresa');
    insert into public.sites (id, company_id, name, lat, lng, radius_m) values (prueba.u('sitio-ajeno'), prueba.u('otra'), 'Sitio ajeno', 14.6, -90.5, 100);
    v := pg_temp.haz('adm: select public.set_site_alert_steps(prueba.u(''sitio-ajeno''), ''roja'', 8, 10)');
    r := pg_temp.t(r, 'C29 el administrador de otra empresa tampoco', v like 'ERROR 42501%', v);
    v := pg_temp.haz('adm: insert into public.site_alert_timing (site_id, kind, step, minutes) values (prueba.u(''garita-sitio''), ''roja'', 1, 1) returning step');
    r := pg_temp.t(r, 'C29 escribir directo en la tabla se rechaza', v like 'ERROR%', v);
    r := pg_temp.t(r, 'C29 nada de eso quedó guardado', not exists (select 1 from public.site_alert_timing));
    v := pg_temp.haz('adm: select public.set_site_alert_steps(prueba.u(''garita-sitio''), ''roja'', 9, 12)');
    r := pg_temp.t(r, 'C29 lo aceptado queda en la bitácora, y solo eso', (select count(*) from public.audit_log where action = 'site_alert_steps') = n + 1
      and exists (select 1 from public.audit_log where action = 'site_alert_steps' and actor = prueba.u('adm') and detail like '%8/10 -> 9/12 min%'), v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  -- ══ 5. El pánico no usa esta escalera ══

  begin
    foreach q in array array['g1: select public.trigger_panic(prueba.n(''sos1''), prueba.u(''garita-sitio''), prueba.u(''garita''), 14.6, -90.5, now())',
                             'g3: select public.trigger_panic(prueba.n(''sos1''), null, null, 14.65, -90.5, now())'] loop
      begin
        v := pg_temp.haz(q);
        select * into x from public.alerts where source = 'panic';
        select count(*) into n from public.push_outbox;
        perform private.alert_ladder_tick();
        w := (select count(*) from public.push_outbox) - n || ' ' || coalesce(x.step::text, 'sin paso');
        r := pg_temp.t(r, 'C31 el pánico y el SOS sin sitio no tienen paso y el reloj de esta escalera no los toca (a quién y cuándo suenan: hecho_antes_y_despues.sql)',
                       x.id is not null and x.step is null and w = '0 sin paso', v || ' → ' || w);
        raise exception using errcode = 'P0F02';
      exception when sqlstate 'P0F02' then null; end;
    end loop;
  end;
  begin
    v := pg_temp.haz('g1: select public.trigger_panic(prueba.n(''sos1''), prueba.u(''garita-sitio''), prueba.u(''garita''), 14.6, -90.5, now())');
    v := pg_temp.haz('sup: select public.attend_panic(prueba.n(''sos1''))');
    perform prueba.pasa(5);
    v := pg_temp.haz('sup: select public.alert_arrive(a.id, 14.6, -90.5) from public.alerts a where a.source = ''panic''');
    r := pg_temp.t(r, 'C113 "Llegué al sitio" tocado en la alerta de un pánico de un sitio queda escrito en el pánico',
                   exists (select 1 from public.panic_events e where e.help_arrived_by = prueba.u('sup')), v);
    perform prueba.pasa(6);
    select count(*) into n from public.push_outbox;
    perform private.panic_help_tick(); perform private.panic_escalate_tick();
    r := pg_temp.t(r, 'C113 ... y al pasar la hora que dijo, no vuelve a sonar', (select count(*) from public.push_outbox) = n
      and exists (select 1 from public.panic_events e where e.reopen_count = 0 and e.closed_at is null and e.attended_by = prueba.u('sup')),
      (select count(*) from public.push_outbox) - n || ' avisos');
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    v := pg_temp.haz('g1: select public.trigger_panic(prueba.n(''sos1''), prueba.u(''garita-sitio''), prueba.u(''garita''), 14.6, -90.5, now())');
    v := pg_temp.haz('sup: select public.attend_panic(prueba.n(''sos1''))');
    v := pg_temp.haz('sup: select public.alert_arrive(a.id, 14.7, -90.5) from public.alerts a where a.source = ''panic''');
    perform prueba.pasa(11);
    select count(*) into n from public.push_outbox;
    perform private.panic_help_tick();
    r := pg_temp.t(r, 'C113 ... pero tocado lejos del sitio no cuenta: a su hora el pánico vuelve a sonar', (select count(*) from public.push_outbox) > n
      and exists (select 1 from public.panic_events e where e.reopen_count = 1 and e.help_arrived_at is null), v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ══ 6. Al publicar ══

  begin
    b := pg_temp.nace('puesto_sin_guarda', 'red', 'garita-sitio', null, 'garita', 'relief'); perform pg_temp.manda('sup', 'g2', 5); perform prueba.pasa(7);
    a := pg_temp.nace('ronda_incompleta', 'red');
    j := jsonb_build_object('lleva', a, 'nueve', pg_temp.nace('ronda_incompleta', 'red'), 'treinta', pg_temp.nace('ronda_incompleta', 'red'),
      'naranja', pg_temp.nace('ronda_incompleta', 'orange'), 'tarde', b,
      'amarilla', pg_temp.nace('ronda_incompleta', 'yellow'), 'config', pg_temp.nace('puesto_sin_turno', 'orange'));
    perform pg_temp.suena();
    perform set_config('session_replication_role', 'replica', true);
    update public.alerts set step = null, step_since = null, step_from = null, attend_how = null, case_state = 'open', case_no = null, escalated_at = null, escalated_auto = false;
    update public.alerts set severity = 'yellow', attend_orig_sev = 'red', attend_state = 'tomada', attend_by = prueba.u('sup'), attend_name = 'Supervisor Uno',
           attend_eta = now() + interval '12 minutes', attend_since = now() - interval '3 minutes', created_at = now() - interval '5 minutes' where id = a;
    update public.alerts set created_at = now() - interval '9 minutes' where id = (j ->> 'nueve')::uuid;
    update public.alerts set created_at = now() - interval '30 minutes' where id = (j ->> 'treinta')::uuid;
    update public.alerts set created_at = now() - interval '20 minutes' where id = (j ->> 'naranja')::uuid;
    update public.alerts set severity = 'yellow', attend_state = null, attend_by = null, attend_name = null, attend_eta = null, cover_state = 'tarde',
           created_at = now() - interval '7 minutes' where id = (j ->> 'tarde')::uuid;
    perform set_config('session_replication_role', 'origin', true);
    perform private.alert_old_settle(p_wait => true); perform pg_temp.abiertas_en_su_paso();
    set constraints all immediate; set constraints all deferred;
    x := pg_temp.al(a);
    r := pg_temp.t(r, 'C34 al publicar, la que alguien llevaba recupera su color y sigue con su persona y su hora',
                   x.severity = 'red' and x.step = 1 and x.attend_how = 'va' and x.attend_by = prueba.u('sup') and private.alert_hold(x) = now() + interval '12 minutes', x.severity || ' ' || x.step);
    select string_agg(k.key || ' ' || y2.severity || ' ' || coalesce(y2.step::text, '-') || ' ' || y2.case_state || ' '
                      || coalesce(round(extract(epoch from now() - y2.step_since) / 60)::text, '-'), ' · ' order by k.key) into w
      from jsonb_each_text(j) k join public.alerts y2 on y2.id = k.value::uuid where k.key <> 'lleva';
    r := pg_temp.t(r, 'C34 ... y las demás quedan en el paso que les toca, con sus minutos',
                   w = 'amarilla yellow - open - · config orange 3 open 0 · naranja orange 2 open 4 · nueve red 2 open 1 · tarde red 1 open 7 · treinta red 3 escalated 12', w);
    y := pg_temp.al((j ->> 'tarde')::uuid);
    r := pg_temp.t(r, 'C34 ... quien iba a cubrir y no había llegado sigue anotado, y no la calla', y.attend_state = 'tarde' and y.cover_failed and private.alert_hold(y) is null, y.attend_state);
    r := pg_temp.t(r, 'C34 ... y publicar no hace sonar nada', pg_temp.suena() = 'nadie');
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    update public.companies set alert_escalation_minutes = 25 where id = prueba.u('empresa');
    perform pg_temp.sitios_con_su_tiempo();
    a := pg_temp.nace('ronda_incompleta', 'red'); w := pg_temp.corre(a, 24);
    b := pg_temp.nace('ronda_incompleta', 'orange', 'porton-sitio'); v := pg_temp.corre(b, 46);
    r := pg_temp.t(r, 'C35 una empresa con otro tiempo: sus sitios lo conservan, la mitad en las rojas', w = '0 sup sup2 · 13 mon · 23 adm' and v = '0 sup sup2 · 25 mon · 45 adm', w || ' / ' || v);
    r := pg_temp.t(r, 'C35 ... y queda en la bitácora', exists (select 1 from public.audit_log l where l.company_id = prueba.u('empresa') and l.action = 'site_alert_steps' and l.detail like '%Tenía 25 min%2 sitios%'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    select count(*) into n from public.site_alert_timing;
    perform pg_temp.sitios_con_su_tiempo();
    r := pg_temp.t(r, 'C35 ... y con el tiempo de fábrica no se escribe nada', (select count(*) from public.site_alert_timing) = n);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.nace('ronda_incompleta', 'red'); perform prueba.pasa(1); v := pg_temp.voy('sup', a);
    r := pg_temp.t(r, 'C36 la app anterior dice "voy" sin hora: recibe los minutos del paso, 8 en una roja', (pg_temp.al(a)).attend_eta = now() + interval '8 minutes', v);
    a := pg_temp.nace('ronda_incompleta', 'orange'); perform pg_temp.corre(a, 16); v := pg_temp.voy('sup', a);
    r := pg_temp.t(r, 'C36 ... y 20 en una naranja que ya va con monitoreo', (pg_temp.al(a)).attend_eta = now() + interval '20 minutes', v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ══ 7. Los tableros y los pasos propios ══

  begin
    a := pg_temp.nace('ronda_incompleta', 'red'); b := pg_temp.nace('ronda_no_hecha', 'orange'); perform pg_temp.nace('ronda_sin_ubicacion', 'yellow'); perform pg_temp.suena();
    perform prueba.pasa(1); perform pg_temp.toca('sup', a, 'ack'); v := pg_temp.haz('sup: select unanswered from public.sites_attention() where site_id = prueba.u(''garita-sitio'')');
    r := pg_temp.t(r, 'C37 "Entendido" no la saca de las que nadie atiende', v = '[{"unanswered": 2}]', v);
    perform pg_temp.voy('sup', a, 20); v := pg_temp.haz('sup: select unanswered from public.sites_attention() where site_id = prueba.u(''garita-sitio'')');
    r := pg_temp.t(r, 'C37 ... decir a qué hora llega, sí', v = '[{"unanswered": 1}]', v);
    perform pg_temp.corre(a, 20); v := pg_temp.haz('sup: select unanswered from public.sites_attention() where site_id = prueba.u(''garita-sitio'')');
    r := pg_temp.t(r, 'C37 ... y si no cumple, vuelve a contar', v = '[{"unanswered": 2}]', v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    insert into private.alert_kinds (kind, rule, post_empty, needs_guard, on_way, title, problem_of) values ('prueba_no_responde', 'guarda_no_responde', false, false, true, 'Guarda no responde', 'guarda');
    a := pg_temp.nace('prueba_no_responde', 'red', 'garita-sitio', 'g1'); w := pg_temp.corre(a, 6);
    r := pg_temp.t(r, 'C39 "Guarda no responde": supervisor 0, monitoreo 2, administración 5', w = '0 sup sup2 · 2 mon · 5 adm', w);
    v := pg_temp.haz('adm: select public.set_site_alert_steps(prueba.u(''porton-sitio''), ''guarda_no_responde'', 1, 3)');
    w := pg_temp.haz('adm: select public.set_site_alert_steps(prueba.u(''porton-sitio''), ''guarda_no_responde'', 4, 6)');
    r := pg_temp.t(r, 'C39 ... el administrador no puede acortarla, y sí alargarla', v like 'ERROR 22023 El supervisor debe tener entre 2 y 60%' and w like '%a los 4 min%a los 10.%', v || ' / ' || w);
    a := pg_temp.nace('prueba_no_responde', 'red', 'porton-sitio', 'g2'); w := pg_temp.corre(a, 11);
    r := pg_temp.t(r, 'C39 ... y así suena en ese sitio', w = '0 sup sup2 · 4 mon · 10 adm', w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    select md5(string_agg(pg_get_functiondef(p.oid), '' order by p.oid)) into q from pg_proc p where p.pronamespace in ('public'::regnamespace, 'private'::regnamespace) and p.prokind = 'f';
    a := pg_temp.nace('sitio_sin_guarda', 'red', 'garita-sitio', null, 'garita', 'relief'); v := pg_temp.corre(a, 19);
    delete from public.alerts where id = a;
    insert into public.alert_alarm_steps (kind, step, audience, minutes, parallel, floor_min, super_floor_min, max_min) values
      ('sitio_sin_guarda', 1, 'supervisor', 2, false, 2, 2, 60), ('sitio_sin_guarda', 2, 'monitoreo', 3, false, 3, 3, 60), ('sitio_sin_guarda', 3, 'admin', null, false, null, null, null);
    a := pg_temp.nace('sitio_sin_guarda', 'red', 'garita-sitio', null, 'garita', 'relief'); w := pg_temp.corre(a, 6);
    r := pg_temp.t(r, 'C42 "Sitio sin ningún guarda" suena como una roja, y con sus pasos en la tabla, 0/2/5', v = '0 sup sup2 · 8 mon · 18 adm' and w = '0 sup sup2 · 2 mon · 5 adm', v || ' / ' || w);
    r := pg_temp.t(r, 'C42 ... sin cambiar ninguna función', q = (select md5(string_agg(pg_get_functiondef(p.oid), '' order by p.oid)) from pg_proc p where p.pronamespace in ('public'::regnamespace, 'private'::regnamespace) and p.prokind = 'f'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    insert into private.alert_kinds (kind, rule, post_empty, needs_guard, on_way, title, problem_of) values ('prueba_no_responde', 'guarda_no_responde', false, false, true, 'Guarda no responde', 'guarda');
    perform pg_temp.haz('adm: select public.set_site_alert_steps(prueba.u(''garita-sitio''), ''roja'', 30, 30)');
    perform pg_temp.haz('adm: select public.set_site_alert_steps(prueba.u(''garita-sitio''), ''naranja'', 40, 40)');
    a := pg_temp.nace('prueba_no_responde', 'red', 'garita-sitio', 'g1'); w := pg_temp.corre(a, 6);
    b := pg_temp.nace('supervisor_sin_actividad', 'orange'); v := pg_temp.corre(b, 40);
    q := pg_temp.corre(pg_temp.nace('puesto_sin_turno', 'orange'), 40);
    r := pg_temp.t(r, 'C43 cambiar "todas las rojas" y "todas las naranjas" no toca las que tienen pasos propios', w = '0 sup sup2 · 2 mon · 5 adm' and v = '0 adm mon sup sup2' and q = '0 adm', w || ' / ' || v || ' / ' || q);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    update public.companies set cover_arrival_minutes = 90 where id = prueba.u('empresa');
    a := pg_temp.nace('ronda_incompleta', 'red'); perform pg_temp.corre(a, 18); perform prueba.pasa(1);
    v := pg_temp.voy('sup', a, 10); w := pg_temp.voy('sup', a, 70, 'Tráfico');
    r := pg_temp.t(r, 'C46 en administración, más de 60 minutos se rechaza, también la primera vez', w like 'ERROR 22023 La alerta ya está con la administración: lo más que puede esperar es una hora.' and not (pg_temp.al(a)).attend_moved, v || ' → ' || w);
    v := pg_temp.voy('sup', a, 20, 'Tráfico'); w := pg_temp.suena(a);
    r := pg_temp.t(r, 'C46 ... la primera, dentro de la hora, calla', w = 'nadie' and (pg_temp.al(a)).attend_moved, v || ' → ' || w);
    perform prueba.pasa(1); v := pg_temp.voy('sup', a, 40, 'Más tráfico'); w := pg_temp.suena(a);
    r := pg_temp.t(r, 'C46 ... la segunda le vuelve a sonar a administración, y al que la pidió se le dice que decide ella', w ~ 'adm' and v like '%Ahora decide la administración%', v || ' → ' || w);
    perform prueba.pasa(1); v := pg_temp.voy('sup', a, 40, 'Espérenme'); q := pg_temp.voy('adm', a, 30); w := pg_temp.corre(a, 29);
    r := pg_temp.t(r, 'C46 ... pedirlo otra vez no la calla, y lo que ella decide sí', v like '%"answer": "pedida"%' and w = 'nadie' and (pg_temp.al(a)).attend_by = prueba.u('adm'), v || ' → ' || q || ' → ' || w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.nace('llego_sin_qr', 'orange', 'garita-sitio', 'g1'); w := pg_temp.corre(a, 1); perform pg_temp.toca('adm', a, 'ack'); v := pg_temp.corre(a, 40, 1);
    r := pg_temp.t(r, 'C51 "Llegada por revisar": al administrador una vez, y no sube aunque alguien toque "Entendido"', w = '0 adm' and v = 'nadie' and (pg_temp.al(a)).case_state = 'open', w || ' / ' || v);
    a := pg_temp.nace('justificaciones_repetidas', 'orange', 'garita-sitio', 'g1'); w := pg_temp.corre(a, 40);
    r := pg_temp.t(r, 'C51 "Justificaciones repetidas": solo al administrador', w = '0 adm', w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.nace('incidente', 'red', 'garita-sitio', 'g1'); perform pg_temp.corre(a, 9);
    b := pg_temp.nace('incidente', 'red', 'garita-sitio', 'g1');
    r := pg_temp.t(r, 'C53 dos incidentes del mismo guarda: el segundo empieza en su primer paso', (pg_temp.al(a)).step = 2 and (pg_temp.al(b)).step = 1 and (pg_temp.al(b)).step_from is null and pg_temp.suena(b) = 'sup sup2');
    a := pg_temp.nace('sitio_sin_foto', 'orange'); perform pg_temp.corre(a, 17); b := pg_temp.nace('sitio_sin_foto', 'orange');
    r := pg_temp.t(r, 'C53 dos avisos sin guarda en el mismo sitio: igual', (pg_temp.al(a)).step = 2 and (pg_temp.al(b)).step = 1);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.nace('ronda_incompleta', 'red'); perform pg_temp.suena(); v := pg_temp.haz(format('sup: select public.alert_case_open(%L)', a)); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C55 "Abrir caso" da número y no pasa a administración', x.case_no is not null and x.case_state = 'open' and x.step = 1, v);
    w := pg_temp.corre(a, 19);
    r := pg_temp.t(r, 'C55 ... y sigue sonando a los 8 y a los 18', w ~ ' 8 mon' and w ~ ' 18 adm$', w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    insert into private.alert_kinds (kind, rule, post_empty, needs_guard, on_way, title) values ('sin_dueno', 'otro', false, false, false, 'Sin dueño');
    r := r || E'\nC57 un hecho nuevo sin decir de quién es el problema se rechaza: FALLA';
  exception when not_null_violation then r := pg_temp.t(r, 'C57 un hecho nuevo sin decir de quién es el problema se rechaza', true); end;
  select string_agg(kind, ' ' order by kind) into v from private.alert_kinds where problem_of = 'guarda';
  select string_agg(kind, ' ' order by kind) into w from private.alert_kinds where problem_of = 'puesto';
  r := pg_temp.t(r, 'C57 los del guarda y los del puesto son los del diseño; los demás, de cada alerta', v = 'fuera_del_puesto sin_senales sin_ubicacion vieja_presencia'
    and w = 'no_inicio_turno puesto_incompleto puesto_no_entregado puesto_sigue_sin_guarda puesto_sin_guarda quien_cubria_no_llego relevo_no_llego relevo_sigue_sin_llegar relevo_sin_decision sitio_sin_guarda viejo_inicio viejo_relevo', v || ' / ' || w);
  -- Toda alerta tiene un hecho de la tabla (llave foránea): con la columna obligatoria, ninguna forma de crearla nace sin su dueño.
  r := pg_temp.t(r, 'C57 ... y ninguna forma de crear una alerta puede nacer con un hecho que no esté en la tabla', exists (
    select 1 from pg_constraint c where c.conrelid = 'public.alerts'::regclass and c.confrelid = 'private.alert_kinds'::regclass and c.contype = 'f' and c.convalidated));

  begin
    a := pg_temp.nace('ronda_incompleta', 'red'); perform pg_temp.corre(a, 18); perform prueba.pasa(1); perform pg_temp.toca('adm', a, 'ack'); w := pg_temp.corre(a, 57); v := pg_temp.corre(a, 3, 57);
    r := pg_temp.t(r, 'C59 un solo administrador que toca "Entendido": calla su teléfono y le vuelve a sonar antes de una hora', w !~ 'adm' and v ~ 'adm', w || ' / ' || v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.nace('sin_senales', 'red', 'garita-sitio', 'g1', null, 'presence', prueba.u('turno1')); perform pg_temp.corre(a, 9);
    b := pg_temp.nace('sin_senales', 'red', 'garita-sitio', 'g2', null, 'presence');
    r := pg_temp.t(r, 'C71 otro guarda del mismo sitio empieza en el minuto 0', (pg_temp.al(b)).step = 1 and (pg_temp.al(b)).step_from is null);
    insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at)
    select prueba.u('turno2'), company_id, site_id, post_id, guard_id, ends_at, ends_at + interval '4 hours' from public.shifts where id = prueba.u('turno1');
    b := pg_temp.nace('sin_ubicacion', 'red', 'garita-sitio', 'g1', null, 'presence', prueba.u('turno2'));
    r := pg_temp.t(r, 'C71 el mismo guarda en su turno siguiente, también', (pg_temp.al(b)).step = 1 and (pg_temp.al(b)).step_from is null);
    b := pg_temp.nace('sin_ubicacion', 'red', 'garita-sitio', 'g1', null, 'presence', prueba.u('turno1'));
    r := pg_temp.t(r, 'C71 ... y en el mismo turno sigue en el paso de la otra', (pg_temp.al(b)).step = 2 and (pg_temp.al(b)).step_from = a);
    -- Un hecho que va y vuelve: van iguales en paso y minutos, y cada una sigue a la última, que es la que sabe que la hora ya se corrió.
    update public.alerts set attend_moved = true, created_at = now() - interval '9 minutes' where id = b;
    v := '';
    for k in 1..8 loop
      a := b; update public.alerts set resolved_at = now(), cause_ended_at = now() where id = a;
      b := pg_temp.nace('sin_ubicacion', 'red', 'garita-sitio', 'g1', null, 'presence', prueba.u('turno1'));
      v := v || case when (pg_temp.al(b)).step_from = a and (pg_temp.al(b)).attend_moved then 's' else 'n' end;
      update public.alerts set created_at = now() - make_interval(mins => 9 - k) where id = b;
    end loop;
    r := pg_temp.t(r, 'C71 ... y si va y vuelve, sigue a la última: correr la hora no se gana otra vez', v = 'ssssssss', v);
    a := pg_temp.nace('puesto_sin_guarda', 'red', 'garita-sitio', null, 'garita', 'relief'); perform pg_temp.corre(a, 9);
    insert into public.site_posts (id, company_id, site_id, name, guards_required) values (prueba.u('garita2'), prueba.u('empresa'), prueba.u('garita-sitio'), 'Garita 2', 1);
    b := pg_temp.nace('puesto_sin_guarda', 'red', 'garita-sitio', null, 'garita2', 'relief');
    r := pg_temp.t(r, 'C71 el puesto de al lado empieza en el minuto 0', (pg_temp.al(a)).step = 2 and (pg_temp.al(b)).step = 1);
    b := pg_temp.nace('puesto_sin_guarda', 'red', 'garita-sitio', null, null, 'relief');
    r := pg_temp.t(r, 'C71 una del puesto sin puesto ni guarda anotados, también', (pg_temp.al(b)).step = 1 and (pg_temp.al(b)).step_from is null);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.nace('ronda_incompleta', 'red'); perform pg_temp.suena();
    perform prueba.pasa(1); perform pg_temp.voy('sup', a, 10); perform prueba.pasa(1); v := pg_temp.voy('sup2', a, 20, 'Voy yo'); w := pg_temp.suena(a);
    r := pg_temp.t(r, 'C87 dos personas se alternan, cada una más tarde: la primera vez, callada', w = 'nadie' and (pg_temp.al(a)).step = 1, v || ' → ' || w);
    perform prueba.pasa(1); v := pg_temp.voy('sup', a, 30, 'Mejor yo'); w := pg_temp.suena(a);
    r := pg_temp.t(r, 'C87 ... la segunda le suena a monitoreo', w = 'mon sup sup2' and (pg_temp.al(a)).step = 2, v || ' → ' || w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  raise exception E'\nINFORME:%', r;
end $$;
