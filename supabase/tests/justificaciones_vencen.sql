-- Prueba: la justificación de una alerta de presencia vence a los 30 min, reaparece, queda registrada,
-- avisa al admin al pasar de 3 y el admin la confirma/rectifica. Se corre DESPUÉS de aplicar 20261212160000. Todo se deshace.
\ir replica/con_telefono.sql
\ir dos_conexiones/comun/cupo_de_dos.sql
create function pg_temp.mk(p_role text, p_co uuid, p_name text, p_user text default null) returns uuid
language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email, username)
  values (u, p_co, p_role::public.app_role, p_name, case when p_role = 'guard' then null else u || '@prueba.invalid' end, p_user);
  return u;
end $f$;
create function pg_temp.as_user(p uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid(); s uuid := gen_random_uuid(); po uuid := gen_random_uuid();
  g uuid; otro uuid; sup uuid; adm uuid; adm2 uuid; r text := ''; n int; a1 uuid; a2 uuid; a3 uuid; i int; rr record; j1 uuid;
begin
  insert into public.companies (id, name) values (co, 'Empresa Justif'), (co2, 'Empresa Ajena Justif');
  g := pg_temp.mk('guard', co, 'Guarda J', 'guardaj');
  otro := pg_temp.mk('guard', co, 'Guarda Otro', 'guardaj2');
  sup := pg_temp.mk('supervisor', co, 'Supervisor J');
  adm := pg_temp.mk('company_admin', co, 'Admin J');
  adm2 := pg_temp.mk('company_admin', co2, 'Admin Ajeno J');
  insert into public.sites (id, company_id, name, lat, lng) values (s, co, 'Sitio J', 14.6, -90.5);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co);
  insert into public.site_posts (id, company_id, site_id, name) values (po, co, s, 'Garita J');
  insert into public.shifts (company_id, site_id, guard_id, starts_at, ends_at) values (co, s, g, now() - interval '2 hours', now() + interval '6 hours');
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, po, 'reception', g, now() - interval '2 hours');
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, lat, lng, battery_pct, inside_site, distance_m, outside_since, perms)
  values (g, co, s, now(), now(), 14.7, -90.5, 80, false, 900, now() - interval '40 minutes', '{"location":"ok","gps_on":true,"notifications":true,"battery_ok":true}');

  -- Otro guarda sigue en el puesto: aquí se prueba la alerta de este guarda. Si quedara vacío sería "Puesto sin guarda" (R19).
  update public.site_posts set guards_required = 2, guards_on_duty = 2 where id = po;
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, po, 'reception', otro, now() - interval '2 hours');
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, lat, lng, battery_pct, inside_site, perms)
  values (otro, co, s, now(), now(), 14.6, -90.5, 80, true, '{"location":"ok","gps_on":true,"notifications":true,"battery_ok":true}');

  -- J1 fuera del perímetro > 10 min: sale la alerta
  perform private.presence_tick();
  select id into a1 from public.alerts where source = 'presence' and guard_id = g and title = 'Guarda fuera del puesto';
  r := pg_temp.t(r, 'J1 sale la alerta de fuera del perímetro', a1 is not null);

  -- J2 el supervisor la justifica
  perform pg_temp.as_user(sup);
  perform public.case_close(a1, 'justified', null, 'Hace una ronda por la calle');
  reset role;
  r := pg_temp.t(r, 'J2 queda registrada con quién, motivo y vence en 30 min',
    (select justified_by = sup and note like 'Hace una ronda%' and expires_at - justified_at = interval '30 minutes' from public.presence_justifications where alert_id = a1));

  -- J3 a los pocos minutos NO reaparece (aunque siga fuera)
  perform private.presence_tick();
  r := pg_temp.t(r, 'J3 dentro de los 30 min no vuelve', (select count(*) = 1 from public.alerts where source = 'presence' and guard_id = g and title = 'Guarda fuera del puesto'));

  -- J4 pasan 31 min: vence y reaparece UNA alerta nueva enlazada
  update public.alerts set closed_at = now() - interval '50 minutes', resolved_at = now() - interval '50 minutes', created_at = now() - interval '110 minutes' where id = a1;
  delete from public.push_outbox where company_id = co;
  perform private.presence_tick();
  select id into a2 from public.alerts where source = 'presence' and guard_id = g and title = 'Guarda fuera del puesto' and id <> a1;
  r := pg_temp.t(r, 'J4 al vencer sale una alerta nueva enlazada a la anterior',
    a2 is not null and (select related_alert_id = a1 and detail like 'La justificación de las%venció%' and reviewed_at is null from public.alerts where id = a2));
  r := pg_temp.t(r, 'J4b la justificación quedó marcada "reapareció"', (select reappeared_alert_id = a2 from public.presence_justifications where alert_id = a1));
  r := pg_temp.t(r, 'J4c el supervisor fue avisado una vez', (select count(*) = 1 from public.push_outbox where company_id = co and user_id = sup and kind = 'alert'));
  delete from public.push_outbox where company_id = co;
  perform private.presence_tick(); perform private.presence_tick();
  r := pg_temp.t(r, 'J4d sin bucle: sigue siendo una sola y sin avisos nuevos',
    (select count(*) = 2 from public.alerts where source = 'presence' and guard_id = g and title = 'Guarda fuera del puesto')
    and not exists (select 1 from public.push_outbox where company_id = co and kind = 'alert'));

  -- J5 se justifica 2 veces más: la 4.ª avisa al admin, una sola vez
  perform pg_temp.as_user(sup);
  perform public.case_close(a2, 'justified', null, 'Sigue en la ronda');
  reset role;
  update public.alerts set closed_at = now() - interval '40 minutes', resolved_at = now() - interval '40 minutes', created_at = now() - interval '90 minutes' where id = a2;
  perform private.presence_tick();
  select id into a3 from public.alerts where source = 'presence' and guard_id = g and title = 'Guarda fuera del puesto' and id not in (a1, a2);
  r := pg_temp.t(r, 'J5 tercera alerta tras segundo vencimiento', a3 is not null);
  r := pg_temp.t(r, 'J5b con 2 justificaciones no se avisa al admin', not exists (select 1 from public.alerts where title = 'Justificaciones repetidas' and company_id = co));
  perform pg_temp.as_user(sup);
  perform public.case_close(a3, 'justified', null, 'Tercera vez');
  reset role;
  r := pg_temp.t(r, 'J5c con 3 todavía no', not exists (select 1 from public.alerts where title = 'Justificaciones repetidas' and company_id = co));
  update public.alerts set closed_at = now() - interval '35 minutes', resolved_at = now() - interval '35 minutes', created_at = now() - interval '70 minutes' where id = a3;
  perform private.presence_tick();
  select id into a1 from public.alerts where source = 'presence' and guard_id = g and title = 'Guarda fuera del puesto' and case_state <> 'closed';
  perform pg_temp.as_user(sup);
  perform public.case_close(a1, 'justified', null, 'Cuarta vez');
  reset role;
  r := pg_temp.t(r, 'J5d la cuarta justificación avisa al administrador (una alerta)',
    (select count(*) = 1 and bool_and(site_id is null and severity = 'orange') from public.alerts where title = 'Justificaciones repetidas' and company_id = co));
  r := pg_temp.t(r, 'J5e el administrador recibe el aviso', exists (select 1 from public.push_outbox where company_id = co and user_id = adm and title like '%Justificaciones repetidas%'));

  -- J6 el administrador ve la lista y confirma / rectifica; otros no
  perform pg_temp.as_user(adm);
  select count(*) into n from public.presence_justifications_list();
  r := pg_temp.t(r, 'J6 el administrador ve las 4 justificaciones', n = 4);
  select id into j1 from public.presence_justifications_list() order by justified_at limit 1;
  perform public.presence_justification_confirm(j1, 'Visto, de acuerdo');
  select * into rr from public.presence_justifications_list() where id = j1;
  r := pg_temp.t(r, 'J6b confirmada con su nombre', rr.state = 'confirmada' and rr.reviewed_name = 'Admin J');
  reset role;
  perform pg_temp.as_user(sup);
  begin perform * from public.presence_justifications_list(); r := pg_temp.t(r, 'J7 el supervisor no ve la lista de justificaciones', false);
  exception when sqlstate '42501' then r := pg_temp.t(r, 'J7 el supervisor no ve la lista de justificaciones', true); end;
  reset role;
  perform pg_temp.as_user(adm2);
  select count(*) into n from public.presence_justifications_list();
  r := pg_temp.t(r, 'J7b un admin ajeno no ve las de otra empresa', n = 0);
  begin perform public.presence_justification_confirm(j1); r := pg_temp.t(r, 'J7c un admin ajeno no confirma', false);
  exception when sqlstate '42501' then r := pg_temp.t(r, 'J7c un admin ajeno no confirma', true); end;
  reset role;

  -- J8 rectificar: el administrador cambia el resultado del caso a falta; la justificación queda "rectificada"
  perform pg_temp.as_user(adm);
  perform public.case_change(a1, 'fault', 'off_site', null, 'Estaba fuera sin permiso');
  select * into rr from public.presence_justifications_list() where alert_id = a1;
  r := pg_temp.t(r, 'J8 al cambiar a falta queda "rectificada"', rr.state = 'rectificada');
  reset role;

  -- J9 el historial no se borra ni se edita
  begin delete from public.presence_justifications where alert_id = a1; r := pg_temp.t(r, 'J9 no se borra el historial', false);
  exception when sqlstate '42501' then r := pg_temp.t(r, 'J9 no se borra el historial', true); end;
  begin update public.presence_justifications set note = 'otra' where alert_id = a1; r := pg_temp.t(r, 'J9b no se edita el motivo', false);
  exception when sqlstate '42501' then r := pg_temp.t(r, 'J9b no se edita el motivo', true); end;

  -- J10 si la condición termina (vuelve al perímetro), nada reaparece
  update public.alerts set case_state = case_state where id = a1;
  update public.guard_presence set inside_site = true, outside_since = null, distance_m = 10 where guard_id = g;
  perform private.presence_tick();
  r := pg_temp.t(r, 'J10 si vuelve al perímetro no sale nada nuevo', (select count(*) = 4 from public.alerts where source = 'presence' and guard_id = g and title = 'Guarda fuera del puesto'));

  raise exception E'INFORME\n%', r;
end $$;
