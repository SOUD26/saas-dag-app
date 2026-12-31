-- Llegó y no puede recibir (docs/disenos/llego-y-no-puede-recibir.md, casos C1 a C9 y C12 a C16). Usa las puertas de verdad, con los permisos
-- de cada persona, y un reloj de prueba. Esperado: todo "ok". Cada caso va en su propia transacción. Lo que escribe se queda, y por eso corre
-- en su propia copia de la base, como todas.
begin;
\ir dos_conexiones/comun/reloj.sql
\ir dos_conexiones/comun/estancias.sql
create temp table informe (n serial, renglon text);
create function pg_temp.di(p_caso text, p_bien boolean, p_salio text default '') returns void language sql as $$
  insert into informe (renglon) values (p_caso || case when coalesce(p_bien, false) then ': ok' else ' [' || coalesce(p_salio, 'nulo') || ']: FALLA' end) $$;
create function pg_temp.es(p_caso text, p_salio text, p_espera text) returns void language sql as $$ select pg_temp.di(p_caso, p_salio = p_espera, p_salio) $$;
create function pg_temp.turno(p_quien text, p_puesto text, p_de numeric, p_a numeric) returns uuid language sql as $$
  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at)
  select gen_random_uuid(), sp.company_id, sp.site_id, sp.id, est.i(p_quien), est.hora(p_de), est.hora(p_a) from public.site_posts sp where sp.id = est.i(p_puesto) returning id $$;
create function pg_temp.pide(p_quien text, p_sql text) returns text language plpgsql as $$
declare v text := est.pide(p_quien, p_sql); begin return regexp_replace(coalesce(nullif(v, ''), 'listo'), '^ERROR \S+ ', ''); end $$;
create function pg_temp.toca(p_quien text, p_puesto text) returns text language plpgsql as $$
declare v text := est.pide(p_quien, format('select r_id from public.record_handover(gen_random_uuid(), %L, ''reception'', ''[]'')', est.i(p_puesto)));
begin return case when v like 'ERROR%' then regexp_replace(v, '^ERROR \S+ ', '') else 'entra' end; end $$;
-- El teléfono dice que llegó y no pudo. Devuelve si se avisó. p_toque: a qué hora fue, si no tenía señal. p_lat: 14.6 es el sitio.
create function pg_temp.avisa(p_quien text, p_toque numeric default null, p_lat numeric default 14.6, p_entry jsonb default null, p_id uuid default gen_random_uuid()) returns text language plpgsql as $$
declare v text := est.pide(p_quien, format('select public.guard_no_entry(%L, %L, %L, -90.5, 5, %L, %L, %L)', p_id, est.i('Casa'), p_lat, est.hora(p_toque),
  case when p_toque is not null then jsonb_build_object('age_s', round((est.min() - p_toque) * 60), 'sent', reloj.now()) end, p_entry));
begin return case when v like 'ERROR%' then v else case when (v::jsonb ->> 'ok')::boolean then 'puede recibir' when v::jsonb ->> 'told' is not null then 'avisado' else 'no se avisa' end end; end $$;
-- Lo que lee el guarda debajo del motivo.
create function pg_temp.lee(p_quien text) returns text language plpgsql as $$ begin
  return est.pide(p_quien, format('select public.guard_no_entry(%L, %L, 14.6, -90.5, 5)', gen_random_uuid(), est.i('Casa')))::jsonb ->> 'told'; end $$;
create function pg_temp.avisos() returns bigint language plpgsql as $$ begin return (select count(*) from public.alerts where company_id = est.i('empresa') and kind = 'llego_sin_turno'); end $$;
create function pg_temp.abiertos() returns bigint language plpgsql as $$ begin
  return (select count(*) from public.alerts where company_id = est.i('empresa') and kind = 'llego_sin_turno' and resolved_at is null and case_state <> 'closed'); end $$;
create function pg_temp.dice() returns text language plpgsql as $$ begin
  return (select detail from public.alerts where company_id = est.i('empresa') and kind = 'llego_sin_turno' order by created_at desc limit 1); end $$;
-- A quién le llegó un aviso al teléfono, y de qué clase.
create function pg_temp.enviados(p_llave text) returns text language plpgsql as $$ begin
  return coalesce((select string_agg(p.full_name || ' ' || o.kind, ', ' order by p.full_name) from public.push_outbox o join public.profiles p on p.id = o.user_id
                    where o.company_id = est.i('empresa') and o.dedupe_key like p_llave || ':%'), 'nadie'); end $$;
