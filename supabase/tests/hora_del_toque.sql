-- C91 a C94 y C96 son de docs/disenos/la-hora-de-un-envio-demorado.md.
-- A qué hora pasó algo que llega tarde lo decide una sola función, private.note_hour (docs/disenos/la-hora-del-toque.md): casos C1, C3 a C14,
-- C18, C20 y C22. Lo que no puede cambiar está en hora_del_toque_igual_que_antes.sql; el orden de las listas, en hora_del_toque_listas.sql.
-- Aquí el reloj no avanza (todo pasa en una transacción): las horas se comparan exactas. Se deshace al final. Esperado: todo "ok".
\ir replica/con_telefono.sql
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
\ir dos_conexiones/comun/latido.sql
create function pg_temp.como(u uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
-- Una consulta sí o no. Si la base no conoce lo que se pregunta, contesta "no": así la prueba falla por la regla y no por un error suelto.
create function pg_temp.si(q text) returns boolean language plpgsql as $f$
declare b boolean;
begin
  execute q into b; return b;
exception when undefined_function or undefined_table then return false;
end $f$;
create function pg_temp.n(q text) returns int language plpgsql as $f$
declare v int;
begin
  execute q into v; return v;
exception when undefined_function or undefined_table then return -1;
end $f$;
-- Lo que contesta la dueña, escrito corto: at, decides_at, si es segura y si llegó tarde. Las horas, en minutos hacia atrás.
create function pg_temp.hora(p_said timestamptz, p_clock jsonb default null, p_floor timestamptz default null) returns text language plpgsql as $f$
declare v text;
begin
  execute $q$ select concat_ws(' ', round(extract(epoch from now() - h.at) / 60), round(extract(epoch from now() - h.decides_at) / 60),
    case when h.sure then 'segura' else 'sin_comprobar' end, case when h.late then 'tarde' else 'reciente' end) from private.note_hour($1, $2, $3) h $q$
    into v using p_said, p_clock, p_floor;
  return v;
exception when undefined_function then return null;
end $f$;
-- La hora que se escribe, en segundos hacia atrás, y si es segura.
create function pg_temp.seg(p timestamptz) returns text language sql as $f$ select round(extract(epoch from now() - p))::text $f$;
create function pg_temp.hora_de(p_said timestamptz, p_clock jsonb) returns text language sql as $f$
  select pg_temp.seg(h.at) || case when h.sure and h.at = h.decides_at then ' segura' else ' sin_comprobar' end from private.note_hour(p_said, p_clock) h $f$;
-- Las constancias de una referencia: cuántas, y si dicen esa hora.
create function pg_temp.constancias(p_ref uuid, p_said timestamptz default null) returns int language sql as $f$
  select pg_temp.n(format('select count(*)::int from private.note_receipts where ref_id = %L and arrived_at = now() and (%L::timestamptz is null or said_at = %L)', p_ref, p_said, p_said)) $f$;
create function pg_temp.persona(p_co uuid, p_role public.app_role, p_nombre text) returns uuid language plpgsql as $f$
declare u uuid := gen_random_uuid(); v_cl uuid;
begin
  if p_role = 'client' then insert into public.clients (id, company_id, name) values (gen_random_uuid(), p_co, p_nombre) returning id into v_cl; end if;
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, client_id, full_name, username, email)
  values (u, p_co, p_role, v_cl, p_nombre, case when p_role = 'guard' then 'g' || left(replace(u::text, '-', ''), 12) end, case when p_role <> 'guard' then u || '@prueba.invalid' end);
  return u;
end $f$;
-- Una foto pedida cuyo plazo venció hace p_vence, ya subida, con su alerta abierta.
create function pg_temp.foto(c latido.caso, p_vence interval) returns uuid language plpgsql as $f$
declare pt uuid := gen_random_uuid(); k uuid := gen_random_uuid();
begin
  insert into public.photo_points (id, company_id, site_id, name) values (pt, c.co, c.s, 'Bodega ' || left(pt::text, 4));
  insert into public.photo_tasks (id, company_id, site_id, point_id, kind, status, notify_at, expires_at)
  values (k, c.co, c.s, pt, 'scheduled', 'expired', now() - p_vence - interval '30 minutes', now() - p_vence);
  insert into storage.objects (bucket_id, name) values ('photo_reports', c.co || '/' || c.s || '/' || k || '.jpg');
  insert into public.alerts (company_id, site_id, source, source_id, severity, title, detail, kind)
  values (c.co, c.s, 'photo', k, 'orange', 'Foto no enviada', 'Prueba', 'foto_no_enviada');
  return k;
