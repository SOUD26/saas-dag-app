-- Prueba (contrato de alertas, regla de Isaac del 23 dic): a cada supervisor le llegan SOLO las alertas de los sitios que
-- tiene asignados: la fila en pantalla, el aviso al nacer y el sonido que se repite. Monitoreo y la administración, igual
-- que siempre. Un sitio sin supervisor avisa a la administración; un supervisor sin dónde recibir el aviso hace que suba
-- de inmediato a administración y monitoreo. El pánico de un guarda llega a los supervisores de ESE sitio y a monitoreo.
-- Ya se cumplía (comprobado leyendo el código el 23 dic); esta prueba lo vigila de punta a punta para que no se pierda.
-- No cubre el pánico de un supervisor (PR 212: va por la persona, sin sitio).
-- Se deshace sola (INFORME). Esperado: todo "ok".
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.persona(u uuid, co uuid, p_rol text, p_nombre text, p_telefono boolean default true) returns void language plpgsql as $f$
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, username, email)
  values (u, co, p_rol::app_role, p_nombre, 'u' || left(replace(u::text, '-', ''), 12), u || '@prueba.invalid');
  if p_telefono then  -- tiene dónde oír
    insert into auth.sessions (id, user_id) values (u, u);
    insert into public.device_tokens (user_id, company_id, token, session_id) values (u, co, 'ficha-' || u, u);
  end if;
end $f$;
create function pg_temp.sitio(co uuid, p_nombre text, variadic p_sups uuid[]) returns uuid language plpgsql as $f$
declare s uuid := gen_random_uuid(); u uuid;
begin
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, p_nombre, 14.6, -90.5, 100);
  foreach u in array p_sups loop
    if u is not null then insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (u, s, co); end if;
  end loop;
  return s;
end $f$;
-- Nace una alerta roja en el sitio (por la puerta de siempre: el disparador de avisos).
create function pg_temp.roja(co uuid, s uuid, p_fuente text, p_titulo text, p_kind text) returns uuid language plpgsql as $f$
declare v uuid := gen_random_uuid();
begin
  insert into public.alerts (id, company_id, site_id, source, source_id, severity, title, detail, kind)
  values (v, co, s, p_fuente, gen_random_uuid(), 'red', p_titulo, 'Prueba de a quién le llega.', p_kind);
  return v;
end $f$;
-- ¿A quién se le mandó algo de esta alerta? (nombres, en orden)
create function pg_temp.avisados(a uuid) returns text language sql as $f$
  select coalesce(string_agg(distinct p.full_name, ', ' order by p.full_name), '')
    from public.push_outbox o join public.profiles p on p.id = o.user_id
   where o.data ->> 'alert_id' = a::text $f$;
-- ¿Quién ve la fila? (de la lista de personas dada)
create function pg_temp.la_ven(a uuid, variadic p_quienes uuid[]) returns text language plpgsql as $f$
declare u uuid; v text := ''; n int;
begin
  foreach u in array p_quienes loop
    perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
    execute 'set local role authenticated';
    select count(*) into n from public.alerts x where x.id = a;
    execute 'reset role';
    if n > 0 then v := v || (select full_name from public.profiles where id = u) || ', '; end if;
  end loop;
  return rtrim(v, ', ');
end $f$;

do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid();
  adm uuid := gen_random_uuid(); mon uuid := gen_random_uuid(); ana uuid := gen_random_uuid(); beto uuid := gen_random_uuid();
  mudo uuid := gen_random_uuid(); ajeno uuid := gen_random_uuid(); g uuid := gen_random_uuid();
  sa uuid; sb uuid; sc uuid; sd uuid; a uuid; ev uuid := gen_random_uuid(); r text := ''; v text; c record;
