-- Prueba: la lista de turnos (shift_log) lee los hechos guardados (private.shift_snapshots) y dice lo mismo que
-- private.shift_state en cada paso de la vida de un turno; los permisos baratos de shifts / shift_events dejan ver
-- exactamente lo mismo que antes (aislamiento entre empresas y por sitio).
-- Esperado: todo "ok".
do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid(); cl uuid := gen_random_uuid();
  adm uuid := gen_random_uuid(); adm2 uuid := gen_random_uuid(); sup uuid := gen_random_uuid();
  sup2 uuid := gen_random_uuid(); mon uuid := gen_random_uuid(); cli uuid := gen_random_uuid();
  g uuid := gen_random_uuid(); g2 uuid := gen_random_uuid(); sa uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); s2 uuid := gen_random_uuid();
  sh uuid := gen_random_uuid(); shb uuid := gen_random_uuid(); shc uuid := gen_random_uuid(); shd uuid := gen_random_uuid();
  ev uuid := gen_random_uuid(); ac uuid := gen_random_uuid(); cv uuid := gen_random_uuid();
  r text := ''; n int; m int; k int; t text; u uuid; bad text := '';
begin
  insert into public.companies (id, name) values (co, 'Empresa Lista A'), (co2, 'Empresa Lista B');
  insert into public.clients (id, company_id, name) values (cl, co, 'Cliente Lista');
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  select x, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', x || '@prueba.invalid', '', now(), now(), now(), '{}', '{}'
    from unnest(array[adm, adm2, sup, sup2, mon, cli, g, g2, sa]) x;
  insert into public.profiles (id, company_id, client_id, role, full_name, email, username) values
    (adm,  co,  null, 'company_admin', 'Admin A',       adm  || '@prueba.invalid', null),
    (adm2, co2, null, 'company_admin', 'Admin B',       adm2 || '@prueba.invalid', null),
    (sup,  co,  null, 'supervisor',    'Supervisor S1', sup  || '@prueba.invalid', null),
    (sup2, co,  null, 'supervisor',    'Supervisor S2', sup2 || '@prueba.invalid', null),
    (mon,  co,  null, 'monitoreo',     'Monitoreo A',   mon  || '@prueba.invalid', null),
    (cli,  co,  cl,   'client',        'Cliente A',     cli  || '@prueba.invalid', null),
    (sa,   null, null, 'super_admin',  'Súper',         sa   || '@prueba.invalid', null),
    (g,    co,  null, 'guard', 'Guarda Uno', null, 'listag1' || substr(g::text, 1, 6)),
    (g2,   co,  null, 'guard', 'Guarda Dos', null, 'listag2' || substr(g2::text, 1, 6));
  insert into public.sites (id, company_id, client_id, name, lat, lng, radius_m) values
    (s, co, cl, 'Sitio Uno', 14.6, -90.5, 100), (s2, co, null, 'Sitio Dos', 14.7, -90.5, 100);
  insert into public.site_posts (company_id, site_id, name) values (co, s, 'Garita'), (co, s2, 'Garita');  -- todo turno es de un puesto (regla base 1)
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co), (g2, s2, co);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co), (sup2, s2, co);

  -- Cuatro turnos: A en curso (g, sitio 1), B en curso (g2, sitio 2), C de ayer (g), D de mañana (g)
  insert into public.shifts (id, company_id, site_id, guard_id, starts_at, ends_at, grace_minutes) values
    (sh,  co, s,  g,  now() - interval '1 hour',  now() + interval '7 hours', 10),
    (shb, co, s2, g2, now() - interval '5 minutes', now() + interval '8 hours', 10),
    (shc, co, s,  g,  now() - interval '30 hours', now() - interval '22 hours', 10),
    (shd, co, s,  g,  now() + interval '20 hours', now() + interval '28 hours', 10);

  -- 1 cada turno nuevo nace con su fila guardada
  select count(*) into n from private.shift_snapshots where shift_id in (sh, shb, shc, shd);
  r := r || ' | 1 cada turno nuevo tiene sus hechos guardados (' || n || ' de 4): ' || case when n = 4 then 'ok' else 'FALLA' end;

  -- 2 la parte de la hora sale sola, sin ningún hecho
  select string_agg(status, ',' order by starts_at) into t from public.shift_log where shift_id in (sh, shb, shc, shd);
  r := r || ' | 2 sin hechos, el estado sale de la hora (' || t || '): ' ||
       case when t = 'ausente,sin_llegada,por_iniciar,programado' then 'ok' else 'FALLA' end;

  -- 3 llegada SIN número de turno (la app vieja): se reconoce por el puesto que recibió en horas del turno, y refresca el turno A
  set local session_replication_role = replica;
  insert into public.post_handovers (id, company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
  select ac, co, s, x.post_id, 'reception', g, now() - interval '40 minutes', now() - interval '40 minutes' from public.shifts x where x.id = sh;
  insert into public.post_stays (company_id, site_id, post_id, guard_id, reception_id, since, known_since)
  select co, s, x.post_id, g, ac, now() - interval '40 minutes', now() - interval '40 minutes' from public.shifts x where x.id = sh;
  set local session_replication_role = origin;
  insert into public.shift_events (id, company_id, site_id, guard_id, event, via, happened_at, source_id)
  values (ev, co, s, g, 'arrival', 'app', now() - interval '40 minutes', ac);
  select status into t from public.shift_log where shift_id = sh;
  r := r || ' | 3 llegada tarde sin número de turno (' || t || '): ' || case when t = 'tarde' then 'ok' else 'FALLA' end;

  -- 4 reloj por revisar (hecho que apunta a la llegada, sin número de turno) y luego revisado
  insert into public.shift_events (company_id, site_id, guard_id, event, happened_at, ref_id, reason)
  values (co, s, null, 'clock_flag', now(), ev, 'reloj saltó');
  select status into t from public.shift_log where shift_id = sh;
  insert into public.shift_events (company_id, site_id, guard_id, event, happened_at, ref_id, decision)
  values (co, s, null, 'clock_review', now(), ev, 'accept');
  r := r || ' | 4 reloj por revisar (' || t || ') y revisado (' || (select status from public.shift_log where shift_id = sh) || '): ' ||
       case when t = 'reloj_revisar' and (select status from public.shift_log where shift_id = sh) = 'tarde' then 'ok' else 'FALLA' end;

  -- 5 al turno B lo cubren: en camino, y al llegar quien cubre, cubierto
  insert into public.shift_events (id, company_id, site_id, shift_id, guard_id, event, happened_at, covered_by_name, cover_from, cover_kind, reason)
  values (cv, co, s2, shb, g2, 'covered', now(), 'Supervisor S2', now(), 'supervisor', 'voy yo');
  select status into t from public.shift_log where shift_id = shb;
  insert into public.shift_events (company_id, site_id, guard_id, event, happened_at, ref_id)
  values (co, s2, null, 'cover_arrived', now(), cv);
  r := r || ' | 5 cubierto en camino (' || t || ') y al llegar (' || (select status || ' por ' || covered_by_name from public.shift_log where shift_id = shb) || '): ' ||
       case when t = 'cubierto_camino' and (select status from public.shift_log where shift_id = shb) = 'cubierto'
             and (select cover_arrived_at from public.shift_log where shift_id = shb) is not null then 'ok' else 'FALLA' end;

  -- 6 la ausencia de ayer se cierra como falta
  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, happened_at, outcome, actor_name)
  values (co, s, shc, g, 'absence_closed', now(), 'fault', 'Admin A');
  select status into t from public.shift_log where shift_id = shc;
  r := r || ' | 6 ausencia cerrada como falta (' || t || '): ' || case when t = 'falta' then 'ok' else 'FALLA' end;

  -- 7 cambiar el horario del turno vuelve a leer sus hechos: A empieza 2 h antes y la llegada sin número ya no es tarde... sigue siéndolo, pero con más minutos
  select late_minutes into n from public.shift_log where shift_id = sh;
  update public.shifts set starts_at = starts_at - interval '30 minutes' where id = sh;
  select late_minutes into m from public.shift_log where shift_id = sh;
  r := r || ' | 7 cambiar el horario refresca los hechos (tarde ' || n || ' → ' || m || ' min): ' || case when m = n + 30 then 'ok' else 'FALLA' end;

  -- 8 cancelar
  update public.shifts set cancelled = true where id = shd;
  select status into t from public.shift_log where shift_id = shd;
  r := r || ' | 8 turno cancelado (' || t || '): ' || case when t = 'cancelado' then 'ok' else 'FALLA' end;

  -- 9 lo guardado es idéntico a lo calculado en el momento, y la lista dice lo mismo que shift_state
  select count(*) into n from public.shifts x join private.shift_snapshots k on k.shift_id = x.id
   where x.company_id = co and k.facts is distinct from private.shift_facts(x.id);
  select count(*) into m from public.shift_log l
   where l.company_id = co
     and l.status is distinct from (case private.shift_state(l.shift_id) ->> 'state'
           when 'esperando' then 'por_iniciar' when 'tarde_visto' then 'tarde'
           when 'en_puesto' then 'a_tiempo' when 'terminado' then 'a_tiempo'
           else private.shift_state(l.shift_id) ->> 'state' end);
  r := r || ' | 9 guardado = calculado (' || n || ' distintos) y lista = shift_state (' || m || ' distintos): ' ||
       case when n = 0 and m = 0 then 'ok' else 'FALLA' end;

  -- 10 si faltara la fila guardada, la lista calcula en el momento (mismo resultado) y se puede reconstruir
  select status into t from public.shift_log where shift_id = sh;
  delete from private.shift_snapshots where shift_id = sh;
  select count(*) into n from public.shift_log where shift_id = sh and status = t;
  perform private.shift_snapshots_rebuild();
  select count(*) into m from private.shift_snapshots where shift_id = sh;
  r := r || ' | 10 sin fila guardada la lista sigue correcta y se reconstruye: ' || case when n = 1 and m = 1 then 'ok' else 'FALLA' end;

  -- 11 quién ve qué: turnos en la lista, hechos del turno (shift_events) y hechos guardados.
  --    Los guardados los lee exactamente quien lee los hechos; el guarda ve su turno pero no sus hechos.
  for u, t, n, m, k in
    select * from (values
      (adm,  'admin de la empresa',        4, 6, 4),
      (adm2, 'admin de OTRA empresa',      0, 0, 0),
      (sup,  'supervisor del sitio 1',     3, 4, 3),
      (sup2, 'supervisor del sitio 2',     1, 2, 1),
      (mon,  'monitoreo',                  0, 6, 4),
      (g,    'guarda uno',                 3, 0, 0),
      (cli,  'cliente',                    0, 0, 0),
      (sa,   'súper admin',                4, 6, 4)) v
  loop
    perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
    set local role authenticated;
    if (select count(*) from public.shift_log where company_id = co) <> n
       or (select count(*) from public.shifts where company_id = co) <> n
       or (select count(*) from private.shift_snapshots x where x.shift_id in (sh, shb, shc, shd)) <> k
       or (select count(*) from public.shift_events where company_id = co) <> m then
      bad := bad || ' ' || t || ' (ve ' || (select count(*) from public.shift_log where company_id = co) || ' turnos, '
                 || (select count(*) from private.shift_snapshots x where x.shift_id in (sh, shb, shc, shd)) || ' guardados, '
                 || (select count(*) from public.shift_events where company_id = co) || ' hechos);';
    end if;
    reset role;
  end loop;
  r := r || ' | 11 cada rol ve solo lo suyo (admin 4, otra empresa 0, supervisores 3 y 1, monitoreo solo hechos, guarda sus 3 turnos y ningún hecho, cliente 0, súper 4): ' ||
       case when bad = '' then 'ok' else 'FALLA' || bad end;

  -- 11a la regla de quién lee los hechos es UNA: la política de shift_events y la de lo guardado son idénticas
  select count(distinct pg_get_expr(polqual, polrelid)) into n from pg_policy
   where (polrelid = 'public.shift_events'::regclass and polname = 'shift_events_select')
      or (polrelid = 'private.shift_snapshots'::regclass and polname = 'shift_snapshots_select');
  select count(*) into m from pg_policy where polrelid in ('public.shift_events'::regclass, 'private.shift_snapshots'::regclass) and polcmd in ('r', '*');
  r := r || ' | 11a hechos y hechos guardados tienen la misma política de lectura, y solo esa: ' || case when n = 1 and m = 2 then 'ok' else 'FALLA ' || n || '/' || m end;

  -- 11b el guarda recibe en la lista lo mismo que antes de guardar hechos: como no lee shift_events, su estado sale
  --     solo de la hora y nunca ve quién cubrió ni las notas (turno A: llegó tarde, pero él lo ve "sin_llegada").
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select count(*) into n from public.shift_log l
   where l.company_id = co
     and (l.arrived_at is not null or l.covered_by_name is not null or l.cover_note is not null or l.cover_arrived_at is not null
          or l.status is distinct from (case private.shift_state(l.shift_id) ->> 'state'
                when 'esperando' then 'por_iniciar' when 'tarde_visto' then 'tarde'
                when 'en_puesto' then 'a_tiempo' when 'terminado' then 'a_tiempo'
                else private.shift_state(l.shift_id) ->> 'state' end));
  select status into t from public.shift_log where shift_id = sh;
  reset role;
  r := r || ' | 11b el guarda ve su lista igual que antes, sin hechos (turno A: ' || t || '; filas con algo de más: ' || n || '): ' ||
       case when n = 0 and t = 'sin_llegada' then 'ok' else 'FALLA' end;

  -- 11c cada refresco toma el candado del turno (dos hechos simultáneos del mismo turno quedan en fila)
  select count(*) into n from pg_locks
   where locktype = 'advisory' and pid = pg_backend_pid() and granted
     and ((classid::bigint << 32) | objid::bigint) = hashtextextended('shift_snapshot:' || sh::text, 0);
  r := r || ' | 11c el refresco de un turno toma su candado (' || n || '): ' || case when n >= 1 then 'ok' else 'FALLA' end;

  -- 12 un supervisor desactivado deja de ver
  update public.profiles set active = false where id = sup;
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select count(*) into n from public.shift_log where company_id = co;
  select count(*) into m from public.shift_events where company_id = co;
  reset role;
  r := r || ' | 12 supervisor desactivado no ve turnos (' || n || ') ni hechos (' || m || '): ' || case when n = 0 and m = 0 then 'ok' else 'FALLA' end;

  raise exception E'\nINFORME:\n%', replace(r, ' | ', E'\n');
end $$;
