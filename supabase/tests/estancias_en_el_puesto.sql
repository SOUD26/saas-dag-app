-- Prueba de "quién está en cada puesto", guardado (docs/disenos/estancias-en-el-puesto.md, casos C1 a C18 menos C15e, que va en
-- estancias_en_cualquier_orden.sql). Cada caso usa las puertas de verdad, con los permisos de cada persona, y compara tres cosas: qué quedó
-- guardado, si es lo mismo que hoy se deduce (o la diferencia que el diseño nombra), y si volver a cargar da lo mismo.
-- Corre con un reloj de prueba. Se deshace sola (INFORME). Esperado: todo "ok".
begin;
\ir dos_conexiones/comun/reloj.sql
\ir dos_conexiones/comun/estancias.sql
create temp table informe (n serial, renglon text);
-- p_igual: lo que tiene que decir la comparación con hoy ("igual", o "D3 Sahir Garita").
create function pg_temp.queda(p_caso text, p_espera text, p_igual text default 'igual', p_bien boolean default true) returns void language plpgsql as $$
declare v_hay text := est.hay(); v_difs text := est.difs(); v_carga text := est.recarga();
begin
  insert into informe (renglon) values (p_caso || case when v_hay = p_espera and v_difs = p_igual and v_carga = 'igual' and coalesce(p_bien, false) then ': ok'
    else ' [quedó: ' || v_hay || '; con hoy: ' || v_difs || '; al cargar: ' || v_carga || '; lo demás: ' || coalesce(p_bien::text, 'nulo') || ']: FALLA' end);
end $$;
create function pg_temp.di(p_caso text, p_bien boolean, p_salio text default '') returns void language sql as $$
  insert into informe (renglon) values (p_caso || case when coalesce(p_bien, false) then ': ok' else ' [' || coalesce(p_salio, 'nulo') || ']: FALLA' end) $$;

-- Un acta que se tocó sin señal en el minuto p_toque, con la hora comprobada, y entra ahora.
create function pg_temp.tarde(p_quien text, p_puesto text, p_tipo text, p_toque numeric) returns text language sql as $$
  select est.con_permiso(p_quien, p_puesto, format('select est.pide(%L, %L)', p_quien, format('select ''entró'' from public.record_handover(gen_random_uuid(), %L, %L, ''[]'', p_happened_at => %L, p_clock => %L)', est.i(p_puesto), p_tipo, est.hora(p_toque),
    jsonb_build_object('age_s', round((est.min() - p_toque) * 60), 'sent', reloj.now()))), est.hora(p_toque)) $$;

