-- Prueba (contrato de turnos R1 y R19, y la ventana de 2 h de private.arrival_from): UNA ESTADÍA QUE TERMINÓ ANTES DE LA HORA
-- DE ENTRADA NO ES LA LLEGADA DE ESE TURNO.
-- Cómo estaba (24 dic 2026): Pedro tiene turno en Garita a las 6. A las 5 estuvo en Portón, mismo sitio, y salió. Su turno de
-- Garita tomaba esa llegada y esa salida: quedaba "terminado" antes de empezar y nadie sabía que Pedro no llegó. Con el guarda
-- anterior esperándolo, o en un puesto que nadie había recibido nunca, no salía ningún aviso.
-- Dueñas: private.shift_cut (el corte) y private.shift_since (desde cuándo). Las usan shift_for y shift_facts.
-- Lo que no puede romperse: llegar antes, iniciar sin señal, turno doble, recibir antes y seguir, salir y volver, cambiar de
-- puesto y los turnos que cruzan la medianoche. Se deshace sola (INFORME). Esperado: todo "ok".
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.como(u uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.persona(u uuid, co uuid, p_rol text, p_nombre text) returns void language plpgsql as $f$
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, username, email)
  values (u, co, p_rol::app_role, p_nombre, 'u' || left(replace(u::text, '-', ''), 12), u || '@prueba.invalid');
  -- Tiene dónde oír: si no, toda roja sube al administrador al nacer.
  insert into auth.sessions (id, user_id) values (u, u);
  insert into public.device_tokens (user_id, company_id, token, session_id) values (u, co, 'ficha-' || u, u);
end $f$;
create function pg_temp.inicia(g uuid, s uuid, p_hace int default 0) returns text language plpgsql as $f$
begin
  perform pg_temp.como(g);
  perform public.record_verification(gen_random_uuid(), s, null, 'shift_start', 'password_fallback', null, null, 14.6, -90.5, 'x', null,
            now() - make_interval(mins => p_hace), null, p_clock => jsonb_build_object('age_s', p_hace * 60));
  execute 'reset role';
  return null;
exception when others then execute 'reset role'; return sqlstate || ' ' || sqlerrm;
end $f$;
create function pg_temp.acta(g uuid, p uuid, k text, p_hace int default 0) returns text language plpgsql as $f$
begin
  perform pg_temp.como(g);
  perform public.record_handover(gen_random_uuid(), p, k, '[]'::jsonb, p_happened_at => now() - make_interval(mins => p_hace),
            p_clock => jsonb_build_object('age_s', p_hace * 60));
  execute 'reset role';
  return null;
exception when others then execute 'reset role'; return sqlstate || ' ' || sqlerrm;
end $f$;
create function pg_temp.cierra(adm uuid, s uuid, g uuid) returns void language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.como(adm);
  j := public.duty_close_preview(s, g);
  perform public.duty_close_by_admin((j ->> 'reception_id')::uuid, 'Prueba: lo mueven a otro puesto');
  execute 'reset role';
end $f$;
create function pg_temp.puesto(co uuid, s uuid, p_nombre text) returns uuid language sql as $f$
  insert into public.site_posts (id, company_id, site_id, name) values (gen_random_uuid(), co, s, p_nombre) returning id $f$;
-- Lo que se guardó hace poco entró EN LÍNEA: el servidor lo recibió a la hora del toque (sin esto cuenta como "sin señal").
create function pg_temp.en_linea(s uuid) returns void language plpgsql as $f$
begin
  set local session_replication_role = replica;
  update public.post_handovers set created_at = happened_at where site_id = s; update public.post_stays st set received_at = h.created_at, since = case when st.since = st.received_at then h.created_at else least(st.since, h.created_at) end, ended_at = case when h.kind = 'delivery' then now() end, reason = case when h.kind = 'delivery' then 'delivered' end from public.post_handovers h where h.id = st.reception_id and st.ended_at is null;
  update public.shift_events set created_at = happened_at where site_id = s;
  update public.shift_verifications set created_at = happened_at where site_id = s;
  set local session_replication_role = origin;
