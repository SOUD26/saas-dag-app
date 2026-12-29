-- De quién es la falta en un caso de puesto (docs/disenos/de-quien-es-la-falta.md, casos C1 a C89; contrato de turnos R15, R16, R17 y R19).
-- Cada escena es un sitio con su Garita. Beto está de turno hasta las 6:00 PM y Juan tiene el turno siguiente; Ana, Eva y Luis son los demás guardas,
-- Sahir el supervisor. Cada quien hace lo suyo a su minuto (contado desde las 6:00 PM) por las mismas funciones que llama la app, con los teléfonos
-- reportando y todos los relojes del servidor. Lo esperado está escrito aquí a mano, no se le pregunta al servidor.
-- Para que el tiempo avance dentro de una sola transacción, now() se cambia por un reloj de prueba en todas las funciones y se deshace al final (INFORME).
-- Contra una base anterior al cambio también corre: ahí la persona de la falta es la del caso. Esperado: todo "ok".
\if :{?solo}
\else
  \set solo ''
\endif
select set_config('prueba.solo', :'solo', false) \g /dev/null

create table pg_temp.res (i serial, nombre text, ok boolean, vio text);
create function pg_temp.t(nombre text, cond boolean, vio text default null) returns void language sql as $f$
  insert into pg_temp.res (nombre, ok, vio) values (nombre, coalesce(cond, false), vio) $f$;
create function pg_temp.mk(p_role text, p_co uuid, p_name text) returns uuid language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email, username)
  values (u, p_co, p_role::public.app_role, p_name, case when p_role = 'guard' then null else u || '@prueba.invalid' end,
          case when p_role = 'guard' then 'v' || left(replace(u::text, '-', ''), 12) end);
  insert into auth.sessions (id, user_id) values (u, u);
  insert into public.device_tokens (user_id, company_id, token, session_id) values (u, p_co, 'ficha-' || u, u);
  return u;
