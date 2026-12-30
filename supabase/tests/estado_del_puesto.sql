-- Prueba de la única respuesta a "¿cómo está este puesto?" (docs/disenos/estado-del-puesto.md, casos C3 a C13, C19, C21 a C23 y C26 a C29).
-- Que los tres roles lean lo mismo está en coherencia_roles.sql (C1, C2, C24 y C25). Usa las puertas de verdad, con los permisos de cada
-- persona, y un reloj de prueba. Se deshace sola (INFORME). Esperado: todo "ok".
begin;
\ir dos_conexiones/comun/reloj.sql
\ir dos_conexiones/comun/estancias.sql
\ir dos_conexiones/comun/estado_del_puesto_antes.sql
create temp table informe (n serial, renglon text);
create function pg_temp.di(p_caso text, p_bien boolean, p_salio text default '') returns void language sql as $$
  insert into informe (renglon) values (p_caso || case when coalesce(p_bien, false) then ': ok' else ' [' || coalesce(p_salio, 'nulo') || ']: FALLA' end) $$;
-- Una hora, en minutos desde el mediodía de la prueba.
create function pg_temp.m(t timestamptz) returns text language sql stable as $$ select coalesce(to_char(extract(epoch from t - est.hora(0)) / 60, 'FM999990'), '-') $$;
-- El estado de un puesto en un renglón: "empty red desde 30; está Ana desde 5; va Sahir hasta 40 tarde".
create function pg_temp.ve(p_puesto text) returns text language sql stable as $$
  select coalesce((select s.state || ' ' || s.level || ' desde ' || pg_temp.m(s.since) || case when s.no_shift then ' sin turno' else '' end
      || coalesce('; está ' || (select string_agg((p ->> 'name') || case when (p ->> 'cover')::boolean then ' cubriendo' else '' end || ' desde ' || pg_temp.m((p ->> 'since')::timestamptz)
                                                  || coalesce(' (' || (p ->> 'away') || ')', ''), ', ') from jsonb_array_elements(s.people) p), '')
      || coalesce('; va ' || (s.coming ->> 'name') || ' hasta ' || pg_temp.m((s.coming ->> 'until')::timestamptz) || case when (s.coming ->> 'late')::boolean then ' tarde' else '' end, '')
    from private.post_state(est.i(p_puesto)) s), 'sin estado') $$;
create function pg_temp.es(p_caso text, p_puesto text, p_espera text) returns void language plpgsql as $$
declare v text := pg_temp.ve(p_puesto); begin perform pg_temp.di(p_caso, v = p_espera, v); end $$;
-- El teléfono de un guarda: reporta ahora, o por última vez en el minuto p_ultimo; fuera del sitio desde p_fuera.
create function pg_temp.late(p_quien text, p_sitio text default 'Casa', p_ultimo numeric default null, p_fuera numeric default null) returns void language sql as $$
  insert into public.guard_presence (guard_id, site_id, company_id, last_beat_at, happened_at, inside_site, outside_since)
  values (est.i(p_quien), est.i(p_sitio), est.i('empresa'), coalesce(est.hora(p_ultimo), reloj.now()), coalesce(est.hora(p_ultimo), reloj.now()), p_fuera is null, est.hora(p_fuera))
  on conflict (guard_id) do update set site_id = excluded.site_id, last_beat_at = excluded.last_beat_at, happened_at = excluded.happened_at,
    inside_site = excluded.inside_site, outside_since = excluded.outside_since $$;
create function pg_temp.reporta(p_quien text, p_sitio text, p_fuera numeric default null) returns void language sql as $$
  insert into private.cover_presence (user_id, site_id, happened_at, last_fix_at, inside_site, outside_since, by_phone)
  values (est.i(p_quien), est.i(p_sitio), reloj.now(), reloj.now(), p_fuera is null, est.hora(p_fuera), true)
  on conflict (user_id) do update set site_id = excluded.site_id, happened_at = excluded.happened_at, last_fix_at = excluded.last_fix_at,
    inside_site = excluded.inside_site, outside_since = excluded.outside_since, by_phone = true $$;