create function pg_temp.bitacora(p_como text) returns text language plpgsql as $$ begin
  return coalesce((select string_agg(l.body, ' ## ') from public.site_log l where l.company_id = est.i('empresa') and l.body like p_como), 'nada'); end $$;
-- La cobertura vigente cuenta desde esta hora.
create function pg_temp.cubre_desde() returns text language plpgsql as $$ begin
  return (select to_char(e.cover_from at time zone 'America/Guatemala', 'HH24:MI') from public.shift_events e where e.company_id = est.i('empresa') and e.event = 'covered' order by e.happened_at desc limit 1); end $$;
commit;
set request.jwt.claims = '{}';

-- C1 (reglas base 4 y 17)
do $$ begin
  perform est.mundo(false);
  perform pg_temp.es('C1 lejos del sitio no se avisa', pg_temp.avisa('Beto', null, 14.7) || ' ' || pg_temp.avisos(), 'no se avisa 0');
  perform pg_temp.es('C1 llega sin turno: se avisa', pg_temp.avisa('Ana'), 'avisado');
  perform est.va(5);
  perform pg_temp.es('C1 y lee a quién se le avisó', pg_temp.lee('Ana'), 'Ya le avisamos a su supervisor que usted está aquí.');
  perform pg_temp.es('C1 insiste: sigue habiendo uno', pg_temp.avisa('Ana') || ' ' || pg_temp.avisos(), 'avisado 1');
  perform pg_temp.es('C1 le llega solo al supervisor, una vez, como aviso y no como alarma', pg_temp.enviados('no_entry'), 'Sahir aviso');
  perform pg_temp.es('C1 lo que se lee en la lista', pg_temp.dice(), 'Ana llegó a Casa a las 12:00 PM. La app le dijo: «No tiene turnos asignados en Casa. Por favor llame a su supervisor.» '
    || 'Si hay un puesto que pide guarda, asígneselo. Si no, llámelo para decirle qué hacer y cierre este aviso.');
  perform pg_temp.di('C1 el supervisor no puede avisar por un guarda', est.pide('Sahir', format('select public.guard_no_entry(gen_random_uuid(), %L, 14.6, -90.5)', est.i('Casa'))) like 'ERROR 42501%');
end $$;

-- C2 (P9): sin turno cargado, y en el turno de quien falta
do $$ begin
  perform est.mundo(false); perform pg_temp.avisa('Ana'); perform est.va(12); perform est.manda('Ana'); perform est.va(13);
  perform pg_temp.es('C2 lo asignan a los 12 minutos y recibe', pg_temp.toca('Ana', 'Garita'), 'entra');
  perform pg_temp.es('C2 su turno cuenta desde que llegó', (select to_char(s.starts_at at time zone 'America/Guatemala', 'HH24:MI') from public.shifts s where s.guard_id = est.i('Ana')) || ' ' || pg_temp.cubre_desde(), '12:00 12:00');
  perform pg_temp.es('C2 y el aviso termina', pg_temp.abiertos()::text, '0');
  perform est.mundo(); perform est.va(3); perform pg_temp.avisa('Ana'); perform est.va(20); perform est.manda('Ana');
  perform pg_temp.es('C2 cubre el turno de Leo desde que llegó', pg_temp.cubre_desde(), '12:03');
  perform est.mundo(); perform est.va(20); perform est.manda('Eva');
  perform pg_temp.es('C2 quien no esperaba cuenta desde que lo mandan, como hoy', pg_temp.cubre_desde(), '12:20');
  perform est.mundo(false); perform pg_temp.avisa('Ana');
  perform est.pide('Ana', format('select public.guard_no_entry(gen_random_uuid(), %L, 14.6, -90.5, 5)', est.i('Norte')));
  perform pg_temp.es('C2 lo que espera en un sitio no cuenta en otro: nace un aviso en cada uno', pg_temp.abiertos()::text, '2');
end $$;