end $f$;
create function pg_temp.como(u uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated', 'session_id', u)::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.nadie() returns void language plpgsql as $f$
begin
  execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
end $f$;

create table pg_temp.escena (n int primary key, nombre text, guion text, s uuid, p uuid, p2 uuid, sahir uuid, beto uuid, juan uuid, ana uuid, eva uuid, luis uuid, t_beto uuid, t_juan uuid);
create table pg_temp.paso (i serial, n int, m int, verbo text, quien text, dato text);
create table pg_temp.gente (n int, quien text, que text, adentro boolean not null default true, primary key (n, quien));  -- que: 'guarda' o 'cubre'
create table pg_temp.mando (n int, quien text, turno uuid);  -- a quién mandaron a cubrir, y qué turno

create function pg_temp.id(x pg_temp.escena, q text) returns uuid language sql as $f$ select (to_jsonb(x) ->> lower(q))::uuid $f$;
create function pg_temp.a_las(p_min int) returns timestamptz language sql as $f$ select current_setting('prueba.seis')::timestamptz + make_interval(mins => p_min) $f$;

-- ── Lo que se le mira a un caso, también en una base anterior ──
create function pg_temp.dato(a public.alerts, campo text) returns text language sql as $f$
  select case campo when 'persona' then case when to_jsonb(a) ? 'fault_guard_id' then to_jsonb(a) ->> 'fault_guard_id'
                                             when a.fault_type is not null or a.suggested_fault is not null then a.guard_id::text end
                    when 'falta' then case when a.case_state = 'closed' and a.case_outcome = 'fault' then a.fault_type else a.suggested_fault end end $f$;
-- Todas las faltas de los casos de puesto y de turno del sitio: "Beto off_site + Juan absent". Una repetida sale dos veces.
create function pg_temp.faltas(p_site uuid) returns text language sql as $f$
  select coalesce(string_agg(p.full_name || ' ' || pg_temp.dato(a, 'falta'), ' + ' order by p.full_name, pg_temp.dato(a, 'falta')), 'nadie')
    from public.alerts a join public.profiles p on p.id = pg_temp.dato(a, 'persona')::uuid
   where a.site_id = p_site and a.source in ('relief', 'late_start') and pg_temp.dato(a, 'falta') is not null
     and not (a.case_state = 'closed' and coalesce(a.closed_role, '') = 'system') $f$;
create function pg_temp.puesto(x pg_temp.escena) returns public.alerts language sql as $f$  -- el caso del puesto
  select a from public.alerts a where a.post_id = x.p and a.source = 'relief' and a.kind not in ('puesto_no_entregado', 'entrego_sin_relevo')
   order by a.created_at, a.id limit 1 $f$;
create function pg_temp.suyo(x pg_temp.escena, q text) returns public.alerts language sql as $f$  -- el caso donde está la falta de alguien
  select a from public.alerts a where a.site_id = x.s and a.source in ('relief', 'late_start') and pg_temp.dato(a, 'persona')::uuid = pg_temp.id(x, q)
     and not (a.case_state = 'closed' and coalesce(a.closed_role, '') = 'system') order by a.created_at, a.id limit 1 $f$;
create function pg_temp.quien(a public.alerts) returns text language sql as $f$
  select coalesce((select p.full_name || ' ' || coalesce(pg_temp.dato(a, 'falta'), '') from public.profiles p where p.id = pg_temp.dato(a, 'persona')::uuid), 'nadie') $f$;
create function pg_temp.pantalla(quien uuid, p_alert uuid) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.como(quien);
  execute 'select to_jsonb(public.case_fault_person($1))' into j using p_alert;
  perform pg_temp.nadie();
  return j;
exception when others then
  perform pg_temp.nadie(); return jsonb_build_object('error', sqlstate || ' ' || sqlerrm);
end $f$;
create function pg_temp.dice(quien uuid, p_alert uuid) returns text language sql as $f$  -- todo lo que el cuadro cuenta
  select coalesce(j ->> 'error', concat_ws(' ', j ->> 'changed', j ->> 'why', (select string_agg(z #>> '{}', ' ') from jsonb_array_elements(case jsonb_typeof(j -> 'notes') when 'array' then j -> 'notes' else '[]' end) z)))
    from (select pg_temp.pantalla(quien, p_alert) as j) q $f$;
-- Cierra como lo hace la web: con la persona y la falta que se vieron en pantalla ('none' = decía que nadie faltó; sin decirlo aquí, la misma que se
-- registra). p_vio 'vieja' = la llamada de un APK anterior, sin nada de eso. Contesta 'ok' o el rechazo.
create function pg_temp.cierra(quien uuid, p_alert uuid, p_out text, p_tipo text default null, p_vio text default null, p_nota text default 'Revisado', p_vio_falta text default null) returns text
language plpgsql as $f$
declare v_con boolean := exists (select 1 from pg_proc where proname = 'case_close' and 'p_guard_id' = any (proargnames));
begin
  perform pg_temp.como(quien);
  if v_con and p_vio is distinct from 'vieja' then
    execute 'select public.case_close($1, $2, $3, $4, p_guard_id => $5, p_seen_fault => $6)' using p_alert, p_out, p_tipo, p_nota, p_vio::uuid, coalesce(p_vio_falta, p_tipo);
  else
    perform public.case_close(p_alert, p_out, p_tipo, p_nota);
  end if;
  perform pg_temp.nadie();
  return 'ok';
exception when others then
  perform pg_temp.nadie(); return sqlerrm;
end $f$;
create function pg_temp.cambia_resultado(quien uuid, p_alert uuid, p_out text, p_tipo text, p_motivo text, p_vio uuid default null, p_vio_falta text default null) returns text language plpgsql as $f$
begin
  perform pg_temp.como(quien);
  if p_vio is not null and exists (select 1 from pg_proc where proname = 'case_change' and 'p_guard_id' = any (proargnames)) then
    execute 'select public.case_change($1, $2, $3, $4, $5, p_guard_id => $6, p_seen_fault => $7)' using p_alert, p_out, p_tipo, p_motivo, p_motivo, p_vio, coalesce(p_vio_falta, p_tipo);
  else
    perform public.case_change(p_alert, p_out, p_tipo, p_motivo, p_motivo);
  end if;
  perform pg_temp.nadie();
  return 'ok';
exception when others then
  perform pg_temp.nadie(); return sqlerrm;
end $f$;
create function pg_temp.reabre(quien uuid, p_alert uuid) returns text language plpgsql as $f$
begin
  perform pg_temp.como(quien); perform public.case_reopen(p_alert, 'Se revisa otra vez'); perform pg_temp.nadie();
  return 'ok';
exception when others then
  perform pg_temp.nadie(); return sqlerrm;
end $f$;
create function pg_temp.cierra_ausencia(quien uuid, p_shift uuid, p_out text) returns text language plpgsql as $f$
declare v text;
begin
  perform pg_temp.como(quien);
  execute 'select to_jsonb(public.close_shift_absence($1, $2, $3))::text' into v using p_shift, p_out, 'Revisado en Turnos';
  perform pg_temp.nadie();
  return v;
exception when others then
  perform pg_temp.nadie(); return 'ERROR ' || sqlstate || ' ' || sqlerrm;
end $f$;
create function pg_temp.turno(quien uuid, p_shift uuid) returns jsonb language sql as $f$ select private.shift_facts(p_shift) $f$;
create function pg_temp.lee(quien uuid, p_sql text) returns text language plpgsql as $f$
declare v text;
begin
  perform pg_temp.como(quien); execute p_sql into v; perform pg_temp.nadie(); return v;
exception when others then
  perform pg_temp.nadie(); return 'ERROR ' || sqlstate;
end $f$;
create function pg_temp.estadisticas() returns void language plpgsql as $f$  -- solo lo de la app: las tablas de todo el servidor las comparten las demás pruebas
declare v text;
begin
  select string_agg(format('%I.%I', schemaname, tablename), ', ') into v from pg_tables where schemaname in ('public', 'private');
  execute 'analyze ' || v;
end $f$;
create function pg_temp.reloj(p_veces int default 1) returns void language plpgsql as $f$
begin
  for i in 1..p_veces loop perform private.alert_ladder_tick(); end loop;
end $f$;
create function pg_temp.todos_los_relojes() returns void language plpgsql as $f$
begin
  perform private.presence_tick(); perform private.shift_rules_tick(); perform private.relief_tick(); perform private.start_tick();
  perform private.cover_arrival_tick(); perform private.alert_ladder_tick();
end $f$;

create function pg_temp.latidos() returns void language plpgsql as $f$
declare q record; v_lat float8;
begin
  for q in select g.*, x as x from pg_temp.gente g join pg_temp.escena x on x.n = g.n loop
    v_lat := case when q.adentro then 14.6 else 14.61 end;
    if q.que = 'cubre' then
      perform private.cover_beat_store(pg_temp.id(q.x, q.quien), private.reloj_prueba(), v_lat, -90.5, 10, false, true);
    else
      perform private.guard_beat_store(pg_temp.id(q.x, q.quien), gen_random_uuid(), private.reloj_prueba(), v_lat, -90.5, 10, 80, false,
        '{"location":"ok","gps_on":true,"notifications":true,"battery_ok":true}'::jsonb, false, null, null, null, null, null, null);
    end if;
  end loop;
end $f$;

-- Lo que hace cada persona.
create function pg_temp.hace(x pg_temp.escena, k pg_temp.paso) returns void language plpgsql as $f$
declare
  u uuid := pg_temp.id(x, k.quien); t timestamptz := private.reloj_prueba(); adm uuid := current_setting('prueba.adm')::uuid; v uuid; j jsonb; v_txt text;
begin
  if k.verbo in ('dice', 'prueba') then  -- el número de caso se da al final de cada transacción
    set constraints all immediate; set constraints all deferred;
  end if;
  if k.verbo = 'recibe' then  -- dato: 'Portón', o los minutos que lleva guardado sin señal
    perform pg_temp.como(u);
    perform public.record_handover(gen_random_uuid(), case when k.dato = 'Portón' then x.p2 else x.p end, 'reception', '[]'::jsonb,
      p_happened_at => t - make_interval(mins => coalesce(nullif(k.dato, 'Portón'), '0')::int),
      p_clock => jsonb_build_object('age_s', coalesce(nullif(k.dato, 'Portón'), '0')::int * 60));
    perform pg_temp.nadie();
    delete from pg_temp.gente g where g.n = x.n and g.quien <> k.quien and k.dato is distinct from 'Portón' and g.que = 'guarda'
       and not exists (select 1 from public.post_stays s where s.guard_id = pg_temp.id(x, g.quien) and s.ended_at is null);
    insert into pg_temp.gente (n, quien, que) values (x.n, k.quien, 'guarda') on conflict (n, quien) do update set que = 'guarda', adentro = true;
  elsif k.verbo = 'entrega' then
    perform pg_temp.como(u);
    perform public.record_handover(gen_random_uuid(), x.p, 'delivery', '[]'::jsonb);
    perform pg_temp.nadie();
    delete from pg_temp.gente where n = x.n and quien = k.quien;
  elsif k.verbo = 'inicia' then
    perform private.guard_beat_store(u, gen_random_uuid(), t, 14.6, -90.5, 10, 80, false,
      '{"location":"ok","gps_on":true,"notifications":true,"battery_ok":true}'::jsonb, false, null, null, null, null, null, null);
    insert into public.shift_verifications (company_id, guard_id, site_id, kind, method, within_perimeter, happened_at, location_state)
    select st.company_id, u, st.id, 'shift_start', 'password_fallback', true, t, 'confirmed' from public.sites st where st.id = x.s;
    insert into pg_temp.gente (n, quien, que) values (x.n, k.quien, 'guarda') on conflict do nothing;
  elsif k.verbo = 'sale' then
    update pg_temp.gente set adentro = false where n = x.n and quien = k.quien;
  elsif k.verbo = 'vuelve' then
    update pg_temp.gente set adentro = true where n = x.n and quien = k.quien;
  elsif k.verbo = 'cambia' then
    perform pg_temp.como(u); perform public.rotate_post(gen_random_uuid(), x.p, '[]'::jsonb, x.p2, '[]'::jsonb); perform pg_temp.nadie();
  elsif k.verbo = 'cierran' then
    select s.reception_id into v from public.post_stays s where s.guard_id = u and s.post_id = x.p and s.ended_at is null;
    perform pg_temp.como(adm); perform public.duty_close_by_admin(v, 'No contestó y no estaba'); perform pg_temp.nadie();
    delete from pg_temp.gente where n = x.n and quien = k.quien;
  elsif k.verbo = 'mandan' then  -- dato 'Portón': a cubrir otro puesto; 'Garita': lo que queda del turno de Beto; si no, el turno de Juan
    v := case when k.dato = 'Garita' then x.t_beto else x.t_juan end;
    if k.dato = 'Portón' then
      insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
      select st.company_id, st.id, x.p2, x.luis, t - interval '30 minutes', t + interval '6 hours' from public.sites st where st.id = x.s returning id into v;
      update public.site_posts set guards_required = 1 where id = x.p2;
      perform pg_temp.todos_los_relojes();
    end if;
    perform pg_temp.como(x.sahir);
    perform public.shift_cover(v, case when k.quien <> 'Sahir' then u end, null, 'Va ' || k.quien, t + interval '40 minutes');
    perform pg_temp.nadie();
    insert into pg_temp.mando values (x.n, k.quien, v);
  elsif k.verbo = 'llega' then
    select m.turno into v from pg_temp.mando m where m.n = x.n and m.quien = k.quien order by m.ctid desc limit 1;
    perform pg_temp.como(u); j := public.shift_cover_arrive(v, 14.6, -90.5);
    perform pg_temp.nadie();
    if not (j ->> 'ok')::boolean then raise exception 'llegada: %', j; end if;
    insert into pg_temp.gente (n, quien, que) values (x.n, k.quien, case when k.quien = 'Sahir' then 'cubre' else 'guarda' end) on conflict do nothing;
  elsif k.verbo = 'deja' then  -- quien cubría se va
    select m.turno into v from pg_temp.mando m where m.n = x.n and m.quien = k.quien order by m.ctid desc limit 1;
    perform pg_temp.como(u); perform public.shift_cover_leave(v);
    perform pg_temp.nadie();
    delete from pg_temp.gente where n = x.n and quien = k.quien;
  elsif k.verbo = 'toma' then  -- le ponen el turno de Juan a otra persona, desde Turnos
    perform pg_temp.como(adm); update public.shifts set guard_id = u where id = x.t_juan; perform pg_temp.nadie();
  elsif k.verbo = 'justificada' then  -- la administración cierra a mano lo que haya abierto de puesto
    for v in select a.id from public.alerts a where a.site_id = x.s and a.source = 'relief' and a.case_state <> 'closed' order by a.created_at loop
      v_txt := pg_temp.cierra(adm, v, 'justified');
      if v_txt <> 'ok' then raise exception 'cerrar: %', v_txt; end if;
    end loop;
  elsif k.verbo = 'mira' then
    perform pg_temp.t(x.nombre, pg_temp.faltas(x.s) = k.dato, 'esperado "' || k.dato || '", dio "' || pg_temp.faltas(x.s) || '"');
  elsif k.verbo = 'caso' then
    perform pg_temp.t(x.nombre || ' · el caso del puesto', pg_temp.quien(pg_temp.puesto(x)) = k.dato, 'esperado "' || k.dato || '", dio "' || pg_temp.quien(pg_temp.puesto(x)) || '"');
  elsif k.verbo = 'dice' then
    select string_agg(pg_temp.dice(adm, a.id), ' | ' order by a.created_at) into v_txt from public.alerts a where a.site_id = x.s and a.source in ('relief', 'late_start');
    perform pg_temp.t(x.nombre || ' · lo que dice el cuadro', position(k.dato in v_txt) > 0, 'esperado "' || k.dato || '", dice "' || v_txt || '"');
  elsif k.verbo = 'sql' then
    execute replace(replace(replace(replace(k.dato, ':s', quote_literal(x.s)), ':p', quote_literal(x.p)), ':j', quote_literal(x.t_juan)), ':b', quote_literal(x.t_beto));
  elsif k.verbo = 'prueba' then
    execute format('select pg_temp.%s($1)', lower(k.dato)) using x;
  else
    raise exception 'verbo desconocido: %', k.verbo;
  end if;
exception when others then
  perform pg_temp.nadie();
  perform pg_temp.t(x.nombre || ' · paso "' || k.m || ' ' || k.verbo || ' ' || coalesce(k.quien, '') || '"', false, sqlstate || ' ' || sqlerrm);
end $f$;

-- ── Las escenas ──
-- C39: hoy ninguna pantalla apaga el aviso "no ha iniciado su turno"; aquí se apaga en ese sitio no dejándolo nacer.
create function pg_temp.sin_aviso() returns trigger language plpgsql as $f$ begin return null; end $f$;
create table pg_temp.guiones (i serial, nombre text, guion text, sin_relevo boolean not null default false, doble boolean not null default false, nunca boolean not null default false);

-- C66. Las diez filas por las seis columnas del cruce, armadas de verdad ("sin entregar" se arma de las dos maneras: se va, o le cierran el turno).
do $$
declare
  col text[] := array['Beto entregó a su hora', 'Beto se quedó y luego entregó', 'Beto se quedó y Ana recibió de él', 'Beto se fue antes', 'Beto se fue sin entregar', 'a Beto le cerraron el turno', 'Beto cambió de puesto'];
  que text[] := array['0 entrega Beto', '120 entrega Beto', '', '-40 entrega Beto', '-40 sale Beto', '-40 cierran Beto', '-40 cambia Beto'];
  beto boolean[] := array[false, false, false, true, true, true, false];
  fila text; c int; j text; falta text; f int; v_beto boolean;
begin
  for f, fila, falta in select * from (values (1, 'Juan llegó a tiempo y recibió', null), (2, 'Juan no llegó y Ana recibió a tiempo', 'absent'), (3, 'Juan no llegó y Ana cubrió tarde', 'absent'),
      (4, 'Juan no llegó y nadie cubrió', 'absent'), (5, 'Juan llegó tarde y recibió', 'late'), (6, 'Juan inició y nunca recibió', 'not_received'),
      (7, 'Juan llegó a tiempo y Ana ya tenía el puesto', null), (8, 'Juan llegó tarde y Ana ya tenía el puesto', 'late'), (9, 'a Juan le tocó otro puesto', null), (10, 'no había turno', null)) z loop
    for c in 1..7 loop
      j := case
        when f = 1 then case c when 2 then '0 inicia Juan; 120 entrega Beto; 121 recibe Juan' when 3 then null else '0 inicia Juan; 0 recibe Juan' end
        when f = 2 then case c when 2 then null else '3 recibe Ana' end
        when f = 3 then case c when 2 then '150 recibe Ana' else '60 recibe Ana' end
        when f = 4 then case c when 3 then null else '' end
        when f = 5 then case c when 2 then '20 inicia Juan; 120 entrega Beto; 121 recibe Juan' when 3 then null else '20 inicia Juan; 20 recibe Juan' end
        when f = 6 then case when c % 2 = 0 then '20 inicia Juan' else '0 inicia Juan' end || case c when 3 then '; 60 recibe Ana' else '' end
        when f = 7 then case c when 1 then '1 recibe Ana; 4 inicia Juan' when 2 then null when 3 then '-5 recibe Ana; 0 inicia Juan' else '-10 recibe Ana; 0 inicia Juan' end
        when f = 8 then case c when 1 then '1 recibe Ana; 20 inicia Juan' when 2 then null when 3 then '-5 recibe Ana; 20 inicia Juan' else '-10 recibe Ana; 20 inicia Juan' end
        when f = 9 then '0 inicia Juan; 0 recibe Juan Portón' || case c when 3 then '; 60 recibe Ana' else '' end
        when f = 10 then case c when 3 then '60 recibe Ana' else '' end end;
      continue when j is null;  -- "no pasa": ver C66b
      if position('entrega Beto' in j) = 0 then j := que[c] || '; ' || j; end if;
      insert into pg_temp.guiones (nombre, guion, sin_relevo) values ('C66 ' || fila || ' / ' || col[c],
        j || '; 200 justificada; 205 mira ' || coalesce(nullif(concat_ws(' + ', case when beto[c] then 'Beto off_site' end, 'Juan ' || falta), ''), 'nadie')
          || case when falta is not null and f not in (2, 8) and c not in (2, 3) then '; 205 caso Juan ' || falta else '' end, f = 10);
    end loop;
  end loop;
end $$;

-- Lo que se revisa a mitad de una escena ("prueba c1").
create function pg_temp.adm() returns uuid language sql as $f$ select current_setting('prueba.adm')::uuid $f$;
create function pg_temp.estado(j jsonb) returns text language plpgsql as $f$
begin return private.shift_state_name(j, false, pg_temp.a_las(0), pg_temp.a_las(720), 10, private.reloj_prueba()); end $f$;
create function pg_temp.casos_de(x pg_temp.escena, q text) returns int language sql as $f$  -- en cuántos casos está la falta de alguien
  select count(*)::int from public.alerts a where a.site_id = x.s and a.source in ('relief', 'late_start') and pg_temp.dato(a, 'persona')::uuid = pg_temp.id(x, q)
     and pg_temp.dato(a, 'falta') is not null and not (a.case_state = 'closed' and coalesce(a.closed_role, '') = 'system') $f$;
create function pg_temp.avisos(x pg_temp.escena, q text, p_de text default 'falta') returns int language sql as $f$
  select count(*)::int from public.push_outbox o join public.alerts a on a.id::text = o.data ->> 'alert_id'
   where a.site_id = x.s and o.user_id = pg_temp.id(x, q) and (o.title like '%historial%' or o.title like '%consecuencia%' or o.title like 'Se cerró%falta%' or o.data ->> 'type' = p_de) $f$;
-- La misma respuesta por la pantalla, el cierre a mano, el reloj (diez vueltas) y al reabrir.
create function pg_temp.mismo(x pg_temp.escena, p_alert uuid, q text, p_falta text) returns void language plpgsql as $f$
declare j jsonb; v text; a public.alerts;
begin
  j := pg_temp.pantalla(pg_temp.adm(), p_alert);
  perform pg_temp.t(x.nombre || ' · por la pantalla', (j ->> 'guard_id')::uuid = pg_temp.id(x, q) and j ->> 'fault' = p_falta, j::text);
  perform pg_temp.reloj(10);
  select * into a from public.alerts where id = p_alert;
  perform pg_temp.t(x.nombre || ' · por el reloj', pg_temp.quien(a) = q || ' ' || p_falta, pg_temp.quien(a));
  v := pg_temp.cierra(pg_temp.adm(), p_alert, 'fault', p_falta, pg_temp.id(x, q)::text);
  select * into a from public.alerts where id = p_alert;
  perform pg_temp.t(x.nombre || ' · al cerrar a mano', v = 'ok' and pg_temp.quien(a) = q || ' ' || p_falta, v || ' / ' || pg_temp.quien(a));
  v := pg_temp.reabre(pg_temp.adm(), p_alert);
  select * into a from public.alerts where id = p_alert;
  perform pg_temp.t(x.nombre || ' · al reabrir', v = 'ok' and pg_temp.quien(a) = q || ' ' || p_falta, v || ' / ' || pg_temp.quien(a));
end $f$;

create function pg_temp.c1(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.puesto(x); v text;
begin
  v := pg_temp.cierra(pg_temp.adm(), a.id, 'fault', 'absent', x.juan::text);
  perform pg_temp.t('C1 cerrada como falta, queda en el historial de Juan y no en el de Beto', v = 'ok'
    and exists (select 1 from public.alert_case_events e where e.alert_id = a.id and e.outcome = 'fault' and e.guard_id = x.juan)
    and not exists (select 1 from public.alert_case_events e where e.alert_id = a.id and e.outcome = 'fault' and e.guard_id = x.beto), v);
  perform pg_temp.t('C1 le avisa a Juan y a Beto nada', pg_temp.avisos(x, 'Juan') = 1 and pg_temp.avisos(x, 'Beto') = 0,
    pg_temp.avisos(x, 'Juan') || ' y ' || pg_temp.avisos(x, 'Beto'));
end $f$;
create function pg_temp.c6(x pg_temp.escena) returns void language plpgsql as $f$
declare b public.alerts;
begin
  perform private.case_faults_write(a.id, true), private.case_faults_write(a.id, true) from public.alerts a where a.site_id = x.s and a.source in ('relief', 'late_start');
  perform pg_temp.reloj(5);
  perform pg_temp.t('C6 un caso para cada uno, ni uno más aunque se repita', pg_temp.casos_de(x, 'Juan') = 1 and pg_temp.casos_de(x, 'Beto') = 1,
    pg_temp.casos_de(x, 'Juan') || ' y ' || pg_temp.casos_de(x, 'Beto'));
  b := pg_temp.suyo(x, 'Beto');
  perform pg_temp.t('C6 el de Beto es amarillo, callado, y dice cómo se fue', b.severity = 'yellow' and b.review_pending and not private.alert_unattended(b)
    and b.title = 'Entregó antes de hora y sin relevo' and b.detail like 'Garita: Beto se fue a las 5:20 PM, 40 min antes de terminar%'
    and not exists (select 1 from public.push_outbox o where o.data ->> 'alert_id' = b.id::text), b.title || ' · ' || b.detail);
end $f$;
create function pg_temp.c11(x pg_temp.escena) returns void language plpgsql as $f$
begin
  perform pg_temp.t(x.nombre || ' · una sola vez, contando "Guarda fuera del puesto"',
    (select count(*) from public.alerts a where a.site_id = x.s and pg_temp.dato(a, 'persona')::uuid = x.beto and pg_temp.dato(a, 'falta') = 'off_site'
        or a.site_id = x.s and a.source = 'presence' and a.kind = 'fuera_del_puesto' and a.guard_id = x.beto and a.review_pending) = 1,
    (select string_agg(a.title || ' ' || pg_temp.quien(a) || ' ' || a.review_pending, ' | ') from public.alerts a where a.site_id = x.s));
end $f$;
create function pg_temp.c12(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.suyo(x, 'Juan'); v text;
begin
  v := pg_temp.cierra(pg_temp.adm(), a.id, 'fault', 'absent', x.juan::text);
  perform pg_temp.t(x.nombre || ' · se decide en su propio caso', a.source = 'late_start' and v = 'ok', a.title || ' ' || v);
end $f$;
create function pg_temp.c12b(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.puesto(x); v text;
begin
  v := pg_temp.dice(pg_temp.adm(), a.id);
  perform pg_temp.t('C12 no se abre otro y el del puesto dice en qué caso está', pg_temp.casos_de(x, 'Juan') = 1
    and v like '%La ausencia de Juan ya se decidió en su caso #' || (pg_temp.suyo(x, 'Juan')).case_no || '.%', pg_temp.casos_de(x, 'Juan') || ' ' || v);
end $f$;
create function pg_temp.c14(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts; v text;
begin
  select z.* into a from public.alerts z where z.post_id = x.p and z.case_state <> 'closed'
     and (z.title like 'El relevo no llegó%' or exists (select 1 from public.alert_merged g where g.case_alert = z.id and g.title like 'El relevo no llegó%')) order by (pg_temp.dato(z, 'persona') is not distinct from x.juan::text) desc, z.created_at limit 1;
  perform pg_temp.t('C14 "El relevo no llegó" está abierto y Beto sigue en el puesto', a.id is not null and exists (select 1 from private.post_guards(x.p) g where g.guard_id = x.beto and g.counts), a.title);
  v := pg_temp.cierra(pg_temp.adm(), a.id, 'fault', 'absent', x.juan::text);
  perform pg_temp.t('C14 cerrada como falta, va a Juan', v = 'ok' and exists (select 1 from public.alert_case_events e where e.alert_id = a.id and e.outcome = 'fault' and e.guard_id = x.juan), v);
end $f$;
create function pg_temp.c15(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.puesto(x); v text;
begin
  v := pg_temp.cierra(pg_temp.adm(), a.id, 'fault', 'off_site', x.beto::text);
  perform pg_temp.t('C15 la persona cambió: no guarda y dice de quién es ahora',
    v = 'No se guardó: ahora la posible falta es de Juan, no de Beto. Revise el caso y vuelva a cerrarlo.' and (pg_temp.puesto(x)).case_state <> 'closed', v);
  v := pg_temp.cierra(pg_temp.adm(), a.id, 'justified', null, x.beto::text);
  perform pg_temp.t('C15 como justificada sí guarda', v = 'ok' and (pg_temp.puesto(x)).case_state = 'closed', v);
end $f$;
-- Un caso de antes de publicar, cerrado como falta de Beto: lo que deja la migración.
create function pg_temp.viejo(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.puesto(x);
begin
  update public.alerts set case_state = 'closed', case_outcome = 'fault', fault_type = 'off_site', closed_at = private.reloj_prueba(), closed_by = pg_temp.adm(), closed_name = 'Josselyn',
         closed_role = 'admin', fault_guard_id = x.beto, fault_shift_id = null, review_pending = false, resolved_at = private.reloj_prueba() where id = a.id;
  insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name, actor_role, outcome, fault_type, note)
  values (a.company_id, a.id, a.site_id, x.beto, 'closed', pg_temp.adm(), 'Josselyn', 'admin', 'fault', 'off_site', 'Se fue');
end $f$;
create function pg_temp.c16(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.puesto(x); v text;
begin
  perform pg_temp.viejo(x);
  v := pg_temp.reabre(pg_temp.adm(), a.id);
  perform pg_temp.t('C16 al reabrir un caso que castigó a Beto, propone a Juan', v = 'ok' and pg_temp.quien(pg_temp.puesto(x)) = 'Juan absent', v || ' ' || pg_temp.quien(pg_temp.puesto(x)));
end $f$;
create function pg_temp.c17(x pg_temp.escena) returns void language plpgsql as $f$
declare k record; v uuid; r text; a public.alerts;
begin
  for k in select * from (values ('round', 'ronda_vencida', 'round_missed'), ('photo', 'foto_no_tomada', 'photo_missing'), ('panic', 'panico', 'other'), ('presence', 'fuera_del_puesto', 'off_site')) z(src, kind, falta) loop
    v := gen_random_uuid();
    insert into public.alerts (id, company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail, kind)
    select v, st.company_id, st.id, x.p, x.beto, k.src, gen_random_uuid(), 'orange', 'Prueba ' || k.src, 'x', coalesce((select ak.kind from private.alert_kinds ak where ak.kind = k.kind), (select min(ak.kind) from private.alert_kinds ak))
      from public.sites st where st.id = x.s;
    r := pg_temp.cierra(pg_temp.adm(), v, 'fault', k.falta, 'vieja');
    select * into a from public.alerts where id = v;
    perform pg_temp.t('C17 ' || k.src || ': la falta sigue siendo de su guarda, también desde un APK anterior', r = 'ok' and pg_temp.quien(a) = 'Beto ' || k.falta, r || ' ' || pg_temp.quien(a));
  end loop;
end $f$;
create function pg_temp.c20(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.puesto(x); v text; n int;
begin
  perform pg_temp.t('C20 la ausencia ya se juntó al caso del puesto', exists (select 1 from public.alert_merged m where m.case_alert = a.id and m.source = 'late_start'));
  v := pg_temp.cierra_ausencia(pg_temp.adm(), x.t_juan, 'fault');
  select count(*) into n from public.alert_case_events e where e.site_id = x.s and e.outcome = 'fault' and e.guard_id = x.juan and e.fault_type = 'absent';
  perform pg_temp.t('C20 "Cerrar ausencia" cierra una, de tipo ausencia, a nombre de Juan', n = 1, v || ' · ' || n);
  a := pg_temp.puesto(x);
  perform pg_temp.t('C20 y la roja del puesto sigue', a.case_state <> 'closed' and a.severity = 'red' and a.resolved_at is null and v like '%La alerta del puesto sigue abierta.%', a.case_state || ' ' || v);
  set constraints all immediate; set constraints all deferred;
  v := pg_temp.cierra_ausencia(pg_temp.adm(), x.t_juan, 'fault');
  perform pg_temp.t('C20 la segunda vez dice en qué caso se decidió', v like 'ERROR 22023 No se cerró nada: esta ausencia ya se decidió en el caso #%: falta de Juan.', v);
end $f$;
create function pg_temp.c20b(p_s uuid) returns void language plpgsql as $f$
declare v text; a public.alerts; x pg_temp.escena := (select e from pg_temp.escena e where e.s = p_s);
begin
  -- Turnos muestra la ausencia apenas vence la tolerancia; el reloj que la avisa corre después.
  perform pg_temp.t('C20 todavía no hay ningún caso de Juan', not exists (select 1 from public.alerts q where q.site_id = x.s and q.fault_guard_id = x.juan));
  v := pg_temp.cierra_ausencia(pg_temp.adm(), x.t_juan, 'fault');
  a := pg_temp.suyo(x, 'Juan');
  perform pg_temp.t('C20 sin caso todavía, "Cerrar ausencia" lo abre y lo cierra a nombre de Juan', a.case_state = 'closed' and pg_temp.quien(a) = 'Juan absent' and v like '%Ausencia cerrada. Quedó en su caso%', v || ' ' || coalesce(pg_temp.quien(a), 'sin caso'));
end $f$;
create function pg_temp.c22(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.puesto(x); o uuid := gen_random_uuid(); u uuid; v text;
begin
  insert into public.companies (id, name) values (o, 'Otra Empresa');
  foreach u in array array[pg_temp.mk('company_admin', o, 'Otra'), x.beto, x.juan, pg_temp.mk('supervisor', current_setting('prueba.co')::uuid, 'Otro supervisor')] loop
    v := pg_temp.pantalla(u, a.id)::text;
    perform pg_temp.t('C22 ' || (select role || ' ' || full_name from public.profiles where id = u) || ' no puede leer de quién es la falta', v is null or v = 'null' or v like '%42501%' or not v like '%guard_id%', v);
  end loop;
  perform pg_temp.t('C22 el supervisor del sitio sí', pg_temp.pantalla(x.sahir, a.id) ->> 'name' = 'Juan', pg_temp.pantalla(x.sahir, a.id)::text);
end $f$;
create function pg_temp.c33(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.puesto(x); v text;
begin
  v := pg_temp.cierra(pg_temp.adm(), a.id, 'fault', 'absent', 'vieja');
  perform pg_temp.t('C33 APK anterior, caso que nadie había tocado: la primera llamada guarda a nombre de Juan', v = 'ok' and pg_temp.quien(pg_temp.puesto(x)) = 'Juan absent', v);
  v := pg_temp.cierra(pg_temp.adm(), a.id, 'fault', 'absent', 'vieja');
  perform pg_temp.t('C33 y repetirla no registra otra', (select count(*) from public.alert_case_events e where e.alert_id = a.id and e.kind = 'closed') = 1, v);
end $f$;
create function pg_temp.c34(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.puesto(x); v text;
begin
  update public.alerts set fault_guard_id = x.beto, suggested_fault = 'off_site', fault_shift_id = null where id = a.id;
  v := pg_temp.cierra(pg_temp.adm(), a.id, 'fault', 'off_site', 'vieja');
  perform pg_temp.t('C34 APK anterior con la persona recién cambiada: no guarda y dice qué hacer',
    v = 'No se guardó: la posible falta acaba de cambiar a Juan. Vuelva a intentarlo en un minuto.', v);
  perform pg_temp.reloj();
  v := pg_temp.cierra(pg_temp.adm(), a.id, 'fault', 'absent', 'vieja');
  perform pg_temp.t('C34 después de una vuelta del reloj, guarda', v = 'ok' and pg_temp.quien(pg_temp.puesto(x)) = 'Juan absent', v);
end $f$;
create function pg_temp.c34b(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.puesto(x); v text;
begin
  update public.alerts set fault_guard_id = x.beto, suggested_fault = 'off_site', fault_shift_id = null where id = a.id;
  v := pg_temp.cierra(pg_temp.adm(), a.id, 'justified', null, 'vieja');
  perform pg_temp.t('C34 como justificada guarda enseguida', v = 'ok' and (pg_temp.puesto(x)).case_state = 'closed', v);
end $f$;
create function pg_temp.c34c(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.puesto(x); v text;
begin
  v := pg_temp.cierra(pg_temp.adm(), a.id, 'fault', 'off_site', 'vieja');
  perform pg_temp.t('C34 APK anterior y nadie faltó: manda a la web', v = 'Según los registros nadie faltó. Ciérrelo como justificada, o registre la falta desde la web.', v);
  v := pg_temp.cierra(pg_temp.adm(), a.id, 'fault', 'off_site', x.beto::text, p_vio_falta => 'none');
  perform pg_temp.t('C34 desde la web, la administración puede no estar de acuerdo', v = 'ok' and pg_temp.quien(pg_temp.puesto(x)) = 'Beto off_site', v);
end $f$;
create function pg_temp.c35(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.puesto(x); v text;
begin
  v := pg_temp.cierra(pg_temp.adm(), a.id, 'justified');
  v := pg_temp.cambia_resultado(pg_temp.adm(), a.id, 'fault', 'absent', 'Se revisó con el sitio', (pg_temp.pantalla(pg_temp.adm(), a.id) ->> 'guard_id')::uuid);
  perform pg_temp.t('C35 de justificada a falta va a Juan, con su nombre a la vista', v = 'ok' and pg_temp.quien(pg_temp.puesto(x)) = 'Juan absent'
    and exists (select 1 from public.alert_messages m where m.alert_id = a.id and m.body like '%Falta de Juan: Ausencia%') and pg_temp.avisos(x, 'Beto') = 0, v || ' ' || pg_temp.quien(pg_temp.puesto(x)));
end $f$;
create function pg_temp.c36(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts;
begin
  select * into a from public.alerts z where z.site_id = x.s and z.source = 'late_start' order by z.created_at limit 1;
  perform pg_temp.t('C36 "No ha iniciado su turno" está por revisar', a.review_pending and a.guard_id = x.juan, a.title);
end $f$;
create function pg_temp.c37(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.puesto(x);
begin
  update public.alerts set guard_id = x.juan where id = a.id;
  perform pg_temp.reloj(2);
  perform pg_temp.t('C37 hablar con Juan no cambia de quién es la falta', pg_temp.quien(pg_temp.puesto(x)) = 'Juan absent');
  update public.alerts set guard_id = x.beto where id = a.id;
  perform pg_temp.reloj(2);
  perform pg_temp.t('C37 ni volver a hablar con Beto', pg_temp.quien(pg_temp.puesto(x)) = 'Juan absent' and (pg_temp.puesto(x)).guard_id = x.beto);
end $f$;
create function pg_temp.c21(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.puesto(x); b public.alerts; n int; m int; v text;
begin
  -- Un mensaje de resultado de cuando la falta se la ponían a Beto, y un caso cerrado con falta de él: así los deja escritos la migración.
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body, fault_guard_id)
  values (a.company_id, a.id, a.site_id, 'Josselyn', 'admin', 'resolved', 'Falta de Beto, de antes', x.beto);
  update public.alerts set suggested_fault = 'off_site', fault_guard_id = null, fault_shift_id = null where id = a.id returning * into a;
  select count(*) into n from public.push_outbox;
  select count(*) into m from public.alert_messages where author_role <> 'system';
  perform private.case_faults_tick();
  select * into b from public.alerts where id = a.id;
  perform pg_temp.t('C21 un caso abierto antes de publicar pasa a decir Juan', pg_temp.quien(b) = 'Juan absent', pg_temp.quien(b));
  perform pg_temp.t('C21 sin sonar, sin mandar avisos y sin cambiar de paso', (select count(*) from public.push_outbox) = n and (select count(*) from public.alert_messages where author_role <> 'system') = m
    and (b.severity, b.case_state, b.escalated_at, b.resolved_at, b.review_pending, b.title) is not distinct from (a.severity, a.case_state, a.escalated_at, a.resolved_at, a.review_pending, a.title));
  perform pg_temp.t('C43 la persona con quien se habla no cambia', b.guard_id = a.guard_id and b.guard_id is not null);
  for i in 1..5 loop perform private.case_faults_tick(); end loop;
  perform pg_temp.t('C43 tampoco en cada vuelta del reloj', (select z.guard_id from public.alerts z where z.id = a.id) = a.guard_id);
  v := pg_temp.lee(x.beto, 'select public.guard_alert_threads()::text');
  perform pg_temp.t('C46 un mensaje de falta de antes de publicar le sigue saliendo a su dueño', b.guard_id = x.beto and v like '%Falta de Beto, de antes%', left(v, 600));
  v := pg_temp.cierra(pg_temp.adm(), a.id, 'fault', 'absent', x.juan::text);
  update public.alerts set fault_guard_id = x.beto where id = a.id;
  perform private.case_faults_tick();
  perform pg_temp.t('C21 uno cerrado con falta conserva a su persona', (select z.fault_guard_id from public.alerts z where z.id = a.id) = x.beto);
end $f$;
create function pg_temp.c38(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.puesto(x); v text; n int; w int;
begin
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, x.sahir, 'Sahir', 'supervisor', 'message', 'Beto, llámeme por favor');
  v := pg_temp.cierra(pg_temp.adm(), a.id, 'fault', 'absent', x.juan::text, 'Juan no llegó ni avisó');
  perform pg_temp.como(pg_temp.adm());
  perform public.case_consequence_set(a.id, 'verbal', 'Hable con Juan', null, null, null);
  perform pg_temp.nadie();
  v := pg_temp.lee(x.juan, 'select public.guard_faults()::text');
  perform pg_temp.t('C38 Juan ve su falta, con su nota y su consecuencia', v like '%' || a.id || '%' and v like '%Juan no llegó ni avisó%' and v like '%Hable con Juan%', left(v, 500));
  v := pg_temp.lee(x.beto, 'select public.guard_faults()::text');
  perform pg_temp.t('C38 en las faltas de Beto no sale', v not like '%' || a.id || '%', left(v, 300));
  perform pg_temp.como(x.juan);
  perform public.fault_reply(a.id, 'Tenía permiso', gen_random_uuid());
  perform public.case_consequence_answer(a.id, 'disagree', 'No estoy de acuerdo', gen_random_uuid());
  perform pg_temp.nadie();
  perform pg_temp.t('C38 Juan responde y contesta la consecuencia', (select count(*) from public.alert_messages m where m.alert_id = a.id and m.author_id = x.juan and m.kind = 'fault_reply') = 2);
  v := pg_temp.lee(x.beto, 'select public.guard_alert_threads()::text');
  perform pg_temp.t('C44 Beto no recibe ningún texto que nombre la falta de Juan', v like '%' || a.id || '%' and v not like '%Juan no llegó%' and v not like '%Hable con%' and v not like '%permiso%'
    and v not like '%absent%' and v not like '%Falta de%', left(v, 900));
  perform pg_temp.t('C46 pero el mensaje normal del supervisor sí', v like '%Beto, llámeme por favor%', left(v, 900));
  
  perform pg_temp.como(x.beto); perform public.alert_mark_read(a.id); perform pg_temp.nadie();
  perform pg_temp.como(x.juan); perform public.fault_reply(a.id, 'Aquí está mi permiso', gen_random_uuid()); perform pg_temp.nadie();
  v := pg_temp.lee(x.beto, 'select t ->> ''unread'' from jsonb_array_elements(public.guard_alert_threads()) t where t ->> ''id'' = ''' || a.id || ''' or t ->> ''alert_id'' = ''' || a.id || '''');
  perform pg_temp.t('C44 ni "sin leer" por lo de Juan', v = 'false', v);
  -- C45: directo a la tabla, sin pasar por la app.
  perform pg_temp.t('C45 Beto y Juan leen la tabla de mensajes directo: cero filas', pg_temp.lee(x.beto, 'select count(*) from public.alert_messages') = '0'
    and pg_temp.lee(x.juan, 'select count(*) from public.alert_messages') = '0');
  select count(*) into n from public.alert_messages m where m.alert_id = a.id;
  perform pg_temp.t('C45 supervisor y administración, todas', pg_temp.lee(x.sahir, 'select count(*) from public.alert_messages where alert_id = ''' || a.id || '''') = n::text
    and pg_temp.lee(pg_temp.adm(), 'select count(*) from public.alert_messages where alert_id = ''' || a.id || '''') = n::text);
end $f$;
create function pg_temp.c40(x pg_temp.escena) returns void language plpgsql as $f$
declare v text := pg_temp.dice(pg_temp.adm(), (pg_temp.suyo(x, 'Juan')).id);
begin
  perform pg_temp.t('C40 con la falta ya cerrada no se toca, y el caso dice que los registros cambiaron', pg_temp.quien(pg_temp.suyo(x, 'Juan')) = 'Juan absent'
    and v like 'Los registros cambiaron: Juan recibió Garita a las 5:58 PM%Cambiar el resultado%', v);
end $f$;
create function pg_temp.cierra_juan(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.suyo(x, 'Juan'); v text;
begin
  v := pg_temp.cierra(pg_temp.adm(), a.id, 'fault', pg_temp.dato(a, 'falta'), x.juan::text);
  perform pg_temp.t(x.nombre || ' · se cierra como falta de Juan', v = 'ok', v);
end $f$;
create function pg_temp.justifica_juan(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.suyo(x, 'Juan'); v text;
begin
  v := pg_temp.cierra(pg_temp.adm(), a.id, 'justified', null, x.juan::text);
  perform pg_temp.t(x.nombre || ' · se cierra como justificada', v = 'ok', v);
end $f$;
create function pg_temp.c41(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.suyo(x, 'Juan'); v text;
begin
  v := pg_temp.cierra(pg_temp.adm(), a.id, 'justified', null, x.juan::text);
  update public.guard_sites set post_id = x.p2 where guard_id = x.juan and site_id = x.s;
  v := v || pg_temp.reabre(pg_temp.adm(), a.id);
  perform pg_temp.t('C41 si después le cambian el puesto fijo y se reabre, sigue valiendo ese turno', v = 'okok' and pg_temp.quien(pg_temp.suyo(x, 'Juan')) = 'Juan absent', v || pg_temp.faltas(x.s));
end $f$;
create function pg_temp.foto(x pg_temp.escena) returns text language sql as $f$
  select md5(string_agg(to_jsonb(a)::text, '' order by a.id) || (select count(*) from public.alert_messages m where m.site_id = x.s) || '/' || (select count(*) from public.push_outbox o where o.data ->> 'site_id' = x.s::text))
    from public.alerts a where a.site_id = x.s $f$;
create function pg_temp.c42(x pg_temp.escena) returns void language plpgsql as $f$
declare v text := pg_temp.foto(x); g text := (select string_agg(a.guard_id::text, ',' order by a.id) from public.alerts a where a.site_id = x.s);
begin
  for i in 1..10 loop perform private.case_faults_tick(); end loop;
  perform pg_temp.t('C42 diez vueltas sin cambios: ni un mensaje, ni un aviso, ni un caso de más', pg_temp.foto(x) = v);
  perform pg_temp.t('C43 con quién se habla queda igual', (select string_agg(a.guard_id::text, ',' order by a.id) from public.alerts a where a.site_id = x.s) = g and (pg_temp.puesto(x)).guard_id = x.beto);
end $f$;
create function pg_temp.c47(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.puesto(x); v text;
begin
  perform pg_temp.viejo(x);
  perform pg_temp.como(pg_temp.adm()); perform public.case_consequence_set(a.id, 'verbal', 'Hable con Beto', null, null, null); perform pg_temp.nadie();
  v := pg_temp.cambia_resultado(pg_temp.adm(), a.id, 'fault', 'absent', 'Era Juan quien debía llegar', x.juan);
  perform pg_temp.t('C47 la falta pasa de Beto a Juan', v = 'ok' and pg_temp.quien(pg_temp.puesto(x)) = 'Juan absent', v || ' ' || pg_temp.quien(pg_temp.puesto(x)));
  v := pg_temp.lee(x.beto, 'select string_agg(t ->> ''status'' || '' '' || coalesce(t ->> ''note'', ''''), '' '') || '' / '' || public.guard_faults()::text from jsonb_array_elements(public.guard_faults()) t');
  perform pg_temp.t('C47 Beto la ve anulada, sin la nota de Juan', v is not null and v not like 'active%' and v not like '%Juan%', left(v, 700));
  v := pg_temp.lee(x.juan, 'select string_agg(t ->> ''status'', '','') from jsonb_array_elements(public.guard_faults()) t');
  perform pg_temp.t('C47 Juan la ve registrada', v = 'active', v);
  perform pg_temp.t('C47 la consecuencia de Beto queda anulada', (select c.state from public.case_consequences c where c.alert_id = a.id) = 'void');
  perform pg_temp.t('C47 a Beto le avisa que se anuló y a Juan que se registró', pg_temp.avisos(x, 'Juan') = 1
    and exists (select 1 from public.push_outbox o where o.user_id = x.beto and o.title = 'Se anuló una falta de su historial' and o.body = 'Garita. Está en Mis faltas, en Inicio.'));
end $f$;
create function pg_temp.c50(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.puesto(x); b public.alerts := pg_temp.suyo(x, 'Beto');
begin
  update public.alerts set case_state = 'open', escalated_at = null, resolved_at = private.reloj_prueba(), review_pending = true, fault_guard_id = null, suggested_fault = null, fault_shift_id = null where id in (a.id, b.id);
  perform pg_temp.reloj();
  perform pg_temp.t('C50 por decidir, sin subir y con la causa terminada: el reloj lo pone al día', pg_temp.quien(pg_temp.puesto(x)) = 'Juan absent', pg_temp.quien(pg_temp.puesto(x)));
  select * into b from public.alerts where id = b.id;
  perform pg_temp.t('C50 y al amarillo también', b.severity = 'yellow' and pg_temp.quien(b) = 'Beto off_site', b.severity || ' ' || pg_temp.quien(b));
  -- C51: ni los cerrados ni los ya revisados.
  update public.alerts set fault_guard_id = x.luis, reviewed_at = private.reloj_prueba() where id = b.id;
  update public.alerts set fault_guard_id = x.luis, case_state = 'closed', closed_at = private.reloj_prueba() where id = a.id;
  perform pg_temp.reloj();
  perform pg_temp.t('C51 el reloj no toca los cerrados ni los ya revisados', (select count(*) from public.alerts z where z.id in (a.id, b.id) and z.fault_guard_id = x.luis) = 2);
end $f$;
create function pg_temp.c51(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.puesto(x); v_def text; n int;
begin
  update public.alerts set fault_guard_id = null, suggested_fault = null, fault_shift_id = null where site_id = x.s;
  v_def := pg_get_functiondef('private.case_shifts(public.alerts)'::regprocedure);
  -- Un caso de otro sitio que revienta al preguntar por él.
  execute regexp_replace(v_def, 'with k as \(', format('with k as (select a.source, a.source_id, a.created_at as at from (select 1 / case when a.site_id = (select z.site_id from public.alerts z where z.source = ''relief'' and z.case_state <> ''closed'' and z.reviewed_at is null and z.resolved_at is null and z.site_id <> %L order by z.created_at limit 1) then 0 else 1 end) boom union all ', x.s));
  perform pg_temp.reloj();
  execute v_def;
  perform pg_temp.t('C51 uno que falla no detiene a los demás', pg_temp.quien(pg_temp.puesto(x)) = 'Juan absent', pg_temp.quien(pg_temp.puesto(x)));
end $f$;
create function pg_temp.c52(x pg_temp.escena) returns void language plpgsql as $f$
begin perform pg_temp.mismo(x, (pg_temp.puesto(x)).id, 'Juan', 'absent'); end $f$;
create function pg_temp.c63(x pg_temp.escena) returns void language plpgsql as $f$
begin perform pg_temp.mismo(x, (pg_temp.suyo(x, 'Juan')).id, 'Juan', 'absent'); end $f$;
create function pg_temp.c53(x pg_temp.escena) returns void language plpgsql as $f$
declare g record; a public.alerts := pg_temp.puesto(x);
begin
  select count(*) as n, max(q.alone) as solo into g from private.case_gaps(a) q where q.guard_id = x.beto;
  perform pg_temp.t('C53 un tramo de 20 min', g.solo = interval '20 minutes', g.n || ' ' || g.solo);
end $f$;
create function pg_temp.turnos_dice(x pg_temp.escena, p_out text) returns void language plpgsql as $f$
declare j jsonb := private.shift_facts(x.t_juan);
begin
  perform pg_temp.t(x.nombre || ' · Turnos la muestra decidida', exists (select 1 from public.shift_events e where e.shift_id = x.t_juan and e.event = 'absence_closed' and e.outcome = p_out and e.guard_id = x.juan)
    and pg_temp.estado(j) = case p_out when 'fault' then 'falta' else 'falta_justificada' end, pg_temp.estado(j) || ' ' || j);
end $f$;
create function pg_temp.c55(x pg_temp.escena) returns void language plpgsql as $f$ begin perform pg_temp.cierra_juan(x); perform pg_temp.turnos_dice(x, 'fault'); end $f$;
create function pg_temp.c55j(x pg_temp.escena) returns void language plpgsql as $f$ begin perform pg_temp.justifica_juan(x); perform pg_temp.turnos_dice(x, 'justified'); end $f$;
create function pg_temp.c56(x pg_temp.escena) returns void language plpgsql as $f$
declare v text; n int := (select count(*) from public.alerts where site_id = x.s);
begin
  perform pg_temp.cierra_juan(x); perform pg_temp.turnos_dice(x, 'fault');
  set constraints all immediate; set constraints all deferred;
  v := pg_temp.cierra_ausencia(pg_temp.adm(), x.t_juan, 'fault');
  perform pg_temp.t('C56 "Cerrar ausencia" dice con error en qué caso, y no abre otro', v like 'ERROR 22023 No se cerró nada: esta ausencia ya se decidió en el caso #%' and (select count(*) from public.alerts where site_id = x.s) = n, v);
end $f$;
create function pg_temp.c57(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.suyo(x, 'Beto'); v text;
begin
  v := pg_temp.cierra(pg_temp.adm(), a.id, 'fault', 'off_site', x.beto::text);
  perform pg_temp.t('C57 decidir un "fuera del sitio" no marca ninguna ausencia', v = 'ok' and not exists (select 1 from public.shift_events e where e.site_id = x.s and e.event = 'absence_closed'), v);
end $f$;
create function pg_temp.c58(x pg_temp.escena) returns void language plpgsql as $f$
declare j jsonb := private.shift_facts(x.t_juan); v text := pg_temp.dice(pg_temp.adm(), (pg_temp.suyo(x, 'Juan')).id);
begin
  perform pg_temp.t(x.nombre || ' · Turnos no dice que Luis llegó tarde ni que su ausencia se cerró', pg_temp.estado(j) not like '%late%' and pg_temp.estado(j) not like '%tarde%'
    and coalesce((j ->> 'late_min')::int, 0) = 0 and j ->> 'absence_outcome' is null and j ->> 'closed_outcome' is null, pg_temp.estado(j) || ' ' || j);
  perform pg_temp.t(x.nombre || ' · Turnos sabe a qué hora se lo dieron y de quién era', j ->> 'assigned_from' = x.juan::text and j ->> 'absence_of' = x.juan::text and (j ->> 'assigned_at')::timestamptz = pg_temp.a_las(30), j::text);
end $f$;
create function pg_temp.c58d(x pg_temp.escena) returns void language plpgsql as $f$
declare v text := pg_temp.dice(pg_temp.adm(), (pg_temp.suyo(x, 'Juan')).id);
begin
  perform pg_temp.t('C58 el cuadro lo cuenta', v like '%A las 6:30 PM le dieron este turno a Luis. La ausencia es de Juan, que lo tenía a las 6:00 PM. A Luis no se le propone falta.%', v);
end $f$;
create function pg_temp.c60(x pg_temp.escena) returns void language plpgsql as $f$
declare v text; o uuid := gen_random_uuid(); u uuid;
begin
  perform pg_temp.t('C60 el cambio queda escrito, con quién lo hizo y a qué hora', (select count(*) from public.shift_guard_changes c where c.shift_id = x.t_juan and c.old_guard_id = x.juan and c.new_guard_id = x.luis
     and c.changed_by = pg_temp.adm() and c.changed_at = pg_temp.a_las(30)) = 1);
  v := pg_temp.lee(pg_temp.adm(), 'update public.shift_guard_changes set changed_at = now() returning ''cambió''');
  perform pg_temp.t('C60 no se puede editar', v is null or v like 'ERROR%', v);
  v := pg_temp.lee(pg_temp.adm(), 'delete from public.shift_guard_changes returning ''borró''');
  perform pg_temp.t('C60 ni borrar', v is null or v like 'ERROR%', v);
  insert into public.companies (id, name) values (o, 'Otra Empresa 60'); u := pg_temp.mk('company_admin', o, 'Otra 60');
  perform pg_temp.t('C60 la administración la lee, otra empresa y el guarda no', pg_temp.lee(pg_temp.adm(), 'select count(*) from public.shift_guard_changes where shift_id = ''' || x.t_juan || '''') = '1'
    and pg_temp.lee(u, 'select count(*) from public.shift_guard_changes') = '0' and pg_temp.lee(x.juan, 'select count(*) from public.shift_guard_changes') = '0');
end $f$;
create function pg_temp.c74(x pg_temp.escena) returns void language plpgsql as $f$
declare v text := pg_temp.dice(pg_temp.adm(), (pg_temp.puesto(x)).id);
begin
  perform pg_temp.t(x.nombre || ' · no se propone otra vez y dice en qué caso está', pg_temp.casos_de(x, 'Juan') = 1 and v ~ ' ya se decidió en su caso #\d+\.', pg_temp.casos_de(x, 'Juan') || ' ' || v);
end $f$;
create function pg_temp.al_final() returns void language sql as $f$
  -- En ninguna escena queda un puesto con dos guardas: las casillas "no pasa" no se pueden armar.
  select pg_temp.t('C66b un puesto nunca lo tienen dos a la vez', not exists (select 1 from public.post_stays t join pg_temp.escena x on x.p = t.post_id where t.ended_at is null group by t.post_id having count(*) > 1)) $f$;

create function pg_temp.c78(x pg_temp.escena) returns void language plpgsql as $f$
begin perform pg_temp.como(pg_temp.adm()); update public.profiles set active = false where id = x.beto; perform pg_temp.nadie(); end $f$;
-- C79: un caso de cada clase para la misma ausencia, y se van quitando del primero al último.
create function pg_temp.otro_caso(a public.alerts, p_source text, p_key uuid, p_min int, p_escrita boolean, p_estado text default 'open', p_rol text default null) returns uuid language plpgsql as $f$
declare v uuid := gen_random_uuid();
begin
  insert into public.alerts select (jsonb_populate_record(a, jsonb_build_object('id', v, 'source', p_source, 'source_id', p_key, 'case_no', null, 'created_at', a.created_at + make_interval(mins => p_min),
    'fault_shift_id', case when p_escrita then a.fault_shift_id end, 'fault_guard_id', case when p_escrita then a.fault_guard_id end, 'case_state', p_estado, 'closed_role', p_rol))).*;
  return v;
end $f$;
create function pg_temp.c79(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.puesto(x); v_decidido uuid; v_sistema uuid; v_propio uuid; v_escrito uuid; v_aviso uuid; v_aviso2 uuid;
begin
  set local session_replication_role = replica;  -- filas sueltas: aquí solo se mira en cuál vive
  v_aviso := pg_temp.otro_caso(a, 'late_start', md5(x.t_juan::text || '|late')::uuid, 4, false);
  v_aviso2 := pg_temp.otro_caso(a, 'late_start', md5(x.t_juan::text || '|30')::uuid, 5, false);
  v_escrito := pg_temp.otro_caso(a, 'relief', gen_random_uuid(), 6, true);
  v_propio := pg_temp.otro_caso(a, 'late_start', md5(x.t_juan::text || '|aparte')::uuid, 7, false);
  v_sistema := pg_temp.otro_caso(a, 'relief', gen_random_uuid(), -9, true, 'closed', 'system');
  v_decidido := pg_temp.otro_caso(a, 'relief', gen_random_uuid(), 9, true, 'closed', 'admin');
  set local session_replication_role = origin;
  perform pg_temp.t('C79 primero, donde una persona ya decidió', pg_temp.casa(x) = v_decidido);
  set local session_replication_role = replica; delete from public.alerts where id = v_decidido;
  perform pg_temp.t('C79 después, su caso propio; el que cerró el sistema no cuenta', pg_temp.casa(x) = v_propio);
  delete from public.alerts where id = v_propio;
  perform pg_temp.t('C79 después, donde ya está escrita, el más antiguo', pg_temp.casa(x) = a.id);
  update public.alerts set fault_shift_id = null, fault_guard_id = null where id = a.id;
  perform pg_temp.t('C79 si ese ya no la dice, el otro que sí', pg_temp.casa(x) = v_escrito);
  delete from public.alerts where id = v_escrito;
  perform pg_temp.t('C79 después, su aviso de "no ha iniciado su turno", el más antiguo', pg_temp.casa(x) = v_aviso);
  delete from public.alerts where id in (v_aviso, v_aviso2);
  perform pg_temp.t('C79 y al final, el caso al que se juntó ese aviso', pg_temp.casa(x) = a.id);
  set local session_replication_role = origin;
end $f$;
create function pg_temp.casa(x pg_temp.escena) returns uuid language sql as $f$
  select (private.fault_home_shift(x.s, x.t_juan, x.juan, pg_temp.a_las(0))).id $f$;
create function pg_temp.c80(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.suyo(x, 'Juan');
begin
  perform pg_temp.t('C80 el aviso estaba abierto', a.source = 'late_start' and a.resolved_at is null and pg_temp.quien(a) = 'Juan absent', pg_temp.quien(a));
  perform pg_temp.como(x.sahir); perform public.mark_arrival(x.t_juan, 'Lo vi entrar'); perform pg_temp.nadie();
  select * into a from public.alerts where id = a.id;
  perform pg_temp.t('C80 "Marcar llegada" lo cierra diciendo tarde, sin esperar al reloj', a.resolved_at is not null and pg_temp.quien(a) = 'Juan late', pg_temp.quien(a));
end $f$;
create function pg_temp.c81_cierra(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.suyo(x, 'Juan'); v text := pg_temp.cierra_ausencia(pg_temp.adm(), x.t_juan, 'fault');
begin
  perform pg_temp.t(x.nombre || ' · la naranja ya había sonado y subido', a.severity = 'orange' and a.step > 1, a.title || ' ' || a.severity || ' ' || a.step);
  perform pg_temp.t(x.nombre || ' · se cerró esa misma', v not like 'ERROR%' and (select z.case_state from public.alerts z where z.id = a.id) = 'closed', v);
end $f$;
create function pg_temp.roja(x pg_temp.escena) returns public.alerts language sql as $f$
  select a from public.alerts a where a.post_id = x.p and a.severity = 'red' and a.source = 'relief' order by a.created_at limit 1 $f$;
create function pg_temp.c81a(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.roja(x);
begin
  perform pg_temp.t('C81 decidida la ausencia, no nace "no ha iniciado su turno"', not exists (select 1 from public.alerts z where z.site_id = x.s and z.source = 'late_start' and z.severity in ('orange', 'red')));
  perform pg_temp.t('C81 la roja del puesto nace a su hora y empieza por supervisión', a.created_at between pg_temp.a_las(15) and pg_temp.a_las(20) and a.step_from is null and a.step = 1, a.title || ' ' || a.created_at || ' ' || a.step);
end $f$;
create function pg_temp.c81b(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.roja(x);
begin
  perform pg_temp.t('C81b la roja sigue en el paso de la naranja, no vuelve a supervisión', a.created_at between pg_temp.a_las(29) and pg_temp.a_las(35) and a.step >= (pg_temp.suyo(x, 'Juan')).step
    and (pg_temp.suyo(x, 'Juan')).step > 1 and a.step_from = (pg_temp.suyo(x, 'Juan')).id, a.title || ' ' || a.created_at || ' ' || a.step || ' ' || coalesce(a.step_from::text, 'sin heredar'));
end $f$;
-- Lo que Juan hizo sin señal entra mientras la administración mira el caso; con el reloj de cada minuto antes de que guarde, o sin él.
create function pg_temp.c82(x pg_temp.escena, p_reloj boolean) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.suyo(x, 'Juan'); v text;
begin
  perform pg_temp.t('C82 antes proponía la falta de Juan', pg_temp.quien(a) = 'Juan absent', pg_temp.quien(a));
  perform pg_temp.hace(x, row(0, x.n, 0, 'recibe', 'Juan', '34')::pg_temp.paso);  -- recibió a las 6:01
  if p_reloj then perform pg_temp.reloj(); end if;
  v := pg_temp.cierra(pg_temp.adm(), a.id, 'fault', 'absent', x.juan::text);
  select * into a from public.alerts where id = a.id;
  perform pg_temp.t('C82 no guarda la falta y dice por qué' || case when p_reloj then ', también cuando el reloj ya la borró del caso' else '' end,
    v = 'No se guardó: según los registros ya no es falta de Juan. Revise el caso y vuelva a cerrarlo.' and a.case_outcome is distinct from 'fault', v || ' · ' || pg_temp.quien(a) || ' · ' || pg_temp.dice(pg_temp.adm(), a.id));
end $f$;
create function pg_temp.c82(x pg_temp.escena) returns void language sql as $f$ select pg_temp.c82(x, false) $f$;
create function pg_temp.c82b(x pg_temp.escena) returns void language sql as $f$ select pg_temp.c82(x, true) $f$;
create function pg_temp.c86(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.puesto(x); v text;
begin
  v := pg_temp.cierra(pg_temp.adm(), a.id, 'fault', 'off_site', x.juan::text, p_vio_falta => 'none');
  perform pg_temp.t('C86 en contra de los registros solo se le puede poner a la persona del caso', v = 'No se guardó: este caso no es de Juan. Revíselo y vuelva a cerrarlo.', v);
  v := pg_temp.cierra(pg_temp.adm(), a.id, 'fault', 'off_site', x.beto::text, p_vio_falta => 'none');
  perform pg_temp.t('C86 vio que nadie faltó y la registra igual: queda', v = 'ok' and pg_temp.quien(pg_temp.puesto(x)) = 'Beto off_site', v);
  for i in 1..2 loop perform pg_temp.reloj(); end loop;
  v := pg_temp.cambia_resultado(pg_temp.adm(), a.id, 'fault', 'late', 'Era llegada tarde', x.beto, 'none');
  perform pg_temp.t('C86 y ya cerrado se le puede cambiar el tipo', v = 'ok' and pg_temp.quien(pg_temp.puesto(x)) = 'Beto late', v || ' ' || pg_temp.quien(pg_temp.puesto(x)));
end $f$;
create function pg_temp.c87(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.puesto(x); v text;
begin
  perform pg_temp.t('C87 antes decía que nadie faltó', pg_temp.pantalla(pg_temp.adm(), a.id) ->> 'guard_id' is null, pg_temp.dice(pg_temp.adm(), a.id));
  update public.shifts set cancelled = false where id = x.t_juan;  -- el turno de Juan se había cancelado por error y lo devuelven
  for i in 1..2 loop
    v := pg_temp.cierra(pg_temp.adm(), a.id, 'fault', 'off_site', a.guard_id::text, p_vio_falta => 'none');
    perform pg_temp.t('C87 vio que nadie faltó y ahora hay una propuesta: no guarda y dice cuál' || case i when 2 then ', también después del reloj' else '' end,
      v = 'No se guardó: ahora los registros sí muestran una posible falta de Juan: ausencia. Revise el caso y vuelva a cerrarlo.' and (pg_temp.puesto(x)).case_outcome is distinct from 'fault', v);
    perform pg_temp.reloj();
  end loop;
end $f$;
create function pg_temp.c88b(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.suyo(x, 'Juan'); v text;
begin
  v := pg_temp.cierra(pg_temp.adm(), a.id, 'justified');
  perform pg_temp.hace(x, row(0, x.n, 0, 'recibe', 'Juan', '15')::pg_temp.paso);  -- recibió a las 6:20
  for i in 1..2 loop
    v := pg_temp.cambia_resultado(pg_temp.adm(), a.id, 'fault', 'absent', 'No tenía permiso', x.juan);
    perform pg_temp.t('C88 ya cerrado, al cambiar el resultado, igual' || case i when 2 then ', también después del reloj' else '' end,
      v = 'No se guardó: la posible falta de Juan ahora es llegada tarde, no ausencia. Revise el caso y vuelva a cerrarlo.' and (select z.case_outcome from public.alerts z where z.id = a.id) = 'justified', v);
    perform pg_temp.reloj();
  end loop;
end $f$;
create function pg_temp.c88(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.suyo(x, 'Juan'); v text;
begin
  perform pg_temp.hace(x, row(0, x.n, 0, 'recibe', 'Juan', '15')::pg_temp.paso);  -- recibió a las 6:20
  for i in 1..2 loop
    v := pg_temp.cierra(pg_temp.adm(), a.id, 'fault', 'absent', x.juan::text);
    perform pg_temp.t('C88 la misma persona, otra falta: no guarda y dice cuál es ahora' || case i when 2 then ', también después del reloj' else '' end,
      v = 'No se guardó: la posible falta de Juan ahora es llegada tarde, no ausencia. Revise el caso y vuelva a cerrarlo.' and (select z.case_outcome from public.alerts z where z.id = a.id) is distinct from 'fault', v);
    perform pg_temp.reloj();
  end loop;
  v := pg_temp.cierra(pg_temp.adm(), a.id, 'fault', 'absent', x.juan::text, p_vio_falta => 'late');
  perform pg_temp.t('C88 si vio la de ahora y elige otra, vale lo que eligió', v = 'ok', v);
end $f$;
create function pg_temp.c83(x pg_temp.escena) returns void language plpgsql as $f$
declare q text := 'select concat_ws(''|'', status, late_minutes, assigned_at, assigned_from, absence_of) from public.shift_log where shift_id = ''' || x.t_juan || '''';
  h text := 'select (private.shift_facts(''' || x.t_juan || ''') - ''guard_id'')::text'; v text; j jsonb;
begin
  for i in 1..2 loop
    v := pg_temp.lee(pg_temp.adm(), q);
    perform pg_temp.t('C83 Turnos le dice lo mismo a administración y a supervisión' || case i when 2 then ', también sin la foto guardada' else '' end,
      v like 'a_tiempo|60|%|Juan|Juan' and pg_temp.lee(x.sahir, q) = v, concat_ws(' · ', v, pg_temp.lee(x.sahir, q)));
    select n.facts into j from private.shift_snapshots n where n.shift_id = x.t_juan;
    if i = 1 then
      perform pg_temp.t('C83 lo guardado, que leen supervisión y monitoreo, no lleva nombres de antes', j ->> 'assigned_from' = x.juan::text and j::text not like '%Juan%', j::text);
    end if;
    delete from private.shift_snapshots where shift_id = x.t_juan;
  end loop;
  perform pg_temp.t('C83 a quien no puede ver a Juan no le sale su nombre: el propio Luis', coalesce(pg_temp.lee(x.luis, q), '') not like '%Juan%', pg_temp.lee(x.luis, q));
  perform pg_temp.t('C83 y ninguno de los tres hechos cambia según quién pregunta', (private.shift_facts(x.t_juan) ->> 'assigned_at') = pg_temp.lee(x.sahir, 'select private.shift_facts(''' || x.t_juan || ''') ->> ''assigned_at''')
    and pg_temp.lee(x.luis, 'select private.shift_facts(''' || x.t_juan || ''') ->> ''late_min''') = '0', pg_temp.lee(x.luis, h));
  perform private.shift_snapshot_refresh(x.t_juan);
  -- La puntualidad que miran supervisión y monitoreo en el sitio.
  perform pg_temp.t('C83 la puntualidad del sitio no le cuenta tarde a Luis', (select string_agg(z ->> 'late_min', ',') from jsonb_path_query(private.site_punctuality(x.s), 'strict $.** ? (@.shift_id == $t)', jsonb_build_object('t', x.t_juan)) z) = '0',
    private.site_punctuality(x.s)::text);
end $f$;
create function pg_temp.c85(x pg_temp.escena) returns void language plpgsql as $f$
declare v text; n int := (select count(*) from public.alerts where site_id = x.s);
begin
  v := pg_temp.cierra_ausencia(pg_temp.adm(), x.t_juan, 'justified');
  perform pg_temp.t('C85 antes de vencer la tolerancia da error, y no abre nada', v = 'ERROR 22023 No se cerró nada: todavía no vence la tolerancia de este turno.' and (select count(*) from public.alerts where site_id = x.s) = n, v);
end $f$;
-- El cuadro de Turnos se abrió con "Ausencia de Juan" y él inició o recibió tarde antes de que guardaran.
create function pg_temp.c85c(x pg_temp.escena) returns void language plpgsql as $f$
declare v text; k text; n int := (select count(*) from public.alerts where site_id = x.s);
begin
  foreach k in array array['fault', 'justified'] loop
    v := pg_temp.cierra_ausencia(pg_temp.adm(), x.t_juan, k);
    perform pg_temp.t(x.nombre || ': da error, dice por qué y no registra otra falta (' || k || ')', v like 'ERROR 22023 No se cerró nada. %Juan%6:20 PM%'
      and (select count(*) from public.alerts where site_id = x.s) = n and not exists (select 1 from public.alerts z where z.site_id = x.s and z.case_outcome is not null), v);
  end loop;
end $f$;
create function pg_temp.c85b(x pg_temp.escena) returns void language plpgsql as $f$
declare v text := pg_temp.cierra_ausencia(pg_temp.adm(), x.t_juan, 'fault');
begin
  perform pg_temp.t('C85 si no fue ausencia da error y dice qué pasó', v like 'ERROR 22023 No se cerró nada. %Garita ya la tenía Ana%', v);
end $f$;

insert into pg_temp.guiones (nombre, guion, sin_relevo, doble, nunca) values
 ('C1 Beto entregó a su hora, Juan no llegó y Ana recibió', '0 entrega Beto; 60 recibe Ana; 65 mira Juan absent; 65 prueba c1', false, false, false),
 ('C2 cubrió el supervisor', '0 entrega Beto; 20 mandan Sahir; 40 llega Sahir; 45 mira Juan absent', false, false, false),
 ('C3 el supervisor iba y antes recibió Ana', '0 entrega Beto; 20 mandan Sahir; 40 recibe Ana; 45 mira Juan absent', false, false, false),
 ('C4 Juan llegó tarde, con el caso en administración', '0 entrega Beto; 10 sql update public.alerts set case_state = ''escalated'', escalated_at = private.reloj_prueba() where site_id = :s and case_state <> ''closed''; 20 inicia Juan; 20 recibe Juan; 25 mira Juan late; 25 dice Posible falta de Juan: llegada tarde. Recibió Garita a las 6:20 PM, 20 min después de su hora. Usted decide.', false, false, false),
 ('C5 Beto se fue antes y Juan llegó a su hora', '-40 entrega Beto; -20 sql update public.alerts set case_state = ''escalated'', escalated_at = private.reloj_prueba() where site_id = :s and case_state <> ''closed''; 0 inicia Juan; 0 recibe Juan; 5 mira Beto off_site; 5 dice Posible falta de Beto: dejó Garita sola a las 5:20 PM, 40 min antes de terminar. Usted decide.', false, false, false),
 ('C6 Beto se fue antes y Juan no llegó', '-40 entrega Beto; 30 recibe Ana; 35 mira Beto off_site + Juan absent; 35 caso Juan absent; 40 prueba c6', false, false, false),
 ('C7 Beto se fue 3 min antes', '-3 entrega Beto; 30 recibe Ana; 35 mira Juan absent', false, false, false),
 ('C8 Beto se quedó 4 horas', '-600 sql update public.site_posts set shift_hours = 18 where id = :p; 240 entrega Beto; 246 recibe Ana; 250 mira Juan absent', false, false, false),
 ('C9 no había relevo programado', '0 entrega Beto; 30 recibe Ana; 35 mira nadie; 35 dice Según los registros nadie faltó: Beto entregó a las 6:00 PM, a su hora, y no había relevo programado.', true, false, false),
 ('C10 la administración le cerró el turno a Beto y Juan no llegó', '-30 cierran Beto; 30 recibe Ana; 35 mira Beto off_site + Juan absent', false, false, false),
 ('C11 Beto se fue a mitad de turno y Ana recibió', '-50 sale Beto; -20 recibe Ana; -15 mira Beto off_site; -15 prueba c11', true, false, false),
 ('C11b y su "fuera del puesto" quedó por decidir', '-55 sale Beto; 30 recibe Ana; 35 prueba c11', true, false, false),
 ('C12 Juan ya tiene su propio caso', '60 entrega Beto; 55 prueba c12; 90 recibe Ana; 95 prueba c12b', false, false, false),
 ('C13 dos turnos seguidos sin nadie', '0 entrega Beto; 1 sql update public.shifts set ends_at = pg_temp.a_las(60) where id = :j; 2 sql insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) select company_id, site_id, id, (select luis from pg_temp.escena where p = :p), pg_temp.a_las(60), pg_temp.a_las(700) from public.site_posts where id = :p; 120 recibe Ana; 125 mira Juan absent + Luis absent', false, false, false),
 ('C14 el relevo no llegó y Beto sigue', '36 prueba c14', false, false, false),
 ('C15 la persona cambió entre abrir y guardar', '0 entrega Beto; 30 recibe Ana; 35 prueba c15', false, false, false),
 ('C16 reabrir un caso viejo', '0 entrega Beto; 30 recibe Ana; 35 prueba c16', false, false, false),
 ('C17 lo que no es de un puesto', '-30 prueba c17', false, false, false),
 ('C18 turno cancelado', '0 entrega Beto; -30 sql update public.shifts set cancelled = true where id = :j; 30 recibe Ana; 35 mira nadie', false, false, false),
 ('C18b turno de cobertura', '0 entrega Beto; -30 sql update public.shifts set notes = ''Cobertura: prueba'' where id = :j; 30 recibe Ana; 35 mira nadie', false, false, false),
 ('C19 puesto que nunca tuvo a nadie', '-50 sql update public.shifts set cancelled = true where id = :b; 30 recibe Ana; 35 mira Juan absent', false, false, true),
 ('C20 cerrar la ausencia desde Turnos con el puesto solo', '0 entrega Beto; 30 prueba c20', false, false, false),
 ('C22 quién puede preguntar', '0 entrega Beto; 30 recibe Ana; 35 prueba c22', false, false, false),
 ('C26 Juan inició y nunca recibió', '0 entrega Beto; 0 inicia Juan; 60 recibe Ana; 65 mira Juan not_received; 65 dice Posible falta de Juan: no recibió el puesto. Inició turno a las 6:00 PM y nunca recibió Garita. Usted decide.', false, false, false),
 ('C26b y después se fue', '0 entrega Beto; 0 inicia Juan; 20 sale Juan; 60 recibe Ana; 65 mira Juan not_received', false, false, false),
 ('C27 turno doble, entregó 3 horas después', '180 entrega Beto; 210 recibe Ana; 215 mira Beto off_site', false, true, false),
 ('C27b turno doble completo', '1 sql update public.shifts set ends_at = pg_temp.a_las(120) where id = :j; 120 entrega Beto; 150 recibe Ana; 155 mira nadie', false, true, false),
 ('C28 Beto pasó a Portón', '-40 cambia Beto; -10 recibe Ana; -5 mira nadie; -5 dice Beto pasó de Garita a Portón a las 5:20 PM. El sistema no guarda quién lo ordenó: si nadie lo autorizó, puede registrar la falta.', true, false, false),
 ('C29 a Beto lo mandaron a cubrir', '-40 mandan Beto Portón; -38 llega Beto; -37 recibe Beto Portón; -10 recibe Ana; -5 caso nadie; -5 dice porque Sahir lo mandó a cubrir Portón', true, false, false),
 ('C30 Juan recibió otro puesto', '0 entrega Beto; 0 inicia Juan; 1 recibe Juan Portón; 30 recibe Ana; 35 mira nadie; 35 dice Juan recibió Portón a las 6:01 PM en vez de Garita', false, false, false),
 ('C31 Eva, enviada, recibió y se fue antes', '0 entrega Beto; 15 mandan Eva; 30 recibe Eva; 90 entrega Eva; 135 recibe Ana; 140 mira Eva off_site + Juan absent', false, false, false),
 ('C31b Eva llegó, no recibió y se fue', '0 entrega Beto; 15 mandan Eva; 30 llega Eva; 90 sale Eva; 135 recibe Ana; 140 mira Eva off_site + Juan absent', false, false, false),
 ('C32 el supervisor que cubría se fue', '0 entrega Beto; 20 mandan Sahir; 30 llega Sahir; 90 deja Sahir; 120 recibe Ana; 125 mira Juan absent; 125 dice Sahir cubría Garita y se fue a las 7:30 PM sin que nadie recibiera. Lo revisa la administración.', false, false, false),
 ('C33 APK anterior', '0 entrega Beto; 30 recibe Ana; 35 prueba c33', false, false, false),
 ('C34 APK anterior con un rechazo', '0 entrega Beto; 30 recibe Ana; 35 prueba c34', false, false, false),
 ('C34b APK anterior, justificada', '0 entrega Beto; 30 recibe Ana; 35 prueba c34b', false, false, false),
 ('C34c APK anterior, nadie faltó', '0 entrega Beto; 30 prueba c34c', true, false, false),
 ('C35 de justificada a falta', '0 entrega Beto; 30 recibe Ana; 35 prueba c35', false, false, false),
 ('C20b cerrar la ausencia antes de que exista su caso', '1 recibe Ana; 11 sql select pg_temp.c20b(:s); 15 mira Juan absent', false, false, false),
 ('C36 no ha iniciado su turno', '1 recibe Ana; 15 prueba c36; 15 mira Juan absent', false, false, false),
 ('C36b y Juan llega tarde', '1 recibe Ana; 15 mira Juan absent; 25 inicia Juan; 30 mira Juan late', false, false, false),
 ('C37 hablar con Juan', '0 entrega Beto; 30 recibe Ana; 35 prueba c37', false, false, false),
 ('C38 la falta de Juan la ve solo Juan', '0 entrega Beto; 30 recibe Ana; 35 prueba c38', false, false, false),
 ('C21 un caso de antes de publicar', '0 entrega Beto; 15 prueba c21', false, false, false),
 ('C14b sin el aviso de inicio, el del relevo es el único caso', '-50 sql create trigger b_sin_aviso before insert on public.alerts for each row when (new.site_id = :s and new.source = ''late_start'') execute function pg_temp.sin_aviso(); 36 prueba c14', false, false, false),
 ('C39 aviso de inicio de turno apagado', '-50 sql create trigger a_sin_aviso before insert on public.alerts for each row when (new.site_id = :s and new.source = ''late_start'') execute function pg_temp.sin_aviso(); 0 entrega Beto; 30 recibe Ana; 35 mira Juan absent; 35 prueba c39', false, false, false),
 ('C40 Juan recibió a tiempo sin señal', '0 entrega Beto; 30 recibe Juan 32; 35 mira nadie', false, false, false),
 ('C40b con la falta ya cerrada', '0 entrega Beto; 25 prueba cierra_juan; 30 recibe Juan 32; 35 prueba c40', false, false, false),
 ('C41 turno sin puesto escrito: vale el fijo', '-50 sql update public.guard_sites set post_id = :p where guard_id = (select juan from pg_temp.escena where s = :s) and site_id = :s; -49 sql update public.shifts set post_id = null where id = :j; 0 entrega Beto; 30 recibe Ana; 35 mira Juan absent; 35 prueba c41', false, false, false),
 ('C41b no se sabe a qué puesto iba', '-49 sql update public.shifts set post_id = null where id = :j; 0 entrega Beto; 30 recibe Ana; 35 mira nadie; 35 dice Juan tenía turno a las 6:00 PM y no llegó, pero su turno no dice a qué puesto iba. Asígnele un puesto para saberlo la próxima vez.', false, false, false),
 ('C42 el reloj no repite nada', '-40 entrega Beto; 30 recibe Ana; 35 prueba c42', false, false, false),
 ('C47 la falta pasa de Beto a Juan', '0 entrega Beto; 30 recibe Ana; 35 prueba c47', false, false, false),
 ('C50 por decidir y sin subir', '-40 entrega Beto; 30 recibe Ana; 35 prueba c50', false, false, false),
 ('C51 uno que falla', '0 entrega Beto; 30 recibe Ana; 35 prueba c51', false, false, false),
 ('C52 Juan faltó, Ana recibió y se fue', '0 entrega Beto; 60 recibe Ana; 150 entrega Ana; 210 mira Ana off_site + Juan absent; 210 prueba c52', false, false, false),
 ('C53 Beto se fue y volvió', '-40 entrega Beto; -20 recibe Beto; -15 mira Beto off_site; -15 prueba c53; 0 entrega Beto; 0 recibe Ana', true, false, false),
 ('C54 caso de antes de las estancias', '-40 entrega Beto; -39 sql delete from public.post_stays where post_id = :p; 30 prueba reloj_caso; 30 mira Juan absent; 30 dice Este caso es de antes del 26 de diciembre', false, false, false),
 ('C55 se decide en el caso del puesto, falta', '0 entrega Beto; 30 recibe Ana; 35 prueba c55', false, false, false),
 ('C55 se decide en el caso del puesto, justificada', '0 entrega Beto; 30 recibe Ana; 35 prueba c55j', false, false, false),
 ('C56 se decide en su caso propio', '1 recibe Ana; 20 prueba c56', false, false, false),
 ('C57 se decide un "fuera del sitio"', '-40 entrega Beto; 30 recibe Ana; 35 prueba c57', false, false, false),
 ('C58 a las 6:30 le dan el turno a Luis', '0 entrega Beto; 30 toma Luis; 35 mira Juan absent; 60 inicia Luis; 60 recibe Luis; 65 mira Juan absent; 65 prueba c58; 65 prueba c58d; 65 prueba c60', false, false, false),
 ('C58b y la ausencia se decidió antes del cambio', '0 entrega Beto; 25 prueba cierra_juan; 30 toma Luis; 60 inicia Luis; 60 recibe Luis; 65 mira Juan absent; 65 prueba c58', false, false, false),
 ('C59 el cambio fue antes de vencer la tolerancia', '0 entrega Beto; 5 toma Luis; 30 recibe Ana; 35 mira nadie', false, false, false),
 ('C63 Ana recibió a las 6:01 y el puesto no quedó solo', '0 entrega Beto; 1 recibe Ana; 20 mira Juan absent; 20 prueba c63', false, false, false),
 ('C64 el aviso de Juan se juntó a otro caso', '-40 entrega Beto; 1 sql select 1; 25 recibe Ana; 30 mira Beto off_site + Juan absent', false, false, false),
 ('C65 Beto se quedó dos horas y Ana recibió de él', '20 mira Juan absent; 119 mira Juan absent; 120 recibe Ana; 125 mira Juan absent; 125 prueba c63', false, false, false),
 ('C67 turno doble y sigue', '60 mira nadie', false, true, false),
 ('C67 turno doble y entrega a las 6:00', '0 entrega Beto; 30 recibe Ana; 35 mira Beto absent', false, true, false),
 ('C67 Eva en lugar de Juan', '0 entrega Beto; 15 mandan Eva; 30 recibe Eva; 90 entrega Eva; 150 mira Eva off_site + Juan absent', false, false, false),
 ('C67 el supervisor cubre y se va', '0 entrega Beto; 20 mandan Sahir; 30 llega Sahir; 90 deja Sahir; 150 mira Juan absent', false, false, false),
 ('C68 Ana ya tenía el puesto', '0 entrega Beto; 1 recibe Ana; 4 inicia Juan; 30 mira nadie', false, false, false),
 ('C69 Beto le entregó a Juan a las 6:20', '-2 inicia Juan; 20 entrega Beto; 21 recibe Juan; 25 mira nadie', false, false, false),
 ('C69b el puesto estaba libre desde las 6:00', '-2 inicia Juan; 0 entrega Beto; 20 recibe Juan; 25 mira Juan late', false, false, false),
 ('C70 turno doble que no hace el segundo', '0 entrega Beto; 60 recibe Ana; 65 mira Beto absent; 200 mira Beto absent', false, true, false),
 ('C71 Ana recibió sin turno y se fue antes', '0 entrega Beto; 30 recibe Ana; 90 entrega Ana; 135 recibe Eva; 140 mira Ana off_site + Juan absent', false, false, false),
 ('C71b no corría ningún turno y entregó', '0 entrega Beto; 30 recibe Ana; 90 entrega Ana; 135 recibe Eva; 140 mira nadie', true, false, false),
 ('C71c no corría ningún turno y se fue sin entregar', '0 entrega Beto; 30 recibe Ana; 90 cierran Ana; 135 recibe Eva; 140 mira Ana off_site', true, false, false),
 ('C72 Juan llegó tarde y después dejó el puesto', '0 entrega Beto; 20 inicia Juan; 20 recibe Juan; 180 entrega Juan; 210 recibe Ana; 215 prueba c72', false, false, false),
 ('C72b se fue sin entregar', '0 entrega Beto; 20 inicia Juan; 20 recibe Juan; 150 sale Juan; 210 recibe Ana; 215 prueba c72', false, false, false),
 ('C72c le cerraron el turno', '0 entrega Beto; 20 inicia Juan; 20 recibe Juan; 180 cierran Juan; 210 recibe Ana; 215 prueba c72', false, false, false),
 ('C73 inició tarde y nunca recibió', '0 entrega Beto; 20 inicia Juan; 60 recibe Ana; 65 mira Juan not_received; 65 dice Inició turno a las 6:20 PM, 20 min tarde, y nunca recibió Garita.', false, false, false),
 ('C75 inició tarde, Ana ya tenía el puesto y nunca recibió', '0 entrega Beto; 1 recibe Ana; 20 inicia Juan; 60 mira Juan late; 60 dice Inició turno a las 6:20 PM, 20 min después de su hora. Garita ya la tenía Ana.', false, false, false),
 ('C76 lo mandan antes a su mismo puesto y llega dentro de la tolerancia', '-20 mandan Juan Garita; 5 llega Juan; 40 mira Beto absent', false, false, true),
 ('C76b llega después de la tolerancia', '-20 mandan Juan Garita; 15 llega Juan; 40 mira Beto absent + Juan late; 40 dice Recibió Garita a las 6:15 PM, 15 min después de su hora.', false, false, true),
 ('C76c no llega', '-20 mandan Juan Garita; 40 recibe Ana; 45 mira Beto absent + Juan absent', false, false, true),
 ('C77 la enviada se fue, volvió, y después la relevaron', '0 entrega Beto; 15 mandan Eva; 30 llega Eva; 60 sale Eva; 90 vuelve Eva; 135 recibe Ana; 140 mira Juan absent', false, false, false),
 ('C78 le desactivaron la cuenta con el puesto en la mano', '-40 prueba c78; -10 recibe Ana; -5 mira nadie; -5 dice A Beto le desactivaron la cuenta a las 5:20 PM y dejó de tener Garita. No se le propone falta.', true, false, false),
 ('C79 en cuál caso queda', '0 entrega Beto; 30 recibe Ana; 35 prueba c79', false, false, false),
 ('C80 llegada marcada con el aviso abierto', '1 recibe Ana; 15 mira Juan absent; 25 prueba c80; 30 mira Juan late', false, false, false),
 ('C81 ausencia decidida antes de que sonara', '11 sql select pg_temp.c20b(:s); 15 entrega Beto; 22 prueba c81a', false, false, false),
 ('C81b ausencia decidida cuando ya había sonado y subido', '11 sql select 1; 28 prueba c81_cierra; 29 entrega Beto; 36 prueba c81b', false, false, false),
 ('C82 dejó de ser falta mientras se miraba', '0 entrega Beto; 30 recibe Ana; 35 prueba c82', false, false, false),
 ('C82b y ya pasó el reloj', '0 entrega Beto; 30 recibe Ana; 35 prueba c82b', false, false, false),
 ('C86 falta puesta en contra de los registros', '0 entrega Beto; 30 recibe Ana; 35 mira nadie; 35 prueba c86', true, false, false),
 ('C87 apareció una falta mientras se miraba', '0 entrega Beto; -30 sql update public.shifts set cancelled = true where id = :j; 30 recibe Ana; 35 prueba c87', false, false, false),
 ('C88b y el caso ya estaba cerrado', '0 entrega Beto; 30 recibe Ana; 35 prueba c88b', false, false, false),
 ('C88 cambió la falta de la misma persona', '0 entrega Beto; 30 recibe Ana; 35 prueba c88', false, false, false),
 ('C83 el cambio de guarda, visto por cada rol', '0 entrega Beto; 30 toma Luis; 60 inicia Luis; 60 recibe Luis; 65 prueba c83', false, false, false),
 ('C85 "Cerrar ausencia" cuando no hay qué cerrar', '1 recibe Ana; 5 prueba c85; 6 inicia Juan; 20 prueba c85b', false, false, false),
 ('C85c Juan inició tarde con el cuadro abierto', '0 entrega Beto; 15 mira Juan absent; 20 inicia Juan; 21 prueba c85c; 40 recibe Ana; 45 prueba c85c', false, false, false),
 ('C85d Juan recibió tarde con el cuadro abierto', '0 entrega Beto; 15 mira Juan absent; 20 inicia Juan; 20 recibe Juan; 21 prueba c85c', false, false, false),
 ('C74 la tardanza ya se decidió en su aviso', '19 inicia Juan; 40 prueba cierra_juan; 60 entrega Beto; 90 recibe Ana; 95 prueba c74', false, false, false);
create function pg_temp.c39(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.puesto(x);
begin
  perform pg_temp.t('C39 queda por decidir, sin sonar', a.case_state <> 'closed' and a.review_pending and not private.alert_unattended(a) and not exists (select 1 from public.alerts z where z.site_id = x.s and z.source = 'late_start'), a.case_state);
end $f$;
create function pg_temp.reloj_caso(x pg_temp.escena) returns void language sql as $f$ select pg_temp.reloj() $f$;
create function pg_temp.c72(x pg_temp.escena) returns void language plpgsql as $f$
declare a public.alerts;
begin  -- el último caso del puesto: el de cuando Juan lo dejó
  select z.* into a from public.alerts z where z.post_id = x.p and z.source = 'relief' order by z.created_at desc limit 1;
  perform pg_temp.t(x.nombre || ': el caso propone que lo dejó, no la tardanza', pg_temp.quien(a) = 'Juan off_site', a.title || ' ' || pg_temp.quien(a) || ' · todos: ' || pg_temp.faltas(x.s));
end $f$;
-- Al llegar quien cubre, o al recibir otro guarda: el caso y el teléfono de la administración dicen la persona y la falta que dice la dueña. p_dice
-- vacío: aquí no queda falta por decidir, y no se pide decidirla. A quien no faltó no se le nombra.
create function pg_temp.cubierto_dice(x pg_temp.escena, p_dice text, p_avisa boolean) returns void language plpgsql as $f$
declare a public.alerts := pg_temp.puesto(x); v text; w text;
begin
  select string_agg(m.body, ' | ') into v from public.alert_messages m where m.alert_id = a.id and m.body like 'Puesto cubierto%' and m.kind = 'escalated';
  perform pg_temp.t(x.nombre || ' · el caso dice de quién es, o que no queda ninguna', case when p_dice is null then v ~ '^Puesto cubierto( por el guarda)?\. Aquí no queda falta por decidir: la administración cierra el caso\.$'
    else v ~ '^Puesto cubierto( por el guarda)?, por decidir\. ' and v like '%' || p_dice || ' La administración decide si fue falta o justificada.' end, v);
  perform pg_temp.t(x.nombre || ' · queda por decidir solo si hay una falta, y ya no suena', a.review_pending = (p_dice is not null) and a.case_state = 'escalated' and not private.alert_unattended(a)
    and private.alert_card_who(a) ->> 'passed' = 'Puesto cubierto: ' || case when p_dice is null then 'aquí no queda falta por decidir. La administración cierra el caso.' else 'falta decidir si fue falta.' end,
    a.review_pending || ' ' || a.case_state || ' ' || (private.alert_card_who(a) ->> 'passed'));
  select string_agg(distinct o.title || ' · ' || o.body, ' | ') into w from public.push_outbox o where o.user_id = pg_temp.adm() and o.data ->> 'alert_id' = a.id::text and o.title like '%Puesto cubierto%';
  if p_avisa then
    perform pg_temp.t(x.nombre || ' · y el aviso al teléfono de la administración, igual', w = case when p_dice is null then '📋 Puesto cubierto, caso por cerrar · ' || a.title || ' · Aquí no queda falta por decidir. Revise el caso y ciérrelo.'
      else '📋 Puesto cubierto, falta por decidir · ' || a.title || ' · ' || p_dice || ' Decida si fue falta o justificada.' end, w);
  end if;
  perform pg_temp.t(x.nombre || ' · nada de eso propone una falta de Luis', coalesce(v, '') || coalesce(w, '') not like '%Luis%', v || w);
end $f$;
create function pg_temp.cubre_ausente(x pg_temp.escena) returns void language sql as $f$ select pg_temp.cubierto_dice(x, 'Posible falta de Juan: ausencia.', true) $f$;
create function pg_temp.cubre_no_recibio(x pg_temp.escena) returns void language sql as $f$ select pg_temp.cubierto_dice(x, 'Posible falta de Juan: no recibió el puesto.', true) $f$;
create function pg_temp.cubre_decidida(x pg_temp.escena) returns void language sql as $f$ select pg_temp.cubierto_dice(x, null, true) $f$;
create function pg_temp.recibe_ausente(x pg_temp.escena) returns void language sql as $f$ select pg_temp.cubierto_dice(x, 'Posible falta de Juan: ausencia.', false) $f$;
create function pg_temp.recibe_tarde(x pg_temp.escena) returns void language sql as $f$ select pg_temp.cubierto_dice(x, 'Posible falta de Juan: llegada tarde.', false) $f$;
create function pg_temp.cierra_y_manda(x pg_temp.escena) returns void language plpgsql as $f$
begin
  perform pg_temp.t('C20c se justifica con "Cerrar ausencia"', pg_temp.cierra_ausencia(pg_temp.adm(), x.t_juan, 'justified') like '%Ausencia cerrada.%');
  set constraints all immediate; set constraints all deferred;
end $f$;
create function pg_temp.manda_al_puesto(x pg_temp.escena) returns void language plpgsql as $f$
declare v text := pg_temp.falta_escrita(x);
begin
  perform pg_temp.t('C20c en el caso del puesto queda que ya se decidió', v = 'En este caso ya no se propone falta de Juan. La ausencia de Juan ya se decidió y está en el historial.', v);
  perform pg_temp.como(x.sahir);
  perform public.site_cover_open(p_site => x.s, p_post => x.p, p_covered_by => x.ana, p_until => private.reloj_prueba() + interval '5 hours', p_note => 'Va Ana'::text, p_eta => private.reloj_prueba() + interval '20 minutes');
  perform pg_temp.nadie();
  insert into pg_temp.mando select x.n, 'Ana', s.id from public.shifts s where s.site_id = x.s and s.notes like 'Cobertura:%' limit 1;
end $f$;
-- Lo que quedó escrito al dejar de proponerse la falta de Juan en el caso del puesto.
create function pg_temp.falta_escrita(x pg_temp.escena) returns text language sql as $f$
  select m.body from public.alert_messages m where m.alert_id = (pg_temp.puesto(x)).id and m.body like '%ya no se propone%' order by m.created_at desc limit 1 $f$;
create function pg_temp.c20f(x pg_temp.escena) returns void language sql as $f$ select pg_temp.t('C20e se cierra', pg_temp.cierra_ausencia(pg_temp.adm(), x.t_juan, 'fault') like '%Ausencia cerrada.%') $f$;
create function pg_temp.c20e(x pg_temp.escena) returns void language plpgsql as $f$
declare v text := pg_temp.falta_escrita(x);
begin
  perform pg_temp.t(x.nombre || ' · lo dice, y en cuál', v = 'En este caso ya no se propone falta de Juan. La ausencia de Juan ya se decidió en su caso #' || (pg_temp.suyo(x, 'Juan')).case_no || '.', v);
end $f$;
create function pg_temp.c20c_recibe(x pg_temp.escena) returns void language plpgsql as $f$
declare v text;
begin
  select m.body into v from public.alert_messages m where m.alert_id = (pg_temp.puesto(x)).id and m.body like '%Llegó el relevo (Ana)%' limit 1;
  perform pg_temp.t(x.nombre || ' · no pide decidir la que ya se decidió', v like '%Aquí no queda falta por decidir: la administración cierra el caso.', v);
end $f$;
insert into pg_temp.guiones (nombre, guion) values
 ('C58e dado a Luis, y llega Ana a cubrir', '0 entrega Beto; 30 toma Luis; 35 mandan Ana; 50 llega Ana; 55 prueba cubre_ausente'),
 ('C58f dado a Luis, y llega Sahir a cubrir', '0 entrega Beto; 30 toma Luis; 35 mandan Sahir; 50 llega Sahir; 55 prueba cubre_ausente'),
 ('C58g dado a Luis, iba Sahir y recibe Luis', '0 entrega Beto; 30 toma Luis; 35 mandan Sahir; 50 recibe Luis; 55 prueba recibe_ausente'),
 ('C2b Juan inició tarde, no recibió y llega Ana a cubrir', '0 entrega Beto; 20 inicia Juan; 35 mandan Ana; 50 llega Ana; 55 prueba cubre_no_recibio'),
 ('C2c iba Sahir y recibe Juan, tarde', '0 entrega Beto; 35 mandan Sahir; 50 inicia Juan; 50 recibe Juan; 55 prueba recibe_tarde'),
 ('C20c ausencia ya decidida, y llega Ana a cubrir', '0 entrega Beto; 20 prueba cierra_y_manda; 35 prueba manda_al_puesto; 50 llega Ana; 55 prueba cubre_decidida'),
 ('C20e decidida como falta con el puesto solo', '0 entrega Beto; 20 prueba c20f; 23 prueba c20e'),
 ('C20d ausencia ya decidida, y recibe Ana', '0 entrega Beto; 20 prueba cierra_y_manda; 50 recibe Ana; 55 prueba c20c_recibe');
-- ── Fin de las escenas ──

do $$
declare f record; x pg_temp.escena; k pg_temp.paso; v_m int; i int := 0; co uuid; e record; v_solo text := current_setting('prueba.solo'); v_lote int; v_todo text := '';
begin
  -- El reloj de la prueba (como en puesto_vacio_combinaciones.sql): las 6:00 PM de hoy en Guatemala.
  perform set_config('prueba.seis', (((date_trunc('day', now() at time zone private.photo_tz()) + interval '18 hours') at time zone private.photo_tz()))::text, true);
  perform set_config('prueba.reloj', pg_temp.a_las(-60)::text, true);
  create function private.reloj_prueba() returns timestamptz language sql stable set search_path to '' as 'select current_setting(''prueba.reloj'')::timestamptz';
  grant execute on function private.reloj_prueba() to public;
  for f in select pg_get_functiondef(p.oid) as def from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname in ('public', 'private') and p.prokind = 'f' and p.proname <> 'reloj_prueba' and p.prosrc ~ '\m(now|clock_timestamp)\(\)' loop
    execute regexp_replace(f.def, '(pg_catalog\.)?\m(now|clock_timestamp)\(\)', 'private.reloj_prueba()', 'g');
  end loop;
  for f in select d.adrelid::regclass as tabla, a.attname, pg_get_expr(d.adbin, d.adrelid) as def
             from pg_attrdef d join pg_attribute a on a.attrelid = d.adrelid and a.attnum = d.adnum join pg_class c on c.oid = d.adrelid
            where c.relnamespace in ('public'::regnamespace, 'private'::regnamespace) and pg_get_expr(d.adbin, d.adrelid) ~ '\mnow\(\)' loop
    execute format('alter table %s alter column %I set default %s', f.tabla, f.attname, replace(f.def, 'now()', 'private.reloj_prueba()'));
  end loop;

  -- De quince en quince escenas: los relojes repasan todos los puestos abiertos, y con las doscientas a la vez tardaba más de 15 min. Cada lote se
  -- deshace al terminar, así que el siguiente empieza en la misma base vacía.
  for v_lote in select generate_series(0, (select (count(*) - 1) / 15 from pg_temp.guiones where v_solo = '' or nombre ~ v_solo)) loop
  begin
    co := gen_random_uuid();
    perform pg_temp.nadie();
    perform set_config('prueba.reloj', pg_temp.a_las(-60)::text, true);
    insert into public.companies (id, name) values (co, 'Empresa De Quién Es La Falta');
    perform set_config('prueba.co', co::text, true);
    insert into public.company_shift_rules (company_id, strict_start, strict_end) values (co, false, true) on conflict (company_id) do update set strict_end = excluded.strict_end;
    perform set_config('prueba.adm', pg_temp.mk('company_admin', co, 'Josselyn')::text, true);

    for e in select * from (select g.*, (row_number() over (order by g.i) - 1) / 15 as lote from pg_temp.guiones g where v_solo = '' or g.nombre ~ v_solo) q where q.lote = v_lote order by q.i loop
      i := i + 1; x := null; x.n := i; x.nombre := e.nombre; x.guion := e.guion;
      x.s := gen_random_uuid(); x.p := gen_random_uuid(); x.p2 := gen_random_uuid(); x.t_beto := gen_random_uuid(); x.t_juan := gen_random_uuid();
      x.sahir := pg_temp.mk('supervisor', co, 'Sahir'); x.beto := pg_temp.mk('guard', co, 'Beto'); x.juan := pg_temp.mk('guard', co, 'Juan');
      x.ana := pg_temp.mk('guard', co, 'Ana'); x.eva := pg_temp.mk('guard', co, 'Eva'); x.luis := pg_temp.mk('guard', co, 'Luis');
      insert into public.sites (id, company_id, name, lat, lng, radius_m) values (x.s, co, 'Sitio ' || i, 14.6, -90.5, 100);
      insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (x.sahir, x.s, co);
      insert into public.site_posts (id, company_id, site_id, name, shift_hours) values (x.p, co, x.s, 'Garita', 12), (x.p2, co, x.s, 'Portón', 12);
      update public.site_posts set guards_required = 0 where id = x.p2;
      insert into public.guard_sites (guard_id, site_id, company_id) select g, x.s, co from unnest(array[x.beto, x.juan, x.ana, x.eva, x.luis]) g;
      insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at) values (x.t_beto, co, x.s, x.p, x.beto, pg_temp.a_las(-720), pg_temp.a_las(0));
      if not e.sin_relevo then
        insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at)
        values (x.t_juan, co, x.s, x.p, case when e.doble then x.beto else x.juan end, pg_temp.a_las(0), pg_temp.a_las(720));
      end if;
      insert into pg_temp.escena select x.*;
      if not e.nunca then
        insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
        values (co, x.s, x.p, 'reception', x.beto, pg_temp.a_las(-718), pg_temp.a_las(-718));
        insert into pg_temp.gente (n, quien, que) values (i, 'Beto', 'guarda');
      end if;
      -- "minuto verbo Quien dato; ..."
      insert into pg_temp.paso (n, m, verbo, quien, dato)
      select i, z[1]::int, z[2], case when z[2] not in ('mira', 'caso', 'dice') then nullif(z[3], '') end,
             case when z[2] in ('mira', 'caso', 'dice') then nullif(concat_ws(' ', nullif(z[3], ''), nullif(z[4], '')), '') else nullif(z[4], '') end
        from regexp_split_to_table(e.guion, '\s*;\s*') with ordinality g(linea, o)
        cross join lateral regexp_match(linea, '^\s*(-?\d+) (\w+)(?: (Beto|Juan|Ana|Eva|Luis|Sahir))?(?:\s*(.*))?$') z
       where linea <> '' order by o;
    end loop;

    for v_m in select distinct q.m from (select p.m from pg_temp.paso p union select generate_series(-55, 60, 5) union select generate_series(75, 600, 15)) q
              where q.m <= (select max(p.m) from pg_temp.paso p) order by q.m loop
      perform set_config('prueba.reloj', pg_temp.a_las(v_m)::text, true);
      -- Todo pasa en una transacción: sin esto la base cree vacías las tablas que la prueba acaba de llenar y busca renglón por renglón.
      if v_m % 30 = 0 or v_m = -55 then perform pg_temp.estadisticas(); end if;
      perform pg_temp.latidos();
      for k in select * from pg_temp.paso p where p.m = v_m and p.verbo not in ('mira', 'caso', 'dice', 'prueba') order by p.i loop
        select * into x from pg_temp.escena z where z.n = k.n; perform pg_temp.hace(x, k);
      end loop;
      perform pg_temp.latidos();
      perform pg_temp.todos_los_relojes();
      for k in select * from pg_temp.paso p where p.m = v_m and p.verbo in ('mira', 'caso', 'dice', 'prueba') order by p.i loop
        select * into x from pg_temp.escena z where z.n = k.n; perform pg_temp.hace(x, k);
      end loop;
    end loop;
    perform pg_temp.al_final();
    raise exception using errcode = 'P0F02', message =
      coalesce((select string_agg(q.nombre || ': ' || case when q.ok then 'ok' else 'FALLA' || coalesce(' — ' || q.vio, '') end, E'\n' order by q.i) from pg_temp.res q), '');
  exception when sqlstate 'P0F02' then v_todo := v_todo || sqlerrm || E'\n'; end;
  end loop;
  raise exception E'\nINFORME:\n%', v_todo;
end $$;
