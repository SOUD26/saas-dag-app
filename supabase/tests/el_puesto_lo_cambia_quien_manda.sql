-- El puesto lo cambia quien manda (docs/disenos/el-puesto-lo-cambia-quien-manda.md, casos C1 a C17 y C22 a C35). Usa las puertas de verdad, con
-- los permisos de cada persona, y un reloj de prueba. Esperado: todo "ok". Cada caso va en su propia transacción: en una sola, dos toques
-- seguidos quedarían con la misma hora. Lo que escribe se queda, y por eso corre en su propia copia de la base, como todas.
begin;
\ir dos_conexiones/comun/reloj.sql
\ir dos_conexiones/comun/estancias.sql
create temp table informe (n serial, renglon text);
create function pg_temp.di(p_caso text, p_bien boolean, p_salio text default '') returns void language sql as $$
  insert into informe (renglon) values (p_caso || case when coalesce(p_bien, false) then ': ok' else ' [' || coalesce(p_salio, 'nulo') || ']: FALLA' end) $$;
create function pg_temp.es(p_caso text, p_salio text, p_espera text) returns void language sql as $$ select pg_temp.di(p_caso, p_salio = p_espera, p_salio) $$;
-- Una hora, en minutos desde el mediodía de la prueba.
create function pg_temp.m(t timestamptz) returns text language sql stable as $$ select coalesce(to_char(extract(epoch from t - est.hora(0)) / 60, 'FM999990'), '-') $$;
create function pg_temp.turno(p_quien text, p_puesto text, p_de numeric, p_a numeric) returns uuid language sql as $$
  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at)
  select gen_random_uuid(), sp.company_id, sp.site_id, sp.id, est.i(p_quien), est.hora(p_de), est.hora(p_a) from public.site_posts sp where sp.id = est.i(p_puesto) returning id $$;
-- Los teléfonos de quienes tienen puesto reportan, y corren los relojes. Minuto a minuto, como de verdad.
create function pg_temp.pasa(p_hasta int, p_callan text[] default '{}') returns void language plpgsql as $$
begin
  for v in ceil(est.min())::int..p_hasta loop
    perform est.va(v);
    insert into public.guard_presence (guard_id, site_id, company_id, last_beat_at, happened_at, inside_site)
    select distinct on (s.guard_id) s.guard_id, s.site_id, s.company_id, reloj.now(), reloj.now(), true from public.post_stays s join public.profiles p on p.id = s.guard_id and p.role = 'guard'
     where s.ended_at is null and s.company_id = est.i('empresa') and p.full_name <> all (p_callan) order by s.guard_id, s.since desc
    on conflict (guard_id) do update set site_id = excluded.site_id, last_beat_at = excluded.last_beat_at, happened_at = excluded.happened_at, inside_site = true, outside_since = null;
    perform private.presence_tick(); perform private.shift_rules_tick(); perform private.relief_tick(); perform private.start_tick();
    perform private.shift_end_tick(); perform private.cover_arrival_tick(); perform private.alert_ladder_tick();
  end loop;
end $$;
-- La orden. Sin error, solo dice qué hizo.
create function pg_temp.mueve(p_quien text, p_turno uuid, p_puesto text, p_si boolean default false) returns text language sql as $$
  select case when r like '{%' then r::jsonb ->> 'text' else r end from est.pide(p_quien, format('select public.post_move(%L, %L, %L)', p_turno, est.i(p_puesto), p_si)) r $$;
create function pg_temp.turnos() returns text language sql stable as $$
  select string_agg(format('%s %s %s-%s', p.full_name, sp.name, pg_temp.m(s.starts_at), pg_temp.m(s.ends_at)), ', ' order by s.starts_at, p.full_name)
    from public.shifts s join public.profiles p on p.id = s.guard_id join public.site_posts sp on sp.id = s.post_id where s.company_id = est.i('empresa') and not s.cancelled $$;
create function pg_temp.lista() returns text language sql stable as $$
  select string_agg(format('%s %s-%s %s', p.full_name, pg_temp.m(l.starts_at), pg_temp.m(l.ends_at), l.status) || case when l.late_minutes > 0 then ' tarde ' || l.late_minutes else '' end
                    || case when l.double_shift then ' doble' else '' end || case when l.moved then ' cambió' else '' end, ', ' order by l.starts_at, p.full_name, l.ends_at)
    from public.shift_log l join public.profiles p on p.id = l.guard_id where l.company_id = est.i('empresa') $$;
-- Las alertas de Casa, sin la que inventa est.manda para poder mandar a alguien.
create function pg_temp.alertas(p_puesto text default null, p_abiertas boolean default true) returns text language sql stable as $$
  select coalesce(string_agg(a.title || case when p_puesto is null then ' (' || coalesce(sp.name, 'sitio') || ')' else '' end, ', ' order by a.title, sp.name), 'ninguna')
    from public.alerts a left join public.site_posts sp on sp.id = a.post_id
   where a.site_id = est.i('Casa') and a.detail is distinct from 'prueba' and a.kind <> 'puesto_sin_turno' and (p_puesto is null or a.post_id = est.i(p_puesto)) and (not p_abiertas or a.case_state <> 'closed') $$;
create function pg_temp.avisos(p_quien text) returns text language sql stable as $$
  select coalesce(string_agg(o.title || ' / ' || o.body, ' ## ' order by o.created_at, o.id), 'nada') from public.push_outbox o where o.user_id = est.i(p_quien) and o.title like 'Su puesto%' $$;
-- Quien cubre un turno ajeno, por la puerta de verdad.
create function pg_temp.cubre(p_turno uuid, p_quien text) returns text language sql as $$
  select est.pide('Sahir', format('select public.shift_cover(%L, %L, null, %L, null, false)', p_turno, est.i(p_quien), 'prueba')) $$;
create function pg_temp.manda(p_puesto text, p_quien text, p_eta numeric default null) returns text language sql as $$
  select est.pide('Sahir', format('select public.site_cover_open(%L, %L, %L, %L, %L, %L)', est.i('Casa'), est.i(p_quien), est.hora(300), 'prueba', est.hora(p_eta), est.i(p_puesto))) $$;
-- El turno que hoy tiene una persona en un puesto.
create function pg_temp.de(p_quien text, p_puesto text) returns uuid language sql stable as $$
  select s.id from public.shifts s where s.guard_id = est.i(p_quien) and s.post_id = est.i(p_puesto) and not s.cancelled order by s.starts_at desc limit 1 $$;
create function pg_temp.tarjeta(p_quien text) returns text language sql as $$
  select coalesce((r::jsonb ->> 'from_name') || ' a ' || (r::jsonb ->> 'to_name'), 'sin tarjeta') from est.pide(p_quien, 'select (public.guard_context() -> ''move_to'')::text') r $$;