end $f$;
-- Un sitio con Garita y Portón y a Pedro asignado. p_ayer: Garita ya tuvo guarda (Beto la entregó hace 8 h).
create function pg_temp.sitio(co uuid, sup uuid, p_ayer boolean, out s uuid, out garita uuid, out porton uuid, out pedro uuid, out beto uuid)
language plpgsql as $f$
begin
  s := gen_random_uuid(); pedro := gen_random_uuid(); beto := gen_random_uuid();
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Sitio ' || left(s::text, 4), 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  garita := pg_temp.puesto(co, s, 'Garita'); porton := pg_temp.puesto(co, s, 'Portón');
  perform pg_temp.persona(pedro, co, 'guard', 'Pedro'); perform pg_temp.persona(beto, co, 'guard', 'Beto');
  insert into public.guard_sites (guard_id, site_id, company_id) values (pedro, s, co), (beto, s, co);
  if p_ayer then
    set local session_replication_role = replica;
    insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
    values (co, s, garita, 'reception', beto, now() - interval '20 hours', now() - interval '20 hours'),
           (co, s, garita, 'delivery', beto, now() - interval '8 hours', now() - interval '8 hours');
    set local session_replication_role = origin;
  end if;
end $f$;
create function pg_temp.turno(co uuid, s uuid, p uuid, g uuid, p_de int, p_a int) returns uuid language sql as $f$
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, s, p, g, now() + make_interval(mins => p_de), now() + make_interval(mins => p_a)) returning id $f$;
create function pg_temp.relojes() returns void language plpgsql as $f$
begin perform private.start_tick(); perform private.relief_tick(); perform private.shift_rules_tick(); end $f$;
create function pg_temp.estado(t uuid) returns text language sql as $f$ select private.shift_state(t) ->> 'state' $f$;
-- Solo los de Garita: Portón, que dejó solo, tiene su propia roja.
create function pg_temp.avisos(s uuid) returns text language sql as $f$
  select coalesce(string_agg(a.severity || ' ' || a.title, ', ' order by a.title), 'ninguno') from public.alerts a
   where a.site_id = s and private.relief_case_open(a)
     and a.post_id is distinct from (select id from public.site_posts where site_id = s and name = 'Portón') $f$;

do $$
declare
  co uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); adm uuid := gen_random_uuid();
  x record; t uuid; t2 uuid; r text := ''; v text; en boolean; ayer boolean; f jsonb; h timestamptz; que text;
