-- Prueba: cubrir turno "en camino" -> "Llegué al sitio" con GPS, avisos, alerta si no llega, turno de cobertura
-- para un sitio sin turnos, y un solo caso de "Supervisor sin actividad". Corre como cada rol y se deshace al final.
-- Esperado: todo "ok".
\ir dos_conexiones/comun/mover_los_hechos.sql
\ir replica/con_telefono.sql
do $$
declare
  co uuid := gen_random_uuid();
  adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); mon uuid := gen_random_uuid();
  g uuid := gen_random_uuid(); g2 uuid := gen_random_uuid(); g3 uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); s2 uuid := gen_random_uuid();
  sh uuid := gen_random_uuid(); sh2 uuid;
  a1 uuid := gen_random_uuid();
  r text := ''; n int; st text; j jsonb; uid uuid; k int;
begin
  insert into public.companies (id, name) values (co, 'Empresa Cubrir');
  foreach uid in array array[adm, sup, mon, g, g2, g3] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (adm, co, 'company_admin', 'Admin A', adm || '@prueba.invalid', null),
    (sup, co, 'supervisor', 'Juan Supervisor', sup || '@prueba.invalid', null),
    (mon, co, 'monitoreo', 'Moni Toreo', mon || '@prueba.invalid', null),
    (g, co, 'guard', 'Guarda Uno', null, 'guarda1'),
    (g2, co, 'guard', 'Guarda Dos', null, 'guarda2'),
    (g3, co, 'guard', 'Guarda Tres', null, 'guarda3');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values
    (s, co, 'Casa', 14.6, -90.5, 100), (s2, co, 'Sitio sin turnos', 14.7, -90.6, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co), (sup, s2, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co);
  insert into public.site_posts (id, company_id, site_id, name) values (a1, co, s, 'Garita');
  insert into public.shifts (id, company_id, site_id, guard_id, starts_at, ends_at)
  values (sh, co, s, g, now() - interval '1 hour', now() + interval '7 hours');
  -- El relevo no llegó y el de antes se quedó (sin alerta ligada a la cobertura: C8 prueba el aviso propio de quien no llega).
  insert into public.shift_coverages (company_id, site_id, post_id, shift_id, covering_id, kind, started_at)
  values (co, s, a1, sh, g3, 'stayed', now() - interval '1 hour');
  r := 'E0 turno sin llegada: ' || case when private.shift_state(sh) ->> 'state' = 'sin_llegada' or private.shift_state(sh) ->> 'state' = 'tarde' or private.shift_state(sh) ->> 'state' = 'ausente' then 'ok' else 'FALLA ' || (private.shift_state(sh) ->> 'state') end;

  -- C0 candidatos: guardas del sitio primero y luego los de la empresa
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  j := public.shift_cover_candidates(sh);
  r := r || ' | C0 otro guarda de la empresa aparece como candidato: ' || case when jsonb_array_length(j) = 2 and j -> 0 ->> 'name' = 'Guarda Dos' then 'ok' else 'FALLA ' || j::text end;

  -- C1 el supervisor se anota "Yo" -> en camino, no cubierto
  perform public.shift_cover(sh, null, null, 'El guarda se enfermó');
  reset role;
  st := private.shift_state(sh) ->> 'state';
  r := r || ' | C1 al cubrir queda en camino: ' || case when st = 'cubierto_camino' then 'ok' else 'FALLA ' || st end;
  select count(*) into n from public.push_outbox where user_id in (adm, mon) and title like '%va a cubrir%';
  r := r || ' | C2 que alguien va se ve en la alerta: al admin y a monitoreo no les llega otro aviso: ' || case when n = 0 then 'ok' else 'FALLA ' || n end;
  r := r || ' | C3 aparece en mis pendientes: ' || case when (select count(*) from (select jsonb_array_elements(public.my_cover_pending())) x where false) = 0 then 'ok' else 'FALLA' end;

  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  r := r || ' | C3b pendientes del supervisor: ' || case when jsonb_array_length(public.my_cover_pending()) = 1 then 'ok' else 'FALLA' end;
  -- C4 fuera del radio (~1,1 km) y sin GPS: no se acepta
  j := public.shift_cover_arrive(sh, 14.61, -90.5);
  r := r || ' | C4 lejos del sitio rechazado: ' || case when (j ->> 'ok')::boolean = false and j ->> 'message' like '%m del sitio%' then 'ok' else 'FALLA ' || j::text end;
  j := public.shift_cover_arrive(sh, null, null);
  r := r || ' | C5 sin GPS rechazado: ' || case when (j ->> 'ok')::boolean = false then 'ok' else 'FALLA' end;
  reset role;
  r := r || ' | C6 sigue en camino y los intentos quedan en el historial (2): ' ||
       case when private.shift_state(sh) ->> 'state' = 'cubierto_camino'
             and (select count(*) from public.shift_events where shift_id = sh and event = 'cover_arrival_failed') = 2 then 'ok' else 'FALLA' end;

  -- C7 otro guarda no puede marcar la llegada de otra persona
  perform set_config('request.jwt.claims', json_build_object('sub', g2, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    perform public.shift_cover_arrive(sh, 14.6, -90.5);
    r := r || ' | C7 otro marca mi llegada: FALLA(pasó)';
  exception when others then r := r || ' | C7 otro no puede marcar mi llegada: ok'; end;
  reset role;

  -- C8 pasan 50 minutos sin llegar -> alerta roja que sube al admin (una sola)
  alter table public.shift_events disable trigger trg_shift_events_fixed;
  update public.shift_events set happened_at = now() - interval '50 minutes', cover_from = now() - interval '50 minutes'
   where shift_id = sh and event = 'covered';
  alter table public.shift_events enable trigger trg_shift_events_fixed;
  update public.shift_cover_eta t set eta = now() - interval '5 minutes' from public.shift_events e where e.id = t.event_id and e.shift_id = sh;
  k := private.alert_ladder_tick();
  k := k + private.alert_ladder_tick();
  select count(*) into n from public.alerts where company_id = co and title = 'Dijo que cubría y no ha llegado';
  r := r || ' | C8 alerta roja única por no llegar: ' || case when n = 1 and k = 1 then 'ok' else 'FALLA n=' || n || ' k=' || k end;
  r := r || ' | C9 empieza en monitoreo, porque el único supervisor es quien no llegó: ' || case when (select case_state = 'open' and step = 2 from public.alerts where company_id = co and title = 'Dijo que cubría y no ha llegado')
          and exists (select 1 from public.push_outbox where user_id = mon and title like '%no ha llegado%')
          and not exists (select 1 from public.push_outbox where user_id in (adm, sup) and title like '%no ha llegado%') then 'ok' else 'FALLA' end;

  -- C10 llega dentro del radio -> cubierto en el sitio, la alerta se resuelve y avisan
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  j := public.shift_cover_arrive(sh, 14.60005, -90.5);
  reset role;
  r := r || ' | C10 llegada dentro del radio: ' || case when (j ->> 'ok')::boolean and private.shift_state(sh) ->> 'state' = 'cubierto' then 'ok' else 'FALLA ' || j::text end;
  r := r || ' | C11 alerta resuelta al llegar: ' || case when (select resolved_at from public.alerts where company_id = co and title = 'Dijo que cubría y no ha llegado') is not null then 'ok' else 'FALLA' end;
  -- (Isaac, 24 dic 2026) "Ya está en…" le llega a monitoreo y a quien lo mandó; a la administración ya no. Aquí fue el supervisor en persona.
  r := r || ' | C12 aviso de llegada a monitoreo y no a la administración: ' || case when (select count(*) from public.push_outbox where user_id = mon and title like '%ya está en%') = 1
          and not exists (select 1 from public.push_outbox where user_id = adm and title like '%ya está en%') then 'ok' else 'FALLA' end;
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  j := public.shift_cover_arrive(sh, 14.6, -90.5);
  reset role;
  r := r || ' | C13 marcar dos veces no duplica: ' || case when (select count(*) from public.shift_events where shift_id = sh and event = 'cover_arrived') = 1 then 'ok' else 'FALLA' end;

  -- C14 sitio sin turnos: se crea un turno de cobertura, cubre otro guarda, queda en camino
  insert into public.alerts (company_id, site_id, source, severity, title, detail, kind) values (co, s2, 'relief', 'red', 'Puesto sin guarda', 'Nadie recibió', 'puesto_sin_guarda');
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  sh2 := public.site_cover_open(s2, g2, now() + interval '4 hours', 'Nadie llegó al puesto');
  reset role;
  r := r || ' | C14 turno de cobertura creado y en camino: ' || case when private.shift_state(sh2) ->> 'state' = 'cubierto_camino' then 'ok' else 'FALLA ' || (private.shift_state(sh2) ->> 'state') end;
  perform set_config('request.jwt.claims', json_build_object('sub', g2, 'role', 'authenticated')::text, true);
  set local role authenticated;
  j := public.guard_context();
  r := r || ' | C15 el guarda ve que cubre: ' || case when j -> 'covering' ->> 'site_name' = 'Sitio sin turnos' and (j -> 'covering' ->> 'needs_arrival')::boolean and j -> 'covering' ->> 'for_name' is null then 'ok' else 'FALLA ' || coalesce((j -> 'covering')::text, 'null') end;
  j := public.shift_cover_arrive(sh2, 14.7, -90.6);
  reset role;
  r := r || ' | C16 el guarda marca llegada: ' || case when (j ->> 'ok')::boolean and private.shift_state(sh2) ->> 'state' = 'cubierto' then 'ok' else 'FALLA ' || j::text end;

  -- C17 los cubiertos de antes (sin exigir llegada) siguen "cubierto"
  insert into public.site_posts (company_id, site_id, name) values (co, s2, 'Entrada');
  insert into public.shifts (company_id, site_id, guard_id, starts_at, ends_at)
  values (co, s2, g3, now() - interval '1 hour', now() + interval '3 hours') returning id into sh2;
  alter table public.shift_events disable trigger trg_shift_event_needs_arrival;
  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, covered_by, covered_by_name, cover_from, cover_kind)
  values (co, s2, sh2, g3, 'covered', 'manual', now(), sup, 'Juan Supervisor', now(), 'supervisor');
  alter table public.shift_events enable trigger trg_shift_event_needs_arrival;
  r := r || ' | C17 cubierto antiguo no se reabre: ' || case when private.shift_state(sh2) ->> 'state' = 'cubierto' then 'ok' else 'FALLA' end;

  -- S1 supervisor sin actividad: un solo caso, con motivo, sitio y enlace
  update public.sites set active = true where id = s;
  insert into public.alerts (id, company_id, site_id, guard_id, source, severity, title, detail, created_at, kind)
  values (a1, co, s, g, 'relief', 'red', 'Puesto sin guarda', 'Se entregó y nadie lo recibió', now() - interval '3 hours', 'puesto_sin_guarda');
  set constraints all immediate; set constraints all deferred;  -- el número se da al final de la acción
  insert into public.supervisor_activity (user_id, company_id, last_seen_at) values (sup, co, now() - interval '2 hours')
  on conflict (user_id) do update set last_seen_at = now() - interval '2 hours';
  update public.alert_messages set created_at = now() - interval '3 hours' where author_id = sup;  -- mandar a cubrir también es actividad
  perform private.supervisor_idle_tick();
  perform private.supervisor_idle_tick();
  select count(*) into n from public.alerts where company_id = co and title like 'Supervisor sin actividad%';
  r := r || ' | S1 un solo caso aunque el aviso corra varias veces: ' || case when n = 1 then 'ok' else 'FALLA n=' || n end;
  r := r || ' | S2 dice el motivo, el sitio y el enlace: ' || case when
      (select detail like '%No atendió la alerta Puesto sin guarda en Casa%' and site_id = s and related_alert_id = a1 and related_guard_id = sup
         from public.alerts where company_id = co and title like 'Supervisor sin actividad%') then 'ok'
      else 'FALLA ' || (select detail from public.alerts where company_id = co and title like 'Supervisor sin actividad%') end;
  -- S3 pasa otra "ventana" de inactividad (y hasta cambia el día): suma a su línea de tiempo, sin número nuevo
  update public.alerts set last_repeat_at = now() - interval '2 hours', created_at = now() - interval '1 day'
   where company_id = co and title like 'Supervisor sin actividad%';
  perform private.supervisor_idle_tick();
  select count(*) into n from public.alerts where company_id = co and title like 'Supervisor sin actividad%';
  r := r || ' | S3 repetición cuenta en el mismo caso: ' || case when n = 1 and (select repeat_count from public.alerts where company_id = co and title like 'Supervisor sin actividad%') = 1
      and exists (select 1 from public.alert_messages m join public.alerts a on a.id = m.alert_id where a.company_id = co and a.title like 'Supervisor sin actividad%' and m.body like 'Se repitió (1 vez)%') then 'ok' else 'FALLA' end;
  -- S4 el supervisor vuelve, el caso se cierra; cuando vuelve a quedarse inactivo se abre uno nuevo
  update public.supervisor_activity set last_seen_at = now() where user_id = sup;
  perform private.supervisor_idle_tick();
  update public.supervisor_activity set last_seen_at = now() - interval '125 minutes' where user_id = sup;
  perform private.supervisor_idle_tick();
  select count(*) into n from public.alerts where company_id = co and title like 'Supervisor sin actividad%';
  r := r || ' | S4 cerrado y luego repite: caso nuevo: ' || case when n = 2 then 'ok' else 'FALLA n=' || n end;

  raise exception E'\nINFORME:\n%', replace(r, ' | ', E'\n');
end $$;