-- Lo que la pantalla lee del turno de Leo para ofrecer "Pasarlo a otro puesto": de qué puesto es y si quien mira puede.
create function pg_temp.ofrece(p_quien text) returns text language sql as $$
  select coalesce(est.pide(p_quien, format('select (select sp.name from public.site_posts sp where sp.id::text = d.v ->> ''post_id'') || case when (d.v ->> ''can_move'')::boolean then '', puede'' else '', no puede'' end || case when d.v ->> ''id'' = %L then '''' else '', otro turno'' end
    from jsonb_array_elements(public.supervisor_overview()) s cross join jsonb_array_elements(s.value -> ''on_duty'') o cross join lateral (select o.value -> ''duty'' -> ''shift'') d(v) where o.value ->> ''name'' = ''Leo''', est.i('turno'))), 'no lo ve') $$;
-- Un mundo donde Leo trabaja en Garita de 0 a 600.
create function pg_temp.dia(p_recibe boolean default true) returns void language plpgsql as $$
begin perform est.mundo(); update public.shifts set ends_at = est.hora(600) where id = est.i('turno'); if p_recibe then perform est.recibe('Leo', 'Garita'); end if; end $$;
commit;
set request.jwt.claims = '{}';  -- entre un caso y otro no hay nadie adentro

-- C1 y C2 (reglas base 1, 3, 11, 17 y 22): Portón vacío y sin turno.
do $$
declare v text; n int;
begin
  perform pg_temp.dia(); perform est.va(195); perform pg_temp.pasa(200);
  perform pg_temp.es('C1 antes de la orden no hay nada abierto en Casa, aunque Portón lleve horas sin turno', pg_temp.alertas(), 'ninguna');
  perform pg_temp.es('C1 (regla base 3) el supervisor pasa a Leo a Portón', pg_temp.mueve('Sahir', est.i('turno'), 'Portón'), 'Sahir pasó a Leo de Garita a Portón');
  perform pg_temp.es('C1 y Leo sigue en Garita hasta que se cambia', est.abiertas(), 'Leo tiene Garita');
  perform pg_temp.es('C1 al guarda le llega el aviso', pg_temp.avisos('Leo'), 'Su puesto ahora es Portón / Sahir lo pasó de Garita a Portón. Abra la app y toque «Cambiar a Portón».');
  perform pg_temp.es('C20 su teléfono recibe un solo destino', pg_temp.tarjeta('Leo'), 'Garita a Portón');
  perform pg_temp.pasa(204);
  perform pg_temp.es('C2 (regla base 17) a los 4 minutos no suena nada', pg_temp.alertas(), 'ninguna');
  perform pg_temp.pasa(206);
  perform pg_temp.es('C2 (regla base 17) a los 5 suena Portón, y solo Portón', pg_temp.alertas(), 'Puesto sin guarda (Portón)');
  select a.detail || ' / ' || (select full_name from public.profiles where id = a.guard_id) into v from public.alerts a where a.post_id = est.i('Portón') and a.kind = 'puesto_sin_guarda';
  perform pg_temp.es('C2 y dice que tiene que pasarse, a nombre de Leo', v, 'Portón: Leo tiene que pasarse a este puesto desde las 3:20 PM y todavía no lo recibe. / Leo');
  perform est.rota('Leo', 'Garita', 'Portón'); perform pg_temp.pasa(207);
  perform pg_temp.es('C2 al recibirlo se cierra sola', pg_temp.alertas('Portón'), 'ninguna');
  perform pg_temp.es('C1 después tiene Portón', est.abiertas(), 'Leo tiene Portón');
  perform pg_temp.es('C20 y ya no le sale la tarjeta', pg_temp.tarjeta('Leo'), 'sin tarjeta');
  perform pg_temp.pasa(213);
  select a.detail into v from public.alerts a where a.post_id = est.i('Garita') and a.kind = 'puesto_sin_guarda';
  perform pg_temp.es('C31 (regla base 17) Garita suena a los 5 minutos de quedar sola y dice por qué salió', v, 'Garita: Leo salió porque lo cambiaron de puesto: se entregó a las 3:26 PM y nadie lo ha recibido.');
  perform pg_temp.es('C1 su turno queda en dos partes', pg_temp.turnos(), 'Leo Garita 0-200, Leo Portón 200-600');
  perform pg_temp.es('C1 y en la lista es un solo renglón, sin atraso', pg_temp.lista(), 'Leo 0-600 a_tiempo cambió');
  select format('%s, %s, %s', s ->> 'diff_min', s ->> 'block_days', pg_temp.m((s ->> 'starts_at')::timestamptz)) into v from (select private.guard_duty(est.i('Casa'), est.i('Leo'), est.hora(206)) -> 'shift' as s) x;
  perform pg_temp.es('C1 en su ficha llegó puntual a las 12:00, y es un turno, no dos', v, '0, 1, 0');
  select count(*) into n from public.site_log l where l.company_id = est.i('empresa') and l.body = 'Sahir pasó a Leo de Garita a Portón';
  select n + count(*) into n from public.audit_log l where l.company_id = est.i('empresa') and l.action = 'post_moved' and l.target_user = est.i('Leo') and l.actor = est.i('Sahir');
  perform pg_temp.es('C1 queda en la bitácora y en el historial', n::text, '2');
end $$;

-- C3: Portón fue de Juan y ya terminó.
do $$
declare t uuid;
begin
  perform est.mundo(false); t := pg_temp.turno('Leo', 'Garita', 0, 600); perform pg_temp.turno('Juan', 'Portón', 0, 120); perform est.recibe('Leo', 'Garita'); perform est.recibe('Juan', 'Portón');
  perform est.va(119); perform est.entrega('Juan', 'Portón'); perform est.va(195); perform pg_temp.pasa(200);
  perform pg_temp.es('C3 (regla base 1) el turno terminado de Juan no estorba', pg_temp.mueve('Sahir', t, 'Portón'), 'Sahir pasó a Leo de Garita a Portón');
  perform pg_temp.es('C3 lo de antes sigue diciendo Garita', pg_temp.turnos(), 'Juan Portón 0-120, Leo Garita 0-200, Leo Portón 200-600');
end $$;