-- C3 (regla base 14)
do $$ begin
  perform est.mundo(false); delete from public.supervisor_sites where site_id = est.i('Casa'); perform pg_temp.avisa('Ana');
  perform pg_temp.es('C3 sin supervisor ni monitoreo: a la administración', pg_temp.enviados('no_entry'), 'Josselyn aviso');
  perform pg_temp.es('C3 y el guarda lee a quién', pg_temp.lee('Ana'), 'Ya le avisamos a la administración que usted está aquí.');
  perform est.mundo(false); delete from public.supervisor_sites where site_id = est.i('Casa'); perform est.persona('Mario', 'monitoreo'); perform pg_temp.avisa('Ana');
  perform pg_temp.es('C3 sin supervisor: a monitoreo', pg_temp.enviados('no_entry'), 'Mario aviso');
  perform pg_temp.es('C3 y el guarda lee a quién, monitoreo', pg_temp.lee('Ana'), 'Ya le avisamos a monitoreo que usted está aquí.');
  perform est.mundo(false); delete from public.supervisor_sites where site_id = est.i('Casa');
  set local session_replication_role = replica; update public.profiles set active = false where id = est.i('Josselyn'); set local session_replication_role = origin;
  perform pg_temp.avisa('Ana'); perform pg_temp.es('C3 sin nadie a quien avisar: no se dice que se avisó', coalesce(pg_temp.lee('Ana'), 'nada'), 'nada');
end $$;

-- C4 (reglas base 18 y 29)
do $$ declare v text; begin
  perform est.mundo(false); perform pg_temp.avisa('Ana'); select count(*) into v from public.push_outbox where company_id = est.i('empresa');
  for k in 1..36 loop perform est.va(k * 5); perform private.alert_ladder_tick(); end loop;
  perform pg_temp.es('C4 a las 3 horas no subió, no es caso y no volvió a avisar',
    (select a.case_state || ' ' || coalesce(a.case_no::text, 'sin número') || ' ' || a.severity from public.alerts a where a.company_id = est.i('empresa') and a.kind = 'llego_sin_turno')
    || ' ' || ((select count(*) from public.push_outbox where company_id = est.i('empresa')) - v::int), 'open sin número yellow 0');
end $$;

-- C5 y C6
do $$ begin
  perform est.mundo(); perform pg_temp.turno('Juan', 'Garita', 120, 360); perform pg_temp.toca('Leo', 'Garita'); perform est.va(70);
  perform pg_temp.es('C5 solo espera sus 30 minutos: nada', pg_temp.avisa('Juan') || ' ' || pg_temp.avisos(), 'no se avisa 0');
  perform est.mundo(); perform est.manda('Eva'); perform est.va(5); perform est.manda('Juan', true); perform est.va(10); perform pg_temp.toca('Juan', 'Garita');
  perform pg_temp.es('C6 "Ya no vaya" y ocupado: no se avisa', pg_temp.avisa('Eva') || ' ' || pg_temp.avisos(), 'no se avisa 0');
  perform pg_temp.es('C6 y queda en la bitácora', pg_temp.bitacora('Eva llegó%'), 'Eva llegó a Casa a las 12:10 PM. Ya no vaya: Juan ya tiene Garita. Llame a su supervisor para nuevas instrucciones.');
end $$;

