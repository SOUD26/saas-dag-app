-- Paso 2 del núcleo de alertas: con el interruptor ENCENDIDO, las 4 pantallas (supervisor, monitoreo, admin, Sitios)
-- dan el mismo número; con el interruptor APAGADO todo sigue como hoy. Panel "Alertas y tiempos" de solo lectura.
-- Datos propios; se deshace sola (termina con el INFORME). Esperado: todo "ok".
create function pg_temp.mk(p_role text, p_co uuid, p_name text) returns uuid
language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email, username)
  values (u, p_co, p_role::public.app_role, p_name, case when p_role = 'guard' then null else u || '@prueba.invalid' end,
          case when p_role = 'guard' then 'g' || left(replace(u::text, '-', ''), 10) end);
  return u;
end $f$;
create function pg_temp.as_user(p uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.al(p_co uuid, p_site uuid, p_guard uuid, p_source text, p_sev text, p_title text, p_kind text) returns uuid
language plpgsql as $f$
declare v uuid := gen_random_uuid();
begin
  insert into public.alerts (id, company_id, site_id, guard_id, source, source_id, severity, title, kind)
  values (v, p_co, p_site, p_guard, p_source, gen_random_uuid(), p_sev, p_title, p_kind);
  return v;
end $f$;


create function pg_temp.sum_overview() returns int language sql as $f$
  select coalesce(sum((x ->> 'pending_alerts')::int), 0)::int from jsonb_array_elements(public.supervisor_overview()) x $f$;
create function pg_temp.sum_attention(p_co uuid) returns int language sql as $f$
  select coalesce(sum(t.unanswered), 0)::int from public.sites_attention() t join public.sites s on s.id = t.site_id where s.company_id = p_co $f$;
-- Lo que hace la app del admin con el motor encendido (admin_data.dart: AAlert.counts)
create function pg_temp.admin_app(p_co uuid) returns int language sql as $f$
  select count(*)::int from public.alerts a where a.company_id = p_co
     and public.alert_motor_estado(a) in ('nueva', 'tomada_vencida', 'por_decidir') $f$;
-- Lo que hace la tarjeta del sitio con el motor encendido (site_alerts_card.dart: _pending)
create function pg_temp.card(p_co uuid, p_include_escalated boolean) returns int language sql as $f$
  select count(*)::int from public.alerts a where a.company_id = p_co
     and public.alert_motor_estado(a) in ('nueva', 'tomada_vencida')
     and (p_include_escalated or a.case_state <> 'escalated') $f$;

do $$
declare
  co uuid := gen_random_uuid(); off uuid := gen_random_uuid(); s1 uuid := gen_random_uuid(); s2 uuid := gen_random_uuid(); so uuid := gen_random_uuid();
  adm uuid; sup uuid; mon uuid; g uuid; adm_off uuid; sup_off uuid;
  c2 uuid; c4 uuid; c7 uuid; c8 uuid; x uuid;
  r text := ''; n int; n2 int; j jsonb; ok boolean;
  ov_s int; ov_m int; ov_a int; at_a int; my_s int; my_m int; my_a int; app_a int; card_s int; card_a int;
begin
  insert into public.companies (id, name) values (co, 'Empresa Motor Nuevo'), (off, 'Empresa Motor Apagado');
  -- Desde 2026-12-19 las empresas nacen con el motor nuevo: la de "motor apagado" se apaga a propósito.
  update public.company_alert_engine set new_engine = false where company_id = off;
  insert into public.company_alert_engine (company_id, new_engine) values (co, true)
  on conflict (company_id) do update set new_engine = excluded.new_engine;
  adm := pg_temp.mk('company_admin', co, 'Admin P2'); sup := pg_temp.mk('supervisor', co, 'Sup P2');
  insert into public.company_modules(company_id,module,enabled) values (co,'monitoreo',true) on conflict (company_id,module) do update set enabled=true;
  mon := pg_temp.mk('monitoreo', co, 'Mon P2'); g := pg_temp.mk('guard', co, 'Guarda P2');
  adm_off := pg_temp.mk('company_admin', off, 'Admin Off'); sup_off := pg_temp.mk('supervisor', off, 'Sup Off');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values
    (s1, co, 'Casa P2', 14.6, -90.5, 100), (s2, co, 'Bodega P2', 14.6, -90.5, 100), (so, off, 'Sitio Off', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s1, co), (sup, s2, co), (sup_off, so, off);
  -- Con teléfono y sesión viva: sin dónde recibir, el aviso subiría de inmediato al administrador (PR 2 del plan).
  with ses as (insert into auth.sessions (id, user_id) values (gen_random_uuid(), sup) returning id)
  insert into public.device_tokens (user_id, company_id, token, session_id) select sup, co, 'ficha-' || sup, id from ses;
  -- Con teléfono y sesión viva: sin dónde recibir, el aviso subiría de inmediato al administrador (PR 2 del plan).
  with ses as (insert into auth.sessions (id, user_id) values (gen_random_uuid(), sup_off) returning id)
  insert into public.device_tokens (user_id, company_id, token, session_id) select sup_off, off, 'ficha-' || sup_off, id from ses;
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s1, co);

  -- Las mismas alertas que en coherencia_contadores.sql (donde hoy los 6 lugares no coinciden)
  perform pg_temp.al(co, s1, g, 'presence', 'red', 'Sin señales del guarda', p_kind => 'sin_senales');
  c2 := pg_temp.al(co, s1, null, 'other', 'orange', 'Sitio sin números de emergencia', p_kind => 'sitio_sin_emergencia');
  x := pg_temp.al(co, s1, g, 'other', 'red', 'Incidente reportado', p_kind => 'incidente');
  update public.alerts set case_state = 'closed', closed_at = now() where id = x;
  c4 := pg_temp.al(co, s2, null, 'other', 'orange', 'Supervisor sin actividad: x', p_kind => 'supervisor_sin_actividad');
  update public.alerts set case_state = 'escalated', escalated_at = now(), escalated_auto = true where id = c4;
  x := pg_temp.al(co, s1, g, 'presence', 'red', 'Guarda fuera del puesto', p_kind => 'fuera_del_puesto');
  update public.alerts set created_at = now() - interval '10 days' where id = x;
  perform pg_temp.al(co, s2, null, 'works', 'yellow', 'Permiso de obra por aprobar', p_kind => 'permiso_obra');
  c7 := pg_temp.al(co, s1, g, 'late_start', 'orange', 'El guarda no ha iniciado su turno', p_kind => 'no_inicio_turno');
  update public.alerts set review_pending = true, resolved_at = now() where id = c7;
  c8 := pg_temp.al(co, s1, g, 'other', 'red', 'Incidente reportado', p_kind => 'incidente');
  x := pg_temp.al(co, s2, g, 'panic', 'red', 'PÁNICO', p_kind => 'panic');
  perform pg_temp.al(off, so, null, 'other', 'red', 'Sitio sin números de emergencia', p_kind => 'sitio_sin_emergencia');
  perform pg_temp.as_user(sup);
  perform public.alert_respond(c2, 'ack');
  perform public.alert_respond(c8, 'on_way', null, now() + interval '20 minutes');
  reset role;

  -- Los 4 lugares, como cada rol real
  perform pg_temp.as_user(sup);
  ov_s := pg_temp.sum_overview(); my_s := (public.my_alert_counts() ->> 'numero')::int; card_s := pg_temp.card(co, false);
  reset role;
  perform pg_temp.as_user(mon);
  ov_m := pg_temp.sum_overview(); my_m := (public.my_alert_counts() ->> 'numero')::int;
  reset role;
  perform pg_temp.as_user(adm);
  ov_a := pg_temp.sum_overview(); at_a := pg_temp.sum_attention(co); my_a := (public.my_alert_counts() ->> 'numero')::int;
  app_a := pg_temp.admin_app(co); card_a := pg_temp.card(co, true);
  ok := public.alert_engine_on();
  reset role;
  r := r || E'\nNUMEROS: supervisor burbuja ' || ov_s || ' / tarjeta ' || card_s || ' / mio ' || my_s
         || ' · monitoreo ' || ov_m || ' / ' || my_m || ' · admin app ' || app_a || ' / Sitios ' || ov_a || ' / mio ' || my_a
         || ' · sin respuesta ' || at_a;

  -- por atender (cadena): Sin señales, "Entendido" (Recibido), la de 10 días, el pánico sin atender = 4
  r := pg_temp.t(r, 'M1 supervisor: burbuja = tarjeta del sitio = su número (4)', ov_s = 4 and card_s = 4 and my_s = 4);
  r := pg_temp.t(r, 'M2 monitoreo ve el MISMO número que el supervisor (4)', ov_m = 4 and my_m = 4);
  r := pg_temp.t(r, 'M3 admin: bandeja = su número = 4 + pasada a él + por decidir (6)', app_a = 6 and my_a = 6);
  r := pg_temp.t(r, 'M4 admin en Sitios: suma de sitios = su número (6)', ov_a = 6);
  r := pg_temp.t(r, 'M5 "sin respuesta" en Sitios = lo que nadie tomó (4, sin ventana de 48 h, pánico incluido)', at_a = 4);
  r := pg_temp.t(r, 'M6 la app sabe que esta empresa usa el motor nuevo', ok);
  r := pg_temp.t(r, 'M7 tarjeta del admin cuenta la pasada a él (5 sin el por decidir, que va en su sección)', card_a = 5);

  -- Empresa con el interruptor apagado: todo como hoy
  perform pg_temp.as_user(sup_off);
  n := pg_temp.sum_overview();
  reset role;
  perform pg_temp.as_user(adm_off);
  n2 := pg_temp.sum_attention(off); j := public.my_alert_counts(); ok := public.alert_engine_on();
  reset role;
  r := pg_temp.t(r, 'A1 apagado: burbuja y "sin respuesta" con la regla de hoy (1 y 1)', n = 1 and n2 = 1);
  r := pg_temp.t(r, 'A2 apagado: la app no recibe estado nuevo ni número nuevo',
                 j is null and not ok and not exists (select 1 from public.alerts a where a.company_id = off and public.alert_motor_estado(a) is not null));

  -- Panel "Alertas y tiempos" (solo lectura)
  perform pg_temp.as_user(adm);
  j := public.alert_catalog();
  reset role;
  r := pg_temp.t(r, 'T1 el admin lee el catálogo (27 tipos visibles)', jsonb_array_length(j) = 27);
  r := pg_temp.t(r, 'T2 rojas: 8 min el supervisor y 10 monitoreo, piso 5 (el súper admin también), salvo el pánico y "Guarda no responde"',
                 (select bool_and((s ->> 'minutes')::numeric = case s ->> 'step' when '1' then 8 else 10 end and (s ->> 'floor_min')::numeric = 5 and (s ->> 'super_floor_min')::numeric = 5)
                    from jsonb_array_elements(j) e, jsonb_array_elements(e -> 'steps') s
                   where e ->> 'level' = 'red' and e ->> 'kind' not in ('panic', 'guarda_no_responde') and s ->> 'minutes' is not null));
  r := pg_temp.t(r, 'T3 pánico sin cambios: supervisor y monitoreo a la vez, admin a 2 min',
                 (select string_agg((s ->> 'audience') || ':' || coalesce(s ->> 'minutes', '-'), ',' order by (s ->> 'step')::int)
                    from jsonb_array_elements(j) e, jsonb_array_elements(e -> 'steps') s where e ->> 'kind' = 'panic') = 'supervisor:2,monitoreo:2,admin:-');
  perform pg_temp.as_user(sup);
  begin perform public.alert_catalog(); ok := false; exception when insufficient_privilege then ok := true; end;
  reset role;
  r := pg_temp.t(r, 'T4 el supervisor no ve el catálogo', ok);
  perform pg_temp.as_user(g);
  begin perform public.my_alert_counts(); ok := false; exception when insufficient_privilege then ok := true; end;
  reset role;
  r := pg_temp.t(r, 'T5 el guarda no pide números de alertas', ok);
  -- Desde 2026-12-19 la regla ya no es "solo empresas de prueba encendidas": toda empresa NUEVA nace con el motor nuevo.
  r := pg_temp.t(r, 'T6 empresa nueva nace con el motor nuevo; apagarlo es decisión explícita',
                 private.new_alert_engine(co) and not private.new_alert_engine(off));

  raise exception E'\nINFORME:%', r;
end $$;