-- C4 y C5: dos que se cruzan.
do $$
declare w text;
begin
  perform pg_temp.dia(); perform pg_temp.turno('Juan', 'Portón', 0, 300); perform est.recibe('Juan', 'Portón'); perform pg_temp.pasa(30); w := pg_temp.turnos();
  perform pg_temp.es('C4 el puesto es de otro: pregunta', pg_temp.mueve('Sahir', est.i('turno'), 'Portón'), 'ERROR PM001 Portón es de Juan a esa hora. ¿Los intercambia?');
  perform pg_temp.es('C4 y sin el sí no cambia nada', pg_temp.turnos() || pg_temp.avisos('Leo'), w || 'nada');
  perform pg_temp.es('C4 con el sí cambian los dos', pg_temp.mueve('Sahir', est.i('turno'), 'Portón', true), 'Sahir intercambió a Leo (Garita) y Juan (Portón)');
  perform pg_temp.es('C4 y a los dos les llega el aviso', pg_temp.avisos('Leo') || ' ## ' || pg_temp.avisos('Juan'), 'Su puesto ahora es Portón / Sahir lo pasó de Garita a Portón. Abra la app y toque «Cambiar a Portón».'
    || ' ## Su puesto ahora es Garita / Sahir lo pasó de Portón a Garita. Abra la app y toque «Cambiar a Garita».');
  perform est.va(32); perform est.rota('Leo', 'Garita', 'Portón'); perform est.va(33); perform est.recibe('Juan', 'Garita'); perform pg_temp.pasa(50);
  perform pg_temp.es('C4 se cruzan y no nace ninguna alerta', pg_temp.alertas(null, false), 'ninguna');
  perform pg_temp.es('C4 cada uno en su puesto', est.abiertas(), 'Juan tiene Garita | Leo tiene Portón');
  perform pg_temp.dia(); perform pg_temp.turno('Juan', 'Portón', 0, 300); perform est.recibe('Juan', 'Portón'); perform pg_temp.pasa(5);
  perform pg_temp.es('C5 si nadie los cambió, Leo no se pasa solo y Juan sigue en Portón', est.pide('Leo', format('select public.rotate_post(gen_random_uuid(), %L, ''[]'', %L, ''[]'')', est.i('Garita'), est.i('Portón'))) || ' ' || est.abiertas(),
    'ERROR 42501 Su turno es en Garita, no en Portón. Si debe estar aquí, llame a su supervisor. Juan tiene Portón | Leo tiene Garita');
end $$;

-- C6 (reglas base 5 y 36): el dueño de Portón no ha llegado.
do $$
declare t uuid; v text;
begin
  perform pg_temp.dia(); perform pg_temp.turno('Juan', 'Portón', 0, 300); perform pg_temp.pasa(20);
  perform pg_temp.es('C6 pregunta, y avisa que Garita queda sola', pg_temp.mueve('Sahir', est.i('turno'), 'Portón'), 'ERROR PM001 Portón es de Juan, que todavía no llega. ¿Los intercambia? A Juan le tocaría Garita, que queda sin guarda hasta que llegue.');
  perform pg_temp.mueve('Sahir', est.i('turno'), 'Portón', true);
  insert into public.alerts (id, company_id, site_id, post_id, source, source_id, severity, title, detail, kind)
  values (gen_random_uuid(), est.i('empresa'), est.i('Casa'), est.i('Garita'), 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'prueba', 'puesto_sin_guarda') returning id into t;
  select pg_temp.m((d ->> 'starts_at')::timestamptz) into v from jsonb_array_elements(est.pide('Sahir', format('select public.alert_contacts(%L)', t))::jsonb -> 'due') d where d ->> 'name' = 'Juan';
  delete from public.alerts where id = t;
  perform pg_temp.es('C6 en la alerta, a Juan le tocaba a las 12:00 y no a la hora del cambio', v, '0');
  perform est.va(23); perform est.rota('Leo', 'Garita', 'Portón'); perform pg_temp.pasa(27);
  perform pg_temp.es('C6 (regla base 17) a los 4 minutos de salir Leo, Garita no suena', pg_temp.alertas('Garita', false), 'ninguna');
  perform pg_temp.pasa(29); perform pg_temp.es('C6 (regla base 17) a los 5 sí', pg_temp.alertas('Garita'), 'Puesto sin guarda');
  perform pg_temp.pasa(40); perform est.recibe('Juan', 'Garita'); perform pg_temp.pasa(42);
  perform pg_temp.es('C6 (regla base 1) llega Juan: los dos con puesto', est.abiertas(), 'Juan tiene Garita | Leo tiene Portón');
  perform pg_temp.es('C6 (regla base 36) y su atraso se cuenta una vez, desde su hora', pg_temp.lista(), 'Juan 0-300 tarde tarde 40 cambió, Leo 0-600 a_tiempo cambió');
end $$;

-- C7 (regla base 6): ya había salido "No ha iniciado su turno". Con cambio de puesto y sin él: una sola alerta por él, y la falta queda igual.
do $$
declare j uuid; v text; w text; m int; n int;
begin
  v := null;
  for m in 0..1 loop
    perform pg_temp.dia(); j := pg_temp.turno('Juan', 'Portón', 0, 300); perform pg_temp.pasa(15);
    if m = 1 then perform pg_temp.mueve('Sahir', est.i('turno'), 'Portón', true); perform est.rota('Leo', 'Garita', 'Portón'); end if;
    perform pg_temp.pasa(60);
    select count(*) into n from public.alerts a where a.site_id = est.i('Casa') and a.guard_id = est.i('Juan') and a.source = 'late_start';
    select n + count(*) into n from public.alert_merged g join public.alerts a on a.id = g.case_alert where a.site_id = est.i('Casa') and g.title = 'El guarda no ha iniciado su turno';
    perform est.pide('Josselyn', format('select public.close_shift_absence(%L, ''fault'', ''No llegó'')', case when m = 0 then j else pg_temp.de('Juan', 'Garita') end));
    w := n || ' / ' || (select string_agg(l.status || ' ' || pg_temp.m(l.starts_at), ', ') from public.shift_log l where l.guard_id = est.i('Juan'));
    if m = 0 then v := w; end if;
  end loop;
  perform pg_temp.di('C7 (regla base 6) una sola alerta de "no ha iniciado" y la misma falta, con cambio y sin él', v = w and w like '1 / %', 'sin cambio ' || v || '; con cambio ' || w);
end $$;

-- C8 (regla base 1): turno de 7 días.
do $$
declare t uuid; v text;
begin
  perform est.mundo(false); t := pg_temp.turno('Leo', 'Garita', 0, 10080); perform pg_temp.turno('Beto', 'Portón', -1440, 1440); perform pg_temp.turno('Eva', 'Portón', 1440, 2800);
  perform est.recibe('Leo', 'Garita'); perform est.va(3999); delete from public.alerts where site_id = est.i('Casa'); perform pg_temp.pasa(4000); delete from public.alerts where site_id = est.i('Casa');
  perform pg_temp.es('C8 al tercer día lo cambian', pg_temp.mueve('Sahir', t, 'Portón'), 'Sahir pasó a Leo de Garita a Portón'); perform est.va(4002); perform est.rota('Leo', 'Garita', 'Portón'); perform pg_temp.pasa(4004);
  perform pg_temp.es('C8 lo ya trabajado sigue diciendo Garita', pg_temp.turnos(), 'Beto Portón -1440-1440, Leo Garita 0-4000, Eva Portón 1440-2800, Leo Portón 4000-10080');
  perform pg_temp.es('C8 nada suena por el cambio', pg_temp.alertas(), 'ninguna');
  select string_agg(format('%s-%s %s', pg_temp.m(l.starts_at), pg_temp.m(l.ends_at), l.status), ', ') into v from public.shift_log l where l.guard_id = est.i('Leo');
  perform pg_temp.es('C8 y en la lista sigue siendo un turno de 7 días', v, '0-10080 a_tiempo');
