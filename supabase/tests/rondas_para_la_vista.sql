-- La ronda de cada guarda para la vista 3D (public.site_rounds) y quién puede verla (dueña: private.can_see_rounds).
-- Casos C1 a C11, C22 y C23 de docs/disenos/vista-ver-su-ronda.md. Las lecturas se hacen con private.patrol_record y los vencimientos con
-- private.patrol_tick, que son los de verdad. Datos propios; termina en error con el INFORME y todo se deshace. Esperado: todo "ok".
create function pg_temp.mk(p_role text, p_co uuid, p_name text, p_client uuid default null) returns uuid
language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email, username, client_id)
  values (u, p_co, p_role::public.app_role, p_name, case when p_role = 'guard' then null else u || '@prueba.invalid' end,
          case when p_role = 'guard' then 'g' || left(u::text, 8) end, p_client);
  return u;
end $f$;
create function pg_temp.as_user(p uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;

-- Lo que contesta la función a [quien], con sus permisos de verdad. Nulo: "no autorizado".
create function pg_temp.ve(quien uuid, sitio uuid) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.as_user(quien);
  begin
    j := public.site_rounds(sitio);
  exception when insufficient_privilege then
    if sqlerrm <> 'no autorizado' then raise; end if;
    j := null;
  end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '{}', true);
  return j;
end $f$;
-- [quien] lee un punto a esa hora, por donde lo manda su teléfono. [corrido]: grados al norte del punto; 0.01 es más de un kilómetro.
create function pg_temp.lee(quien uuid, punto uuid, hora timestamptz, corrido float default 0, falsa boolean default false, foto text default null) returns jsonb
language plpgsql as $f$
declare j jsonb; la float; lo float;
begin
  select lat, lng into la, lo from public.patrol_points where id = punto;
  perform set_config('request.jwt.claims', json_build_object('sub', quien, 'role', 'authenticated')::text, true);
  j := private.patrol_record(gen_random_uuid(), punto, case when foto is null then 'qr' else 'photo' end, foto, la + corrido, lo, hora, null, 8, falsa);
  perform set_config('request.jwt.claims', '{}', true);
  return j;
end $f$;
create function pg_temp.ronda(j jsonb, id uuid) returns jsonb language sql as $f$ select e from jsonb_array_elements(j -> 'rondas') e where e ->> 'id' = id::text $f$;
create function pg_temp.punto(ronda jsonb, id uuid) returns jsonb language sql as $f$ select e from jsonb_array_elements(ronda -> 'points') e where e ->> 'id' = id::text $f$;
create function pg_temp.nombres(lista jsonb) returns text language sql as $f$ select string_agg(e ->> 'name', ', ' order by n) from jsonb_array_elements(lista) with ordinality x(e, n) $f$;

do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid(); cl uuid := gen_random_uuid();
  s1 uuid := gen_random_uuid(); s2 uuid := gen_random_uuid(); sb uuid := gen_random_uuid();
  garita uuid := gen_random_uuid(); patio uuid := gen_random_uuid();
  p1 uuid := gen_random_uuid(); p2 uuid := gen_random_uuid(); p3 uuid := gen_random_uuid(); pq uuid := gen_random_uuid();
  viejo uuid := gen_random_uuid(); nuevo uuid := gen_random_uuid();
  pdos uuid := gen_random_uuid(); pb uuid := gen_random_uuid(); rdos uuid; rb uuid;
  adm uuid; sup uuid; sup2 uuid; g uuid; g2 uuid; mon uuid; mon2 uuid; cli uuid; res uuid; sa uuid; b_adm uuid; b_mon uuid;
  hecha uuid; otra uuid; vencida uuid; cancelada uuid; vieja uuid; abierta uuid; cob uuid;
  r text := ''; r2 text; j jsonb; x jsonb; n int; t1 timestamptz; uid uuid; sitio uuid; lee_tabla boolean; puede boolean; como text;