-- C7 y C14 (regla base 5)
do $$ declare t uuid; begin
  perform est.mundo(false); t := pg_temp.turno('Ana', 'Garita', 300, 600); perform pg_temp.avisa('Ana');
  perform pg_temp.es('C14 llegó 5 horas antes: el aviso dice de qué turno es y qué se puede', (select (a.shift_id = t)::text || ' ' from public.alerts a where a.company_id = est.i('empresa') and a.kind = 'llego_sin_turno') || pg_temp.dice(),
    'true Ana llegó a Casa a las 12:00 PM. La app le dijo: «Su turno en Garita empieza a las 5:00 PM. Puede recibir desde las 3:00 PM. Si lo necesitan antes, llame a su supervisor.» '
    || 'Si lo necesita ya, toque «Dejarlo entrar ya». Si no, llámelo para decirle a qué hora volver.');
  perform est.persona('Otro', 'supervisor'); perform est.persona('Mario', 'monitoreo');
  insert into public.company_modules (company_id, module, enabled) values (est.i('empresa'), 'monitoreo', true) on conflict (company_id, module) do update set enabled = true;
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (est.i('Otro'), est.i('Norte'), est.i('empresa'));
  perform pg_temp.es('C7 el guarda no se autoriza', pg_temp.pide('Ana', format('select public.shift_early_ok(%L)', t)), 'Usted no puede asignar puestos en este sitio. Llame a la administración.');
  perform pg_temp.es('C7 el supervisor de otro sitio tampoco', pg_temp.pide('Otro', format('select public.shift_early_ok(%L)', t)), 'Usted no puede asignar puestos en este sitio. Llame a la administración.');
  perform pg_temp.es('C7 monitoreo sin permiso tampoco', pg_temp.pide('Mario', format('select public.shift_early_ok(%L)', t)), 'Usted no puede asignar puestos en este sitio. Llame a la administración.');
  perform pg_temp.es('C7 sin el sí no entra', left(pg_temp.toca('Ana', 'Garita'), 26), 'Su turno en Garita empieza');
  perform pg_temp.es('C7 el del sitio sí', pg_temp.pide('Sahir', format('select public.shift_early_ok(%L)', t)), 'Ana ya puede recibir Garita. Le avisamos a su teléfono.');
  perform pg_temp.es('C7 dos veces contesta lo mismo', pg_temp.pide('Josselyn', format('select public.shift_early_ok(%L)', t)), 'Ana ya puede recibir Garita. Le avisamos a su teléfono.');
  perform pg_temp.es('C7 y es un solo sí y un solo aviso a Ana', (select count(*) from public.shift_events e where e.shift_id = t and e.event = 'early_ok') || ' ' || pg_temp.enviados('early_ok'), '1 Ana aviso');
  perform pg_temp.es('C7 lo que lee Ana', (select o.title || '. ' || o.body from public.push_outbox o where o.user_id = est.i('Ana') and o.dedupe_key like 'early_ok:' || t || ':%'),
    'Ya puede recibir su puesto. Sahir lo autorizó a entrar antes de su hora. Abra la app y toque «Recibir Garita».');
  perform est.va(1);
  perform pg_temp.es('C7 y entra 5 horas antes', pg_temp.toca('Ana', 'Garita') || ' ' || pg_temp.abiertos(), 'entra 0');
  perform est.mundo(false); t := pg_temp.turno('Ana', 'Garita', 300, 600);
  perform pg_temp.es('C7 la administración también', pg_temp.pide('Josselyn', format('select public.shift_early_ok(%L)', t)), 'Ana ya puede recibir Garita. Le avisamos a su teléfono.');
  perform est.persona('Mario', 'monitoreo');
  insert into public.company_modules (company_id, module, enabled) values (est.i('empresa'), 'monitoreo', true) on conflict (company_id, module) do update set enabled = true;
  insert into public.user_permissions (user_id, permission, company_id) values (est.i('Mario'), 'puestos.asignar', est.i('empresa'));
  t := pg_temp.turno('Beto', 'Portón', 300, 600);
  perform pg_temp.es('C7 monitoreo con permiso también', pg_temp.pide('Mario', format('select public.shift_early_ok(%L)', t)), 'Beto ya puede recibir Portón. Le avisamos a su teléfono.');
  update public.shifts set guard_id = est.i('Eva') where id = t; perform est.va(2);
  perform pg_temp.es('C7 le dan ese turno a otra: el sí no se hereda', left(pg_temp.toca('Eva', 'Portón'), 26), 'Su turno en Portón empieza');
  perform pg_temp.pide('Sahir', format('select public.shift_early_ok(%L)', t));
  perform pg_temp.es('C7 y con su propio sí, a ella también se le avisa', pg_temp.enviados('early_ok'), 'Ana aviso, Beto aviso, Eva aviso');
  update public.shifts set cancelled = true where id = t;
  perform pg_temp.es('C7 un turno cancelado no', pg_temp.pide('Sahir', format('select public.shift_early_ok(%L)', t)), 'Ese turno ya no existe o ya terminó.');
end $$;