create function pg_temp.turno(p_quien text, p_puesto text, p_de numeric, p_a numeric) returns uuid language sql as $$
  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at)
  select gen_random_uuid(), sp.company_id, sp.site_id, sp.id, est.i(p_quien), est.hora(p_de), est.hora(p_a) from public.site_posts sp where sp.id = est.i(p_puesto) returning id $$;
create function pg_temp.relojes() returns void language plpgsql as $$
begin
  perform private.presence_tick(); perform private.shift_rules_tick(); perform private.relief_tick(); perform private.start_tick();
  perform private.shift_end_tick(); perform private.cover_arrival_tick(); perform private.alert_ladder_tick();
end $$;
create function pg_temp.rojas(p_puesto text) returns int language sql stable as $$
  select count(*)::int from public.alerts a where a.post_id = est.i(p_puesto) and a.kind = 'puesto_sin_guarda' $$;
-- C13: lo que cambió entre los textos de antes y los de ahora, y lo que la pantalla y la alerta dicen distinto. Vacío = nada.
create function pg_temp.difs() returns text language sql stable as $$
  select string_agg(d, '; ') from (
    select sp.name || case
      when to_jsonb(a) is distinct from to_jsonb(b) then ' vacío: antes ' || coalesce(to_jsonb(a)::text, 'nada') || ' ahora ' || coalesce(to_jsonb(b)::text, 'nada')
      when est.antes_fuera_de_horario(sp.id) is distinct from private.post_off_hours(sp.id) then ' fuera de horario'
      when a.reason is not null and s.state not in ('empty', 'coming') then ' vacío para la alerta y ' || s.state || ' en la pantalla'
      when a.alert_at <= reloj.now() and s.state = 'empty' and s.level <> 'red' then ' le toca la roja y sale ' || s.level
      when s.red_at <= reloj.now() then ' dice que suena a una hora que ya pasó'
      when s.red_at <> a.alert_at then ' dice que suena en el minuto ' || pg_temp.m(s.red_at) || ' y suena en el ' || pg_temp.m(a.alert_at) end as d
      from public.site_posts sp
      left join lateral est.antes_vacio(sp.id) a on true left join lateral private.post_empty(sp.id) b on true left join lateral private.post_state(sp.id) s on true
     where sp.company_id = est.i('empresa')) q where d is not null $$;
-- Una "Puesto sin guarda" abierta y sonando sobre un puesto que sale con guarda. No cuenta la que inventa est.manda para poder mandar a alguien.
create function pg_temp.suena_con_guarda() returns text language sql stable as $$
  select string_agg(sp.name || ': ' || a.title || ' ' || coalesce(a.detail, ''), '; ') from public.alerts a join public.site_posts sp on sp.id = a.post_id cross join lateral private.post_state(sp.id) s
   where a.company_id = est.i('empresa') and a.kind = 'puesto_sin_guarda' and s.state = 'occupied' and a.title = 'Puesto sin guarda' and a.detail <> 'prueba' and private.alert_hold(a) is null $$;