begin
  insert into public.companies (id, name) values (co, 'Rondas A'), (co2, 'Rondas B');
  insert into public.company_modules (company_id, module, enabled)
    select c, m.key, true from unnest(array[co, co2]) c, public.modules m where not m.always_on
    on conflict (company_id, module) do update set enabled = true;
  insert into public.clients (id, company_id, name) values (cl, co, 'Cliente Rondas');
  insert into public.sites (id, company_id, client_id, name, lat, lng, radius_m) values
    (s1, co, cl, 'Sitio uno', 14.6, -90.5, 200), (s2, co, null, 'Sitio dos', 14.7, -90.6, 200), (sb, co2, null, 'Sitio B', 14.8, -90.7, 200);
  sa := pg_temp.mk('super_admin', null, 'Super'); adm := pg_temp.mk('company_admin', co, 'Admin');
  sup := pg_temp.mk('supervisor', co, 'Supervisor uno'); sup2 := pg_temp.mk('supervisor', co, 'Supervisor dos');
  g := pg_temp.mk('guard', co, 'Guarda uno'); g2 := pg_temp.mk('guard', co, 'Guarda dos');
  mon := pg_temp.mk('monitoreo', co, 'Operador uno'); mon2 := pg_temp.mk('monitoreo', co, 'Operador dos');
  cli := pg_temp.mk('client', co, 'Cliente', cl); res := pg_temp.mk('resident', co, 'Condomino', cl);
  b_adm := pg_temp.mk('company_admin', co2, 'Admin B'); b_mon := pg_temp.mk('monitoreo', co2, 'Operador B');
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s1, co), (sup2, s2, co);
  insert into public.site_posts (id, company_id, site_id, name, sort_order) values (garita, co, s1, 'Garita', 1), (patio, co, s1, 'Patio', 2);
  insert into public.guard_sites (guard_id, site_id, company_id, post_id) values (g, s1, co, garita), (g2, s1, co, garita);
  -- El segundo recibió la Garita y después lo relevó el primero: así un punto lo puede leer cada uno.
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
  values (co, s1, garita, 'reception', g2, now() - interval '6 hours', now() - interval '6 hours');
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
  values (co, s1, garita, 'reception', g, now() - interval '5 hours', now() - interval '5 hours');
  insert into public.patrol_points (id, company_id, site_id, post_id, name, code, sort_order, lat, lng, active, created_at) values
    (p3, co, s1, garita, 'Tercero', 'PRUEBASECRETO0003', 3, 14.6002, -90.5, true, now() - interval '9 days'),
    (p1, co, s1, garita, 'Primero', 'PRUEBASECRETO0001', 1, 14.6, -90.5, true, now() - interval '9 days'),
    (p2, co, s1, garita, 'Segundo', 'PRUEBASECRETO0002', 2, 14.6001, -90.5, true, now() - interval '9 days'),
    (pq, co, s1, patio, 'Pila', 'PRUEBASECRETO0004', 4, 14.6, -90.5001, true, now() - interval '9 days'),
    (viejo, co, s1, garita, 'Quitado', 'PRUEBASECRETO0005', 0, 14.6, -90.5, false, now() - interval '9 days');

  -- ===== C11, antes de encender nada =====
  r := pg_temp.t(r, 'C11 sin configurar dice apagadas', pg_temp.ve(adm, s1) ->> 'estado' = 'apagadas');
  insert into public.patrol_settings (site_id, company_id, enabled, enabled_at, every_minutes, window_minutes, by_zone, method)
  values (s1, co, true, now(), 720, 60, true, 'qr'), (s2, co, false, null, 720, 60, true, 'qr'), (sb, co2, false, null, 720, 60, true, 'qr');

  -- Lo de otro sitio de la misma empresa y lo de otra empresa, a la vista de quien quite un filtro de sitio (C2).
  insert into public.patrol_points (id, company_id, site_id, post_id, name, code, sort_order, lat, lng) values
    (pdos, co, s2, null, 'Ajeno del sitio dos', 'PRUEBASECRETO0007', 1, 14.7, -90.6), (pb, co2, sb, null, 'Ajeno de la empresa B', 'PRUEBASECRETO0008', 1, 14.8, -90.7);
  insert into public.patrol_rounds (company_id, site_id, due_at, expires_at, points_total)
  values (co, s2, now() - interval '20 minutes', now() + interval '40 minutes', 1) returning id into rdos;
  insert into public.patrol_rounds (company_id, site_id, due_at, expires_at, points_total)
  values (co2, sb, now() - interval '20 minutes', now() + interval '40 minutes', 1) returning id into rb;
  insert into public.patrol_scans (id, company_id, site_id, round_id, point_id, scanned_at) values
    (gen_random_uuid(), co, s2, rdos, pdos, now() - interval '15 minutes'), (gen_random_uuid(), co2, sb, rb, pb, now() - interval '15 minutes');

  -- ===== C6 y C7: una ronda completa =====
  insert into public.patrol_rounds (company_id, site_id, post_id, zoned, guard_id, due_at, expires_at, points_total)
  values (co, s1, garita, true, g, now() - interval '100 minutes', now() - interval '40 minutes', 3) returning id into hecha;
  t1 := now() - interval '90 minutes';
  perform pg_temp.lee(g, p1, t1);
  perform pg_temp.lee(g, p1, now() - interval '85 minutes');
  perform pg_temp.lee(g2, p2, now() - interval '80 minutes');
  perform pg_temp.lee(g, p3, now() - interval '70 minutes', foto => co || '/' || s1 || '/x.jpg');
  j := pg_temp.ve(adm, s1);
  x := pg_temp.ronda(j, hecha);
  r := pg_temp.t(r, 'C6 los puntos del sitio salen en su orden y sin el apagado', pg_temp.nombres(j -> 'puntos') = 'Primero, Segundo, Tercero, Pila');
  r := pg_temp.t(r, 'C6 y dicen de qué puesto son y dónde están',
    (select count(*) from jsonb_array_elements(j -> 'puntos') e where e ->> 'post_id' = garita::text and e ->> 'lat' is not null) = 3);
  r := pg_temp.t(r, 'C6 la ronda del puesto trae solo los suyos, en su orden', pg_temp.nombres(x -> 'points') = 'Primero, Segundo, Tercero');
  r := pg_temp.t(r, 'C7 quedó hecha, con su guarda, su hora y su plazo', x ->> 'status' = 'done' and x ->> 'guard_id' = g::text
    and (x ->> 'due_at')::timestamptz = now() - interval '100 minutes' and (x ->> 'expires_at')::timestamptz = now() - interval '40 minutes');
  r := pg_temp.t(r, 'C7 un segundo escaneo no cambia la hora del primero', (pg_temp.punto(x, p1) ->> 'at')::timestamptz = t1);
  r := pg_temp.t(r, 'C7 cada punto dice quién lo leyó y con qué',
    (pg_temp.punto(x, p1) ->> 'by', pg_temp.punto(x, p2) ->> 'by', pg_temp.punto(x, p1) ->> 'method', pg_temp.punto(x, p3) ->> 'method')
      = (g::text, g2::text, 'qr', 'photo'));
  r := pg_temp.t(r, 'C7 las lecturas sueltas van de la más nueva a la más vieja, con el nombre del punto',
    pg_temp.nombres(j -> 'lecturas') = 'Tercero, Segundo, Primero, Primero');

  -- C16 de docs/disenos/la-estancia-guarda-la-hora-del-toque.md: a quien relevaron sin firmar su salida, el punto que toque todavía le cuenta.
  begin
    insert into public.patrol_rounds (company_id, site_id, post_id, zoned, guard_id, due_at, expires_at, points_total)
    values (co, s1, garita, true, g, now() - interval '20 minutes', now() + interval '40 minutes', 3) returning id into otra;
    r2 := pg_temp.t('', 'C16 al segundo lo relevaron sin que firmara su salida: su punto cuenta en la ronda de la Garita',
      (select s.reason = 'displaced' from public.post_stays s where s.guard_id = g2 and s.post_id = garita)
      and (select q.round_id = otra from private.patrol_round_for(p2, g2, now() - interval '10 minutes') q));
    insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
    values (co, s1, garita, 'delivery', g2, now() - interval '330 minutes', now() - interval '330 minutes');
    r2 := pg_temp.t(r2, 'C16 y si sí la firmó, no cuenta y dice de qué puesto es',
      (select q.round_id is null and q.otro_puesto = 'Garita' from private.patrol_round_for(p2, g2, now() - interval '10 minutes') q));
    raise exception using errcode = 'P0001', message = 'deshacer';
  exception when raise_exception then if sqlerrm <> 'deshacer' then raise; end if;
  end;
  r := r || r2;

  -- ===== C1 y C2: quién =====
  r := pg_temp.t(r, 'C1 administrador, súper admin, supervisor del sitio y monitoreo reciben lo mismo',
    j is not null and pg_temp.ve(sa, s1) = j and pg_temp.ve(sup, s1) = j and pg_temp.ve(mon, s1) - 'manages' = j - 'manages');
  r := pg_temp.t(r, 'C23 a monitoreo se le dice que no las puede encender; a los demás, que sí', (j ->> 'manages')::boolean and not (pg_temp.ve(mon, s1) ->> 'manages')::boolean);
  r := pg_temp.t(r, 'C2 los de otra empresa no', pg_temp.ve(b_adm, s1) is null and pg_temp.ve(b_mon, s1) is null);
  r := pg_temp.t(r, 'C2 y a los suyos sí', pg_temp.ve(b_adm, sb) is not null and pg_temp.ve(b_mon, sb) is not null);
  -- Quien sí puede ver un sitio recibe solo lo de ese sitio: ni lo de otro de su empresa ni lo de otra empresa.
  foreach como in array array['puntos', 'rondas', 'lecturas'] loop
    select bool_and((select count(*) from jsonb_array_elements(pg_temp.ve(v.quien, v.sitio) -> como)) = v.suyas
                    and strpos((pg_temp.ve(v.quien, v.sitio) -> como)::text, v.nombre) > 0) into puede
      from (values (sa, s1, case como when 'rondas' then 1 else 4 end, 'Primero'), (mon, s1, case como when 'rondas' then 1 else 4 end, 'Primero'),
                   (adm, s2, 1, 'Ajeno del sitio dos'), (b_mon, sb, 1, 'Ajeno de la empresa B')) v(quien, sitio, suyas, nombre);
    r := pg_temp.t(r, 'C2 en ' || como || ' sale solo lo del sitio pedido, nada de otro sitio ni de otra empresa', puede);
  end loop;
  r := pg_temp.t(r, 'C2 el supervisor de otro sitio no', pg_temp.ve(sup2, s1) is null);
  r := pg_temp.t(r, 'C2 el guarda, el cliente y el condómino no',
    pg_temp.ve(g, s1) is null and pg_temp.ve(cli, s1) is null and pg_temp.ve(res, s1) is null);
  r := pg_temp.t(r, 'C2 un sitio que no existe se contesta igual', pg_temp.ve(adm, gen_random_uuid()) is null and pg_temp.ve(adm, null) is null);
  r := pg_temp.t(r, 'C2 sin sesión no se puede llamar',
    not has_function_privilege('anon', 'public.site_rounds(uuid)', 'execute') and not has_function_privilege('anon', 'private.can_see_rounds(uuid)', 'execute'));

  -- ===== C3 y C4: monitoreo =====
  insert into public.monitor_covers (company_id, user_id, granted_by, expires_at) values (co, sup2, mon, now() + interval '1 hour') returning id into cob;
  r := pg_temp.t(r, 'C3 mientras cubre monitoreo sí, y solo las de su empresa', pg_temp.ve(sup2, s1) is not null and pg_temp.ve(sup2, sb) is null);
  update public.company_modules set enabled = false where company_id = co and module = 'monitoreo';
  r := pg_temp.t(r, 'C4 con el módulo apagado no las ven ni el operador ni quien cubre', pg_temp.ve(mon, s1) is null and pg_temp.ve(sup2, s1) is null);
  r := pg_temp.t(r, 'C4 al administrador y al supervisor del sitio no les cambia', pg_temp.ve(adm, s1) is not null and pg_temp.ve(sup, s1) is not null);
  update public.company_modules set enabled = true where company_id = co and module = 'monitoreo';
  update public.monitor_covers set expires_at = now() - interval '1 second' where id = cob;
  r := pg_temp.t(r, 'C3 al vencer la cobertura, no', pg_temp.ve(sup2, s1) is null);
  update public.monitor_covers set expires_at = now() + interval '1 hour', ended_at = now() where id = cob;
  r := pg_temp.t(r, 'C3 al terminarla, tampoco', pg_temp.ve(sup2, s1) is null);
  update public.profiles set active = false where id = mon2;
  r := pg_temp.t(r, 'C4 un operador desactivado no', pg_temp.ve(mon2, s1) is null);

  -- ===== C5: el código de los QR =====
  perform pg_temp.as_user(mon);
  select (select count(*) from public.patrol_points) + (select count(*) from public.patrol_scans) + (select count(*) from public.patrol_rounds)
       + (select count(*) from public.patrol_settings) into n;
  reset role;
  r := pg_temp.t(r, 'C5 monitoreo sigue sin leer las tablas de rondas', n = 0);
  r := pg_temp.t(r, 'C5 la respuesta no trae el código de ningún QR, con ningún nombre',
    (select count(*) = 5 and bool_and(strpos(j::text, p.code) = 0 and strpos(j::text, md5(p.code)) = 0) from public.patrol_points p where p.site_id = s1));

  -- ===== C22: las tablas y la dueña del permiso contestan lo mismo, menos a monitoreo =====
  x := '{}';
  foreach uid in array array[sa, adm, sup, sup2, g, g2, mon, mon2, cli, res, b_adm, b_mon] loop
    foreach sitio in array array[s1, s2, sb] loop
      perform pg_temp.as_user(uid);
      select exists (select 1 from public.patrol_settings where site_id = sitio), private.can_see_rounds(sitio) into lee_tabla, puede;
      reset role;
      if lee_tabla is distinct from puede then x := x || jsonb_build_object(uid::text || sitio::text, puede); end if;
    end loop;
  end loop;
  perform set_config('request.jwt.claims', '{}', true);
  r := pg_temp.t(r, 'C22 quien lee las tablas también puede aquí, y lo único que se suma es monitoreo en su empresa',
    x = jsonb_build_object(mon::text || s1::text, true, mon::text || s2::text, true, b_mon::text || sb::text, true));

  -- ===== C8: lo que no cuenta =====
  insert into public.patrol_rounds (company_id, site_id, post_id, zoned, guard_id, due_at, expires_at, points_total, created_at)
  values (co, s1, garita, true, g, now() - interval '30 minutes', now() + interval '30 minutes', 3, now() - interval '30 minutes') returning id into otra;
  perform pg_temp.lee(g, p1, now() - interval '20 minutes');
  perform pg_temp.lee(g, p2, now() - interval '3 minutes', corrido => 0.01);
  perform pg_temp.lee(g, p3, now() - interval '2 minutes', falsa => true);
  x := pg_temp.ronda(pg_temp.ve(mon, s1), otra);
  r := pg_temp.t(r, 'C8 leído lejos: no cuenta, y dice por qué', pg_temp.punto(x, p2) ->> 'at' is null and pg_temp.punto(x, p2) -> 'attempt' ->> 'why' = 'lejos'
    and pg_temp.punto(x, p2) -> 'attempt' ->> 'by' = g::text);
  r := pg_temp.t(r, 'C8 la que llegó tarde sin señal cuenta y sale marcada', (pg_temp.punto(x, p1) ->> 'late')::boolean and pg_temp.punto(x, p1) -> 'attempt' = 'null');
  r := pg_temp.t(r, 'C8 con ubicación falsa: no cuenta, y dice por qué', pg_temp.punto(x, p3) ->> 'at' is null and pg_temp.punto(x, p3) -> 'attempt' ->> 'why' = 'ubicacion_falsa');
  begin
    delete from public.patrol_scans where point_id = p3 and is_mocked;
    perform pg_temp.lee(g, p3, now() - interval '3 hours');
    x := pg_temp.ronda(pg_temp.ve(mon, s1), otra);
    r2 := pg_temp.t('', 'C8 con hora de hace más de 2 horas: no cuenta en esta, que empezó después, ni la explica', pg_temp.punto(x, p3) ->> 'at' is null and pg_temp.punto(x, p3) -> 'attempt' = 'null');
    update public.patrol_rounds set due_at = now() - interval '3 hours' where id = otra;
    x := pg_temp.ronda(pg_temp.ve(mon, s1), otra);
    r2 := pg_temp.t(r2, 'C8 y en la que ya había empezado, dice por qué', pg_temp.punto(x, p3) ->> 'at' is null and pg_temp.punto(x, p3) -> 'attempt' ->> 'why' = 'hora_vieja');
    delete from public.patrol_scans where point_id = p3 and time_review;
    perform pg_temp.lee(sup, p3, now() - interval '1 minute');
    x := pg_temp.ronda(pg_temp.ve(mon, s1), otra);
    r2 := pg_temp.t(r2, 'C8 leído por quien no tiene el puesto: no cuenta, y dice por qué', pg_temp.punto(x, p3) ->> 'at' is null and pg_temp.punto(x, p3) -> 'attempt' ->> 'why' = 'otro_puesto'
      and pg_temp.punto(x, p3) -> 'attempt' ->> 'by' = sup::text);
    update public.patrol_settings set gps_mode = 'record' where site_id = s1;
    perform pg_temp.lee(g, p3, now(), corrido => 0.01);
    x := pg_temp.ronda(pg_temp.ve(mon, s1), otra);
    r2 := pg_temp.t(r2, 'C8 si el sitio solo registra el GPS, leer lejos sí cuenta y sale marcado', pg_temp.punto(x, p3) ->> 'at' is not null and (pg_temp.punto(x, p3) ->> 'far')::boolean
      and pg_temp.punto(x, p3) -> 'attempt' = 'null');
    raise exception using errcode = 'P0001', message = 'deshacer';
  exception when raise_exception then if sqlerrm <> 'deshacer' then raise; end if;
  end;
  r := r || r2;
  perform set_config('request.jwt.claims', '{}', true);
  perform pg_temp.lee(g, p2, now() - interval '1 minute');
  x := pg_temp.ronda(pg_temp.ve(mon, s1), otra);
  r := pg_temp.t(r, 'C8 si después lo lee bien, queda la lectura y se va el intento',
    pg_temp.punto(x, p2) ->> 'at' is not null and pg_temp.punto(x, p2) -> 'attempt' = 'null' and not (pg_temp.punto(x, p2) ->> 'late')::boolean);

  -- Una lectura de ese mismo rato que no explica esta ronda: p3 sigue sin leer y sin razón.
  begin
    delete from public.patrol_scans where point_id = p3 and round_id is null;
    insert into public.patrol_scans (id, company_id, site_id, attempt_round_id, point_id, guard_id, scanned_at, outside)
    values (gen_random_uuid(), co, s1, hecha, p3, g, now() - interval '5 minutes', true);
    r2 := pg_temp.t('', 'C8 leído lejos para otra ronda: no explica esta', pg_temp.punto(pg_temp.ronda(pg_temp.ve(mon, s1), otra), p3) -> 'attempt' = 'null');
    delete from public.patrol_scans where point_id = p3 and round_id is null;
    -- La ronda se creó tarde, con su hora de antes: lo que llegó cuando todavía no existía no es un intento de ella.
    update public.patrol_rounds set created_at = now() - interval '10 minutes' where id = otra;
    insert into public.patrol_scans (id, company_id, site_id, point_id, guard_id, scanned_at, created_at)
    values (gen_random_uuid(), co, s1, p3, g, now() - interval '15 minutes', now() - interval '15 minutes');
    r2 := pg_temp.t(r2, 'C8 leído antes de que la ronda se creara: no la explica', pg_temp.punto(pg_temp.ronda(pg_temp.ve(mon, s1), otra), p3) -> 'attempt' = 'null');
    update public.patrol_scans set created_at = now() - interval '9 minutes' where point_id = p3 and round_id is null;
    r2 := pg_temp.t(r2, 'C8 y si llegó cuando ya existía, sí', pg_temp.punto(pg_temp.ronda(pg_temp.ve(mon, s1), otra), p3) -> 'attempt' ->> 'why' = 'otro_puesto');
    raise exception using errcode = 'P0001', message = 'deshacer';
  exception when raise_exception then if sqlerrm <> 'deshacer' then raise; end if;
  end;
  r := r || r2;
  perform set_config('request.jwt.claims', '{}', true);

  -- ===== C9: una ronda cerrada ya no cambia =====
  update public.patrol_rounds set due_at = now() - interval '50 minutes', expires_at = now() - interval '10 minutes' where id = otra;
  r := pg_temp.t(r, 'C9 vencida y todavía sin cerrar: sigue abierta, con su plazo', pg_temp.ronda(pg_temp.ve(mon, s1), otra) ->> 'status' = 'pending');
  perform private.patrol_tick();
  vencida := otra;
  x := pg_temp.ronda(pg_temp.ve(mon, s1), vencida);
  r := pg_temp.t(r, 'C9 vencida: no hecha, el punto sin leer sale sin hora y su alerta está abierta', x ->> 'status' = 'missed' and x ->> 'total' = '3'
    and pg_temp.punto(x, p3) is not null and pg_temp.punto(x, p3) ->> 'at' is null and (x ->> 'alert_open')::boolean);
  foreach como in array array['lo apagan', 'lo pasan a otro puesto'] loop
    begin
      update public.patrol_points set active = como <> 'lo apagan', post_id = case when como = 'lo apagan' then garita else patio end where id = p3;
      -- Y uno de otro puesto pasa a este: tampoco se suma.
      update public.patrol_points set post_id = garita where id = pq;
      x := pg_temp.ronda(pg_temp.ve(mon, s1), vencida);
      r2 := pg_temp.t('', 'C9 el punto que faltó, si después ' || como || ', sigue faltando',
        pg_temp.nombres(x -> 'points') = 'Primero, Segundo, Tercero' and x ->> 'total' = '3' and pg_temp.punto(x, p3) ->> 'at' is null);
      raise exception using errcode = 'P0001', message = 'deshacer';
    exception when raise_exception then if sqlerrm <> 'deshacer' then raise; end if;
    end;
    r := r || r2;
    perform set_config('request.jwt.claims', '{}', true);
  end loop;
  insert into public.patrol_points (id, company_id, site_id, post_id, name, code, sort_order, lat, lng)
  values (nuevo, co, s1, garita, 'Nuevo', 'PRUEBASECRETO0006', 9, 14.6, -90.5);
  update public.patrol_points set active = false where id = p1;
  j := pg_temp.ve(mon, s1);
  r := pg_temp.t(r, 'C9 un punto creado después no aparece; uno leído y luego quitado, sí', pg_temp.nombres(pg_temp.ronda(j, vencida) -> 'points') = 'Primero, Segundo, Tercero');
  r := pg_temp.t(r, 'C9 y en los puntos de hoy es al revés', pg_temp.nombres(j -> 'puntos') = 'Segundo, Tercero, Pila, Nuevo');
  begin
    perform pg_temp.lee(g, p3, now() - interval '12 minutes');
    x := pg_temp.ronda(pg_temp.ve(mon, s1), vencida);
    r2 := pg_temp.t('', 'C9 si lo que faltaba llega tarde y sin señal, están los 3 y su alerta sigue abierta',
      x ->> 'status' = 'missed' and pg_temp.punto(x, p3) ->> 'at' is not null and (x ->> 'alert_open')::boolean);
    foreach como in array array['resuelta', 'cerrada'] loop
      update public.alerts set resolved_at = now(), resolved_by = adm, review_pending = false, case_state = case como when 'cerrada' then 'closed' else case_state end
       where id = (select alert_id from public.patrol_rounds where id = vencida);
      r2 := pg_temp.t(r2, 'C9 con su alerta ' || como || ', dice que ya no está abierta',
        (select private.alert_status(a) = como from public.alerts a join public.patrol_rounds pr on pr.alert_id = a.id where pr.id = vencida)
        and not (pg_temp.ronda(pg_temp.ve(mon, s1), vencida) ->> 'alert_open')::boolean);
    end loop;
    raise exception using errcode = 'P0001', message = 'deshacer';
  exception when raise_exception then if sqlerrm <> 'deshacer' then raise; end if;
  end;
  r := r || r2;
  perform set_config('request.jwt.claims', '{}', true);
  begin
    perform pg_temp.lee(g, p3, now() - interval '3 hours');
    -- La base anota las de hora vieja como de hace 2 horas: aquí, media hora después del plazo.
    update public.patrol_rounds set due_at = now() - interval '4 hours', expires_at = now() - interval '150 minutes' where id = vencida;
    r2 := pg_temp.t('', 'C9 con hora vieja, anotada más de 5 minutos después del plazo: dice por qué no contó',
      pg_temp.punto(pg_temp.ronda(pg_temp.ve(mon, s1), vencida), p3) -> 'attempt' ->> 'why' = 'hora_vieja');
    raise exception using errcode = 'P0001', message = 'deshacer';
  exception when raise_exception then if sqlerrm <> 'deshacer' then raise; end if;
  end;
  r := r || r2;
  perform set_config('request.jwt.claims', '{}', true);
  -- Una que se cerró antes de que la base guardara los puntos: el total es el que quedó anotado.
  begin
    update public.patrol_rounds set point_ids = null where id = vencida;
    update public.patrol_points set active = false where id = p3;
    x := pg_temp.ronda(pg_temp.ve(mon, s1), vencida);
    r2 := pg_temp.t('', 'C9 de una cerrada antes de este cambio, el total sigue siendo el que quedó anotado', x ->> 'total' = '3');
    raise exception using errcode = 'P0001', message = 'deshacer';
  exception when raise_exception then if sqlerrm <> 'deshacer' then raise; end if;
  end;
  r := r || r2;
  perform set_config('request.jwt.claims', '{}', true);

  -- ===== C10: cuáles salen =====
  insert into public.patrol_rounds (company_id, site_id, post_id, zoned, guard_id, due_at, expires_at, status) values
    (co, s1, garita, true, g, now() - interval '3 hours', now() - interval '2 hours', 'cancelled') returning id into cancelada;
  insert into public.patrol_rounds (company_id, site_id, post_id, zoned, guard_id, due_at, expires_at, status, closed_at) values
    (co, s1, garita, true, g, now() - interval '25 hours', now() - interval '24 hours', 'missed', now() - interval '24 hours') returning id into vieja;
  insert into public.patrol_rounds (company_id, site_id, post_id, zoned, guard_id, due_at, expires_at, held_at) values
    (co, s1, patio, true, g2, now() - interval '30 hours', now() - interval '29 hours', now() - interval '28 hours') returning id into abierta;
  j := pg_temp.ve(mon, s1);
  r := pg_temp.t(r, 'C10 la cancelada y la de más de 24 horas no salen', pg_temp.ronda(j, cancelada) is null and pg_temp.ronda(j, vieja) is null);
  r := pg_temp.t(r, 'C10 la abierta sí, y dice que espera', (pg_temp.ronda(j, abierta) ->> 'held')::boolean and pg_temp.nombres(pg_temp.ronda(j, abierta) -> 'points') = 'Pila');
  r := pg_temp.t(r, 'C10 van de la más nueva a la más vieja',
    (select array_agg(e ->> 'id' order by k) = array[vencida, hecha, abierta]::text[] from jsonb_array_elements(j -> 'rondas') with ordinality q(e, k)));
  r := pg_temp.t(r, 'C10 de una abierta, el total es el de los puntos que le tocan hoy, no el anotado al crearla', pg_temp.ronda(j, abierta) ->> 'total' = '1');
  insert into public.patrol_rounds (company_id, site_id, post_id, zoned, guard_id, due_at, expires_at, status, closed_at)
  select co, s1, garita, true, g, now() - k * interval '1 hour' - interval '4 hours', now() - k * interval '1 hour' - interval '3 hours', 'missed', now() - k * interval '1 hour' - interval '3 hours'
    from generate_series(1, 14) k;
  j := pg_temp.ve(mon, s1);
  r := pg_temp.t(r, 'C10 nunca más de 12 por puesto, y son las más nuevas',
    (select count(*) from jsonb_array_elements(j -> 'rondas') e where e ->> 'post_id' = garita::text) = 12
    and pg_temp.ronda(j, vencida) is not null and pg_temp.ronda(j, abierta) is not null);

  -- ===== C23: una sola ronda para todo el sitio, y dos guardas =====
  begin
    delete from public.patrol_rounds where site_id = s1;
    r2 := pg_temp.t('', 'C23 dice si las rondas van por puesto', (j ->> 'by_post')::boolean);
    update public.patrol_settings set by_zone = false, enabled_at = now() - interval '5 hours', every_minutes = 240 where site_id = s1;
    perform private.patrol_schedule(s1);
    j := pg_temp.ve(mon, s1);
    x := j -> 'rondas' -> 0;
    r2 := pg_temp.t(r2, 'C23 con una sola ronda por sitio trae los puntos de todos los puestos, y quién la lleva',
      not (j ->> 'by_post')::boolean and jsonb_array_length(j -> 'rondas') = 1 and x -> 'post_id' = 'null' and x -> 'post' = 'null'
      and pg_temp.nombres(x -> 'points') = 'Segundo, Tercero, Pila, Nuevo' and x ->> 'guard_id' = g::text and x ->> 'total' = '4');
    -- Con rondas por puesto, los puntos que no son de ninguno tienen su propia ronda, que tampoco tiene puesto.
    delete from public.patrol_rounds where site_id = s1;
    update public.patrol_settings set by_zone = true where site_id = s1;
    update public.patrol_points set post_id = null where id = p3;
    perform private.patrol_schedule(s1);
    j := pg_temp.ve(mon, s1);
    r2 := pg_temp.t(r2, 'C23 por puesto: cada ronda dice el nombre de su puesto, y la de todo el sitio sale sin puesto y solo con sus puntos',
      (j ->> 'by_post')::boolean and (select string_agg(coalesce(e ->> 'post', 'sin puesto') || ': ' || pg_temp.nombres(e -> 'points'), ' | ' order by e ->> 'post')
         from jsonb_array_elements(j -> 'rondas') e where (e -> 'post' = 'null') = (e -> 'post_id' = 'null')) = 'Garita: Segundo, Nuevo | sin puesto: Tercero');
    raise exception using errcode = 'P0001', message = 'deshacer';
  exception when raise_exception then if sqlerrm <> 'deshacer' then raise; end if;
  end;
  r := r || r2;
  perform set_config('request.jwt.claims', '{}', true);

  -- ===== C11 =====
  j := pg_temp.ve(mon, s1);
  r := pg_temp.t(r, 'C11 encendidas', j ->> 'estado' = 'encendidas');
  update public.patrol_settings set enabled = false where site_id = s1;
  j := pg_temp.ve(mon, s1);
  r := pg_temp.t(r, 'C11 apagadas: lo que ya se hizo sigue saliendo', j ->> 'estado' = 'apagadas' and pg_temp.ronda(j, hecha) is not null);
  update public.company_modules set enabled = false where company_id = co and module = 'rondas';
  r := pg_temp.t(r, 'C11 sin el módulo no sale nada más que eso',
    pg_temp.ve(adm, s1) = '{"estado": "sin_modulo", "by_post": false, "manages": true, "puntos": [], "rondas": [], "lecturas": []}'::jsonb);

  raise exception E'\nINFORME:%', r;
end $$;