end $$;

-- C9: dos cambios seguidos.
do $$
begin
  perform pg_temp.dia(); perform pg_temp.pasa(20); perform pg_temp.mueve('Sahir', est.i('turno'), 'Portón'); perform est.va(30);
  perform pg_temp.es('C9 a los 10 minutos lo devuelven', pg_temp.mueve('Josselyn', pg_temp.de('Leo', 'Portón'), 'Garita'), 'Josselyn pasó a Leo de Portón a Garita');
  perform pg_temp.es('C9 tres partes', pg_temp.turnos(), 'Leo Garita 0-20, Leo Portón 20-30, Leo Garita 30-600');
  perform pg_temp.es('C9 y un solo turno', pg_temp.lista(), 'Leo 0-600 a_tiempo cambió');
  perform pg_temp.es('C9 como nunca salió de Garita, no le sale tarjeta', pg_temp.tarjeta('Leo'), 'sin tarjeta');
end $$;

-- C10 (regla base 26): turno que no ha empezado.
do $$
declare t uuid;
begin
  perform pg_temp.dia(); t := pg_temp.turno('Ana', 'Garita', 700, 1000);
  perform pg_temp.es('C10 cambia entero', pg_temp.mueve('Josselyn', t, 'Portón'), 'Josselyn pasó a Ana de Garita a Portón');
  perform pg_temp.es('C10 sin partirse', pg_temp.turnos(), 'Leo Garita 0-600, Ana Portón 700-1000');
  perform pg_temp.es('C10 y el aviso dice desde cuándo', pg_temp.avisos('Ana'), 'Su puesto ahora es Portón / Josselyn lo pasó de Garita a Portón desde las 11:40 PM.');
  perform pg_temp.turno('Beto', 'Garita', 800, 1100);
  perform pg_temp.es('C10 si choca más adelante, se rechaza y dice cuáles revisar', pg_temp.mueve('Josselyn', t, 'Garita'), 'ERROR 22023 No se puede: en ese rato uno de los dos puestos ya tiene el turno de otro guarda. Revise los turnos de Portón y Garita.');
  -- Recibió antes de su hora y lo cambian: el turno pasa entero, y su teléfono igual le muestra a dónde ir.
  perform pg_temp.dia(false); perform est.va(-20); perform est.recibe('Leo', 'Garita'); perform est.va(-10); perform pg_temp.mueve('Sahir', est.i('turno'), 'Portón');
  perform pg_temp.es('C10 recibió antes de su hora y lo cambian: le sale la tarjeta', pg_temp.tarjeta('Leo') || ', ' || pg_temp.turnos(), 'Garita a Portón, Leo Portón 0-600');
end $$;

-- C10: un intercambio que empieza más tarde no corre la hora de otro cambio de ahora.
do $$
declare t uuid;
begin
  perform pg_temp.dia(); t := pg_temp.turno('Ana', 'Garita', 700, 1000); perform pg_temp.turno('Juan', 'Portón', 650, 1000); perform pg_temp.pasa(20);
  perform pg_temp.es('C10 dos turnos que no han empezado se intercambian desde la hora del que se mueve', pg_temp.mueve('Josselyn', t, 'Portón', true), 'Josselyn intercambió a Ana (Garita) y Juan (Portón)');
  perform est.va(30); perform pg_temp.mueve('Sahir', est.i('turno'), 'Portón');
  perform pg_temp.es('C10 y el cambio de ahora empieza ahora', pg_temp.turnos(), 'Leo Garita 0-30, Leo Portón 30-600, Juan Portón 650-700, Ana Portón 700-1000, Juan Garita 700-1000');
end $$;

-- C11 y C16 (regla base 1): dos turnos no se enciman.
do $$
declare v text; w text;
begin
  perform est.mundo(); perform pg_temp.turno('Juan', 'Portón', 0, 300); perform pg_temp.turno('Ana', 'Garita', 120, 400); perform est.recibe('Leo', 'Garita'); perform est.recibe('Juan', 'Portón'); perform est.va(5); w := pg_temp.turnos();
  perform pg_temp.es('C11 el intercambio que choca con el turno siguiente se rechaza', pg_temp.mueve('Sahir', est.i('turno'), 'Portón', true), 'ERROR 22023 No se puede: en ese rato uno de los dos puestos ya tiene el turno de otro guarda. Revise los turnos de Garita y Portón.');
  perform pg_temp.es('C11 y ninguno de los dos cambió', pg_temp.turnos(), w);
  begin perform pg_temp.turno('Beto', 'Garita', 60, 200); v := 'entró'; exception when others then v := sqlstate; end;
  perform pg_temp.di('C16 encimar dos turnos en el mismo puesto sigue sin entrar', v <> 'entró', v);
  begin perform pg_temp.turno('Beto', 'Portón', 400, 420); v := 'entró'; exception when others then v := sqlerrm; end;
  perform pg_temp.di('C16 un turno nuevo de 20 minutos, tampoco', v like 'Un turno dura de 1 hora%', v);
end $$;

-- C12 y C25 (regla base 28): quien vino a cubrir.
do $$
declare t uuid; v text;
begin
  perform est.mundo(false); perform est.manda('Eva'); perform est.va(5); perform est.llega('Eva'); perform est.recibe('Eva', 'Garita'); perform pg_temp.pasa(40); t := pg_temp.de('Eva', 'Garita');
  perform pg_temp.es('C12 Eva vino a cubrir Garita y la pasan a Portón', pg_temp.mueve('Sahir', t, 'Portón'), 'Sahir pasó a Eva de Garita a Portón');
  perform est.va(42); perform est.rota('Eva', 'Garita', 'Portón'); perform pg_temp.pasa(44);
  select string_agg(sp.name || case when s.is_cover then ' cobertura' else ' suyo' end, ', ' order by s.starts_at) into v from public.shifts s join public.site_posts sp on sp.id = s.post_id where s.guard_id = est.i('Eva');
  perform pg_temp.es('C12 su cobertura termina ahí y Portón es suyo', v || ' / ' || est.abiertas(), 'Garita cobertura, Portón suyo / Eva tiene Portón');
  perform pg_temp.dia(); perform pg_temp.turno('Juan', 'Portón', -60, 15); perform pg_temp.pasa(40); perform pg_temp.manda('Portón', 'Eva', 55); t := pg_temp.de('Eva', 'Portón');
  perform pg_temp.es('C25 Eva viene con cobertura propia y va en camino: no', pg_temp.mueve('Sahir', t, 'Garita', true), 'ERROR 22023 Eva todavía va en camino a Portón. Se puede cambiar cuando llegue.');
  perform est.va(50); perform est.llega('Eva', null, t); perform est.recibe('Eva', 'Portón'); perform pg_temp.pasa(52);
  perform pg_temp.es('C25 ya en el puesto, se intercambia como cualquiera', pg_temp.mueve('Sahir', est.i('turno'), 'Portón', true), 'Sahir intercambió a Leo (Garita) y Eva (Portón)');
