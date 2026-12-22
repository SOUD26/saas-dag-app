-- Prueba: despertar al guarda antes de alertar. A los 8 min sin latido el servidor encola UN aviso 'wake' al guarda;
-- a los 10 min salta UNA alerta "Sin señales" (sin enlace de Maps crudo); un latido suelto NO la cierra ni crea otra; solo el reporte
-- regular (3 latidos en 12 min) la cierra y un silencio posterior es episodio nuevo; si un humano la cerró, los sueltos no abren otra.
-- Se deshace al final. Esperado: todo "ok".
do $$
declare
  co uuid := gen_random_uuid();
  adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); g uuid := gen_random_uuid(); g2 uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); po uuid := gen_random_uuid(); po2 uuid := gen_random_uuid();
  r text := ''; n int; uid uuid; nalerts int; al uuid; al2 uuid; i int;
begin
  insert into public.companies (id, name) values (co, 'Empresa Despertar');
  foreach uid in array array[adm, sup, g, g2] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (adm, co, 'company_admin', 'Admin D', adm || '@prueba.invalid', null),
    (sup, co, 'supervisor', 'Sup D', sup || '@prueba.invalid', null),
    (g, co, 'guard', 'Guarda D', null, 'despertar1'),
    (g2, co, 'guard', 'Guarda D2', null, 'despertar2');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Casa', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  -- El supervisor tiene dónde oír: si no, la alerta sube al administrador al nacer y entonces solo la cierra una persona.
  insert into auth.sessions (id, user_id) values (sup, sup);
  insert into public.device_tokens (user_id, company_id, token, session_id) values (sup, co, 'ficha-' || sup, sup);
  -- Esta prueba recorre la línea de 10 min (despertar a los 8): el sitio la fija a mano; el por defecto es 6 min (sin_senales_6_min.sql).
  insert into public.site_presence_timing (site_id, kind, company_id, orange_s, red_s) values (s, 'silent', co, 600, 1800);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co), (g2, s, co);
  insert into public.site_posts (id, company_id, site_id, name) values (po, co, s, 'Garita D'), (po2, co, s, 'Garita D2');
  insert into public.shifts (company_id, site_id, guard_id, starts_at, ends_at) values (co, s, g, now() - interval '1 hour', now() + interval '6 hours');
  -- g recibió su puesto; g2 NO (no está de turno)
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, po, 'reception', g, now() - interval '1 hour');
  alter table public.guard_presence disable trigger trg_presence_on_beat;
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, lat, lng, battery_pct, inside_site, perms)
  values (g, co, s, now(), now() - interval '7 minutes', 14.6, -90.5, 80, true, '{"location":"ok","gps_on":true,"notifications":true,"battery_ok":true}'),
         (g2, co, s, now(), now() - interval '20 minutes', 14.6, -90.5, 80, true, '{}');
  delete from public.push_outbox where company_id = co;

  -- W1 a los 7 min todavía no se despierta a nadie
  n := private.presence_tick();
  r := r || ' | W1 7 min: sin aviso de despertar ni alerta: ' ||
       case when not exists (select 1 from public.push_outbox where company_id = co and kind = 'wake')
             and not exists (select 1 from public.alerts where source = 'presence' and guard_id = g) then 'ok' else 'FALLA' end;

  -- W2 a los 9 min: UN aviso de despertar al guarda, sin alerta todavía; el que no está de turno no recibe nada
  update public.guard_presence set last_beat_at = now() - interval '9 minutes' where guard_id = g;
  n := private.presence_tick();
  r := r || ' | W2 9 min: un aviso de despertar al guarda, sin alerta: ' ||
       case when (select count(*) = 1 from public.push_outbox where company_id = co and kind = 'wake' and user_id = g)
             and not exists (select 1 from public.alerts where source = 'presence' and guard_id = g) then 'ok' else 'FALLA' end;
  r := r || ' | W2b quien no está de turno no recibe despertar: ' ||
       case when not exists (select 1 from public.push_outbox where user_id = g2) then 'ok' else 'FALLA' end;
  n := private.presence_tick();
  r := r || ' | W2c el reloj corre otra vez: no se repite: ' ||
       case when (select count(*) = 1 from public.push_outbox where company_id = co and kind = 'wake') then 'ok' else 'FALLA' end;

  -- W3 a los 11 min: UNA alerta naranja, sin enlace de Maps crudo, y avisa a quien la ve
  update public.guard_presence set last_beat_at = now() - interval '11 minutes' where guard_id = g;
  n := private.presence_tick();
  select count(*) into nalerts from public.alerts where source = 'presence' and guard_id = g;
  select id into al from public.alerts where source = 'presence' and guard_id = g;
  r := r || ' | W3 11 min: una alerta naranja: ' ||
       case when nalerts = 1 and (select severity = 'orange' and title = 'Sin señales del guarda' from public.alerts where id = al) then 'ok' else 'FALLA' end;
  r := r || ' | W3b el texto no trae el enlace crudo: ' ||
       case when (select detail not like '%google.com%' and detail like '%ver ubicación%' from public.alerts where id = al) then 'ok' else 'FALLA' end;
  r := r || ' | W3c el supervisor fue avisado una vez: ' ||
       case when (select count(*) = 1 from public.push_outbox where company_id = co and user_id = sup and kind = 'alert') then 'ok' else 'FALLA' end;

  -- W4 un latido suelto: la alerta NO se cierra (no se crea caso cerrado) y dice desde cuándo y hasta cuándo estuvo sin señal
  update public.guard_presence set last_beat_at = now() where guard_id = g;
  n := private.presence_tick();
  r := r || ' | W4 un latido suelto no cierra la alerta: ' ||
       case when (select reviewed_at is null and case_state <> 'closed' and detail like '%sin señal de % a %volvió sola%' from public.alerts where id = al) then 'ok' else 'FALLA' end;

  -- W5 el teléfono vuelve a callar: MISMA alerta, sin notificación nueva
  delete from public.push_outbox where company_id = co and kind = 'alert';
  update public.guard_presence set last_beat_at = now() - interval '11 minutes' where guard_id = g;
  n := private.presence_tick();
  select count(*) into nalerts from public.alerts where source = 'presence' and guard_id = g;
  r := r || ' | W5 vuelve a callar: la misma alerta, no una nueva: ' ||
       case when nalerts = 1 and (select reviewed_at is null and detail like '%sin reporte desde%' from public.alerts where id = al) then 'ok' else 'FALLA n=' || nalerts end;
  r := r || ' | W5b sin notificación nueva: ' ||
       case when not exists (select 1 from public.push_outbox where company_id = co and kind = 'alert') then 'ok' else 'FALLA' end;

  -- W6 varios ciclos de latido suelto + silencio: sigue siendo una, sin ruido
  for i in 1..3 loop
    update public.guard_presence set last_beat_at = now() where guard_id = g;
    n := private.presence_tick();
    update public.guard_presence set last_beat_at = now() - interval '11 minutes' where guard_id = g;
    n := private.presence_tick();
  end loop;
  r := r || ' | W6 tres ciclos más: sigue la misma, sin ruido: ' ||
       case when (select count(*) = 1 from public.alerts where source = 'presence' and guard_id = g)
             and not exists (select 1 from public.push_outbox where company_id = co and kind = 'alert') then 'ok' else 'FALLA' end;

  -- W7 la roja a los 31 min sí avisa (empeoró de verdad), una sola vez
  update public.guard_presence set last_beat_at = now() - interval '31 minutes' where guard_id = g;
  n := private.presence_tick();
  r := r || ' | W7 a los 31 min sube a roja y avisa una vez: ' ||
       case when (select severity = 'red' from public.alerts where id = al)
             and (select count(*) = 1 from public.push_outbox where company_id = co and user_id = sup and kind = 'alert') then 'ok' else 'FALLA' end;
  delete from public.push_outbox where company_id = co and kind = 'alert';
  n := private.presence_tick();
  r := r || ' | W7b la roja no se repite: ' || case when not exists (select 1 from public.push_outbox where company_id = co and kind = 'alert') then 'ok' else 'FALLA' end;

  -- W8 el teléfono reporta con regularidad (3 latidos en 12 min): se cierra sola, sin aviso
  insert into public.guard_beats (id, guard_id, company_id, site_id, happened_at, received_at)
  select gen_random_uuid(), g, co, s, now(), now() - (k.m || ' minutes')::interval from generate_series(1, 3) as k(m);
  update public.guard_presence set last_beat_at = now() where guard_id = g;
  n := private.presence_tick();
  r := r || ' | W8 reporte regular: se cierra sola con nota: ' ||
       case when (select reviewed_at is not null and review_note like 'Resuelta sola:%' from public.alerts where id = al) then 'ok' else 'FALLA' end;
  r := r || ' | W8b sin aviso nuevo: ' || case when not exists (select 1 from public.push_outbox where company_id = co and kind = 'alert') then 'ok' else 'FALLA' end;

  -- (el tiempo no avanza dentro de la prueba: la primera alerta se ve como más antigua)
  update public.alerts set created_at = now() - interval '50 minutes' where id = al;

  -- W9 callar otra vez después de reporte regular: episodio NUEVO con su aviso
  delete from public.guard_beats where guard_id = g;
  update public.guard_presence set last_beat_at = now() - interval '12 minutes' where guard_id = g;
  n := private.presence_tick();
  select id into al2 from public.alerts where source = 'presence' and guard_id = g and reviewed_at is null;
  r := r || ' | W9 silencio tras reporte regular: alerta nueva con aviso: ' ||
       case when al2 is not null and al2 <> al and (select count(*) = 2 from public.alerts where source = 'presence' and guard_id = g)
             and exists (select 1 from public.push_outbox where company_id = co and user_id = sup and kind = 'alert') then 'ok' else 'FALLA' end;

  -- W10 un humano cierra el caso: los latidos sueltos no abren otro
  update public.alerts set reviewed_at = now(), reviewed_by = adm, review_outcome = 'justified', review_note = 'Llamé: su teléfono falla'
   where id = al2;
  delete from public.push_outbox where company_id = co and kind = 'alert';
  update public.guard_presence set last_beat_at = now() where guard_id = g;
  n := private.presence_tick();
  update public.guard_presence set last_beat_at = now() - interval '13 minutes' where guard_id = g;
  n := private.presence_tick();
  r := r || ' | W10 cerrada por una persona: un latido suelto no abre otra: ' ||
       case when (select count(*) = 2 from public.alerts where source = 'presence' and guard_id = g)
             and not exists (select 1 from public.push_outbox where company_id = co and kind = 'alert') then 'ok' else 'FALLA' end;

  raise exception 'INFORME despertar al guarda:%', r;
end $$;
