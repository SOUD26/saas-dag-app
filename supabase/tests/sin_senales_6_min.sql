-- Sin señales del guarda (2026-12-15): por defecto 6 min, se baja hasta 1 min por sitio. El despertar va al 80 % del
-- tiempo y nunca después de la alerta; la alerta es UNA por episodio. Se deshace al final. Esperado: todo "ok".
do $$
declare
  co uuid := gen_random_uuid(); adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); g uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); s2 uuid := gen_random_uuid(); po uuid := gen_random_uuid();
  r text := ''; n int; uid uuid; k int;
begin
  insert into public.companies (id, name) values (co, 'Empresa Seis Min');
  foreach uid in array array[adm, sup, g] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (adm, co, 'company_admin', 'Admin 6', adm || '@prueba.invalid', null),
    (sup, co, 'supervisor', 'Sup 6', sup || '@prueba.invalid', null),
    (g, co, 'guard', 'Guarda 6', null, 'seismin1');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Sitio seis', 14.6, -90.5, 100), (s2, co, 'Sitio con 10', 14.7, -90.6, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  -- El supervisor tiene dónde oír: si no, la alerta sube al administrador al nacer y entonces solo la cierra una persona.
  insert into auth.sessions (id, user_id) values (sup, sup);
  insert into public.device_tokens (user_id, company_id, token, session_id) values (sup, co, 'ficha-' || sup, sup);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co);
  insert into public.site_posts (id, company_id, site_id, name) values (po, co, s, 'Garita 6');
  insert into public.shifts (company_id, site_id, guard_id, starts_at, ends_at) values (co, s, g, now() - interval '1 hour', now() + interval '6 hours');
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, po, 'reception', g, now() - interval '1 hour');
  alter table public.guard_presence disable trigger trg_presence_on_beat;
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, lat, lng, battery_pct, inside_site, perms)
  values (g, co, s, now(), now() - interval '4 minutes', 14.6, -90.5, 80, true, '{"location":"ok","gps_on":true,"notifications":true,"battery_ok":true}');
  -- el sitio s2 tiene su propio tiempo (10 min): lo ya configurado no cambia
  insert into public.site_presence_timing (site_id, kind, company_id, orange_s, red_s) values (s2, 'silent', co, 600, 1800);
  delete from public.push_outbox where company_id = co;

  r := r || ' | D1 el por defecto es 6 min (naranja) y 30 min (roja): ' ||
       case when (select orange_s = 360 and red_s = 1800 and enabled from private.presence_rule('silent', s)) then 'ok' else 'FALLA' end;
  r := r || ' | D2 un sitio con tiempo propio lo conserva: ' ||
       case when (select orange_s = 600 from private.presence_rule('silent', s2)) then 'ok' else 'FALLA' end;

  -- 4 min: todavía nada
  n := private.presence_tick();
  r := r || ' | D3 a los 4 min no hay despertar ni alerta: ' ||
       case when not exists (select 1 from public.push_outbox where company_id = co and kind = 'wake')
             and not exists (select 1 from public.alerts where source = 'presence' and guard_id = g) then 'ok' else 'FALLA' end;
  -- 5 min: despertar (80 % de 6 min = 4,8), todavía sin alerta
  update public.guard_presence set last_beat_at = now() - interval '5 minutes' where guard_id = g;
  n := private.presence_tick();
  r := r || ' | D4 a los 5 min: UN despertar y aún sin alerta: ' ||
       case when (select count(*) = 1 from public.push_outbox where company_id = co and kind = 'wake' and user_id = g)
             and not exists (select 1 from public.alerts where source = 'presence' and guard_id = g) then 'ok' else 'FALLA' end;
  n := private.presence_tick();
  r := r || ' | D4b otra pasada con el mismo silencio no repite el despertar: ' ||
       case when (select count(*) = 1 from public.push_outbox where company_id = co and kind = 'wake') then 'ok' else 'FALLA' end;
  -- 7 min: la alerta (el despertar llegó ANTES)
  update public.guard_presence set last_beat_at = now() - interval '7 minutes' where guard_id = g;
  n := private.presence_tick();
  r := r || ' | D5 a los 7 min: una alerta naranja (el despertar ya había salido antes): ' ||
       case when (select count(*) = 1 and bool_and(severity = 'orange') from public.alerts where source = 'presence' and guard_id = g) then 'ok' else 'FALLA' end;
  -- 20 min y varios ciclos: sigue la MISMA alerta (no una cada 11 min)
  update public.guard_presence set last_beat_at = now() - interval '20 minutes' where guard_id = g;
  for k in 1..4 loop n := private.presence_tick(); end loop;
  r := r || ' | D6 varios ciclos: sigue una sola alerta: ' ||
       case when (select count(*) = 1 from public.alerts where source = 'presence' and guard_id = g) then 'ok' else 'FALLA' end;
  -- se limpia para la prueba de 1 minuto
  delete from public.alerts where source = 'presence' and guard_id = g;
  delete from public.push_outbox where company_id = co;

  -- Lo mínimo que se puede poner: 2 latidos (2026-12-22; antes se podía 1 min y un latido tarde bastaba para la alerta)
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  perform public.set_site_alert_timing(s, 'silent', 360, 660);
  reset role;
  r := r || ' | M1 el administrador puede poner el mínimo, 6 min: ' ||
       case when (select orange_s = 360 and red_s = 660 from private.presence_rule('silent', s)) then 'ok' else 'FALLA' end;
  update public.guard_presence set last_beat_at = now() - interval '4 minutes' where guard_id = g;
  n := private.presence_tick();
  r := r || ' | M2 con UN latido perdido (4 min) no hay alerta: ' ||
       case when not exists (select 1 from public.alerts where source = 'presence' and guard_id = g) then 'ok' else 'FALLA' end;
  update public.guard_presence set last_beat_at = now() - interval '7 minutes' where guard_id = g;
  n := private.presence_tick();
  r := r || ' | M3 con dos perdidos sale la alerta: ' ||
       case when (select count(*) = 1 from public.alerts where source = 'presence' and guard_id = g and title = 'Sin señales del guarda') then 'ok' else 'FALLA' end;
  r := r || ' | M4 avisa al supervisor una vez: ' ||
       case when (select count(*) = 1 from public.push_outbox where company_id = co and user_id = sup and kind = 'alert') then 'ok' else 'FALLA' end;
  -- vuelve a reportar con regularidad: se cierra sola
  delete from public.guard_beats where guard_id = g;
  insert into public.guard_beats (id, guard_id, company_id, site_id, received_at, happened_at)
  select gen_random_uuid(), g, co, s, now() - make_interval(mins => m), now() - make_interval(mins => m) from unnest(array[0, 4, 8]) m;
  update public.guard_presence set last_beat_at = now() where guard_id = g;
  n := private.presence_tick();
  r := r || ' | M5 con latidos regulares la alerta se cierra sola con nota: ' ||
       case when (select reviewed_at is not null and review_note like 'Resuelta sola:%' from public.alerts where source = 'presence' and guard_id = g) then 'ok' else 'FALLA' end;
  -- límites
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin perform public.set_site_alert_timing(s, 'silent', 60, 660); r := r || ' | L1 menos de 2 latidos se rechaza: FALLA';
  exception when sqlstate '22023' then r := r || ' | L1 menos de 2 latidos se rechaza: ok'; end;
  begin perform public.set_site_alert_timing(s, 'silent', 600, 660); r := r || ' | L2 el rojo sigue 5 min después: FALLA';
  exception when sqlstate '22023' then r := r || ' | L2 el rojo sigue 5 min después: ok'; end;
  reset role;
  raise exception E'\nINFORME:\n%', replace(r, ' | ', E'\n');
end $$;