end $$;

-- C14 (R16): turno doble y después cambio.
do $$
declare t uuid;
begin
  perform est.mundo(); perform est.recibe('Leo', 'Garita'); t := pg_temp.turno('Leo', 'Garita', 120, 600); perform pg_temp.pasa(125);
  perform est.ya('Leo', 'select public.record_verification(gen_random_uuid(), est.i(''Casa''), null, ''shift_start'', ''password_fallback'', null, null, 14.6, -90.5, null, null, reloj.now())');
  perform est.va(195); perform pg_temp.pasa(200); perform pg_temp.mueve('Sahir', t, 'Portón'); perform est.va(202); perform est.rota('Leo', 'Garita', 'Portón'); perform pg_temp.pasa(204);
  perform pg_temp.es('C14 (R16) el segundo turno sigue contando como doble y sin atraso', pg_temp.lista(), 'Leo 0-120 a_tiempo, Leo 120-600 a_tiempo doble cambió');
end $$;

-- C15 (regla base 3): quién puede.
do $$
declare j uuid; t uuid; v text; w text;
begin
  perform pg_temp.dia(); w := 'ERROR 42501 Usted no puede cambiar puestos en este sitio. Pídaselo al supervisor del sitio o a la administración.';
  perform pg_temp.es('C15 el guarda no puede', pg_temp.mueve('Leo', est.i('turno'), 'Portón'), w);
  perform est.persona('Otro', 'supervisor'); perform pg_temp.es('C15 un supervisor de otro sitio, tampoco', pg_temp.mueve('Otro', est.i('turno'), 'Portón'), w);
  perform est.persona('Mónica', 'monitoreo'); insert into public.company_modules (company_id, module, enabled) values (est.i('empresa'), 'monitoreo', true) on conflict (company_id, module) do update set enabled = true;
  perform pg_temp.es('C15 la pantalla le ofrece moverlo al supervisor del sitio', pg_temp.ofrece('Sahir'), 'Garita, puede');
  perform pg_temp.es('C15 monitoreo sin permiso, tampoco', pg_temp.mueve('Mónica', est.i('turno'), 'Portón'), w);
  insert into public.user_permissions (user_id, company_id, permission) values (est.i('Mónica'), est.i('empresa'), 'puestos.asignar');
  perform pg_temp.es('C15 monitoreo con permiso, sí', pg_temp.mueve('Mónica', est.i('turno'), 'Portón'), 'Mónica pasó a Leo de Garita a Portón');
  t := pg_temp.de('Leo', 'Portón'); j := gen_random_uuid(); insert into public.companies (id, name) values (j, 'Otra'); v := est.i('empresa')::text; update est.quien set id = j where k = 'empresa'; perform est.persona('Otra admin', 'company_admin');
  perform pg_temp.es('C15 la administración de otra empresa, no', pg_temp.mueve('Otra admin', t, 'Garita'), w); update est.quien set id = v::uuid where k = 'empresa';
  perform pg_temp.es('C15 la administración, sí', pg_temp.mueve('Josselyn', t, 'Garita'), 'Josselyn pasó a Leo de Portón a Garita');
  perform pg_temp.es('C15 a un puesto de otro sitio, no', pg_temp.mueve('Sahir', pg_temp.de('Leo', 'Garita'), 'Bodega'), 'ERROR 22023 Ese puesto no es de este sitio o está apagado. Escoja uno de la lista.');
  perform pg_temp.es('C15 al que ya tiene, no', pg_temp.mueve('Sahir', pg_temp.de('Leo', 'Garita'), 'Garita'), 'ERROR 22023 Leo ya está asignado a Garita.');
  perform est.va(601); perform pg_temp.es('C15 un turno terminado, no', pg_temp.mueve('Sahir', pg_temp.de('Leo', 'Garita'), 'Portón'), 'ERROR 22023 El turno de Leo ya terminó. Cárguele uno nuevo.');
  select string_agg(p.proname || ' ' || r.rol, ', ') into v from pg_proc p cross join unnest(array['anon', 'authenticated', 'service_role']) r (rol)
   where p.pronamespace = 'private'::regnamespace and p.proname in ('can_assign_post', 'shifts_to_post', 'moved_from_post', 'cover_now', 'shift_move_block') and has_function_privilege(r.rol, p.oid, 'execute');
  perform pg_temp.di('C15 nadie de afuera llama directo a las que deciden', v is null and not has_function_privilege('anon', 'public.post_move(uuid,uuid,boolean,text)', 'execute'), v);
end $$;
do $$
declare t uuid; v text;
begin
  perform pg_temp.dia(); perform est.persona('Otro', 'supervisor'); perform est.va(200); perform pg_temp.mueve('Sahir', est.i('turno'), 'Portón'); t := pg_temp.de('Leo', 'Portón');
  select string_agg(q.n || ' ' || est.pide(q.n, format('select cardinality(private.shift_parts(%L))::text', t)), ', ' order by q.o) into v
    from unnest(array['Leo', 'Sahir', 'Josselyn', 'Otro', 'Juan']) with ordinality q (n, o);
  perform pg_temp.es('C15 las dos partes las lee quien ya ve ese turno; otro guarda y el supervisor de otro sitio, solo el número que ya tenían', v, 'Leo 2, Sahir 2, Josselyn 2, Otro 1, Juan 1');
end $$;