-- C17 (reglas base 1 y 5): el sí de antes de hora es para un puesto vacío
do $$ declare t uuid; c_no constant text := 'Ana todavía no puede recibir Garita: lo tiene Beto. Puede recibir desde las 4:30 PM. Si hace falta antes, Beto tiene que entregar primero; después toque otra vez «Dejarlo entrar ya». No le avisamos nada a Ana.'; begin
  perform est.mundo(false); t := pg_temp.turno('Ana', 'Garita', 300, 600); perform pg_temp.avisa('Ana'); perform est.va(5);
  perform pg_temp.turno('Beto', 'Garita', -60, 300);
  perform pg_temp.es('C17 mientras tanto Beto recibe Garita', pg_temp.toca('Beto', 'Garita'), 'entra');
  perform est.va(10);
  perform pg_temp.es('C17 quien autoriza lee quién lo tiene, desde qué hora y qué hacer', pg_temp.pide('Sahir', format('select public.shift_early_ok(%L)', t)), c_no);
  perform pg_temp.es('C17 no queda autorizada y a Ana no le llega nada', (select count(*) from public.shift_events e where e.shift_id = t and e.event = 'early_ok') || ' ' || pg_temp.enviados('early_ok'), '0 nadie');
  perform est.pide('Beto', format('select r_id from public.record_handover(gen_random_uuid(), %L, ''delivery'', ''[]'')', est.i('Garita'))); perform est.va(11);
  perform pg_temp.es('C17 Beto entrega: ahora sí', pg_temp.pide('Sahir', format('select public.shift_early_ok(%L)', t)), 'Ana ya puede recibir Garita. Le avisamos a su teléfono.');
  perform est.va(12); perform pg_temp.toca('Beto', 'Garita'); perform est.va(13);
  perform pg_temp.es('C17 ya la habían autorizado y Beto volvió a recibir: tampoco se le dice que sí', pg_temp.pide('Josselyn', format('select public.shift_early_ok(%L)', t)), c_no);
  perform pg_temp.es('C17 y a Ana le había llegado un solo aviso', pg_temp.enviados('early_ok'), 'Ana aviso');
  perform est.pide('Beto', format('select r_id from public.record_handover(gen_random_uuid(), %L, ''delivery'', ''[]'')', est.i('Garita'))); perform est.va(14);
  perform pg_temp.es('C17 Beto entrega y Ana entra', pg_temp.toca('Ana', 'Garita'), 'entra');
end $$;

-- C8 (regla base 27)
do $$ begin
  perform est.mundo(); perform pg_temp.turno('Juan', 'Garita', 120, 360); perform pg_temp.toca('Leo', 'Garita');
  perform pg_temp.es('C8 el supervisor no cambia el margen', pg_temp.pide('Sahir', format('select public.set_site_relief_early(%L, 60)', est.i('Casa'))), 'Este margen solo lo cambia la administración.');
  perform pg_temp.es('C8 fuera de 10 a 120 no se guarda', pg_temp.pide('Josselyn', format('select public.set_site_relief_early(%L, 9)', est.i('Casa'))) || ' '
    || pg_temp.pide('Josselyn', format('select public.set_site_relief_early(%L, 121)', est.i('Casa'))), 'El relevo puede recibir desde 10 hasta 120 minutos antes de su hora. El relevo puede recibir desde 10 hasta 120 minutos antes de su hora.');
  perform est.va(70);
  perform pg_temp.es('C8 con 30, a los 50 no', pg_temp.toca('Juan', 'Garita'), 'Leo tiene Garita. Usted puede recibir desde la 1:30 PM.');
  perform pg_temp.es('C8 la administración lo pone en 60', pg_temp.pide('Josselyn', format('select public.set_site_relief_early(%L, 60)', est.i('Casa'))), 'listo');
  perform pg_temp.es('C8 y a los 50 sí', pg_temp.toca('Juan', 'Garita'), 'entra');
  perform pg_temp.di('C8 el cambio queda en la bitácora de la empresa', exists (select 1 from public.audit_log where company_id = est.i('empresa') and action = 'site_relief_early_set' and detail like '%: 30 a 60 minutos'));
end $$;

-- C9 (regla base 33)
do $$ declare v uuid := gen_random_uuid(); begin
  perform est.mundo(false); perform est.va(40);
  perform pg_temp.es('C9 llegó sin señal: el aviso sale al volver, con su hora', pg_temp.avisa('Ana', 5, 14.6, null, v) || ' ' || split_part(pg_temp.dice(), ' La app', 1), 'avisado Ana llegó a Casa a las 12:05 PM.');
  perform pg_temp.es('C9 el mismo envío otra vez no hace otro', pg_temp.avisa('Ana', 5, 14.6, null, v) || ' ' || pg_temp.avisos(), 'avisado 1');
  perform est.mundo(); perform est.va(10); perform pg_temp.toca('Leo', 'Garita');
  perform pg_temp.es('C9 ya recibió: no sale', pg_temp.avisa('Leo', 5) || ' ' || pg_temp.avisos(), 'puede recibir 0');
  perform est.mundo(false); perform est.va(800);
  perform pg_temp.es('C9 entró más de 12 horas después: solo la bitácora', pg_temp.avisa('Ana', 5) || ' ' || pg_temp.avisos() || ' ' || (pg_temp.bitacora('Ana llegó a Casa%') <> 'nada'), 'no se avisa 0 true');
