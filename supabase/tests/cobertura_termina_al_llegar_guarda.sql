-- Prueba: la cobertura del supervisor termina SOLA cuando el guarda recibe el puesto. Iniciar turno no basta: todavía no lo tiene.
-- Corre como cada rol y se deshace al final. Esperado: todo "ok".
\ir replica/con_telefono.sql
\ir dos_conexiones/comun/turnos.sql
do $$
declare
  co uuid := gen_random_uuid();
  adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); mon uuid := gen_random_uuid();
  g uuid := gen_random_uuid(); g2 uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); s2 uuid := gen_random_uuid();
  sh uuid; sh2 uuid; p uuid := gen_random_uuid(); p2 uuid := gen_random_uuid();
  a1 uuid := gen_random_uuid();
  r text := ''; n int; j jsonb; uid uuid; v record;
begin
  insert into public.companies (id, name) values (co, 'Empresa Relevo');
  foreach uid in array array[adm, sup, mon, g, g2] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (adm, co, 'company_admin', 'Admin A', adm || '@prueba.invalid', null),
    (sup, co, 'supervisor', 'Juan Supervisor', sup || '@prueba.invalid', null),
    (mon, co, 'monitoreo', 'Moni Toreo', mon || '@prueba.invalid', null),
    (g, co, 'guard', 'Guarda Uno', null, 'guarda1'),
    (g2, co, 'guard', 'Guarda Dos', null, 'guarda2');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values
    (s, co, 'Casa', 14.6, -90.5, 100), (s2, co, 'Sitio sin turnos', 14.7, -90.6, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co), (sup, s2, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co), (g2, s2, co);
  insert into public.site_posts (id, company_id, site_id, name) values (p, co, s, 'Garita'), (p2, co, s2, 'Portón');
  sh := pg_temp.con_turno(g, p, '-1 hour', '7 hours');
  insert into public.alerts (id, company_id, site_id, guard_id, source, severity, title, detail, created_at, kind)
  values (a1, co, s, g, 'relief', 'red', 'Puesto sin guarda', 'Nadie recibió', now() - interval '20 minutes', 'puesto_sin_guarda');

  -- 1 el supervisor cubre y llega con GPS
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.shift_cover(sh, null, null, 'El guarda no llegó', now() + interval '10 minutes');
  j := public.shift_cover_arrive(sh, 14.6, -90.5);
  reset role;
  r := r || ' | 1 supervisor cubriendo en el sitio: ' ||
       case when (j ->> 'ok')::boolean and private.shift_state(sh) ->> 'state' = 'cubierto' then 'ok' else 'FALLA' end;

  -- 2 el guarda inicia turno FUERA del perímetro: no libera al supervisor
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform * from public.record_verification(gen_random_uuid(), s, null, 'shift_start', 'password_fallback', null, null,
                                              14.9, -90.9, null, null, now());
  reset role;
  r := r || ' | 2 GPS fuera del sitio no libera: ' ||
       case when private.shift_state(sh) ->> 'state' = 'cubierto'
             and not exists (select 1 from public.shift_events where event = 'cover_ended' and shift_id = sh) then 'ok' else 'FALLA' end;

  -- 3 inicia turno DENTRO del perímetro: sigue cubierto. Recibe el puesto: la cobertura termina sola
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform * from public.record_verification(gen_random_uuid(), s, null, 'shift_start', 'password_fallback', null, null,
                                              14.6, -90.5, null, null, now());
  reset role;
  r := r || ' | 3 iniciar turno todavía no la termina: ' ||
       case when not exists (select 1 from public.shift_events where event = 'cover_ended' and shift_id = sh) then 'ok' else 'FALLA' end;
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.record_handover(gen_random_uuid(), p, 'reception', '[]'::jsonb);
  reset role;
  r := r || ' | 3 al recibir, cerrada sola: ' ||
       case when exists (select 1 from public.shift_events where event = 'cover_ended' and shift_id = sh and actor_id = g) then 'ok' else 'FALLA' end;
  r := r || ' | 3b el turno ya no sale cubierto (queda el estado real del guarda): ' ||
       case when private.shift_state(sh) ->> 'state' in ('en_puesto', 'tarde') then 'ok'
            else 'FALLA ' || (private.shift_state(sh) ->> 'state') end;
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  r := r || ' | 3c el supervisor queda libre (sin pendientes de cubrir): ' ||
       case when jsonb_array_length(public.my_cover_pending()) = 0 then 'ok' else 'FALLA' end;
  begin
    perform public.shift_cover_arrive(sh, 14.6, -90.5);
    r := r || ' | 3d marcar llegada después de terminar se rechaza: FALLA';
  exception when others then
    r := r || ' | 3d marcar llegada después de terminar se rechaza: ok';
  end;
  reset role;
  r := r || ' | 3e el guarda no sale "cubriendo": ' ||
       case when private.guard_covering(sup, s) is null then 'ok' else 'FALLA' end;
  select count(*) into n from public.push_outbox where body like '%queda libre%' and user_id in (adm, mon, sup);
  r := r || ' | 3f se le avisa a quien cubría, y a nadie más: ' ||
       case when n = 1 and exists (select 1 from public.push_outbox where body like '%queda libre%' and user_id = sup) then 'ok' else 'FALLA ' || n end;
  r := r || ' | 3g en el caso quedan llegada del supervisor, hora del guarda y cierre: ' ||
       case when exists (select 1 from public.alert_messages where alert_id = a1 and body like '%Guarda Uno recibió Garita a las%la cobertura terminó sola%'
                          and body like '%llegó al sitio a las%')
             and exists (select 1 from public.audit_log where company_id = co and action = 'shift_cover_ended') then 'ok' else 'FALLA' end;

  -- 4 otra vuelta del guarda (segunda verificación): no repite nada
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform * from public.record_verification(gen_random_uuid(), s, null, 'shift_start', 'password_fallback', null, null,
                                              14.6, -90.5, null, null, now());
  reset role;
  select count(*) into n from public.shift_events where event = 'cover_ended' and shift_id = sh;
  r := r || ' | 4 no se cierra dos veces: ' || case when n = 1 then 'ok' else 'FALLA n=' || n end;

  -- 5 sitio sin turnos: el supervisor abre cobertura y llega; luego llega el guarda del sitio
  insert into public.alerts (company_id, site_id, source, severity, title, detail, kind) values (co, s2, 'relief', 'red', 'Puesto sin guarda', 'Nadie recibió', 'puesto_sin_guarda');
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  sh2 := public.site_cover_open(s2, null, now() + interval '4 hours', 'Nadie llegó al puesto', now() + interval '5 minutes');
  j := public.shift_cover_arrive(sh2, 14.7, -90.6);
  reset role;
  perform pg_temp.con_turno(g2, p2, '0', '6 hours');  -- mientras cubre, le cargan el turno a quien va a llegar
  r := r || ' | 5 supervisor cubre sitio sin turnos: ' || case when private.shift_state(sh2) ->> 'state' = 'cubierto' then 'ok' else 'FALLA' end;
  perform set_config('request.jwt.claims', json_build_object('sub', g2, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.record_handover(gen_random_uuid(), p2, 'reception', '[]'::jsonb);
  reset role;
  r := r || ' | 5b la cobertura termina y el turno de cobertura se cancela (no queda "sin llegada"): ' ||
       case when exists (select 1 from public.shift_events where event = 'cover_ended' and shift_id = sh2)
             and private.shift_state(sh2) ->> 'state' = 'cancelado' then 'ok' else 'FALLA ' || (private.shift_state(sh2) ->> 'state') end;
  r := r || ' | 5c ninguna alerta nueva roja por el supervisor: ' ||
       case when not exists (select 1 from public.alerts where company_id = co and severity = 'red' and resolved_at is null
                              and title like 'Dijo que cubría%') then 'ok' else 'FALLA' end;

  raise exception E'\nINFORME:\n%', replace(r, ' | ', E'\n');
end $$;