-- C17 y C30: tocar un turno partido.
do $$
declare t uuid; w text;
begin
  perform pg_temp.dia(); perform est.va(195); perform pg_temp.pasa(200); perform pg_temp.mueve('Sahir', est.i('turno'), 'Portón'); t := pg_temp.de('Leo', 'Portón');
  w := 'ERROR 22023 Esa parte del turno ya se trabajó y no se cambia. Cambie o cancele lo que falta.';
  perform pg_temp.es('C17 la parte ya trabajada no se cancela', est.pide('Josselyn', format('update public.shifts set cancelled = true where id = %L returning id', est.i('turno'))), w);
  perform pg_temp.es('C17 ni se alarga', est.pide('Josselyn', format('update public.shifts set ends_at = %L where id = %L returning id', est.hora(300), est.i('turno'))), w);
  w := 'ERROR 22023 Este turno ya cambió de puesto a media jornada: aquí solo se cambia la hora de salida, o se cancela lo que falta.';
  perform pg_temp.es('C17 de lo que falta no se cambia la entrada', est.pide('Josselyn', format('update public.shifts set starts_at = %L where id = %L returning id', est.hora(210), t)), w);
  perform pg_temp.es('C17 ni el guarda', est.pide('Josselyn', format('update public.shifts set guard_id = %L where id = %L returning id', est.i('Eva'), t)), w);
  perform pg_temp.es('C17 la hora de salida, sí', est.pide('Josselyn', format('update public.shifts set ends_at = %L where id = %L returning id', est.hora(500), t)), t::text);
  perform pg_temp.es('C17 y el renglón dice la hora nueva', pg_temp.lista(), 'Leo 0-500 a_tiempo cambió');
  perform est.pide('Josselyn', format('update public.shifts set cancelled = true where id = %L returning id', t));
  perform pg_temp.es('C17 cancelar lo que falta deja un solo renglón, hasta esa hora', pg_temp.lista(), 'Leo 0-200 a_tiempo');
  perform pg_temp.dia(); perform pg_temp.turno('Juan', 'Portón', 0, 600); perform pg_temp.pasa(20); perform pg_temp.mueve('Sahir', est.i('turno'), 'Portón', true);
  perform est.pide('Josselyn', format('update public.shifts set cancelled = true where id = %L returning id', pg_temp.de('Juan', 'Garita')));
  perform pg_temp.es('C30 (regla base 36) Juan nunca llegó y cancelan lo que falta: cancelado, no una falta de 20 minutos', pg_temp.lista(), 'Juan 0-20 cancelado, Leo 0-600 a_tiempo cambió');
end $$;

-- C22 y C23 (regla base 28): a Leo lo cubre Eva.
do $$
declare v text; w text;
begin
  perform pg_temp.dia(false); perform pg_temp.pasa(20); perform est.manda('Eva'); w := pg_temp.lista(); v := pg_temp.alertas(null, false);
  perform pg_temp.es('C22 Eva va en camino: a Leo no se le cambia', pg_temp.mueve('Sahir', est.i('turno'), 'Portón'), 'ERROR 22023 Eva va en camino a cubrir a Leo en Garita. Se puede cambiar cuando Leo reciba el puesto.');
  perform pg_temp.es('C22 y la lista y las alertas quedan iguales', pg_temp.lista() || pg_temp.alertas(null, false), w || v);
  perform est.va(30); perform est.llega('Eva');
  perform pg_temp.es('C22 llegó y no ha firmado: tampoco', pg_temp.mueve('Sahir', est.i('turno'), 'Portón'), 'ERROR 22023 A Leo lo está cubriendo Eva en Garita. Se puede cambiar cuando Leo reciba el puesto.');
  perform est.recibe('Eva', 'Garita'); perform pg_temp.pasa(60);
  perform pg_temp.es('C22 ya con el puesto: tampoco', pg_temp.mueve('Sahir', est.i('turno'), 'Portón'), 'ERROR 22023 A Leo lo está cubriendo Eva en Garita. Se puede cambiar cuando Leo reciba el puesto.');
  perform pg_temp.es('C22 Eva sigue en Garita', est.abiertas(), 'Eva tiene Garita');
  perform est.va(70); perform est.entrega('Eva', 'Garita'); perform est.recibe('Leo', 'Garita');
  perform pg_temp.es('C23 Leo llega, Eva le entrega y él recibe: en ese momento ya se puede', pg_temp.mueve('Sahir', est.i('turno'), 'Portón'), 'Sahir pasó a Leo de Garita a Portón');
end $$;

-- C24 y C28: Portón es de Juan y lo cubre Eva.
do $$
declare j uuid;
begin
  perform pg_temp.dia(); j := pg_temp.turno('Juan', 'Portón', 0, 600); perform pg_temp.pasa(20); perform pg_temp.cubre(j, 'Eva');
  perform pg_temp.es('C24 Eva va en camino a Portón: no, tampoco con el sí', pg_temp.mueve('Sahir', est.i('turno'), 'Portón', true), 'ERROR 22023 Portón no se puede intercambiar ahora. Eva va en camino a cubrir a Juan en Portón. Se puede cambiar cuando Juan reciba el puesto.');
  perform est.va(30); perform est.llega('Eva', null, j); perform est.recibe('Eva', 'Portón');
  perform pg_temp.es('C24 ya lo cubre: tampoco', pg_temp.mueve('Sahir', est.i('turno'), 'Portón', true), 'ERROR 22023 Portón no se puede intercambiar ahora. A Juan lo está cubriendo Eva en Portón. Se puede cambiar cuando Juan reciba el puesto.');
  perform pg_temp.pasa(50); perform est.entrega('Eva', 'Portón'); perform pg_temp.pasa(55);
  perform pg_temp.es('C28 Eva entregó y se fue: ya se pueden intercambiar', pg_temp.mueve('Sahir', est.i('turno'), 'Portón', true), 'Sahir intercambió a Leo (Garita) y Juan (Portón)');
end $$;

-- C26 (regla base 36): Juan entregó y se fue antes de su hora. Su alerta y su falta quedan igual que si nadie lo hubiera intentado.
do $$
declare j uuid; v text; w text; m int;
begin
  v := null;
  for m in 0..1 loop
    perform pg_temp.dia(); j := pg_temp.turno('Juan', 'Portón', 0, 600); perform est.recibe('Juan', 'Portón'); perform pg_temp.pasa(60); perform est.entrega('Juan', 'Portón'); perform pg_temp.pasa(95);
    if m = 1 then
      w := 'ERROR 22023 Portón no se puede intercambiar ahora. Juan ya entregó Portón y salió. Para lo que falta, mande a otro guarda a cubrirlo.';
      perform pg_temp.es('C26 pasar a Leo ahí: no se puede y dice qué hacer', pg_temp.mueve('Sahir', est.i('turno'), 'Portón'), w);
      perform pg_temp.es('C26 tampoco con el sí', pg_temp.mueve('Sahir', est.i('turno'), 'Portón', true), w);
      perform pg_temp.es('C26 ni mover a Juan', pg_temp.mueve('Sahir', j, 'Garita', true), 'ERROR 22023 Juan ya entregó Portón y salió. Para lo que falta, mande a otro guarda a cubrirlo.');
    end if;
    perform pg_temp.manda('Portón', 'Eva', 110); perform est.va(100); perform est.llega('Eva', null, pg_temp.de('Eva', 'Portón')); perform est.recibe('Eva', 'Portón'); perform pg_temp.pasa(106);
    select string_agg(concat_ws(' ', a.title, a.case_state, a.suggested_fault, a.review_pending, (select full_name from public.profiles where id = a.guard_id)), ', ') || ' / ' || pg_temp.turnos() into w from public.alerts a where a.post_id = est.i('Portón') and a.kind = 'puesto_sin_guarda';
    if m = 0 then v := w; end if;
  end loop;
  perform pg_temp.di('C26 (regla base 36) al cubrirlo pasa a administración con su falta sugerida, igual que hoy', v = w and w like 'Puesto sin guarda escalated off_site t Juan%', v || ' ## ' || w);