do $$
declare v text; w text; x record; n int; a uuid; sale int; rojos int;
begin
  -- C3 (regla base 17): los 5 minutos y la hora desde la que pide guarda.
  perform est.mundo(); perform est.recibe('Ana', 'Portón'); perform est.va(10); perform est.entrega('Ana', 'Portón'); perform est.va(13);
  perform pg_temp.es('C3 (regla base 17) entregado hace 3 min: sin guarda, naranja, y dice cuándo suena', 'Portón', 'empty orange desde 10');
  perform pg_temp.di('C3 (regla base 17) y toca la roja a los 5 min de quedar solo', (select pg_temp.m(s.red_at) = '15' from private.post_state(est.i('Portón')) s));
  perform est.va(16); perform pg_temp.es('C3 (regla base 17) hace 6 min: rojo', 'Portón', 'empty red desde 10');
  perform est.mundo(false); update public.site_posts set cover_from = '12:30', cover_to = '20:00' where id = est.i('Garita');
  perform est.va(-1100); perform est.recibe('Ana', 'Garita'); perform est.va(-960); perform est.entrega('Ana', 'Garita');
  perform est.va(29); perform pg_temp.es('C3 C6 (reglas base 6 y 17) horario de 12:30 a 20:00, un minuto antes de abrir: en orden, no pide guarda', 'Garita', 'off ok desde -');
  perform est.va(33); perform pg_temp.es('C3 (regla base 17) abrió hace 3 min y se entregó ayer: naranja, desde la hora en que abrió', 'Garita', 'empty orange desde 30');
  perform pg_temp.di('C3 (regla base 17) y suena a las 12:35', (select s.red_at = est.hora(35) from private.post_state(est.i('Garita')) s));
  perform est.va(38); perform pg_temp.es('C3 (regla base 17) hace 8 min: rojo, desde la hora en que abrió', 'Garita', 'empty red desde 30');

  -- C4 y C5 (reglas base 16 y colores con la alerta callada): alguien va.
  perform est.mundo(); perform est.va(25); perform est.manda('Sahir');
  perform pg_temp.es('C4 (regla base 16) Sahir va a tiempo: amarillo, con su nombre y su hora tope', 'Garita', 'coming yellow desde 0; va Sahir hasta 40');
  perform est.va(41); perform pg_temp.es('C5 (regla base 16) pasó su hora y no llegó: rojo, con el nombre de quien no llegó', 'Garita', 'empty red desde 0; va Sahir hasta 40 tarde');

  -- C6 y C22 (regla base 6): no pide guarda.
  perform est.mundo(false); perform est.recibe('Ana', 'Garita'); update public.site_posts set cover_from = '06:00', cover_to = '12:30' where id = est.i('Garita');
  perform est.va(60); perform pg_temp.late('Ana'); perform pg_temp.es('C6 (regla base 6) cerró y Ana sigue ahí: con guarda', 'Garita', 'occupied ok desde -; está Ana desde 0');
  perform est.entrega('Ana', 'Garita'); perform est.va(70); perform pg_temp.es('C6 (regla base 6) Ana entrega después de cerrar: en orden, no pide guarda', 'Garita', 'off ok desde -');
  update public.site_posts set cover_to = '06:00', guards_required = 0 where id = est.i('Garita');
  perform pg_temp.es('C22 (regla base 6) un puesto que no pide ningún guarda y sin turno: en orden', 'Garita', 'off ok desde -');

  -- C7 (regla base 17): nunca entró nadie y no tiene turno.
  perform est.mundo(false); perform est.va(60);
  perform pg_temp.es('C7 (regla base 17) pide guarda las 24 horas, sin turno y nunca entró nadie: sin guarda, rojo, y dice que no tiene turno', 'Garita', 'empty red desde - sin turno');
  update public.site_posts set cover_from = '12:57', cover_to = '20:00' where id = est.i('Garita');
  perform pg_temp.es('C7 (regla base 17) si abrió hace 3 min: naranja', 'Garita', 'empty orange desde 57 sin turno');
  -- Marcar la llegada a mano no pone a nadie en el puesto (regla base 5).
  perform est.mundo(); update public.shifts set grace_minutes = 5 where id = est.i('turno'); perform est.va(12);
  v := est.ya('Sahir', format('select public.mark_arrival(%L, ''Está en el puesto'')', est.i('turno')));
  perform pg_temp.es('C7 (regla base 5) el supervisor toca "Marcar llegada" y nadie recibió: sigue sin guarda, rojo', 'Garita', 'empty red desde 0');

  -- C8 (regla base 1): cada puesto con lo suyo.
  perform est.mundo(); perform est.recibe('Ana', 'Portón'); perform est.va(20); perform pg_temp.late('Ana');
  perform pg_temp.es('C8 (regla base 1) dos puestos: Portón, con guarda', 'Portón', 'occupied ok desde -; está Ana desde 0');
  perform pg_temp.es('C8 (regla base 1) y Garita, sin guarda', 'Garita', 'empty red desde 0');
  v := est.ya('Sahir', 'select string_agg((x ->> ''post'') || '' '' || (x ->> ''level''), '', '') from jsonb_array_elements(public.supervisor_overview()) s, jsonb_array_elements(s -> ''post_states'') x where s ->> ''name'' = ''Casa''');
  perform pg_temp.di('C8 (regla base 1) el resumen del sitio trae los dos, cada uno con su nombre', v = 'Garita red, Portón ok', v);

  -- C9 (contrato R17): cubre el supervisor, o un guarda enviado.
  foreach w in array array['Sahir', 'Juan'] loop
    perform est.mundo(); perform est.va(25); perform est.manda(w); perform est.va(30); perform est.llega(w);
    perform pg_temp.es('C9 (contrato R17) llega a cubrir ' || w || ': con guarda, y dice que cubre', 'Garita', 'occupied ok desde -; está ' || w || ' cubriendo desde 30');
    perform est.va(40); if w = 'Sahir' then perform pg_temp.reporta(w, 'Casa', 40); else perform pg_temp.late(w, 'Casa', null, 40); end if;
    perform est.va(47); if w = 'Sahir' then perform pg_temp.reporta(w, 'Casa', 40); else perform pg_temp.late(w, 'Casa', null, 40); end if;
    perform pg_temp.es('C9 (contrato R17) se va ' || w || ': sin guarda, desde que se fue', 'Garita', 'empty red desde 40');
  end loop;

  -- C10 (contrato P5): se pasa de su hora, y se va sin entregar.
  perform est.mundo(); perform est.recibe('Leo', 'Garita'); perform est.va(150); perform pg_temp.late('Leo');
  perform pg_temp.es('C10 (contrato P5) Leo se pasó media hora y sigue ahí: con guarda', 'Garita', 'occupied ok desde -; está Leo desde 0');
  perform est.va(160); perform pg_temp.late('Leo', 'Casa', null, 152);
  perform pg_temp.es('C10 (contrato P5) salió sin entregar hace 8 min: sin guarda, desde que salió', 'Garita', 'empty red desde 152');
  v := est.ya('Sahir', 'select string_agg((x ->> ''name'') || '' '' || (x ->> ''counts''), '', '') from jsonb_array_elements(public.supervisor_overview()) s, jsonb_array_elements(s -> ''on_duty'') x where s ->> ''name'' = ''Casa''');
  perform pg_temp.di('C10 (contrato P5) y Leo sigue en la lista, marcado como que ya no está', v = 'Leo false', v);

  -- C10 (regla base 17): sale antes del fin de su turno (12:00 a 2:00) y sigue fuera. Minuto a minuto hasta 10 después del fin: una vez en
  -- rojo no baja, y la hora que se dice nunca es una que ya pasó ni otra que la de la alerta.
  v := null; rojos := 0;
  foreach sale in array array[100, 108, 112, 116, 118, 119] loop
    perform est.mundo(); perform est.recibe('Leo', 'Garita'); w := '';
    for n in sale + 1..130 loop
      perform est.va(n); perform pg_temp.late('Leo', 'Casa', null, sale);
      select s.state, s.level, s.red_at, b.alert_at into x from private.post_state(est.i('Garita')) s left join lateral private.post_empty(est.i('Garita')) b on true;
      if w = 'red' and x.level <> 'red' or x.red_at <= reloj.now() or x.red_at <> x.alert_at then
        v := concat_ws('; ', v, format('sale %s min %s: %s %s, suena %s, la alerta %s', sale, n, x.state, x.level, pg_temp.m(x.red_at), pg_temp.m(x.alert_at))); end if;
      w := x.level;
    end loop;
    if w = 'red' then rojos := rojos + 1; end if;
  end loop;
  perform pg_temp.di('C10 (regla base 17) sale sin entregar antes de su hora: en rojo no baja al terminar el turno, y no dice una hora que ya pasó', v is null and rojos = 6, left(rojos || ' ' || v, 900));
  -- La dueña no adivina lo que le preguntan.
  begin perform private.post_need(est.i('Garita'), 'pantalla'); v := 'contestó'; exception when invalid_parameter_value then v := 'rechaza'; end;
  perform pg_temp.di('C13 la dueña rechaza una pregunta que no conoce', v = 'rechaza', v);

  -- C11: sin estado.
  perform est.mundo(); update public.site_posts set active = false where id = est.i('Portón'); update public.sites set active = false where id = est.i('Norte');
  perform pg_temp.di('C11 puesto apagado y puesto de un sitio apagado: sin estado', pg_temp.ve('Portón') = 'sin estado' and pg_temp.ve('Bodega') = 'sin estado', pg_temp.ve('Portón') || '/' || pg_temp.ve('Bodega'));
  v := est.ya('Josselyn', 'select string_agg(x ->> ''post'', '', '') from jsonb_array_elements(public.post_states()) x');
  perform pg_temp.di('C11 y el panel no los trae', v = 'Garita', v);

  -- C12: quién lo ve.
  perform est.mundo(); delete from public.supervisor_sites where supervisor_id = est.i('Sahir') and site_id = est.i('Norte');
  v := est.pide('Sahir', 'select string_agg(x ->> ''post'', '', '') from jsonb_array_elements(public.post_states()) x');
  perform pg_temp.di('C12 un supervisor solo recibe los puestos de sus sitios', v = 'Garita, Portón', v);
  v := est.pide('Ana', 'select public.post_states()'); perform pg_temp.di('C12 el guarda no recibe nada', v = '[]', v);
  a := gen_random_uuid(); insert into public.clients (id, company_id, name) values (a, est.i('empresa'), 'Residencial');
  perform est.persona('Rosa', 'guard'); update public.profiles set role = 'client', client_id = a where id = est.i('Rosa'); v := est.pide('Rosa', 'select public.post_states()'); perform pg_temp.di('C12 el cliente no recibe nada', v = '[]', v);
  a := gen_random_uuid(); insert into public.companies (id, name) values (a, 'Otra');
  update est.quien set id = a where k = 'empresa'; perform est.persona('Otra admin', 'company_admin');
  v := est.pide('Otra admin', 'select public.post_states()'); perform pg_temp.di('C12 la administradora de otra empresa no recibe nada', v = '[]', v);
  perform pg_temp.di('C12 quien no entró a la app no puede ni preguntar', not has_function_privilege('anon', 'public.post_states()', 'execute'));
  select string_agg(p.proname || ' ' || r.rol, ', ') into v from pg_proc p join pg_namespace s on s.oid = p.pronamespace cross join unnest(array['anon', 'authenticated', 'service_role']) r (rol)
   where s.nspname = 'private' and p.proname in ('post_need', 'post_state', 'post_empty', 'post_off_hours', 'site_on_duty') and has_function_privilege(r.rol, p.oid, 'execute');
  perform pg_temp.di('C12 nadie de afuera llama directo a la que decide ni a sus recortes', v is null, v);

  -- C21 (regla base 17): el supervisor justificó la salida.
  perform est.mundo(); perform est.recibe('Leo', 'Garita'); perform est.va(20); perform pg_temp.late('Leo', 'Casa', null, 13); perform private.presence_tick();
  select al.id into a from public.alerts al where al.guard_id = est.i('Leo') and al.kind = 'fuera_del_puesto' order by al.created_at desc limit 1;
  perform est.ya('Sahir', format('select public.case_close(%L, ''justified'', null, ''Hace una ronda por la calle'')', a));
  perform est.va(26); perform pg_temp.late('Leo', 'Casa', null, 13); perform pg_temp.relojes();
  perform pg_temp.es('C21 (regla base 17) salida justificada y el plazo no ha vencido: sin guarda, rojo', 'Garita', 'empty red desde 13');
  perform pg_temp.di('C21 (regla base 17) y no nace otra alerta', a is not null and pg_temp.rojas('Garita') = 0, coalesce(a::text, 'sin naranja') || ' ' || pg_temp.rojas('Garita'));

  -- C23 (regla base 17): fuera o callado antes del tiempo rojo.
  perform est.mundo(); perform est.recibe('Leo', 'Garita'); perform est.va(20); perform pg_temp.late('Leo', 'Casa', null, 17);
  perform pg_temp.es('C23 (regla base 17) salió del sitio hace 3 min: con guarda, y dice que está fuera y desde cuándo', 'Garita',
    'occupied ok desde -; está Leo desde 0 (está fuera del sitio desde las ' || private.hora(est.i('empresa'), est.hora(17)) || ')');
  perform pg_temp.late('Leo', 'Casa', 13);
  perform pg_temp.es('C23 (regla base 17) no reporta hace 7 min: con guarda, y dice que no reporta y desde cuándo', 'Garita',
    'occupied ok desde -; está Leo desde 0 (no reporta desde las ' || private.hora(est.i('empresa'), est.hora(13)) || ')');

  -- C26 y C27 (reglas base 16 y 28): el relevo.
  perform est.mundo(); perform est.recibe('Leo', 'Garita'); update est.quien set id = pg_temp.turno('Eva', 'Garita', 120, 240) where k = 'turno';
  perform est.va(135); perform pg_temp.late('Leo');
  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, actor_id, actor_name, actor_role, covered_by, covered_by_name, cover_from, cover_kind, needs_arrival)
  values (est.i('empresa'), est.i('Casa'), est.i('turno'), est.i('Eva'), 'covered', 'manual', reloj.now(), est.i('Sahir'), 'Sahir', 'supervisor', est.i('Sahir'), 'Sahir', reloj.now(), 'supervisor', true);
  v := pg_temp.ve('Garita');
  perform pg_temp.di('C26 (regla base 16) Leo se pasó de su hora, sigue ahí y viene Sahir: con guarda, y dice quién viene', v like 'occupied ok desde -; está Leo desde 0; va Sahir hasta %' and v not like '%tarde', v);
  perform est.va(140); perform pg_temp.late('Leo'); perform est.llega('Sahir');
  perform pg_temp.es('C27 (regla base 28) Sahir llega y Leo sigue: con guarda, con los dos nombres', 'Garita', 'occupied ok desde -; está Leo desde 0, Sahir cubriendo desde 140');

  -- C28 y C29 (regla base 1): turnos de 7 días. Cargarlos es la parte 2: el tope de 24 horas se quita solo aquí.
  alter table public.shifts drop constraint shifts_check1;
  perform est.mundo(false); update est.quien set id = pg_temp.turno('Leo', 'Garita', 0, 7 * 1440) where k = 'turno'; perform est.recibe('Leo', 'Garita');
  v := null;
  for n in 1..7 loop
    perform est.va(n * 1440 - 30); perform pg_temp.late('Leo'); w := pg_temp.ve('Garita');
    if w <> 'occupied ok desde -; está Leo desde 0' then v := concat_ws('; ', v, 'día ' || n || ': ' || w); end if;
    foreach w in array array['Sahir', 'Josselyn'] loop
      w := w || ' ' || coalesce(est.pide(w, 'select concat_ws(''/'', (x -> ''punctuality'' ->> ''status''), (select string_agg(p ->> ''state'', '','' ) from jsonb_array_elements(x -> ''post_states'') p where p ->> ''post'' = ''Garita''))
                                     from jsonb_array_elements(public.supervisor_overview()) x where x ->> ''name'' = ''Casa'''), 'nada');
      if w ~ 'missing' or w !~ 'occupied' then v := concat_ws('; ', v, 'día ' || n || ': ' || w); end if;
    end loop;
  end loop;
  perform pg_temp.di('C28 (regla base 1) turno de 7 días recibido una sola vez: del día 1 al 7, con guarda desde que recibió, y nadie lee "sin llegada" ni "sin guarda"', v is null, v);
  perform est.va(5 * 1440); perform pg_temp.late('Leo', 'Casa', null, 5 * 1440 - 40);
  perform pg_temp.es('C28 (regla base 17) si al quinto día se va, sale sin guarda desde que se fue', 'Garita', 'empty red desde ' || 5 * 1440 - 40);
  perform est.mundo(false); perform pg_temp.turno('Leo', 'Garita', 0, 7 * 1440); perform est.va(3 * 1440);
  perform pg_temp.es('C29 (regla base 17) turno de 7 días que nadie recibió, al tercer día: sin guarda, rojo, desde su hora', 'Garita', 'empty red desde 0');

  -- C19: la app vieja.
  perform est.mundo(); perform est.recibe('Ana', 'Portón'); perform est.va(20); perform pg_temp.late('Ana', 'Casa', null, 2);
  v := est.ya('Josselyn', 'select string_agg(k, '','' order by k collate "C") from jsonb_object_keys(public.supervisor_overview() -> 0) k');
  perform pg_temp.di('C19 el resumen trae los campos de siempre, más post_states', v = 'active,address,id,inside,mine,missing_emergency,name,next_shift,on_duty,pending_alerts,pending_red,photo_24h,post_states,posts,punctuality,review_note,status,visitor_control', v);
  perform pg_temp.di('C19 on_duty trae las mismas personas, en el mismo orden y con los mismos datos, más counts',
    (select jsonb_agg(d - 'counts' order by o) from jsonb_array_elements(private.site_on_duty(est.i('Casa'))) with ordinality z (d, o)) = est.antes_de_turno(est.i('Casa'))
    and jsonb_array_length(est.antes_de_turno(est.i('Casa'))) = 1, private.site_on_duty(est.i('Casa'))::text);
end $$;

-- C13 (regla base 17): una mezcla al azar, siempre la misma, de recibir, entregar, cambiar de puesto, salir, callar, volver, cubrir, avisar que
-- no llega, cancelar y cerrar. En cada paso los textos de antes contestan lo mismo que los de ahora, campo por campo.
do $$
declare
  mundo int; paso int; t numeric; q text; p text; o int; v text; malos text; suenan text; n int := 0; vacios int := 0; entraron int := 0;
begin
  perform setseed(0.306);
  for mundo in 1..9 loop
    perform est.mundo(mundo % 3 <> 0); t := 0;
    if mundo % 4 = 1 then update public.site_posts set cover_from = '12:20', cover_to = '15:00' where id = est.i('Garita'); end if;
    if mundo % 4 = 2 then perform pg_temp.turno('Beto', 'Garita', 120, 240); perform pg_temp.turno('Ana', 'Portón', 30, 150); end if;
    for paso in 1..26 loop
      t := t + (array[1, 3, 4, 6, 11, 25])[1 + floor(random() * 6)::int]; perform est.va(t);
      q := (array['Ana', 'Beto', 'Eva', 'Juan', 'Leo'])[1 + floor(random() * 5)::int]; p := (array['Garita', 'Garita', 'Portón', 'Bodega'])[1 + floor(random() * 4)::int]; o := floor(random() * 11)::int;
      begin
        if o <= 2 then perform est.recibe(q, p); perform pg_temp.late(q, case p when 'Bodega' then 'Norte' else 'Casa' end);
        elsif o = 3 then perform est.entrega(q, p);
        elsif o = 4 then perform est.rota(q, p, case p when 'Portón' then 'Garita' else 'Portón' end);
        elsif o = 5 then perform pg_temp.late(q, 'Casa', null, t - 12);
        elsif o = 6 then perform pg_temp.late(q, 'Casa', t - 9);
        elsif o = 7 then perform pg_temp.late(q, 'Casa');
        elsif o = 8 then perform est.manda(case when random() < 0.5 then 'Sahir' else q end);
        elsif o = 9 then perform est.llega(coalesce((select e.covered_by_name from public.shift_events e where e.event = 'covered' and e.company_id = est.i('empresa') order by e.happened_at desc limit 1), 'Sahir'));
        elsif random() < 0.5 then perform est.cierra(q, 'Casa');
        else update public.shifts set cancelled = true where id = est.i('turno'); end if;
        entraron := entraron + 1;
      exception when others then null; -- lo que la base rechaza no cambia nada: es otro paso sin hecho
      end;
      v := pg_temp.difs(); n := n + 3; vacios := vacios + (select count(*) from public.site_posts sp cross join lateral est.antes_vacio(sp.id) where sp.company_id = est.i('empresa'));
      if v is not null then malos := concat_ws(' | ', malos, 'mundo ' || mundo || ' min ' || t || ': ' || v); end if;
      perform pg_temp.relojes(); v := pg_temp.suena_con_guarda();
      if v is not null then suenan := concat_ws(' | ', suenan, 'mundo ' || mundo || ' min ' || t || ': ' || v); end if;
    end loop;
  end loop;
  perform pg_temp.di('C13 (regla base 17) la alerta contesta lo mismo que antes, campo por campo, y la pantalla no la contradice', malos is null, left(malos, 1500));
  perform pg_temp.di('C13 (regla base 17) después de los relojes no suena una "Puesto sin guarda" sobre un puesto que sale con guarda', suenan is null, left(suenan, 1500));
  perform pg_temp.di('C13 la mezcla de verdad se mezcló: más de 100 hechos entraron y más de 100 preguntas dieron vacío', entraron > 100 and vacios > 100, entraron || ' hechos, ' || vacios || ' vacíos de ' || n);
end $$;
do $$ begin raise exception E'\nINFORME:\n%', (select string_agg(renglon, E'\n' order by n) from informe); end $$;
rollback;