begin
  insert into public.companies (id, name) values (co, 'Prueba estadía');
  perform pg_temp.persona(sup, co, 'supervisor', 'Sahir'); perform pg_temp.persona(adm, co, 'company_admin', 'Josselyn');

  foreach en in array array[true, false] loop
    que := case when en then 'en línea' else 'sin señal' end;
    foreach ayer in array array[true, false] loop
      -- E1. Estuvo en Portón, salió y no volvió. Turno en Garita desde hace 40 min.
      select * into x from pg_temp.sitio(co, sup, ayer);
      t := pg_temp.turno(co, x.s, x.garita, x.pedro, -40, 300);
      v := coalesce(pg_temp.inicia(x.pedro, x.s, 90), pg_temp.acta(x.pedro, x.porton, 'reception', 88), pg_temp.acta(x.pedro, x.porton, 'delivery', 60));
      if en then perform pg_temp.en_linea(x.s); end if;
      perform pg_temp.relojes();
      r := pg_temp.t(r, 'E1 ' || que || ', puesto ' || case when ayer then 'usado' else 'nuevo' end || ': estuvo antes, salió y no volvió: no ha llegado y suena la roja ('
        || coalesce(v, pg_temp.estado(t) || '; ' || pg_temp.avisos(x.s)) || ')',
        v is null and pg_temp.estado(t) = 'sin_llegada' and pg_temp.avisos(x.s) like '%red %guarda%'
        and (select facts ->> 'arrived_at' is null from private.shift_snapshots where shift_id = t));
      -- ... y si llega tarde, cuenta desde que llega, y la roja se apaga.
      v := coalesce(pg_temp.inicia(x.pedro, x.s), pg_temp.acta(x.pedro, x.garita, 'reception'));
      perform pg_temp.relojes();
      f := private.shift_facts(t);
      r := pg_temp.t(r, 'E1b ... al llegar después cuenta esa hora, tarde, y ya no hay roja (' || coalesce(v, pg_temp.estado(t) || '; ' || pg_temp.avisos(x.s)) || ')',
        v is null and pg_temp.estado(t) in ('tarde', 'tarde_visto') and (f ->> 'late_min')::int between 20 and 41 and pg_temp.avisos(x.s) not like '%red%');
    end loop;

    -- E2. Llega 30 min antes a su puesto y sigue ahí. E3. Recibe hora y media antes y sigue ahí.
    foreach t2 in array array[null, gen_random_uuid()]::uuid[] loop
      select * into x from pg_temp.sitio(co, sup, true);
      t := pg_temp.turno(co, x.s, x.garita, x.pedro, -10, 300);
      v := coalesce(pg_temp.inicia(x.pedro, x.s, case when t2 is null then 40 else 100 end),
                    pg_temp.acta(x.pedro, x.garita, 'reception', case when t2 is null then 38 else 98 end));
      if en then perform pg_temp.en_linea(x.s); end if;
      perform pg_temp.relojes();
      r := pg_temp.t(r, case when t2 is null then 'E2 ' || que || ': llega 30 min antes y sigue ahí' else 'E3 ' || que || ': recibe 90 min antes y sigue ahí' end
        || ': en el puesto, a tiempo y sin avisos (' || coalesce(v, pg_temp.estado(t) || '; ' || pg_temp.avisos(x.s)) || ')',
        v is null and pg_temp.estado(t) = 'en_puesto' and (private.shift_facts(t) ->> 'late_min')::int = 0 and pg_temp.avisos(x.s) = 'ninguno');
    end loop;

    -- E4. Salió un momento y volvió antes de su hora.
    select * into x from pg_temp.sitio(co, sup, true);
    t := pg_temp.turno(co, x.s, x.garita, x.pedro, -10, 300);
    v := coalesce(pg_temp.inicia(x.pedro, x.s, 80), pg_temp.acta(x.pedro, x.garita, 'reception', 78), pg_temp.acta(x.pedro, x.garita, 'delivery', 50),
                  pg_temp.acta(x.pedro, x.garita, 'reception', 30));
    if en then perform pg_temp.en_linea(x.s); end if;
    perform pg_temp.relojes();
    f := private.shift_facts(t);
    r := pg_temp.t(r, 'E4 ' || que || ': salió un momento y volvió antes de su hora: en el puesto desde que volvió, sin avisos ('
      || coalesce(v, pg_temp.estado(t) || '; ' || pg_temp.avisos(x.s)) || ')',
      v is null and pg_temp.estado(t) = 'en_puesto' and (f ->> 'arrived_at')::timestamptz = now() - interval '30 minutes' and pg_temp.avisos(x.s) = 'ninguno');

    -- E5. Llegó antes y salió un momento cuando su turno YA había empezado: sigue siendo su llegada y su salida.
    select * into x from pg_temp.sitio(co, sup, true);
    t := pg_temp.turno(co, x.s, x.garita, x.pedro, -60, 300);
    v := coalesce(pg_temp.inicia(x.pedro, x.s, 70), pg_temp.acta(x.pedro, x.garita, 'reception', 68), pg_temp.acta(x.pedro, x.garita, 'delivery', 20));
    if en then perform pg_temp.en_linea(x.s); end if;
    f := private.shift_facts(t);
    r := pg_temp.t(r, 'E5 ' || que || ': la salida con el turno empezado sí es de ese turno (' || coalesce(v, pg_temp.estado(t)) || ')',
      v is null and pg_temp.estado(t) = 'terminado' and (f ->> 'arrived_at')::timestamptz = now() - interval '70 minutes'
      and (f ->> 'delivered_at')::timestamptz = now() - interval '20 minutes');

    -- E6. Turno doble (R16): no entrega y confirma. E7. Turno doble: entrega el primero y recibe otra vez antes del segundo.
    select * into x from pg_temp.sitio(co, sup, true);
    t := pg_temp.turno(co, x.s, x.garita, x.pedro, -480, -10);
    t2 := pg_temp.turno(co, x.s, x.garita, x.pedro, -10, 400);
    v := coalesce(pg_temp.inicia(x.pedro, x.s, 482), pg_temp.acta(x.pedro, x.garita, 'reception', 481), pg_temp.inicia(x.pedro, x.s, 6));
    if en then perform pg_temp.en_linea(x.s); end if;
    perform pg_temp.relojes();
    r := pg_temp.t(r, 'E6 ' || que || ': turno doble sin entregar: el segundo queda en el puesto y no suena nada ('
      || coalesce(v, pg_temp.estado(t2) || '; ' || pg_temp.avisos(x.s)) || ')',
      v is null and pg_temp.estado(t2) = 'en_puesto' and (private.shift_facts(t2) ->> 'double_of')::uuid = t and pg_temp.avisos(x.s) = 'ninguno');
    select * into x from pg_temp.sitio(co, sup, true);
    t := pg_temp.turno(co, x.s, x.garita, x.pedro, -480, -10);
    t2 := pg_temp.turno(co, x.s, x.garita, x.pedro, -10, 400);
    v := coalesce(pg_temp.inicia(x.pedro, x.s, 482), pg_temp.acta(x.pedro, x.garita, 'reception', 481), pg_temp.acta(x.pedro, x.garita, 'delivery', 14),
                  pg_temp.acta(x.pedro, x.garita, 'reception', 8));
    if en then perform pg_temp.en_linea(x.s); end if;
    perform pg_temp.relojes();
    r := pg_temp.t(r, 'E7 ' || que || ': entrega el primero y recibe para el segundo: cada uno con lo suyo ('
      || coalesce(v, pg_temp.estado(t) || '/' || pg_temp.estado(t2) || '; ' || pg_temp.avisos(x.s)) || ')',
      v is null and pg_temp.estado(t2) = 'en_puesto' and (private.shift_facts(t) ->> 'delivered_at')::timestamptz = now() - interval '14 minutes'
      and private.shift_facts(t2) ->> 'delivered_at' is null and pg_temp.avisos(x.s) = 'ninguno');

    -- E8. Dos turnos seguidos en puestos distintos: entrega el primero 10 min antes. Esa salida es del primero, no del segundo.
    select * into x from pg_temp.sitio(co, sup, true);
    t := pg_temp.turno(co, x.s, x.porton, x.pedro, -480, 10);
    t2 := pg_temp.turno(co, x.s, x.garita, x.pedro, 10, 400);
    v := coalesce(pg_temp.inicia(x.pedro, x.s, 482), pg_temp.acta(x.pedro, x.porton, 'reception', 481), pg_temp.acta(x.pedro, x.porton, 'delivery', 1));
    if en then perform pg_temp.en_linea(x.s); end if;
    r := pg_temp.t(r, 'E8 ' || que || ': la entrega antes del segundo turno es del primero (' || coalesce(v, pg_temp.estado(t) || '/' || pg_temp.estado(t2)) || ')',
      v is null and pg_temp.estado(t) = 'terminado' and (private.shift_facts(t) ->> 'delivered_at')::timestamptz = now() - interval '1 minute'
      and pg_temp.estado(t2) = 'programado' and private.shift_facts(t2) ->> 'delivered_at' is null);
  end loop;

  -- E9. El guarda anterior sigue en Garita esperando a Pedro, que estuvo en Portón y se fue: sale el aviso de Pedro.
  select * into x from pg_temp.sitio(co, sup, false);
  t := pg_temp.turno(co, x.s, x.garita, x.pedro, -40, 300);
  v := coalesce(pg_temp.inicia(x.beto, x.s, 301), pg_temp.acta(x.beto, x.garita, 'reception', 300), pg_temp.inicia(x.pedro, x.s, 90),
                pg_temp.acta(x.pedro, x.porton, 'reception', 88), pg_temp.acta(x.pedro, x.porton, 'delivery', 60));
  perform pg_temp.en_linea(x.s); perform pg_temp.relojes();
  r := pg_temp.t(r, 'E9 el guarda anterior sigue esperando: sale el aviso de que Pedro no llegó (' || coalesce(v, pg_temp.estado(t) || '; ' || pg_temp.avisos(x.s)) || ')',
    v is null and pg_temp.estado(t) = 'sin_llegada'
    and exists (select 1 from public.alerts a where a.site_id = x.s and a.source = 'late_start' and a.guard_id = x.pedro and private.relief_case_open(a)));

  -- E10. Sin señal y en desorden: el teléfono manda el inicio DESPUÉS de la recepción y la entrega.
  select * into x from pg_temp.sitio(co, sup, true);
  t := pg_temp.turno(co, x.s, x.garita, x.pedro, -40, 300);
  v := coalesce(pg_temp.acta(x.pedro, x.porton, 'reception', 88), pg_temp.acta(x.pedro, x.porton, 'delivery', 60), pg_temp.inicia(x.pedro, x.s, 90));
  r := pg_temp.t(r, 'E10 el inicio viejo que entra de último tampoco es la llegada (' || coalesce(v, pg_temp.estado(t)) || ')', v is null and pg_temp.estado(t) = 'sin_llegada');

  -- E11. Estaba en Portón desde antes y CAMBIA de puesto a Garita: no salió del sitio.
  select * into x from pg_temp.sitio(co, sup, true);
  t := pg_temp.turno(co, x.s, x.garita, x.pedro, -10, 300);
  v := coalesce(pg_temp.inicia(x.pedro, x.s, 70), pg_temp.acta(x.pedro, x.porton, 'reception', 68));
  perform pg_temp.como(x.pedro);
  perform public.rotate_post(gen_random_uuid(), x.porton, '[]'::jsonb, x.garita, '[]'::jsonb, p_happened_at => now() - interval '20 minutes',
                             p_clock => jsonb_build_object('age_s', 1200));
  execute 'reset role';
  perform pg_temp.relojes();
  r := pg_temp.t(r, 'E11 cambia de puesto antes de su hora: su llegada sigue valiendo y no hay avisos (' || coalesce(v, pg_temp.estado(t) || '; ' || pg_temp.avisos(x.s)) || ')',
    v is null and pg_temp.estado(t) = 'en_puesto' and (private.shift_facts(t) ->> 'arrived_at')::timestamptz = now() - interval '70 minutes' and pg_temp.avisos(x.s) = 'ninguno');

  -- E12. La administración le cerró la estadía anterior: tampoco es su llegada.
  select * into x from pg_temp.sitio(co, sup, true);
  t := pg_temp.turno(co, x.s, x.garita, x.pedro, 60, 400);
  v := coalesce(pg_temp.inicia(x.pedro, x.s, 20), pg_temp.acta(x.pedro, x.porton, 'reception', 18));
  perform pg_temp.cierra(adm, x.s, x.pedro);
  r := pg_temp.t(r, 'E12 la administración cerró lo anterior: el turno que viene sigue programado (' || coalesce(v, pg_temp.estado(t)) || ')', v is null and pg_temp.estado(t) = 'programado');

  -- E13. La administración mueve la hora de un turno cuyo guarda ya está en el puesto: su llegada no se pierde.
  select * into x from pg_temp.sitio(co, sup, true);
  t := pg_temp.turno(co, x.s, x.garita, x.pedro, 10, 300);
  v := coalesce(pg_temp.inicia(x.pedro, x.s, 40), pg_temp.acta(x.pedro, x.garita, 'reception', 38));
  update public.shifts set starts_at = now() + interval '3 hours', ends_at = now() + interval '8 hours' where id = t;
  r := pg_temp.t(r, 'E13 mueven la hora con el guarda ya en el puesto: sigue en el puesto (' || coalesce(v, pg_temp.estado(t)) || ')', v is null and pg_temp.estado(t) = 'en_puesto');

  -- E14. Turnos que cruzan la medianoche de Guatemala, con horas fijas: entra a las 00:00 y otro de 22:00 a 06:00.
  h := date_trunc('day', now() at time zone 'America/Guatemala') at time zone 'America/Guatemala' - interval '1 day';
  select * into x from pg_temp.sitio(co, sup, false);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values (co, x.s, x.garita, x.pedro, h, h + interval '6 hours') returning id into t;
  perform private.shift_apply(private.shift_for(x.pedro, x.s, h - interval '90 minutes'), 'arrival', 'app', h - interval '90 minutes', x.pedro, p_guard => x.pedro, p_site => x.s);
  perform private.shift_apply(private.shift_for(x.pedro, x.s, h - interval '40 minutes', interval '4 hours'), 'delivered', 'handover', h - interval '40 minutes', x.pedro, p_guard => x.pedro, p_site => x.s);
  r := pg_temp.t(r, 'E14a entra a las 00:00; estuvo de 22:30 a 23:20 del día anterior: no ha llegado',
    private.shift_state_name(private.shift_facts(t), false, h, h + interval '6 hours', 15, h + interval '20 minutes') = 'sin_llegada');
  perform private.shift_apply(private.shift_for(x.pedro, x.s, h - interval '10 minutes'), 'arrival', 'app', h - interval '10 minutes', x.pedro, p_guard => x.pedro, p_site => x.s);
  r := pg_temp.t(r, 'E14b ... vuelve a las 23:50: en el puesto y a tiempo',
    private.shift_state_name(private.shift_facts(t), false, h, h + interval '6 hours', 15, h + interval '20 minutes') = 'en_puesto'
    and (private.shift_facts(t) ->> 'arrived_at')::timestamptz = h - interval '10 minutes');
  select * into x from pg_temp.sitio(co, sup, false);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values (co, x.s, x.garita, x.pedro, h - interval '2 hours', h + interval '6 hours') returning id into t;
  perform private.shift_apply(private.shift_for(x.pedro, x.s, h - interval '130 minutes'), 'arrival', 'app', h - interval '130 minutes', x.pedro, p_guard => x.pedro, p_site => x.s);
  perform private.shift_apply(private.shift_for(x.pedro, x.s, h + interval '6 hours 5 minutes', interval '4 hours'), 'delivered', 'handover', h + interval '6 hours 5 minutes', x.pedro, p_guard => x.pedro, p_site => x.s);
  f := private.shift_facts(t);
  r := pg_temp.t(r, 'E14c de 22:00 a 06:00: llega 21:50 y entrega 06:05 del día siguiente: las dos son suyas',
    (f ->> 'arrived_at')::timestamptz = h - interval '130 minutes' and (f ->> 'delivered_at')::timestamptz = h + interval '6 hours 5 minutes');

  raise exception E'\nINFORME:%', r;
end $$;