begin
  insert into public.companies (id, name) values (co, 'Empresa Sus Sitios'), (co2, 'Otra Empresa Sus Sitios');
  insert into public.company_modules (company_id, module, enabled) values (co, 'monitoreo', true) on conflict do nothing;
  perform pg_temp.persona(adm, co, 'company_admin', 'Admin');
  perform pg_temp.persona(mon, co, 'monitoreo', 'Monitoreo');
  perform pg_temp.persona(ana, co, 'supervisor', 'Ana');
  perform pg_temp.persona(beto, co, 'supervisor', 'Beto');
  perform pg_temp.persona(mudo, co, 'supervisor', 'Sin Telefono', false);
  perform pg_temp.persona(ajeno, co2, 'supervisor', 'De Otra Empresa');
  perform pg_temp.persona(g, co, 'guard', 'Guarda');
  sa := pg_temp.sitio(co, 'Sitio de Ana', ana);
  sb := pg_temp.sitio(co, 'Sitio de Beto', beto);
  sc := pg_temp.sitio(co, 'Sitio sin supervisor', null);
  sd := pg_temp.sitio(co, 'Sitio del sin telefono', mudo);

  -- ===== Cada tipo de alerta de un sitio: solo al supervisor de ese sitio =====
  for c in select * from (values ('relief', 'Puesto sin guarda', 'puesto_sin_guarda'), ('late_start', 'El guarda no ha iniciado su turno', 'no_inicio_turno'),
                                 ('presence', 'Sin señales del guarda', 'sin_senales'), ('round', 'Ronda no realizada', 'otro'),
                                 ('photo', 'Foto no enviada', 'vieja_foto'), ('verification', 'Verificación fallida', 'vieja_verificacion'),
                                 ('other', 'Novedad marcada como incidente', 'otro')) x(fuente, titulo, hecho) loop
    a := pg_temp.roja(co, sa, c.fuente, c.titulo, c.hecho);
    v := pg_temp.avisados(a);
    r := pg_temp.t(r, 'A1 ' || c.titulo || ': el aviso al nacer va solo a Ana (fue a: ' || v || ')', v = 'Ana');
    v := pg_temp.la_ven(a, ana, beto, mudo, ajeno, g, mon, adm);
    r := pg_temp.t(r, 'A2 ' || c.titulo || ': la fila la ven Ana, monitoreo y la administración (la ven: ' || v || ')', v = 'Ana, Monitoreo, Admin');
    delete from public.push_outbox o where o.data ->> 'alert_id' = a::text;
    perform private.alert_ring(a);
    v := pg_temp.avisados(a);
    r := pg_temp.t(r, 'A3 ' || c.titulo || ': el sonido que se repite va solo a Ana (fue a: ' || v || ')', v = 'Ana');
  end loop;

  -- ===== Cuando el caso sube, se suman administración y monitoreo; los otros supervisores siguen sin oírla =====
  update public.alerts set case_state = 'escalated', escalated_at = now(), step = 3, step_since = now() where id = a;
  delete from public.push_outbox o where o.data ->> 'alert_id' = a::text;
  perform private.alert_ring(a);
  v := pg_temp.avisados(a);
  r := pg_temp.t(r, 'A4 caso subido: suena a Ana, administración y monitoreo, no a Beto (fue a: ' || v || ')', v = 'Admin, Ana, Monitoreo');

  -- ===== Alguien va en camino: deja de repetirse para todos =====
  a := pg_temp.roja(co, sa, 'relief', 'Puesto sin guarda', p_kind => 'puesto_sin_guarda');
  r := pg_temp.t(r, 'A5a una roja sin atender se repite', (select private.alert_unattended(x) from public.alerts x where x.id = a));
  update public.alerts set attend_state = 'en_camino', attend_how = 'cubre', attend_name = 'Pedro', attend_eta = now() + interval '10 minutes' where id = a;
  r := pg_temp.t(r, 'A5b con alguien en camino deja de repetirse', not (select private.alert_unattended(x) from public.alerts x where x.id = a));
  update public.alerts set attend_state = 'tarde', attend_eta = null where id = a;
  r := pg_temp.t(r, 'A5c si no llega, vuelve a repetirse', (select private.alert_unattended(x) from public.alerts x where x.id = a));

  -- ===== Sitio sin supervisor asignado: empieza en monitoreo, no a los supervisores de otros sitios =====
  a := pg_temp.roja(co, sc, 'relief', 'Puesto sin guarda', p_kind => 'puesto_sin_guarda');
  v := pg_temp.avisados(a);
  r := pg_temp.t(r, 'B1 sitio sin supervisor: el aviso va a monitoreo (fue a: ' || v || ')', v = 'Monitoreo');
  v := pg_temp.la_ven(a, ana, beto, mudo, mon, adm);
  r := pg_temp.t(r, 'B2 sitio sin supervisor: ningún supervisor ve la fila (la ven: ' || v || ')', v = 'Monitoreo, Admin');

  -- ===== El supervisor asignado no tiene dónde recibir el aviso: empieza en monitoreo =====
  a := pg_temp.roja(co, sd, 'relief', 'Puesto sin guarda', p_kind => 'puesto_sin_guarda');
  v := pg_temp.avisados(a);
  r := pg_temp.t(r, 'C1 supervisor sin teléfono ni página abierta: empieza en monitoreo, sin esperar los minutos del supervisor (fue a: ' || v || ')',
    (select x.step = 2 and x.case_state = 'open' from public.alerts x where x.id = a) and v like '%Monitoreo%' and v not like '%Admin%'
    and v not like '%Ana%' and v not like '%Beto%');

  -- ===== Pánico de un guarda en un sitio: supervisores de ESE sitio y monitoreo =====
  insert into public.panic_events (id, company_id, site_id, sender_id, sender_role, sender_name, happened_at)
  values (ev, co, sa, g, 'guard', 'Guarda', now());
  select coalesce(string_agg(p.full_name, ', ' order by p.full_name), '') into v
    from private.panic_audience(ev, 'first') u join public.profiles p on p.id = u.user_id;
  r := pg_temp.t(r, 'D1 pánico de un guarda: a Ana y a monitoreo, no a Beto (va a: ' || v || ')', v = 'Ana, Monitoreo');

  -- ===== Vigía: nadie más reparte avisos "a los supervisores de la empresa" por su cuenta =====
  select coalesce(string_agg(n.nspname || '.' || p.proname, ', ' order by 1), '') into v
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in ('public', 'private') and p.prosrc ~ 'push_enqueue'
     -- elige perfiles por su rol de supervisor (p.role = 'supervisor'), no "quien toca el botón es supervisor"
     and p.prosrc ~* '\m[a-z]\w*\.role(::text)?\s*(=|in\s*\()[^;)]{0,60}''supervisor'''
     and p.prosrc !~ 'supervisor_sites|step_people|panic_audience';
  r := pg_temp.t(r, 'E1 ninguna función reparte avisos a supervisores sin mirar sus sitios (' || v || ')', v = '');

  -- La vigía muerde: una función que avisa a todos los supervisores de la empresa, sin mirar sitios, la hace fallar.
  create function private.zz_avisa_a_todos(p_company uuid) returns void language sql as $f$
    select private.push_enqueue(p.id, p_company, 'alert', 'x', 'x', 'zz:' || p.id::text)
      from public.profiles p where p.company_id = p_company and p.role = 'supervisor' and p.active $f$;
  select count(*)::text into v
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in ('public', 'private') and p.prosrc ~ 'push_enqueue'
     and p.prosrc ~* '\m[a-z]\w*\.role(::text)?\s*(=|in\s*\()[^;)]{0,60}''supervisor'''
     and p.prosrc !~ 'supervisor_sites|step_people|panic_audience';
  r := pg_temp.t(r, 'E2 la vigía muerde: detecta una función que avisa a todos los supervisores de la empresa', v = '1');

  raise exception E'\nINFORME:%', r;
end $$;
