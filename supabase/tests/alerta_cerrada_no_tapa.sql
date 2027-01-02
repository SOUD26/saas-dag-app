-- Una alerta de presencia CERRADA no tapa la condición para siempre (hallazgo del revisor del PR 193, 2026-12-22): tras una
-- falta, justificada o cierre del sistema, el guarda que sigue o vuelve a quedar mudo da otra alerta. Se deshace al final.
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
do $$
declare
  co uuid := gen_random_uuid(); adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); g uuid := gen_random_uuid(); s uuid := gen_random_uuid(); po uuid := gen_random_uuid();
  r text := ''; n int; a1 uuid; a2 uuid; u uuid; fin text; k text; i int := 0;
begin
  insert into public.companies (id, name) values (co, 'Empresa Tapa');
  foreach u in array array[adm, sup, g] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (adm, co, 'company_admin', 'Adm Tapa', adm || '@prueba.invalid', null),
    (sup, co, 'supervisor', 'Sup Tapa', sup || '@prueba.invalid', null), (g, co, 'guard', 'Guarda Tapa', null, 'guardatapa');
  insert into public.sites (id, company_id, name, lat, lng) values (s, co, 'Sitio Tapa', 14.6, -90.5);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into auth.sessions (id, user_id) values (sup, sup);
  insert into public.device_tokens (user_id, company_id, token, session_id) values (sup, co, 'ficha-' || sup, sup);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co);
  insert into public.site_posts (id, company_id, site_id, name) values (po, co, s, 'Garita Tapa');
  insert into public.shifts (company_id, site_id, guard_id, starts_at, ends_at) values (co, s, g, now() - interval '5 hours', now() + interval '6 hours');
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, po, 'reception', g, now() - interval '5 hours');
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, lat, lng, battery_pct, inside_site, perms)
  values (g, co, s, now(), now() - interval '100 minutes', 14.6, -90.5, 80, true, '{"location":"ok","gps_on":true,"notifications":true,"battery_ok":true}');

  -- "sigue": mudo desde antes de cerrar. "vuelve": un latido suelto después de cerrar y se apaga otra vez.
  -- "fault": la administración la cerró con falta. "reporte": el supervisor la reportó y falta que la administración decida.
  foreach fin in array array['fault', 'reporte', 'justified'] loop
    foreach k in array array['sigue', 'vuelve'] loop
      i := i + 1; update public.alerts set created_at = now() - interval '10 hours', case_state = 'closed' where company_id = co;  -- el historial no se borra: queda de otro turno
      delete from public.guard_beats where guard_id = g;
      update public.guard_presence set last_beat_at = now() - make_interval(mins => 100 + i) where guard_id = g;
      n := private.presence_tick();
      select id into a1 from public.alerts where guard_id = g and source = 'presence' and created_at > now() - interval '6 hours';
      perform set_config('request.jwt.claims', json_build_object('sub', case when fin = 'fault' then adm else sup end, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      perform public.case_close(a1, case when fin = 'justified' then fin else 'fault' end, case when fin <> 'justified' then 'other' end, 'Cierre de prueba');
      reset role;
      -- cerrada hace 10 min: todavía no
      update public.alerts set created_at = now() - interval '90 minutes', closed_at = case when case_state = 'closed' then now() - interval '10 minutes' end, reviewed_at = case when case_state = 'closed' then now() - interval '10 minutes' end, resolved_at = now() - interval '10 minutes' where id = a1;
      if k = 'vuelve' then
        insert into public.guard_beats (id, guard_id, company_id, site_id, happened_at, received_at)
        values (gen_random_uuid(), g, co, s, now() - interval '8 minutes', now() - interval '8 minutes');
        update public.guard_presence set last_beat_at = now() - interval '8 minutes' where guard_id = g;
      end if;
      n := private.presence_tick();
      r := pg_temp.t(r, 'T1 ' || fin || ', ' || k || ' mudo a los 10 min de cerrarla: no molesta otra vez', (select count(*) = 1 from public.alerts where guard_id = g and source = 'presence' and created_at > now() - interval '6 hours'));
      -- cerrada hace 60 min
      update public.alerts set closed_at = case when case_state = 'closed' then now() - interval '60 minutes' end, reviewed_at = case when case_state = 'closed' then now() - interval '60 minutes' end, resolved_at = now() - interval '60 minutes' where id = a1;
      if k = 'vuelve' then
        update public.guard_beats set received_at = now() - make_interval(mins => 58 - i), happened_at = now() - make_interval(mins => 58 - i) where guard_id = g;
        update public.guard_presence set last_beat_at = now() - make_interval(mins => 58 - i) where guard_id = g;
      end if;
      delete from public.push_outbox where company_id = co;
      n := private.presence_tick(); n := private.presence_tick();
      select id into a2 from public.alerts where guard_id = g and source = 'presence' and created_at > now() - interval '6 hours' and id <> a1 limit 1;
      r := pg_temp.t(r, 'T2 ' || fin || ', ' || k || ' mudo a los 60 min: UNA alerta nueva, ligada, dice por qué y suena',
        (select count(*) = 2 from public.alerts where guard_id = g and source = 'presence' and created_at > now() - interval '6 hours')
        and (select a.related_alert_id = a1 and a.case_state <> 'closed'
                    and a.detail like case fin when 'fault' then 'Se cerró como falta a las%la condición sigue.%' when 'reporte' then 'Se reportó como posible falta a las%la condición sigue.%' else 'La justificación de las%venció%' end
               from public.alerts a where a.id = a2)
        and exists (select 1 from public.push_outbox o where o.user_id = sup and o.kind = 'alert'));
    end loop;
  end loop;

  -- Falta, reportó con regularidad y se volvió a apagar: es otra, sale de una vez (como antes)
  i := i + 1; update public.alerts set created_at = now() - interval '10 hours', case_state = 'closed' where company_id = co;  -- el historial no se borra: queda de otro turno
      delete from public.guard_beats where guard_id = g;
  update public.guard_presence set last_beat_at = now() - make_interval(mins => 100 + i) where guard_id = g;
  n := private.presence_tick();
  select id into a1 from public.alerts where guard_id = g and source = 'presence' and created_at > now() - interval '6 hours';
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  perform public.case_close(a1, 'fault', 'other', 'Cierre de prueba');
  reset role;
  update public.alerts set created_at = now() - interval '90 minutes', closed_at = case when case_state = 'closed' then now() - interval '25 minutes' end, reviewed_at = case when case_state = 'closed' then now() - interval '25 minutes' end, resolved_at = now() - interval '25 minutes' where id = a1;
  insert into public.guard_beats (id, guard_id, company_id, site_id, happened_at, received_at)
  select gen_random_uuid(), g, co, s, now() - make_interval(mins => m), now() - make_interval(mins => m) from unnest(array[8, 11, 14]) m;
  update public.guard_presence set last_beat_at = now() - interval '8 minutes' where guard_id = g;
  n := private.presence_tick();
  r := pg_temp.t(r, 'T3 falta, reportó con regularidad y se apagó otra vez: alerta nueva sin esperar los 30 min',
    (select count(*) = 1 from public.alerts where guard_id = g and source = 'presence' and created_at > now() - interval '6 hours' and id <> a1 and related_alert_id is null));

  -- El teléfono YA había vuelto cuando la cerraron: el corte siguiente es otro y sale a sus 6 min
  foreach fin in array array['fault', 'reporte', 'justified'] loop
  foreach k in array array['un latido después de cerrarla', 'ningún latido después de cerrarla'] loop
    i := i + 1; update public.alerts set created_at = now() - interval '10 hours', case_state = 'closed' where company_id = co;
    delete from public.guard_beats where guard_id = g;
    update public.guard_presence set last_beat_at = now() - make_interval(mins => 100 + i) where guard_id = g;
    n := private.presence_tick();
    select id into a1 from public.alerts where guard_id = g and source = 'presence' and created_at > now() - interval '6 hours';
    update public.alerts set created_at = now() - interval '90 minutes' where id = a1;
    insert into public.guard_beats (id, guard_id, company_id, site_id, happened_at, received_at, power)
    select gen_random_uuid(), g, co, s, now() - make_interval(mins => m), now() - make_interval(mins => m), '{"v":1}' from unnest(array[11, 14, 17]) m;
    update public.guard_presence set last_beat_at = now() - interval '1 minute' where guard_id = g;
    n := private.presence_tick();
    perform set_config('request.jwt.claims', json_build_object('sub', case when fin = 'fault' then adm else sup end, 'role', 'authenticated')::text, true);
    execute 'set local role authenticated';
    perform public.case_close(a1, case when fin = 'justified' then fin else 'fault' end, case when fin <> 'justified' then 'other' end, 'Cierre de prueba');
    reset role;
    update public.alerts set closed_at = case when case_state = 'closed' then now() - interval '10 minutes' end, reviewed_at = case when case_state = 'closed' then now() - interval '10 minutes' end, resolved_at = now() - interval '10 minutes' where id = a1;
    if k like 'un latido%' then
      insert into public.guard_beats (id, guard_id, company_id, site_id, happened_at, received_at) values (gen_random_uuid(), g, co, s, now() - interval '9 minutes', now() - interval '9 minutes');
    end if;
    update public.guard_presence set last_beat_at = now() - make_interval(secs => (case when k like 'un latido%' then 540 else 660 end) + i) where guard_id = g;
    n := private.presence_tick(); n := private.presence_tick();
    r := pg_temp.t(r, 'T6 ' || fin || ' con el teléfono ya de vuelta, ' || k || ' y se apaga: UNA alerta nueva a su tiempo normal, sin esperar 30 min',
      (select count(*) = 1 from public.alerts where guard_id = g and source = 'presence' and created_at > now() - interval '6 hours' and id <> a1 and related_alert_id is null));
  end loop;
  end loop;

  -- La cerró el sistema porque dejaron de llegar reportes; vuelve la señal y el GPS sigue apagado: nace otra
  i := i + 1; update public.alerts set created_at = now() - interval '10 hours', case_state = 'closed' where company_id = co;  -- el historial no se borra: queda de otro turno
      delete from public.guard_beats where guard_id = g;
  update public.guard_presence set last_beat_at = now(), no_gps_since = now() - interval '40 minutes' where guard_id = g;
  n := private.presence_tick();
  select id into a1 from public.alerts where guard_id = g and source = 'presence' and created_at > now() - interval '6 hours';
  update public.alerts set created_at = now() - interval '39 minutes' where id = a1;
  update public.guard_presence set last_beat_at = now() - interval '20 minutes' where guard_id = g;
  n := private.presence_tick();
  r := pg_temp.t(r, 'T4 sin reportes: la de ubicación la cierra el sistema', (select case_state = 'closed' and closed_by is null from public.alerts where id = a1));
  update public.alerts set closed_at = case when case_state = 'closed' then now() - interval '14 minutes' end, reviewed_at = case when case_state = 'closed' then now() - interval '14 minutes' end, resolved_at = now() - interval '14 minutes' where id = a1;
  update public.guard_presence set last_beat_at = now() where guard_id = g;
  n := private.presence_tick(); n := private.presence_tick();
  r := pg_temp.t(r, 'T5 vuelve la señal y la ubicación sigue apagada: UNA alerta nueva',
    (select count(*) = 1 from public.alerts a join public.alerts b on b.id = a1 where a.guard_id = g and a.created_at > now() - interval '6 hours' and a.title = b.title and a.id <> a1 and a.case_state <> 'closed'));
  raise exception 'INFORME alerta cerrada no tapa:%', r;
end $$;