end $f$;
create function pg_temp.inicia(c latido.caso, p_at timestamptz, p_clock jsonb, p_key uuid default null) returns public.shift_verifications language plpgsql as $f$
declare v public.shift_verifications; k uuid := gen_random_uuid();
begin
  perform pg_temp.como(c.g);
  perform public.record_verification(k, c.s, null, 'shift_start', 'password_fallback', null, null, 14.6, -90.5, null, null, p_at, p_key, 10, null, p_clock);
  execute 'reset role';
  select * into v from public.shift_verifications where client_id = k;
  return v;
end $f$;

do $$
declare
  c latido.caso; h latido.caso; r text := ''; j jsonb; e text; v public.shift_verifications;
  k uuid; k2 uuid; k3 uuid; k4 uuid; k5 uuid; pt uuid; al uuid; otra uuid; adm uuid; cli uuid; sup2 uuid; u uuid; n int; m int;
  h10 constant timestamptz := now() - interval '10 hours'; ano constant timestamptz := now() - interval '1 year'; x latido.caso; q text; x3 record; toque timestamptz;
begin
  -- ── C1: lo de hace 10 horas, solo con la hora del teléfono (así manda el APK de hoy) ──
  c := latido.caso(); adm := pg_temp.persona(c.co, 'company_admin', 'Josselyn'); update public.sites set visitor_control = true where id = c.s;
  insert into public.company_modules (company_id, module, enabled) select c.co, key, true from public.modules where not always_on
    on conflict (company_id, module) do update set enabled = true;
  k := gen_random_uuid(); k2 := gen_random_uuid(); k3 := gen_random_uuid(); k4 := gen_random_uuid();
  pt := pg_temp.foto(c, interval '11 hours');
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, kind)
  values (c.co, c.s, c.g, 'presence', gen_random_uuid(), 'orange', 'Sin señales del guarda', 'Prueba', 'sin_senales') returning id into al;
  insert into public.alert_returns (alert_id, company_id, site_id, guard_id, kind, from_at, to_at, can_ask)
  values (al, c.co, c.s, c.g, 'sin_senales', now() - interval '11 hours', h10, true);
  perform pg_temp.como(c.g);
  perform public.add_log_entry(k, c.s, null, 'novedad', 'La puerta quedó abierta', h10);
  perform public.register_entry(k2, c.s, null, '{"kind":"pedestrian","person_name":"Visita Uno"}', h10);
  perform public.register_exit(k2, h10 + interval '1 hour');
  perform public.submit_incident_report(k3, c.s, null, '{"what":"Se metió un perro"}', h10);
  perform public.photo_submit(pt, 14.6, -90.5, null, h10);
  perform public.guard_return_answer(al, 'sin_cobertura', null, h10);
  perform public.record_location_evidence(k4, 'log', k, c.s, 14.6, -90.5, 10, false, h10);
  execute 'reset role';
  r := pg_temp.t(r, 'C1 novedad: su hora, "sin señal" y constancia con las dos horas',
    (select happened_at = h10 and offline from public.site_log where id = k) and pg_temp.constancias(k, h10) = 1);
  r := pg_temp.t(r, 'C1 ingreso y salida: cada uno su hora y su constancia',
    (select entered_at = h10 and exited_at = h10 + interval '1 hour' and entry_offline and exit_offline from public.access_entries where id = k2) and pg_temp.constancias(k2) = 2);
  r := pg_temp.t(r, 'C1 incidente: su hora, en el informe y en la bitácora', (select happened_at = h10 and offline from public.incident_reports where id = k3)
    and (select happened_at = h10 and offline and pg_temp.constancias(id, h10) = 1 from public.site_log where site_id = c.s and category = 'incidente'));
  r := pg_temp.t(r, 'C1 foto: su hora, en la foto y en la bitácora', (select t.done_at = h10 and t.offline and l.happened_at = h10 and pg_temp.constancias(l.id, h10) = 1
    from public.photo_tasks t join public.site_log l on l.id = t.log_id where t.id = pt));
  r := pg_temp.t(r, 'C1 "¿Qué pasó?" y la ubicación de un registro: su hora', (select guard_answered_at = h10 from public.alert_returns where alert_id = al)
    and (select happened_at = h10 from public.location_evidence where id = k4) and pg_temp.constancias(al) = 1 and pg_temp.constancias(k4) = 1);
  -- La salida nunca antes que su ingreso.
  k5 := gen_random_uuid();
  perform pg_temp.como(c.g);
  perform public.register_entry(k5, c.s, null, '{"kind":"pedestrian","person_name":"Visita Dos"}', now() - interval '1 hour');
  perform public.register_exit(k5, now() - interval '5 hours');
  execute 'reset role';
  r := pg_temp.t(r, 'C1 una salida no queda antes que su ingreso', (select exited_at = entered_at and entered_at = now() - interval '1 hour' from public.access_entries where id = k5));

  -- ── C13: el mismo envío dos veces ──
  perform pg_temp.como(c.g);
  perform public.add_log_entry(k, c.s, null, 'novedad', 'La puerta quedó abierta', h10);
  execute 'reset role';
  n := pg_temp.constancias(k);
  perform set_config('request.jwt.claims', json_build_object('sub', c.g, 'role', 'authenticated')::text, true);
  begin
    execute 'select private.note_take(''log'', $1, $2, $3)' using k, c.s, h10; execute 'select private.note_take(''log'', $1, $2, $3)' using k, c.s, h10;
  exception when undefined_function then n := -1; end;
  r := pg_temp.t(r, 'C13 el mismo envío otra vez: una sola constancia', n = 1 and pg_temp.constancias(k) = 1);

  -- El mismo envío entra comprobado, se pierde la respuesta y el teléfono lo repite horas después, cuando su hora ya no se puede comprobar.
  k3 := gen_random_uuid(); k4 := gen_random_uuid(); pt := gen_random_uuid();
  insert into public.patrol_points (id, company_id, site_id, name, code) values (pt, c.co, c.s, 'Portón', 'HORADELTOQUE' || upper(left(replace(pt::text, '-', ''), 6)));
  perform pg_temp.como(c.g);
  foreach n in array array[1, 5] loop
    perform public.record_location_evidence(k3, 'log', k, c.s, 14.6, -90.5, 10, false, now() - make_interval(hours => n));
    j := public.patrol_scan(k4, 'HORADELTOQUE' || upper(left(replace(pt::text, '-', ''), 6)), 14.6, -90.5, now() - make_interval(hours => n));
  end loop;
  execute 'reset role';
  r := pg_temp.t(r, 'C13 ubicación repetida horas después: ninguna constancia', (select happened_at = now() - interval '1 hour' from public.location_evidence where id = k3) and pg_temp.constancias(k3) = 0);
  r := pg_temp.t(r, 'C13 punto de ronda repetido horas después: ninguna constancia', j ->> 'status' = 'duplicate' and (select not time_review from public.patrol_scans where id = k4) and pg_temp.constancias(k4) = 0);
  foreach q in array array['demora', 'no_puedo', 'llegue'] loop
    x := latido.caso(); h := latido.va_en_camino(x); k3 := gen_random_uuid(); e := '';
    foreach n in array array[0, 5] loop
      perform pg_temp.como(h.g);
      begin
        case q when 'demora' then perform public.cover_delay(k3, x.sh, now() + interval '25 minutes', 'Tráfico', now() - make_interval(hours => n));
          when 'no_puedo' then perform public.cover_cant_arrive(x.sh, 'averia', null, now() - make_interval(hours => n));
          else perform public.shift_cover_arrive(x.sh, 14.6, -90.5, 10, false, h.tk, jsonb_build_object('id', k3, 'at', now() - make_interval(hours => n))); end case;
        e := e || 'entra ';
      exception when others then e := e || sqlerrm; end;
      execute 'reset role';
    end loop;
    r := pg_temp.t(r, 'C13 ' || q || ' repetido horas después: ninguna constancia (' || e || ')', e like 'entra %' and pg_temp.constancias(x.sh) = 0);
  end loop;
  r := pg_temp.t(r, 'C13 ... la llegada queda con su hora, y la duda es solo del escaneo que se sumó después',
    (select happened_at = now() from public.shift_events where shift_id = x.sh and event = 'cover_arrived') and pg_temp.constancias(k3) = (select count(*) from private.site_entry_scans where id = k3 and clock_bad));
  -- Un "Llegué" que no se acepta (lejos) no deja constancia: no hay hecho.
  x := latido.caso(); h := latido.va_en_camino(x);
  perform pg_temp.como(h.g);
  j := public.shift_cover_arrive(x.sh, 14.7, -90.5, 10, false, h.tk, jsonb_build_object('id', gen_random_uuid(), 'at', now() - interval '5 hours'));
  execute 'reset role';
  r := pg_temp.t(r, 'C13 un "Llegué" que no se acepta: ninguna constancia', j ->> 'ok' = 'false' and pg_temp.constancias(x.sh) = 0);

  -- ── C14: quién ve las dos horas ──
  otra := gen_random_uuid(); insert into public.companies (id, name) values (otra, 'Otra Empresa');
  u := pg_temp.persona(otra, 'company_admin', 'Admin ajeno'); sup2 := pg_temp.persona(c.co, 'supervisor', 'Supervisor de otro sitio');
  cli := pg_temp.persona(c.co, 'client', 'Cliente');
  q := format('select count(*)::int from public.note_doubts(array[%L, %L]::uuid[]) where said_at = %L and arrived_at = now()', k, gen_random_uuid(), h10);
  e := '';
  foreach al in array array[c.sup, adm, c.g, cli, u, sup2] loop
    perform pg_temp.como(al); n := pg_temp.n(q); execute 'reset role'; e := e || n;
  end loop;
  r := pg_temp.t(r, 'C14 las dos horas: el supervisor del sitio y administración sí; guarda, cliente, otra empresa y otro supervisor no (' || e || ')', e = '110000');
  perform pg_temp.como(c.sup);
  begin perform 1 from private.note_receipts; e := 'entra'; exception when insufficient_privilege then e := 'no'; when undefined_table then e := 'no existe'; end;
  execute 'reset role';
  r := pg_temp.t(r, 'C14 y nadie lee la tabla directo (' || e || ')', e = 'no');

  -- ── C3: turnos con el contador del teléfono, a las 20 y a las 30 horas ──
  foreach n in array array[20, 30] loop
    c := latido.caso(); delete from public.post_handovers where site_id = c.s;
    set local session_replication_role = replica; update public.shifts set starts_at = now() - make_interval(hours => n), ends_at = now() - make_interval(hours => n - 12) where id = c.sh; set local session_replication_role = origin;
    v := pg_temp.inicia(c, now() - make_interval(hours => n), jsonb_build_object('age_s', n * 3600));
    r := pg_temp.t(r, 'C3 inicio de hace ' || n || ' h con contador: su hora', (select happened_at = now() - make_interval(hours => n) from public.shift_events where event = 'arrival' and source_id = v.id)
      and not exists (select 1 from public.shift_events where event = 'clock_flag' and site_id = c.s));
    k := gen_random_uuid(); k2 := gen_random_uuid();
    insert into public.site_posts (id, company_id, site_id, name) values (k2, c.co, c.s, 'Portón');
    -- Le tocaba Garita media hora y Portón desde ahí.
    set local session_replication_role = replica;
    update public.shifts set ends_at = starts_at + interval '30 minutes' where id = c.sh;
    insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values (c.co, c.s, k2, c.g, now() - make_interval(hours => n, mins => -30), now() - make_interval(hours => n - 12));
    set local session_replication_role = origin;
    perform pg_temp.como(c.g);
    perform public.record_handover(p_client_id => k, p_post_id => c.po, p_kind => 'reception', p_items => '[]', p_happened_at => now() - make_interval(hours => n), p_clock => jsonb_build_object('age_s', n * 3600));
    perform public.rotate_post(gen_random_uuid(), c.po, '[]', k2, '[]', true, null, 14.6, -90.5, now() - make_interval(hours => n, mins => -30), jsonb_build_object('age_s', n * 3600 - 1800));
    execute 'reset role';
    r := pg_temp.t(r, 'C3 recibir y cambiar de puesto hace ' || n || ' h con contador: su hora', (select happened_at = now() - make_interval(hours => n) from public.post_handovers where client_id = k)
      and (select happened_at = now() - make_interval(hours => n, mins => -30) from public.post_handovers where post_id = k2 and kind = 'reception')
      and (select happened_at = now() - make_interval(hours => n, mins => -30) from public.site_log where site_id = c.s and category = 'relevo' and body like '%cambió de puesto%'));
    -- Cubrir: lo mandaron hace n horas y media, y llegó hace n.
    c := latido.caso(); h := latido.va_en_camino(c);
    set local session_replication_role = replica; update public.shifts set starts_at = now() - make_interval(hours => least(n + 1, 15)) where id = c.sh; set local session_replication_role = origin;
    update public.shift_events set happened_at = now() - make_interval(hours => n, mins => 30), cover_from = now() - make_interval(hours => n, mins => 30) where shift_id = c.sh and event = 'covered';
    perform pg_temp.como(h.g);
    j := public.shift_cover_arrive(c.sh, 14.6, -90.5, 10, false, h.tk, jsonb_build_object('id', gen_random_uuid(), 'at', now() - make_interval(hours => n)), jsonb_build_object('age_s', n * 3600));
    execute 'reset role';
    r := pg_temp.t(r, 'C3 "Llegué" de hace ' || n || ' h con contador: su hora (' || coalesce(j ->> 'message', 'ok') || ')',
      (select happened_at = now() - make_interval(hours => n) from public.shift_events where shift_id = c.sh and event = 'cover_arrived'));
  end loop;

  -- ── C4, C5, C6, C18 y C20: la tabla de la dueña ──
  r := pg_temp.t(r, 'C4 reloj 3 h adelantado al tocar: con el contador vale la real', pg_temp.hora(now() + interval '2 hours 50 minutes', '{"age_s":600}') = '10 10 segura tarde');
  r := pg_temp.t(r, 'C5 reinició y hay último contacto antes del toque: segura', pg_temp.hora(h10, jsonb_build_object('sent', now(), 'good_at', h10 - interval '1 hour')) = '600 600 segura tarde');
  r := pg_temp.t(r, 'C5 ... con el contacto después del toque: no se pudo comprobar', pg_temp.hora(h10, jsonb_build_object('good_at', h10 + interval '1 hour')) = '600 0 sin_comprobar tarde');
  r := pg_temp.t(r, 'C5 ... sin contacto y de más de 2 h: decide la de entrada', pg_temp.hora(now() - interval '3 hours', jsonb_build_object('sent', now())) = '180 0 sin_comprobar tarde');
  r := pg_temp.t(r, 'C5 ... sin contacto y de menos de 2 h: segura', pg_temp.hora(now() - interval '110 minutes') = '110 110 segura tarde' and pg_temp.hora(now() - interval '4 minutes') = '4 4 segura reciente');
  r := pg_temp.t(r, 'C6 "Llegué" después de que lo mandaron: segura; antes: sin comprobar', pg_temp.hora(now() - interval '5 hours', null, now() - interval '6 hours') = '300 300 segura tarde'
    and pg_temp.hora(now() - interval '5 hours', null, now() - interval '4 hours') = '300 0 sin_comprobar tarde');
  r := pg_temp.t(r, 'C18 sin comprobar: 47 h vale la dicha; 49 h y un año, la de entrada', pg_temp.hora(now() - interval '47 hours') = '2820 0 sin_comprobar tarde'
    and pg_temp.hora(now() - interval '49 hours') = '0 0 sin_comprobar tarde' and pg_temp.hora(ano) = '0 0 sin_comprobar tarde');
  r := pg_temp.t(r, 'C18 comprobada con el contador, de 60 h: la suya', pg_temp.hora(now() - interval '60 hours', '{"age_s":216000}') = '3600 3600 segura tarde');
  r := pg_temp.t(r, 'C20 3 minutos adelantado: vale ahora y nada que revisar', pg_temp.hora(now() + interval '3 minutes') = '0 0 segura reciente');
  r := pg_temp.t(r, 'C20 3 h adelantado, con la hora que marcaba al enviar: corregida y segura', pg_temp.hora(now() + interval '170 minutes', jsonb_build_object('sent', now() + interval '3 hours')) = '10 10 segura tarde');
  r := pg_temp.t(r, 'C20 3 h adelantado, sin ella: ahora, sin comprobar', pg_temp.hora(now() + interval '3 hours') = '0 0 sin_comprobar reciente');
  c := latido.caso(); k := gen_random_uuid(); k2 := gen_random_uuid(); k3 := gen_random_uuid(); k4 := gen_random_uuid();
  perform pg_temp.como(c.g);
  perform public.add_log_entry(k, c.s, null, 'novedad', 'Un año atrás', ano);
  perform public.add_log_entry(k2, c.s, null, 'novedad', 'Tres minutos adelantado', now() + interval '3 minutes');
  perform public.add_log_entry(k3, c.s, null, 'novedad', 'Tres horas adelantado', now() + interval '3 hours');
  perform public.add_log_entry(k4, c.s, null, 'novedad', 'Hace una hora', now() - interval '1 hour');
  execute 'reset role';
  r := pg_temp.t(r, 'C18 la novedad de un teléfono con la fecha un año atrás: hora de entrada, y la constancia guarda la dicha',
    (select happened_at = now() and offline from public.site_log where id = k) and pg_temp.constancias(k, ano) = 1);
  r := pg_temp.t(r, 'C20 en la bitácora: 3 minutos, sin constancia; 3 horas, con ella; y lo de hace una hora, sin ella',
    (select bool_and(happened_at = now()) from public.site_log where id in (k2, k3)) and pg_temp.constancias(k2) = 0 and pg_temp.constancias(k3) = 1 and pg_temp.constancias(k4) = 0);

  -- ── C5 en el turno: "Hora por revisar" ──
  c := latido.caso(); delete from public.post_handovers where site_id = c.s;
  set local session_replication_role = replica; update public.shifts set starts_at = now() - interval '4 hours' where id = c.sh; set local session_replication_role = origin;
  v := pg_temp.inicia(c, now() - interval '3 hours', jsonb_build_object('sent', now()));
  r := pg_temp.t(r, 'C5 inicio sin comprobar: la hora de entrada, una marca "Hora por revisar" y su constancia',
    (select happened_at = now() from public.shift_events where event = 'arrival' and source_id = v.id)
    and (select count(*) = 1 from public.shift_events where event = 'clock_flag' and site_id = c.s) and pg_temp.constancias(v.client_id, now() - interval '3 hours') = 1);

  -- ── C6 en el puesto por cubrir ──
  foreach n in array array[40, 10] loop  -- lo mandaron hace 20 minutos
    c := latido.caso(); h := latido.va_en_camino(c);
    perform pg_temp.como(h.g);
    perform public.shift_cover_arrive(c.sh, 14.6, -90.5, 10, false, h.tk, jsonb_build_object('id', gen_random_uuid(), 'at', now() - make_interval(mins => n)));
    execute 'reset role';
    r := pg_temp.t(r, 'C6 dice que llegó ' || case n when 40 then 'antes de que lo mandaran: vale la de entrada' else 'después: vale la suya' end,
      (select happened_at = case n when 40 then now() else now() - interval '10 minutes' end from public.shift_events where shift_id = c.sh and event = 'cover_arrived')
      and pg_temp.constancias(c.sh) = case when n = 40 then 1 else 0 end);
  end loop;

  -- ── C7: un punto de ronda de hace 3 horas ──
  c := latido.caso(); k := gen_random_uuid(); k2 := gen_random_uuid(); pt := gen_random_uuid();
  insert into public.company_modules (company_id, module, enabled) select c.co, key, true from public.modules where not always_on
    on conflict (company_id, module) do update set enabled = true;
  insert into public.patrol_points (id, company_id, site_id, name, code) values (pt, c.co, c.s, 'Portón', 'HORADELTOQUE' || upper(left(replace(pt::text, '-', ''), 6)));
  insert into public.patrol_rounds (id, company_id, site_id, due_at, expires_at, status, closed_at) values (k2, c.co, c.s, now() - interval '3 hours 10 minutes', now() - interval '2 hours 40 minutes', 'missed', now());
  insert into public.alerts (company_id, site_id, source, source_id, severity, title, detail, kind) values (c.co, c.s, 'round', k2, 'orange', 'Ronda no hecha', 'Prueba', 'ronda_no_hecha');
  perform pg_temp.como(c.g);
  j := public.patrol_scan(k, 'HORADELTOQUE' || upper(left(replace(pt::text, '-', ''), 6)), 14.6, -90.5, now() - interval '3 hours', null, 10, false);
  execute 'reset role';
  r := pg_temp.t(r, 'C7 punto de hace 3 h: se guarda, no se une a la ronda y queda por revisar', (select time_review and offline and round_id is null and attempt_round_id is null from public.patrol_scans where id = k) and j ->> 'review' = 'true');
  r := pg_temp.t(r, 'C7 ... con su hora y su constancia', (select scanned_at = now() - interval '3 hours' from public.patrol_scans where id = k) and pg_temp.constancias(k) = 1);
  r := pg_temp.t(r, 'C7 ... la alerta de la ronda sigue abierta y la del punto dice qué hora marcaba', (select resolved_at is null and reviewed_at is null from public.alerts where source_id = k2)
    and (select detail like '%hora del teléfono: ' || private.hora(c.co, now() - interval '3 hours') || ', sin comprobar%' from public.alerts where source_id = k and kind = 'ronda_hora_por_revisar'));

  -- ── C8: la foto y su alerta ──
  k := pg_temp.foto(c, interval '100 minutes'); k2 := pg_temp.foto(c, interval '30 minutes');
  perform pg_temp.como(c.g);
  perform public.photo_submit(k, 14.6, -90.5, null, now() - interval '5 hours');
  perform public.photo_submit(k2, 14.6, -90.5, null, now() - interval '40 minutes');
  execute 'reset role';
  r := pg_temp.t(r, 'C8 foto con hora sin comprobar: queda, y su alerta sigue abierta', (select status = 'done' and done_at = now() - interval '5 hours' from public.photo_tasks where id = k)
    and (select reviewed_at is null from public.alerts where source = 'photo' and source_id = k));
  r := pg_temp.t(r, 'C8 comprobada y a tiempo: la cierra', (select reviewed_at is not null from public.alerts where source = 'photo' and source_id = k2));

  -- ── C9 y C10: el latido ──
  c := latido.caso(); k := gen_random_uuid();
  j := latido.late(c, k, now() - interval '1 day');
  r := pg_temp.t(r, 'C9 teléfono con la fecha un día atrasada: su latido cuenta ahora', j ->> 'stored' = 'true' and (select happened_at > now() - interval '3 hours' from public.guard_beats where id = k)
    and (select last_beat_at = now() from public.guard_presence where guard_id = c.g));
  perform private.presence_check(c.g);
  r := pg_temp.t(r, 'C9 ... y no suena "Sin señales"', not exists (select 1 from public.alerts where site_id = c.s and kind = 'sin_senales'));
  foreach n in array array[10, 1440, 1] loop  -- minutos de atraso: viejo, fecha mala, y uno bueno
    c := latido.caso(); h := latido.va_en_camino(c);
    j := latido.late(h, gen_random_uuid(), now() - make_interval(mins => n));
    r := pg_temp.t(r, 'C10 guarda en camino, latido de hace ' || n || ' min junto al puesto: ' || case when n = 1 then 'llegó' else 'no marca la llegada' end,
      exists (select 1 from public.shift_events where shift_id = c.sh and event = 'cover_arrived') = (n = 1));
    c := latido.caso(); delete from public.post_handovers where site_id = c.s;
    insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail, kind)
    values (c.co, c.s, c.po, c.g, 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'prueba', 'puesto_sin_guarda');
    perform pg_temp.como(c.sup); perform public.shift_cover(c.sh, null, null, 'Voy yo', now() + interval '10 minutes'); execute 'reset role';
    update public.shift_events set happened_at = now() - interval '20 minutes', cover_from = now() - interval '20 minutes' where shift_id = c.sh and event = 'covered';
    perform pg_temp.como(c.sup); perform public.guard_beat(gen_random_uuid(), now() - make_interval(mins => n), 14.6, -90.5, 10); execute 'reset role';
    r := pg_temp.t(r, 'C10 supervisor que va a cubrir, latido de hace ' || n || ' min: ' || case when n = 1 then 'llegó' else 'no marca la llegada' end,
      exists (select 1 from public.shift_events where shift_id = c.sh and event = 'cover_arrived') = (n = 1));
  end loop;

  -- ── C11: atrasar el reloj no libra del teléfono registrado ──
  e := '';
  foreach j in array array['null'::jsonb, jsonb_build_object('sent', now()), '{"age_s":10800}'::jsonb] loop
    c := latido.caso(); delete from public.post_handovers where site_id = c.s;
    set local session_replication_role = replica; update public.shifts set starts_at = now() - interval '4 hours' where id = c.sh; set local session_replication_role = origin;
    update public.sites set phones_policy = 'registered_only' where id = c.s;
    begin v := pg_temp.inicia(c, now() - interval '3 hours', nullif(j, 'null'), gen_random_uuid()); e := e || 'entra '; exception when others then e := e || case when sqlerrm like '%no registrado%' then 'exige ' else sqlerrm end; end;
    execute 'reset role';
  end loop;
  r := pg_temp.t(r, 'C11 hora sin comprobar: se exige el teléfono registrado; comprobada con el contador, no (' || e || ')', e = 'exige exige entra ');

  -- ── C12: el pánico ──
  c := latido.caso(); h := latido.caso(); k := gen_random_uuid(); k2 := gen_random_uuid(); k3 := gen_random_uuid();
  perform pg_temp.como(c.g); perform public.trigger_panic(k, c.s, c.po, 14.6, -90.5, h10); execute 'reset role';
  perform pg_temp.como(h.g); perform public.trigger_panic(k2, h.s, h.po, 14.6, -90.5, ano); execute 'reset role';
  r := pg_temp.t(r, 'C12 pánico de hace 10 h y de un teléfono con la fecha un año atrás: cada uno dice su hora', (select happened_at = h10 and offline and late_reason = 'atraso' from public.panic_events where id = k)
    and (select happened_at = ano and offline from public.panic_events where id = k2));
  r := pg_temp.t(r, 'C12 ... los dos suenan como uno de ahora y no dejan constancia', (select count(*) = 2 from public.alerts where source = 'panic' and source_id in (k, k2) and severity = 'red' and resolved_at is null)
    and greatest(pg_temp.constancias(k), 0) + greatest(pg_temp.constancias(k2), 0) = 0);
  insert into public.audit_log (company_id, actor, action, target_user, at) values (c.co, null, 'user_deactivated', c.g, now() - interval '11 hours'), (c.co, null, 'user_activated', c.g, now() - interval '9 hours');
  perform pg_temp.como(c.g);
  begin perform public.trigger_panic(k3, c.s, c.po, 14.6, -90.5, h10); e := 'entra'; exception when others then e := sqlerrm; end;
  execute 'reset role';
  r := pg_temp.t(r, 'C12 ... y el de cuando la cuenta estaba de baja no entra (' || e || ')', e like '%cuenta estaba desactivada%');
  perform private.panic_sms_note(k, c.g, 1, 1, h10, 0, 0, 0, 1);
  r := pg_temp.t(r, 'C12 ... y el SMS dice a qué hora salió', (select sms_at = h10 from public.panic_events where id = k));

  -- ── C22: las posiciones de un SOS en ruta ──
  k := gen_random_uuid(); k2 := gen_random_uuid(); c := latido.caso(); h := latido.caso();
  perform pg_temp.como(c.sup); perform public.panic_route(k, 14.61, -90.5, 10, now() + interval '20 minutes', now()); execute 'reset role';
  perform pg_temp.como(h.sup); perform public.panic_route(k2, 14.61, -90.5, 10, ano, now()); execute 'reset role';
  r := pg_temp.t(r, 'C22 la posición del futuro vale ahora; la de hace un año no se muestra como de ahora', (select pos_at = now() from public.panic_events where id = k) and (select pos_at = ano from public.panic_events where id = k2));
  j := private.panic_position_set(k, 14.62, -90.5, 10, now() - interval '5 minutes');
  r := pg_temp.t(r, 'C22 una vieja no pisa a la nueva', j ->> 'stored' = 'false' and (select pos_lat = 14.61 from public.panic_events where id = k));
  j := private.panic_position_set(k2, 14.63, -90.5, 10, now() + interval '1 hour');
  r := pg_temp.t(r, 'C22 y una adelantada entra con la hora de ahora', j ->> 'stored' = 'true' and (select pos_at = now() and pos_lat = 14.63 from public.panic_events where id = k2));

  -- ── C91 a C96: el envío que tarda (docs/disenos/la-hora-de-un-envio-demorado.md) ──
  -- Cada caso arma lo que manda un teléfono: cuándo tocó de verdad, cuánto esperó para enviar, cuánto tardó el viaje y cuánto está corrido su reloj.
  for x3 in select * from (values
      ('C91 la nota del Redmi: sale en el acto y entra a los 61 s', 0, 61, 0, true), ('C91 ... igual si entra a los 20 minutos', 0, 1200, 0, true),
      ('C92 lo mismo sin contador', 0, 61, 0, false), ('C92 ... a los 20 minutos', 0, 1200, 0, false),
      ('C93 reloj 3 h adelantado, espera 10 min y el envío tarda 5', 600, 300, 10800, true), ('C93 ... sin contador', 600, 300, 10800, false),
      ('C93 reloj 3 h atrasado', 600, 300, -10800, true), ('C93 ... sin contador', 600, 300, -10800, false),
      ('C93 reloj 2 min atrasado', 600, 300, -120, true), ('C93 ... sin contador', 600, 300, -120, false)) q(nombre, espera, viaje, corrido, contador) loop
    toque := now() - make_interval(secs => x3.espera + x3.viaje);
    e := pg_temp.hora_de(toque + make_interval(secs => x3.corrido), jsonb_strip_nulls(jsonb_build_object('sent', now() - make_interval(secs => x3.viaje) + make_interval(secs => x3.corrido),
      'server', now() - make_interval(secs => x3.viaje), 'age_s', case when x3.contador then x3.espera end, 'good_at', toque - interval '3 minutes')));
    r := pg_temp.t(r, x3.nombre || ' (' || coalesce(e, 'nada') || ')', e = pg_temp.seg(toque) || ' segura');
  end loop;
  e := '';
  foreach q in array array['1 minute', '1 year'] loop
    e := e || pg_temp.hora_de(now() - interval '10 minutes', jsonb_build_object('sent', now(), 'server', now() + q::interval, 'age_s', 600)) || ', '
           || pg_temp.hora_de(now() - interval '10 minutes', jsonb_build_object('sent', now(), 'server', now() + q::interval, 'good_at', now() - interval '20 minutes')) || ', ';
  end loop;
  r := pg_temp.t(r, 'C94 una hora del servidor más tarde que la llegada vale como la llegada (' || e || ')', e = repeat('600 segura, ', 4));
  c := latido.caso(); k := gen_random_uuid(); toque := now() - interval '61 seconds';
  j := jsonb_build_object('sent', toque, 'server', toque, 'age_s', 0, 'good_at', toque - interval '3 minutes');
  perform pg_temp.como(c.g);
  e := public.note_send(k, 'log', jsonb_build_object('p_id', k, 'p_site_id', c.s, 'p_post_id', c.po, 'p_category', 'novedad', 'p_body', 'Escrita sin internet'), toque, j) ->> 'answer';
  execute 'reset role';
  r := pg_temp.t(r, 'C96 una novedad que tarda 61 s entra por la puerta con su hora (' || e || ')', e = 'aplicada' and (select happened_at = toque from public.site_log where id = k));
  perform pg_temp.como(c.g);
  e := public.note_send(k, 'log', jsonb_build_object('p_id', k, 'p_site_id', c.s, 'p_post_id', c.po, 'p_category', 'novedad', 'p_body', 'Escrita sin internet'), toque,
    jsonb_build_object('sent', now(), 'server', now(), 'age_s', 61)) ->> 'answer';
  execute 'reset role';
  r := pg_temp.t(r, 'C96 ... y repetida no cambia ni se duplica (' || e || ')', e = 'aplicada' and (select count(*) = 1 and bool_and(happened_at = toque) from public.site_log where id = k)
    and pg_temp.constancias(k) = 0);

  raise exception E'\nINFORME la hora del toque:%', r;
end $$;