end $$;

-- C32 y C33 (regla base 36): quien salió del sitio sin entregar. Su teléfono reporta desde fuera.
create function pg_temp.fuera(p_quien text, p_de int, p_a int) returns void language plpgsql as $$
begin
  for v in p_de..p_a loop
    perform est.va(v - 0.5);
    update public.guard_presence set last_beat_at = reloj.now(), happened_at = reloj.now(), inside_site = false, outside_since = coalesce(outside_since, reloj.now()) where guard_id = est.i(p_quien);
    perform pg_temp.pasa(v, array[p_quien]);
  end loop;
end $$;
create function pg_temp.garita() returns text language sql stable as $$
  select string_agg(concat_ws(' ', a.title, a.case_state, a.case_outcome, a.suggested_fault, a.review_pending, p.full_name), ', ' order by a.title) from public.alerts a left join public.profiles p on p.id = a.guard_id where a.post_id = est.i('Garita') and a.detail is distinct from 'prueba' $$;
do $$
declare j uuid; v text; w text; m int; k text := 'Leo salió del sitio sin entregar Garita. Llámelo o mande a otro guarda a cubrirlo. Se puede cambiar cuando vuelva.';
begin
  -- 0: nadie lo toca. 1: intentan cambiarlo cuando ya se fue. 2: lo cambian a los 5 minutos de salir y no vuelve. 3: lo cambian, y se va sin pasarse.
  for m in 0..3 loop
    perform pg_temp.dia(); if m = 1 then j := pg_temp.turno('Juan', 'Portón', 0, 600); perform est.recibe('Juan', 'Portón'); end if; perform pg_temp.pasa(200);
    if m = 3 then perform pg_temp.es('C33 estaba en su puesto: se cambia', pg_temp.mueve('Sahir', est.i('turno'), 'Portón'), 'Sahir pasó a Leo de Garita a Portón'); end if;
    perform pg_temp.fuera('Leo', 201, 205);
    if m = 2 then perform pg_temp.es('C33 lleva 5 minutos fuera, todavía no se da por ido: se cambia', pg_temp.mueve('Sahir', est.i('turno'), 'Portón'), 'Sahir pasó a Leo de Garita a Portón'); end if;
    perform pg_temp.fuera('Leo', 206, 215);
    if m = 1 then
      perform pg_temp.es('C32 salió sin entregar: no se le cambia y dice qué hacer', pg_temp.mueve('Sahir', est.i('turno'), 'Portón', true), 'ERROR 22023 ' || k);
      perform pg_temp.es('C32 ni para intercambiarlo con Juan', pg_temp.mueve('Sahir', j, 'Garita', true), 'ERROR 22023 Garita no se puede intercambiar ahora. ' || k);
    end if;
    if m = 3 then perform pg_temp.es('C33 ya cambiado, tampoco se le cambia otra vez', pg_temp.mueve('Sahir', est.i('turno'), 'Garita'), 'ERROR 22023 ' || k); end if;
    perform pg_temp.fuera('Leo', 216, 225); perform pg_temp.manda('Garita', 'Eva', 235); perform pg_temp.fuera('Leo', 226, 230);
    perform est.llega('Eva', null, pg_temp.de('Eva', 'Garita')); perform est.recibe('Eva', 'Garita'); perform pg_temp.fuera('Leo', 231, 236);
    w := pg_temp.garita();
    if m = 0 then v := w; perform pg_temp.di('C32 sin tocar nada: la roja con su falta y "Relevo sin entrega"', w like 'Puesto sin guarda escalated off_site t Leo, Relevo sin entrega · Garita open%', w);
    else perform pg_temp.di(case m when 1 then 'C32' else 'C33' end || ' al cubrir Garita queda igual que sin cambiarlo (' || m || ')', v = w, v || ' ## ' || w); end if;
  end loop;
  perform pg_temp.dia(); perform pg_temp.pasa(200); perform pg_temp.fuera('Leo', 201, 215); perform pg_temp.pasa(217);
  perform pg_temp.es('C34 volvió: ya se le puede cambiar', pg_temp.mueve('Sahir', est.i('turno'), 'Portón'), 'Sahir pasó a Leo de Garita a Portón');
end $$;

-- C35: un teléfono callado no dice que se fue. Se responde igual con un turno que con dos seguidos.
do $$
declare t uuid; m int;
begin
  for m in 0..1 loop
    perform pg_temp.dia(); t := est.i('turno');
    if m = 1 then update public.shifts set ends_at = est.hora(210) where id = t; t := pg_temp.turno('Leo', 'Portón', 210, 600); end if;
    perform pg_temp.pasa(208); perform pg_temp.pasa(222, '{Leo}');
    perform pg_temp.di('C35 lleva 14 minutos sin reportar y sigue con Garita (' || m || ')', (select g.outside is false and (m = 0 or not g.counts) from private.post_people(est.i('Garita')) g where g.guard_id = est.i('Leo')));
    perform pg_temp.es('C35 callado: se le cambia, no se afirma que se fue (' || m || ')', pg_temp.mueve('Sahir', t, case m when 0 then 'Portón' else 'Garita' end), case m when 0 then 'Sahir pasó a Leo de Garita a Portón' else 'Sahir pasó a Leo de Portón a Garita' end);
  end loop;
end $$;

-- C27 (regla base 36): ya se decidió la falta de Juan.
do $$
declare j uuid; t uuid; w text;
begin
  perform est.mundo(false); t := pg_temp.turno('Leo', 'Garita', 0, 600); perform pg_temp.turno('Beto', 'Portón', -120, 0); perform est.va(-60); perform est.recibe('Beto', 'Portón'); perform est.va(0); j := pg_temp.turno('Juan', 'Portón', 0, 600); perform est.recibe('Leo', 'Garita'); perform pg_temp.pasa(40);
  perform est.pide('Josselyn', format('select public.close_shift_absence(%L, ''fault'', ''no vino'')', j)); w := private.shift_state(j) ->> 'state';
  perform pg_temp.es('C27 tampoco se puede', pg_temp.mueve('Sahir', t, 'Portón', true), 'ERROR 22023 Portón no se puede intercambiar ahora. Ya se anotó que Juan no vino a este turno. Para lo que falta, mande a otro guarda a cubrir Portón.');
  perform pg_temp.es('C27 y la falta se conserva', private.shift_state(j) ->> 'state', w);