end $$;

-- C12 y C13
do $$ declare a uuid; begin
  perform est.mundo();
  perform pg_temp.es('C12 toca otro puesto y lee cuál es el suyo', pg_temp.toca('Leo', 'Portón'), 'Su turno es en Garita, no en Portón. Si debe estar aquí, llame a su supervisor.');
  perform pg_temp.es('C12 y no nace ningún aviso', pg_temp.avisa('Leo') || ' ' || pg_temp.avisos(), 'puede recibir 0');
  perform est.mundo(); perform pg_temp.turno('Beto', 'Portón', 0, 120); perform pg_temp.toca('Leo', 'Garita'); perform pg_temp.toca('Beto', 'Portón'); perform pg_temp.avisa('Ana');
  perform pg_temp.di('C13 todos los puestos con guarda: si la mandan igual, la base lo rechaza', est.pide('Sahir', format('select public.site_cover_open(%L, %L, %L, ''prueba'', null, %L, false)',
    est.i('Casa'), est.i('Ana'), reloj.now() + interval '2 hours', est.i('Garita'))) like 'ERROR%');
  select x.id into a from public.alerts x where x.company_id = est.i('empresa') and x.kind = 'llego_sin_turno';
  perform pg_temp.es('C13 y el aviso se puede cerrar', pg_temp.pide('Sahir', format('select public.case_close(%L, ''justified'', null, ''Lo llamé y se fue'')', a)) || ' ' || pg_temp.abiertos(), 'listo 0');
end $$;

-- C15
do $$ begin
  perform est.mundo(false); perform pg_temp.avisa('Ana'); perform est.va(719); perform private.no_entry_tick();
  perform pg_temp.es('C15 antes de las 12 horas sigue abierto', pg_temp.abiertos()::text, '1');
  perform est.va(720); perform private.no_entry_tick();
  perform pg_temp.es('C15 a las 12 horas termina solo, con su nota', (select a.case_state || ' ' || a.closed_name || ' ' || a.resolved_note from public.alerts a where a.company_id = est.i('empresa') and a.kind = 'llego_sin_turno'),
    'closed Sistema Pasaron 12 horas y no recibió ningún puesto. Nadie marcó qué se hizo.');
  perform pg_temp.es('C15 corre con los relojes de cada minuto', (select clock from private.clock_steps where step = 'no_entry_tick'), 'reloj-minuto');
  perform est.va(780);
  perform pg_temp.es('C15 vuelve a tocar a las 13: nace otro y solo ese está abierto', pg_temp.avisa('Ana') || ' ' || pg_temp.avisos() || ' ' || pg_temp.abiertos(), 'avisado 2 1');
end $$;

-- C16
do $$ declare q text; begin
  perform est.mundo(false); q := (pg_temp.pide('Josselyn', format('select public.site_entry_qr_new(%L)', est.i('Casa')))::jsonb) ->> 'code';
  perform pg_temp.pide('Josselyn', format('select public.site_entry_qr_new(%L)', est.i('Norte')));
  perform pg_temp.es('C16 con QR y sin escanear no se avisa', pg_temp.avisa('Ana', null, null, '{}'), 'no se avisa');
  perform pg_temp.es('C16 con el de otro sitio tampoco', pg_temp.avisa('Ana', null, null, jsonb_build_object('code', (select x.code from private.site_entry_qr x where x.site_id = est.i('Norte')))) || ' ' || pg_temp.avisos(), 'no se avisa 0');
  perform pg_temp.es('C16 con el de la entrada sí', pg_temp.avisa('Ana', null, null, jsonb_build_object('code', q)) || ' ' || pg_temp.avisos(), 'avisado 1');
end $$;

-- correr_todo.sh solo da por buena una prueba que dice INFORME.
\pset format unaligned
\pset tuples_only on
select 'INFORME:' || E'\n' || string_agg(renglon, E'\n' order by n) from informe;