do $$
declare a text; b text; j jsonb; k jsonb; v uuid; x record;
begin
  -- Recibir, entregar, relevar y cambiar de puesto.
  perform est.mundo(); perform est.entra('Ana', 'Garita');
  perform pg_temp.queda('C1 Ana recibe: empieza su estancia, a esa hora', 'Ana tiene Garita 12:00');
  perform est.mundo(); perform est.entra('Ana', 'Garita'); perform est.va(10); perform est.entrega('Ana', 'Garita');
  perform pg_temp.queda('C2 Ana entrega: termina', 'Ana tuvo Garita 12:00 a 12:10 delivered');
  perform est.mundo(); perform est.entra('Ana', 'Garita'); perform est.va(10); perform est.entra('Beto', 'Garita');
  perform pg_temp.queda('C3 Beto recibe con Ana ahí: la de Ana termina como relevada', 'Ana tuvo Garita 12:00 a 12:10 displaced | Beto tiene Garita 12:10');
  perform est.va(20); perform est.entra('Ana', 'Portón');
  select o.reason || ' ' || to_char(o.at at time zone 'America/Guatemala', 'HH24:MI') into a from public.post_handovers h
    cross join lateral private.post_stay_over(h.post_id, h.id, null, reloj.now()) o where h.actor_id = est.i('Ana') and h.post_id = est.i('Garita');
  perform pg_temp.di('C3 después Ana recibe Portón: si se vuelve a preguntar, Garita terminó por lo primero que pasó', a = 'displaced 12:10', a);
  perform est.mundo(); perform est.entra('Ana', 'Garita'); perform est.va(10); perform est.pasa('Ana', 'Garita', 'Portón');
  perform pg_temp.queda('C4 Ana cambia de puesto: sale de uno y entra al otro', 'Ana tuvo Garita 12:00 a 12:10 delivered | Ana tiene Portón 12:10');

  -- Cubrir.
  foreach a in array array['turno', 'puesto'] loop
    perform est.mundo(a = 'turno'); perform est.va(25); perform est.manda('Juan');
    perform pg_temp.queda('C5 por el ' || a || ', Juan va en camino: no hay estancia', 'nada');
    perform est.va(30); perform est.llega('Juan');
    perform pg_temp.queda('C5 por el ' || a || ', Juan llega: empieza', 'Juan cubre Garita 12:30');
  end loop;
  perform est.mundo(); perform est.va(25); perform est.manda('Juan'); perform est.va(30); perform est.llega('Juan'); perform est.va(35); perform est.entra('Juan', 'Garita');
  perform pg_temp.queda('C6 Juan, que cubría, recibe el puesto: deja de cubrirlo y lo tiene', 'Juan cubrió Garita 12:30 a 12:35 received | Juan tiene Garita 12:35');
  perform est.mundo(); perform est.va(25); perform est.manda('Sahir'); perform est.va(30); perform est.llega('Sahir'); perform est.va(40); perform est.entra('Leo', 'Garita');
  perform pg_temp.queda('C7 Leo recibe: la de Sahir, que cubría, termina', 'Sahir cubrió Garita 12:30 a 12:40 cover_relieved | Leo tiene Garita 12:40');
  perform est.mundo(); perform est.va(25); perform est.manda('Sahir'); perform est.va(30); perform est.llega('Sahir'); perform est.va(40);
  perform est.ya('Sahir', format('select public.shift_cover_leave(%L)', est.i('turno')));
  perform pg_temp.queda('C8 Sahir toca que se va: termina', 'Sahir cubrió Garita 12:30 a 12:40 cover_left');

  -- Tener uno y cubrir otro.
  perform est.mundo(); perform est.entra('Eva', 'Portón'); perform est.va(25); perform est.manda('Eva'); perform est.va(30); perform est.llega('Eva');
  perform pg_temp.queda('C9 Eva tiene Portón y llega a cubrir Garita: las dos cosas', 'Eva tiene Portón 12:00 | Eva cubre Garita 12:30');
  perform est.va(40); perform est.entra('Leo', 'Garita');
  perform pg_temp.queda('C9b Leo recibe Garita: Eva deja de cubrir y sigue teniendo Portón', 'Eva tiene Portón 12:00 | Eva cubrió Garita 12:30 a 12:40 cover_relieved | Leo tiene Garita 12:40');
  perform est.mundo(); perform est.entra('Eva', 'Portón'); perform est.va(25); perform est.manda('Eva'); perform est.va(30); perform est.llega('Eva');
  perform est.va(35); perform est.entra('Beto', 'Portón'); perform est.va(40); perform est.entra('Leo', 'Garita');
  perform pg_temp.queda('C9c mientras Eva cubría, Beto recibió Portón: Eva no queda en ninguno',
    'Eva tuvo Portón 12:00 a 12:35 displaced | Eva cubrió Garita 12:30 a 12:40 cover_relieved | Beto tiene Portón 12:35 | Leo tiene Garita 12:40');
  perform est.mundo(); perform est.entra('Ana', 'Garita'); perform est.va(10); perform est.entra('Ana', 'Bodega');
  perform pg_temp.queda('C10 Ana recibe en otro sitio sin entregar: queda solo en el nuevo (D1)', 'Ana tuvo Garita 12:00 a 12:10 moved | Ana tiene Bodega 12:10', 'D1 Ana Garita');

  -- Lo que termina sin que la persona haga nada.
  perform est.mundo(); perform est.entra('Ana', 'Garita'); perform est.va(10); perform est.cierra('Ana', 'Casa');
  perform pg_temp.queda('C11 la administración cierra el turno', 'Ana tuvo Garita 12:00 a 12:10 admin_closed');
  perform est.mundo(); perform est.entra('Ana', 'Garita'); perform est.va(10); perform est.desactiva('Ana');
  perform pg_temp.queda('C11 desactivan su cuenta', 'Ana tuvo Garita 12:00 a 12:10 deactivated');
  perform est.mundo(); perform est.entra('Ana', 'Garita'); perform est.va(16 * 60); perform private.post_absent_tick();
  perform pg_temp.queda('C11 (regla base 27) a las 16 horas nadie le quita el puesto a quien no entregó, aunque figure ausente', 'Ana tiene Garita 12:00', 'igual',
    exists (select 1 from public.site_log l where l.post_id = est.i('Garita') and l.body like '%Ana debía salir%su turno sigue abierto.'));
  perform est.mundo(); perform est.va(25); perform est.manda('Sahir'); perform est.va(30); perform est.llega('Sahir');
  perform est.va(120 + 1440);  -- su teléfono sigue reportando desde el sitio
  insert into private.cover_presence (user_id, site_id, happened_at, last_fix_at, inside_site, by_phone) values (est.i('Sahir'), est.i('Casa'), reloj.now(), reloj.now(), true, true)
  on conflict (user_id) do update set site_id = excluded.site_id, happened_at = excluded.happened_at, last_fix_at = excluded.last_fix_at, inside_site = true, outside_since = null;
  perform pg_temp.queda('C12 (regla base 28) Sahir cubre y un día después nadie lo relevó: ningún reloj lo saca', 'Sahir cubre Garita 12:30', 'igual', (select count(*) = 1 from private.post_people(est.i('Garita')) where event_id is not null and counts));
  perform est.va(120 + 1440 + 60); perform private.cover_left_check(est.i('Garita'));
  perform pg_temp.queda('C12 (regla base 28) calla una hora: termina porque se fue', 'Sahir cubrió Garita 12:30 a 14:00 cover_left', 'igual', (select count(*) = 0 from private.post_people(est.i('Garita')) where event_id is not null));

  -- Cambian el turno que alguien cubre.
  perform est.mundo(); perform est.va(25); perform est.manda('Sahir'); perform est.va(30); perform est.llega('Sahir'); perform est.va(35);
  perform est.ya('Josselyn', format('update public.shifts set post_id = %L where id = %L returning id', est.i('Portón'), est.i('turno')));
  a := est.hay(); b := est.difs();
  perform pg_temp.di('C13 cambian de puesto el turno que Sahir cubre: sigue en Garita (D3)', a = 'Sahir cubre Garita 12:30' and b = 'D3 Sahir Garita, D3 Sahir Portón', a || '; ' || b);
  perform est.mundo(); perform est.va(25); perform est.manda('Sahir'); perform est.va(30); perform est.llega('Sahir'); perform est.va(35);
  perform est.ya('Josselyn', format('update public.shifts set cancelled = true where id = %L returning id', est.i('turno')));
  perform pg_temp.queda('C13 lo cancelan: sigue, igual que hoy', 'Sahir cubre Garita 12:30');
  perform est.mundo(); perform est.va(25); perform est.manda('Sahir');
  set local session_replication_role = replica; update public.shifts set post_id = null where id = est.i('turno'); set local session_replication_role = origin;
  perform est.va(30); j := est.llega('Sahir');
  perform pg_temp.queda('C14 el turno no dice puesto y el sitio tiene dos: "Llegué" funciona igual y no se anota ninguna (D2)', 'nada', 'igual',
    (j ->> 'ok')::boolean and exists (select 1 from public.shift_events e where e.shift_id = est.i('turno') and e.event = 'cover_arrived'));
  update public.shifts set post_id = est.i('Garita') where id = est.i('turno');
  a := est.hay(); b := est.difs();
  perform pg_temp.di('C14 después le ponen puesto a ese turno: hoy empieza a contar y lo guardado no (D2)', a = 'nada' and b = 'D2 Sahir Garita', a || '; ' || b);

  -- Avisos que entran tarde. Sahir toca en Garita, llega a Bodega, y el primero entra de último.
  perform est.mundo(); perform est.va(5);
  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (gen_random_uuid(), est.i('empresa'), est.i('Norte'), est.i('Bodega'), est.i('Beto'), est.hora(0), est.hora(120)) returning id into v;
  insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail, kind)
  values (est.i('empresa'), est.i('Norte'), est.i('Bodega'), est.i('Beto'), 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'prueba', 'puesto_sin_guarda');
  perform est.va(20); perform est.manda('Sahir');
  perform est.ya('Sahir', format('select public.shift_cover(%L, %L, null, ''prueba'', %L)', v, est.i('Sahir'), est.hora(35)));
  perform est.va(30); perform est.llega('Sahir', null, v); perform est.va(31); j := est.llega('Sahir', 25);
  perform pg_temp.queda('C15 Sahir toca en Garita 12:25 sin señal, llega a Bodega 12:30, y el primero entra 12:31: cuenta en Garita y en ninguno de más',
    'Sahir cubre Garita 12:25 | Sahir cubrió Bodega 12:30 a 12:31 cover_left', 'igual', (j ->> 'ok')::boolean and j ->> 'late' is null);
  perform est.mundo(); perform est.va(20); perform est.manda('Juan'); perform est.va(27); perform est.entra('Juan', 'Portón'); perform est.va(30); perform est.llega('Juan', 25);
  perform pg_temp.queda('C15b Juan toca sin señal, recibe Portón, y el "Llegué" entra de último: está en Portón', 'Juan cubrió Garita 12:25 a 12:27 received | Juan tiene Portón 12:27');
  perform est.mundo(); perform est.entra('Eva', 'Portón'); perform est.va(20); perform est.manda('Eva'); perform est.va(31); perform est.entrega('Eva', 'Portón'); perform est.llega('Eva');
  perform pg_temp.queda('C15c Eva entrega Portón y llega a Garita, y entra junto', 'Eva tuvo Portón 12:00 a 12:31 delivered | Eva cubre Garita 12:31');
  for x in select * from (values ('nada más', 'Juan tiene Bodega 12:30'), ('lo entrega', 'Juan tuvo Bodega 12:30 a 12:40 delivered'), ('lo relevan', 'Juan tuvo Bodega 12:30 a 12:40 displaced | Beto tiene Bodega 12:40'),
      ('la administración le cierra el turno', 'Juan tuvo Bodega 12:30 a 12:40 admin_closed'), ('desactivan su cuenta', 'Juan tuvo Bodega 12:30 a 12:40 deactivated')) z (que, queda) loop
    perform est.mundo(); perform est.va(20); perform est.manda('Juan'); perform est.va(30); perform est.entra('Juan', 'Bodega'); perform est.va(40);
    case x.que when 'lo entrega' then perform est.entrega('Juan', 'Bodega'); when 'lo relevan' then perform est.entra('Beto', 'Bodega');
      when 'la administración le cierra el turno' then perform est.cierra('Juan', 'Norte'); when 'desactivan su cuenta' then perform est.desactiva('Juan'); else null; end case;
    perform est.va(45);
    -- Con la cuenta desactivada la puerta ya lo rechaza; se llama a la función de adentro para ver que tampoco ahí quede cubriendo.
    if x.que = 'desactivan su cuenta' then j := '{"ok": true}'; perform private.cover_arrive_do(est.i('Juan'), est.i('turno'),
        (select e.id from public.shift_events e where e.event = 'covered' and e.shift_id = est.i('turno')), null, true, true, est.hora(25));
    else j := est.llega('Juan', 25); end if;
    a := est.hay(); b := est.difs();
    perform pg_temp.di('C15d Juan toca sin señal, recibe en otro sitio, pasa esto: ' || x.que || ', y entra el aviso: no queda cubriendo Garita',
      a !~ 'Juan cubre' and b = 'igual' and x.queda = regexp_replace(a, 'Juan cubrió Garita 12:25 a 12:30 received \| ', '') and est.recarga() = 'igual', a || '; ' || b);
  end loop;

  -- Lo cambian por otro.
  for x in select * from (values
      ('tocó antes del cambio', 30, 'nada', 'Juan cubre Garita 12:30', true),
      ('tocó después', 38, 'nada', 'nada', false),
      ('tocó antes, pero Eva ya llegó', 30, 'llega Eva', 'Eva cubre Garita 12:40', false),
      ('tocó antes, pero Beto recibió', 30, 'recibe Beto', 'Beto tiene Garita 12:40', false),
      ('tocó antes, pero cancelaron el turno', 30, 'cancelan', 'nada', false)) z (que, toque, pasa, queda, cuenta) loop
    foreach a in array array['turno', 'puesto'] loop
      perform est.mundo(a = 'turno'); perform est.va(25); perform est.manda('Juan'); perform est.va(35); perform est.manda('Eva', true); perform est.va(40);
      case x.pasa when 'llega Eva' then perform est.llega('Eva'); when 'recibe Beto' then perform est.entra('Beto', 'Garita');
        when 'cancelan' then perform est.ya('Josselyn', format('update public.shifts set cancelled = true where id = %L returning id', est.i('turno'))); else null; end case;
      perform est.va(50); j := est.llega('Juan', x.toque);
      perform pg_temp.queda('C15f lo cambian por Eva (por el ' || a || ') y su "Llegué" entra después: ' || x.que, x.queda, 'igual', (j ->> 'late' is null) = x.cuenta);
    end loop;
  end loop;
  perform est.mundo(); perform est.entra('Juan', 'Garita'); perform est.va(25); perform est.manda('Juan'); perform est.va(35); perform est.manda('Eva', true);
  perform est.va(40); perform est.entrega('Juan', 'Garita'); perform est.va(50); perform est.llega('Juan', 30);
  a := est.hay(); b := est.difs();
  perform pg_temp.di('C15g Juan tenía Garita, tocó, lo cambian por Eva, entrega y entra el aviso: no queda en ninguno (D6)',
    a = 'Juan tuvo Garita 12:00 a 12:40 delivered | Juan cubrió Garita 12:30 a 12:40 delivered' and b = 'D6 Juan Garita', a || '; ' || b);

  -- Repeticiones y tiempo.
  perform est.mundo(); v := gen_random_uuid(); a := est.con_permiso('Ana', 'Garita', format('select est.acta(''Ana'', ''Garita'', ''reception'', %L)', v)); perform est.va(2); b := est.acta('Ana', 'Garita', 'reception', v);
  perform pg_temp.queda('C16 el teléfono repite el mismo registro: una sola estancia', 'Ana tiene Garita 12:00', 'igual', a = b);
  perform est.mundo(); perform est.va(25); perform est.manda('Juan'); perform est.va(30); perform est.llega('Juan'); perform est.va(31); k := est.llega('Juan', 30);
  perform pg_temp.queda('C16 el teléfono repite el mismo "Llegué": una sola estancia', 'Juan cubre Garita 12:30', 'igual', (k ->> 'already')::boolean);
  perform est.mundo(); perform est.entra('Ana', 'Garita'); perform est.va(14 * 1440);
  perform pg_temp.queda('C16b catorce días sin volver a recibir: igual que hoy', 'Ana tiene Garita 12:00');
  perform est.va(15 * 1440 + 1);
  perform pg_temp.queda('C16b quince días: hoy deja de contar y la estancia sigue (D5)', 'Ana tiene Garita 12:00', 'D5 Ana Garita');
  perform est.mundo(); perform est.entra('Ana', 'Garita'); perform est.va(10); perform est.entra('Ana', 'Garita');
  perform pg_temp.queda('C16c Ana vuelve a recibir el puesto que ya tiene: la anterior termina y sigue ahí', 'Ana tuvo Garita 12:00 a 12:10 renewed | Ana tiene Garita 12:10');
  -- Dos teléfonos: lo que trabajó antes entra después de que ya recibió otro puesto con señal. No pierde el que tiene, y la historia es la misma en los dos órdenes.
  perform est.mundo(); perform est.va(120); perform est.entra('Ana', 'Portón'); perform est.va(180); a := pg_temp.tarde('Ana', 'Garita', 'reception', 0);
  perform pg_temp.queda('C23 entra la recepción vieja de Garita: Ana sigue en Portón (D7)', 'Ana tuvo Garita 12:00 a 14:00 moved | Ana tiene Portón 14:00', 'D7 Ana Garita, D7 Ana Portón', a = 'entró');
  perform est.mundo(); perform est.va(120); perform est.entra('Ana', 'Portón'); perform est.va(180); a := pg_temp.tarde('Ana', 'Garita', 'reception', 0) || pg_temp.tarde('Ana', 'Garita', 'delivery', 119);
  perform pg_temp.queda('C23 y entra también su entrega vieja (D7)', 'Ana tuvo Garita 12:00 a 13:59 delivered | Ana tiene Portón 14:00', 'D7 Ana Portón', a = 'entróentró');
  perform est.mundo(); perform est.va(180); a := pg_temp.tarde('Ana', 'Garita', 'reception', 0) || pg_temp.tarde('Ana', 'Garita', 'delivery', 119) || pg_temp.tarde('Ana', 'Portón', 'reception', 120);
  perform pg_temp.queda('C23 en el otro orden, la misma historia', 'Ana tuvo Garita 12:00 a 13:59 delivered | Ana tiene Portón 14:00', 'igual', a = 'entróentróentró');
  perform est.mundo(); perform est.va(25); perform est.manda('Juan'); perform est.va(30); perform est.llega('Juan'); perform est.va(60); a := pg_temp.tarde('Juan', 'Portón', 'reception', 5);
  perform pg_temp.queda('C23 quien cubre no deja de cubrir por una recepción de antes (D7)', 'Juan tiene Portón 12:05 | Juan cubre Garita 12:30', 'D7 Juan Garita', a = 'entró');
  perform est.mundo(); perform est.entra('Eva', 'Portón'); perform est.entra('Beto', 'Bodega'); perform est.va(25); perform est.manda('Eva'); perform est.va(30); perform est.llega('Eva');
  perform est.va(35); perform est.entra('Ana', 'Bodega'); a := est.hay(); b := est.recarga();
  perform pg_temp.di('C17 borrar todo y volver a cargar deja a las mismas personas, en los mismos puestos y desde la misma hora',
    b = 'igual' and est.hay() = 'Eva tiene Portón 12:00 | Eva cubre Garita 12:30 | Ana tiene Bodega 12:35' and a = 'Beto tuvo Bodega 12:00 a 12:35 displaced | Eva tiene Portón 12:00 | Eva cubre Garita 12:30 | Ana tiene Bodega 12:35', a || '; ' || b || '; ' || est.hay());
  perform pg_temp.di('C17 la función que cargó el primer día ya no existe', to_regprocedure('private.post_stay_load(timestamptz)') is null);

  -- Permisos.
  for x in select r.rol, q.que, q.orden from (values ('Ana'), ('Sahir'), ('Josselyn')) r (rol), (values
      ('leer', 'select count(*) from public.post_stays'), ('escribir', 'delete from public.post_stays'),
      ('anotar', 'select private.post_stay_open(null, null)'), ('terminar', 'select private.post_stay_close(gen_random_uuid(), now())')) q (que, orden) loop
    a := est.pide(x.rol, x.orden);
    perform pg_temp.di('C18 ' || x.rol || ' no puede ' || x.que, a like 'ERROR 42501%', a);
  end loop;
  select string_agg(r.rol || ' ' || o.que, ', ') into a from unnest(array['anon', 'authenticated', 'service_role']) r (rol)
    cross join lateral (select 'post_stays' as que where has_table_privilege(r.rol, 'public.post_stays', 'select, insert, update, delete, truncate')
      union all select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'private' and (p.proname like 'post\_stay%' or p.proname in ('post_person_lock', 'post_move_lock')) and has_function_privilege(r.rol, p.oid, 'execute')) o;
  perform pg_temp.di('C18 ningún rol tiene permiso sobre la tabla ni sobre sus funciones', a is null, a);
  perform pg_temp.di('C18 la tabla está cerrada también para una política futura', (select relrowsecurity from pg_class where oid = 'public.post_stays'::regclass));
end $$;
do $$ begin raise exception E'\nINFORME:\n%', (select string_agg(renglon, E'\n' order by n) from informe); end $$;
rollback;