end $$;

-- C29: Leo cubre otro puesto.
do $$
declare j uuid; w text;
begin
  perform pg_temp.dia(); j := pg_temp.turno('Juan', 'Portón', 0, 600); perform pg_temp.pasa(20); perform pg_temp.cubre(j, 'Leo'); w := 'ERROR 22023 Leo está cubriendo Portón. Se puede cambiar cuando quede libre.';
  perform pg_temp.es('C29 Leo va en camino a cubrir Portón: no se le cambia su turno', pg_temp.mueve('Sahir', est.i('turno'), 'Portón', true), w);
  perform est.va(25); perform est.llega('Leo', null, j); perform est.rota('Leo', 'Garita', 'Portón');
  perform pg_temp.es('C29 cubriéndolo, tampoco', pg_temp.mueve('Sahir', est.i('turno'), 'Portón', true), w);
  perform pg_temp.es('C29 y no le sale tarjeta para volver', pg_temp.tarjeta('Leo'), 'sin tarjeta');
end $$;

-- C19 (regla base 33): el teléfono de Leo pasa 40 minutos sin señal.
do $$
declare v text; k text := 'select public.rotate_post(gen_random_uuid(), %L, ''[]'', %L, ''[]'', p_happened_at => %L, p_clock => ''{"age_s": 2100}'') ->> ''delivered''';
begin
  perform pg_temp.dia(); perform pg_temp.pasa(20); perform pg_temp.mueve('Sahir', est.i('turno'), 'Portón'); perform est.va(60);
  perform pg_temp.es('C19 sin señal, Leo sigue en el suyo', est.abiertas(), 'Leo tiene Garita');
  perform pg_temp.es('C19 cuando vuelve la señal ve el cambio', pg_temp.tarjeta('Leo'), 'Garita a Portón');
  v := est.pide('Leo', format(k, est.i('Garita'), est.i('Portón'), est.hora(25)));
  perform pg_temp.es('C19 (regla base 33) se pasó a las 12:25 sin señal: entra y queda en Portón', v || ', ' || est.abiertas() || ', ' || pg_temp.tarjeta('Leo'), 'true, Leo tiene Portón, sin tarjeta');
  perform pg_temp.dia(); perform pg_temp.pasa(40); update public.site_posts set active = false where id = est.i('Portón'); perform est.va(60);
  v := est.pide('Leo', format(k, est.i('Garita'), est.i('Portón'), est.hora(25)));
  perform pg_temp.di('C19 (R7) si no se acepta, le queda el que diga el sistema', v like 'ERROR%' and est.abiertas() = 'Leo tiene Garita', v || ', ' || est.abiertas());
end $$;

-- C13 (reglas base 7 y 9): una ronda a medias cuando los intercambian.
create function pg_temp.codigo(p_puesto text, n int) returns text language sql immutable as $$ select translate(upper(left(md5(p_puesto), 20)), '01', 'GH') || (n + 1) $$;
create function pg_temp.ronda(p_quien text) returns text language sql as $$
  select coalesce(j -> 'round' ->> 'post_name', 'ninguna') || ' ' || (select count(*) filter (where (q ->> 'done')::boolean) || ' de ' || count(*) from jsonb_array_elements(j -> 'round' -> 'points') q)
    from (select est.pide(p_quien, 'select public.patrol_guard_state(est.i(''Casa''))::text')::jsonb j) x $$;
create function pg_temp.lee(p_quien text, p_puesto text, n int) returns void language sql as $$ select est.pide(p_quien, format('select public.patrol_scan(gen_random_uuid(), %L, null, null, reloj.now())::text', pg_temp.codigo(p_puesto, n))) $$;
do $$
declare k int; m int := 0; v text;
begin
  perform pg_temp.dia(); perform pg_temp.turno('Juan', 'Portón', 0, 600);
  insert into public.patrol_points (company_id, site_id, name, code, post_id, sort_order) select sp.company_id, sp.site_id, sp.name || n, pg_temp.codigo(sp.name, n), sp.id, n from public.site_posts sp, generate_series(1, 3) n where sp.site_id = est.i('Casa');
  insert into public.patrol_settings (site_id, company_id, enabled, enabled_at, every_minutes, window_minutes, by_zone, gps_mode) values (est.i('Casa'), est.i('empresa'), true, est.hora(0), 60, 30, true, 'record')
    on conflict (site_id) do update set enabled = true, enabled_at = est.hora(0), every_minutes = 60, window_minutes = 30, by_zone = true;
  insert into public.company_modules (company_id, module, enabled) values (est.i('empresa'), 'rondas', true) on conflict (company_id, module) do update set enabled = true;
  perform est.recibe('Juan', 'Portón');
  while (select count(*) from public.patrol_rounds r where r.site_id = est.i('Casa') and r.due_at <= reloj.now() and r.status = 'pending') < 2 and m < 90 loop m := m + 1; perform pg_temp.pasa(m); perform private.patrol_tick(); end loop;
  perform pg_temp.lee('Leo', 'Garita', 1); perform pg_temp.mueve('Sahir', est.i('turno'), 'Portón', true);
  perform pg_temp.es('C13 (regla base 7) con la sola orden, Leo sigue con la suya', pg_temp.ronda('Leo') || ', ' || pg_temp.ronda('Juan'), 'Garita 1 de 3, Portón 0 de 3');
  perform est.va(m + 2); perform est.rota('Leo', 'Garita', 'Portón'); perform est.va(m + 3); perform est.recibe('Juan', 'Garita');
  perform pg_temp.es('C13 (regla base 9) al recibir, cada uno sigue la del puesto nuevo desde donde quedó', pg_temp.ronda('Leo') || ', ' || pg_temp.ronda('Juan'), 'Portón 0 de 3, Garita 1 de 3');
  perform pg_temp.lee('Juan', 'Garita', 2); perform pg_temp.lee('Leo', 'Portón', 1);
  for k in m + 4..m + 40 loop perform pg_temp.pasa(k); perform private.patrol_tick(); end loop;
  select string_agg(a.title || case when a.detail ~ 'escanearon: (Juan 1, Leo 1|Leo 1, Juan 1)' then ' los dos' when a.title like '%Garita' then ' [' || a.detail || ']' else '' end, ', ' order by a.title) into v from public.alerts a where a.site_id = est.i('Casa') and a.title like 'Ronda%';
  perform pg_temp.es('C13 (regla base 9) se vencen y avisan, y la de Garita dice qué hizo cada uno', v, 'Ronda incompleta · Garita los dos, Ronda incompleta · Portón');
end $$;
\pset format unaligned
\pset tuples_only on
select 'INFORME:' || E'\n' || string_agg(renglon, E'\n' order by n) from informe;
