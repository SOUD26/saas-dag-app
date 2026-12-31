-- Todos los órdenes en que pueden entrar los hechos de una persona (docs/disenos/estancias-en-el-puesto.md, caso C15e). La lista escrita a
-- mano se saltó dos veces un "Llegué" sin señal que entra tarde; esta la arma un guion. Juan (o Sahir) va a cubrir y, alrededor de su
-- "Llegué" (cuándo lo toca y cuándo entra), pasan otros hechos en cualquier orden. Después de CADA hecho: lo guardado es lo que hoy se deduce,
-- hora incluida, y volver a cargar da lo mismo. Las únicas diferencias que se aceptan son D1, D4 y D6, con su causa en los datos.
-- Los caminos que empiezan igual se recorren una sola vez, y lo que la base no acepta (entregar sin tener) corta ese camino.
-- Es también el caso C23 de docs/disenos/quien-esta-en-el-puesto.md (regla base 33): lo guardado es de donde la dueña, private.post_people, contesta.
-- Se deshace sola (INFORME). Esperado: todo "ok". En el CI van hasta dos hechos; antes de publicar, tres: psql -v largo=3 -f …
-- Los de dos envíos a la vez son los más largos: los corre, repartidos, dos_conexiones/estancias_en_cualquier_orden.sh con modo y tenia.
\if :{?largo}
\else
  \set largo 2
\endif
\if :{?modo}
\else
  \set modo ''
  \set tenia ''
\endif
begin;
\ir dos_conexiones/comun/reloj.sql
\ir dos_conexiones/comun/estancias.sql
select set_config('prueba.largo', :'largo', true), set_config('prueba.modo', :'modo', true), set_config('prueba.tenia', :'tenia', true) \g /dev/null
create temp table informe (n serial, renglon text);

create function est.envio(p_turno text, p_de uuid default null) returns uuid language sql stable as $$
  select id from public.shift_events where event = 'covered' and shift_id = est.i(p_turno) and (p_de is null or covered_by = p_de) order by happened_at desc limit 1 $$;
create function est.anota(p_event text, p_envio uuid, p_hora timestamptz) returns void language sql as $$
  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, actor_id, ref_id, source_id)
  select company_id, site_id, shift_id, guard_id, p_event, 'app', p_hora, covered_by, id, id from public.shift_events where id = p_envio $$;
create function est.firma(p_quien text, p_puesto text, p_tipo text) returns void language sql as $$
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
  select company_id, site_id, id, p_tipo, est.i(p_quien), reloj.now(), reloj.now() from public.site_posts where id = est.i(p_puesto) $$;

-- Un hecho, anotado como lo deja su puerta (esas se prueban de verdad en estancias_en_el_puesto.sql). Falso = no puede pasar ahora.
-- 'El' es quien va a cubrir. p_que: el turno (Garita, Bodega) o el puesto. p_toque: a qué hora tocó el "Llegué" que entra.
create function est.hecho(p_hecho text, p_que text, p_toque timestamptz) returns boolean language plpgsql as $$
declare
  v_turno text := 'turno ' || p_que;
  v_envio uuid := est.envio(v_turno);
  v_va uuid := (select covered_by from public.shift_events where id = v_envio);
  v_abierto boolean := v_envio is not null and private.cover_open(v_envio);
  v_llego boolean := exists (select 1 from public.shift_events where event = 'cover_arrived' and ref_id = v_envio);
  v_cancelado boolean := (select cancelled from public.shifts where id = est.i(v_turno));
  v_cobertura boolean := coalesce((select notes from public.shifts where id = est.i(v_turno)) like 'Cobertura:%', false);
  v_otro uuid;
  v_hora timestamptz := p_toque;
begin
  case p_hecho
    when 'recibe' then
      perform est.firma('El', p_que, 'reception');
      -- Quien va a ese puesto y lo recibe queda con su llegada marcada en ese momento.
      v_otro := est.envio(v_turno, est.i('El'));
      if private.cover_open(v_otro) and not exists (select 1 from public.shift_events where event = 'cover_arrived' and ref_id = v_otro) then
        perform est.anota('cover_arrived', v_otro, reloj.now()); end if;
    when 'entrega' then
      if not exists (select 1 from public.post_handovers where actor_id = est.i('El') and post_id = est.i(p_que)) then return false; end if;
      perform est.firma('El', p_que, 'delivery');
    when 'Beto recibe' then perform est.firma('Beto', p_que, 'reception');
    when 'le cierran el turno' then
      insert into public.post_holder_ends (company_id, site_id, post_id, reception_id, guard_id, reason, ended_at)
      select h.company_id, h.site_id, h.post_id, h.id, h.actor_id, 'admin_closed', reloj.now()
        from public.site_posts sp cross join lateral est.antes_tenia(sp.id) o join public.post_handovers h on h.id = o.reception_id
       where sp.company_id = est.i('empresa') and o.guard_id = est.i('El') order by o.since desc limit 1;
      return found;
    when 'lo desactivan' then update public.profiles set active = false where id = est.i('El') and active; return found;
    when 'termina su envío', 'termina el de Eva' then
      if not v_abierto or v_va <> est.i(case p_hecho when 'termina su envío' then 'El' else 'Eva' end) then return false; end if;
      perform est.anota('cover_ended', v_envio, reloj.now());
      if v_cobertura then update public.shifts set cancelled = true where id = est.i(v_turno); end if;
    when 'lo cambian' then
      -- A él por Eva, o a Eva por él. Como private.shift_cover_do: un envío nuevo, sin cover_ended.
      if v_cancelado or v_abierto and v_llego then return false; end if;
      v_otro := est.i(case when v_va = est.i('El') then 'Eva' else 'El' end);
      if v_cobertura then update public.shifts set guard_id = v_otro where id = est.i(v_turno); end if;
      insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, actor_id, covered_by, covered_by_name, cover_from, cover_kind, needs_arrival)
      select h.company_id, h.site_id, h.id, h.guard_id, 'covered', 'manual', reloj.now(), est.i('Josselyn'), v_otro, p.full_name, reloj.now(), p.role::text, true
        from public.shifts h, public.profiles p where h.id = est.i(v_turno) and p.id = v_otro;
    when 'llega Eva' then
      if not v_abierto or v_llego or v_va <> est.i('Eva') then return false; end if;
      perform est.anota('cover_arrived', v_envio, reloj.now());
    when 'cancelan el turno' then update public.shifts set cancelled = true where id = est.i(v_turno) and not cancelled; return found;
    when 'pasan 16 horas' then perform private.post_absent_tick();  -- nadie sale del puesto por un reloj (reglas base 27 y 28)
    when 'entra' then
      -- El "Llegué", como public.shift_cover_arrive: si ya lo habían cambiado, cuenta solo si llegó antes.
      if v_va <> est.i('El') then
        v_otro := private.cover_was_first(est.i('El'), est.i(v_turno), v_hora);
        if v_otro is null then return false; end if;
        v_envio := private.cover_keep(v_otro, v_envio, v_hora);
      elsif not v_abierto or v_cancelado and not v_llego then return false;
      else v_hora := greatest(v_hora, (select happened_at from public.shift_events where id = v_envio)); end if;
      -- A un supervisor la llegada a un puesto le termina la cobertura de otro (private.cover_arrive_do).
      if (select cover_kind from public.shift_events where id = v_envio) <> 'guard' then
        perform private.cover_leave(est.i('El'), z.post_id, 'Pasó a cubrir otro puesto.')
           from (select distinct m.post_id from private.my_covers(est.i('El')) m where m.post_id is distinct from est.i(p_que)) z; end if;
      if exists (select 1 from public.shift_events where event = 'cover_arrived' and ref_id = v_envio) then return false; end if;
      perform est.anota('cover_arrived', v_envio, v_hora);
  end case;
  return true;
end $$;

-- Sigue desde aquí por todos los caminos. p_faltan: cuántos hechos quedan; p_avisos: por cada turno al que va, a qué hora tocó (vacío = aún no).
create function est.sigue(p_camino text, p_min int, p_faltan int, p_hechos text[], p_avisos jsonb, out hechos bigint, out malos bigint, out ejemplo text, out nombres jsonb) language plpgsql as $$
declare x record; r record; v_min int; v_camino text; v_mal text; v_d text;
begin
  hechos := 0; malos := 0; nombres := '{}';
  for x in
    select split_part(h, ':', 1) as hecho, split_part(h, ':', 2) as que, null::text as toque from unnest(p_hechos) h where p_faltan > 0
    union all select case when value = 'null' then 'toca' else 'entra' end, key, p_avisos ->> key from jsonb_each(p_avisos)
    union all select 'pasan 16 horas', '', null where p_faltan = 0 and p_avisos = '{}'
  loop
    v_min := p_min + case x.hecho when 'pasan 16 horas' then 960 else 1 end;
    v_camino := p_camino || ', ' || x.hecho || rtrim(' ' || x.que);
    begin
      perform est.va(v_min);
      if x.hecho = 'toca' then
        r := est.sigue(v_camino, v_min, p_faltan, p_hechos, p_avisos || jsonb_build_object(x.que, reloj.now()));
      else
        if not est.hecho(x.hecho, x.que, x.toque::timestamptz) then raise exception using errcode = 'ZZ999'; end if;
        hechos := hechos + 1;
        v_d := est.difs();
        for r in select distinct left(d, 2) as n from unnest(string_to_array(v_d, ', ')) d where v_d <> 'igual' loop
          nombres := nombres || jsonb_build_object(r.n, coalesce((nombres ->> r.n)::int, 0) + 1); end loop;
        v_mal := case when exists (select 1 from unnest(string_to_array(v_d, ', ')) d where v_d <> 'igual' and left(d, 3) not in ('D1 ', 'D4 ', 'D6 ')) then 'con hoy: ' || v_d end;
        -- C8 de docs/disenos/la-estancia-guarda-la-hora-del-toque.md: con un puesto recibido a la vez, y nadie sale antes de entrar.
        if exists (select 1 from public.post_stays s where s.company_id = est.i('empresa') and s.ended_at < s.since)
          or exists (select 1 from public.post_stays s where s.company_id = est.i('empresa') and s.ended_at is null and s.reception_id is not null group by s.guard_id having count(*) > 1)
          then v_mal := concat_ws('; ', v_mal, 'C8: dos puestos a la vez, o sale antes de entrar: ' || est.hay()); end if;
        begin
          v_d := est.recarga();
          raise exception using errcode = 'ZZ999';
        exception when sqlstate 'ZZ999' then if v_d <> 'igual' then v_mal := concat_ws('; ', v_mal, 'al cargar: ' || v_d); end if; end;
        if v_mal is not null then
          malos := malos + 1; ejemplo := coalesce(ejemplo, v_camino || ' → ' || v_mal);
          raise exception using errcode = 'ZZ999';
        end if;
        if p_faltan = 0 and p_avisos = '{}' then raise exception using errcode = 'ZZ999'; end if;
        r := est.sigue(v_camino, v_min, p_faltan - case when x.hecho = 'entra' then 0 else 1 end, p_hechos, case when x.hecho = 'entra' then p_avisos - x.que else p_avisos end);
      end if;
      hechos := hechos + r.hechos; malos := malos + r.malos; ejemplo := coalesce(ejemplo, r.ejemplo);
      select coalesce(jsonb_object_agg(k, coalesce((nombres ->> k)::int, 0) + coalesce((r.nombres ->> k)::int, 0)), '{}') into nombres
        from (select jsonb_object_keys(nombres || r.nombres) as k) z;
      raise exception using errcode = 'ZZ999';
    exception when sqlstate 'ZZ999' then null;
    end;
  end loop;
end $$;

-- p_modo: 'un turno', 'un puesto' (turno "Cobertura"), 'dos sitios' o 'supervisor, dos sitios'. p_tenia: el puesto que ya tenía cuando lo mandaron.
create function est.arma(p_modo text, p_tenia text) returns void language plpgsql as $$
declare v_puesto text;
begin
  perform est.mundo(false);
  insert into est.quien select 'El', id from est.quien where k = case when p_modo like 'supervisor%' then 'Sahir' else 'Juan' end;
  if p_tenia <> 'nada' then perform est.va(1); perform est.firma('El', p_tenia, 'reception'); end if;
  perform est.va(5);
  foreach v_puesto in array case when p_modo like '%dos sitios' then array['Garita', 'Bodega'] else array['Garita'] end loop
    insert into est.quien values ('turno ' || v_puesto, gen_random_uuid());
    insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at, notes)
    select est.i('turno ' || v_puesto), company_id, site_id, id, est.i(case when p_modo = 'un puesto' then 'El' when v_puesto = 'Garita' then 'Leo' else 'Ana' end),
           est.hora(0), est.hora(240), case when p_modo = 'un puesto' then 'Cobertura: prueba' end from public.site_posts where id = est.i(v_puesto);
    insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, actor_id, covered_by, covered_by_name, cover_from, cover_kind, needs_arrival)
    select h.company_id, h.site_id, h.id, h.guard_id, 'covered', 'manual', reloj.now(), est.i('Josselyn'), p.id, p.full_name, reloj.now(), p.role::text, true
      from public.shifts h, public.profiles p where h.id = est.i('turno ' || v_puesto) and p.id = est.i('El');
  end loop;
end $$;
create function est.todos(p_modo text, p_tenia text, p_largo int) returns record language plpgsql as $$
declare
  r record;
  v_hechos text[] := array['Beto recibe:Garita', 'Beto recibe:Portón', 'Beto recibe:Bodega', 'lo desactivan:', 'termina su envío:Garita', 'lo cambian:Garita',
    'llega Eva:Garita', 'termina el de Eva:Garita', 'cancelan el turno:Garita', 'pasan 16 horas:'];
begin
  if p_modo not like 'supervisor%' then v_hechos := v_hechos || array['recibe:Garita', 'recibe:Portón', 'recibe:Bodega', 'entrega:Garita', 'entrega:Portón', 'entrega:Bodega', 'le cierran el turno:']; end if;
  if p_modo like '%dos sitios' then v_hechos := v_hechos || array['termina su envío:Bodega', 'lo cambian:Bodega']; end if;
  perform est.arma(p_modo, p_tenia);
  r := est.sigue(p_modo || ', tenía ' || p_tenia, 5, p_largo, v_hechos, case when p_modo like '%dos sitios' then '{"Garita": null, "Bodega": null}' else '{"Garita": null}' end::jsonb);
  return r;
end $$;

do $$
declare m text; t text; v_largo int := current_setting('prueba.largo')::int; r record; v_def text := pg_get_functiondef('private.post_stay_over(uuid,uuid,uuid,timestamptz)'::regprocedure);
begin
  for m, t in
    select x.m, y.t from unnest(array['un turno', 'un puesto', 'dos sitios', 'supervisor, dos sitios']) with ordinality x (m, o),
           unnest(array['nada', 'Portón', 'Garita', 'Bodega']) with ordinality y (t, o)
     -- El supervisor no recibe puestos: solo empieza sin ninguno.
     where (x.m not like 'supervisor%' or y.t = 'nada')
       and case when current_setting('prueba.modo') = '' then x.m <> 'dos sitios' else (x.m, y.t) = (current_setting('prueba.modo'), current_setting('prueba.tenia')) end
     order by x.o, y.o
  loop
    r := est.todos(m, t, v_largo);
    insert into informe (renglon) values (format('C15e %s, tenía %s: %s hechos comparados, diferencias con nombre %s', m, t, r.hechos, r.nombres)
      || case when r.malos = 0 and r.hechos > 100 then ': ok' else format(' [%s malos; el primero: %s]: FALLA', r.malos, r.ejemplo) end);
  end loop;
  -- La prueba se prueba: si la dueña mirara cuándo entró el "Llegué" y no cuándo se tocó (la falla de la segunda revisión), esto la encuentra.
  if position('coalesce(h.happened_at, h.created_at) >= coalesce(a.happened_at, a.created_at)' in v_def) = 0 then raise exception 'cambió private.post_stay_over: ajuste aquí el cambio malo'; end if;
  execute replace(v_def, 'coalesce(h.happened_at, h.created_at) >= coalesce(a.happened_at, a.created_at)', 'coalesce(h.happened_at, h.created_at) >= a.created_at');
  r := est.todos('un turno', 'nada', 2);
  execute v_def;  -- lo que sigue se mide con la regla buena
  insert into informe (renglon) values ('C15e la misma prueba con la regla mal puesta la encuentra' || case when r.malos > 0 then ': ok' else ' [ninguno malo]: FALLA' end);
end $$;

-- C19 de docs/disenos/la-estancia-guarda-la-hora-del-toque.md: ocho historias de dos y tres guardas, sin señal, en todos los órdenes en que pueden entrar (lo de cada uno, en su orden).
-- t: el minuto en que lo tocó. Todo entra a partir del minuto 480. queda: lo que tiene que quedar escrito, sea cual sea el orden.
create temp table historia (e int primary key, nombre text, queda text);
insert into historia values
  (1, 'a Leo lo relevan sin que entregue', 'Leo tuvo Garita 12:00 a 14:00 displaced | Juan tuvo Garita 14:00 a 18:00 delivered'),
  (2, 'relevo con entrega', 'Leo tuvo Garita 12:00 a 13:55 delivered | Juan tuvo Garita 14:00 a 18:00 delivered'),
  (3, 'tres seguidos sin entregar', 'Eva tuvo Garita 12:00 a 14:00 displaced | Leo tuvo Garita 14:00 a 16:00 displaced | Juan tuvo Garita 16:00 a 18:00 delivered'),
  (4, 'tres seguidos, y la primera entrega cuando ya la relevaron', 'Eva tuvo Garita 12:00 a 14:00 displaced | Leo tuvo Garita 14:00 a 15:50 delivered | Juan tiene Garita 16:00'),
  (5, 'dos que se siguen por dos puestos', 'Leo tuvo Garita 12:00 a 13:40 moved | Leo tuvo Portón 13:40 a 15:20 displaced | Juan tuvo Garita 14:00 a 15:20 moved | Juan tiene Portón 15:20'),
  (6, 'uno que entrega y vuelve a recibir', 'Leo tuvo Garita 12:00 a 14:00 delivered | Juan tuvo Garita 14:00 a 18:00 delivered | Leo tiene Garita 18:00'),
  (7, 'uno que pasa por otro puesto y regresa', 'Leo tuvo Garita 12:00 a 14:00 displaced | Juan tuvo Garita 14:00 a 17:00 displaced | Leo tuvo Portón 14:10 a 17:00 moved | Leo tiene Garita 17:00'),
  (8, 'relevo sin entrega y Juan sigue ahí', 'Leo tuvo Garita 12:00 a 14:00 displaced | Juan tiene Garita 14:00');
create temp table paso (e int, g text, n int, p text, k text, t numeric);
insert into paso values
  (1,'Leo',1,'Garita','reception',0), (1,'Juan',1,'Garita','reception',120), (1,'Juan',2,'Garita','delivery',360),
  (2,'Leo',1,'Garita','reception',0), (2,'Leo',2,'Garita','delivery',115), (2,'Juan',1,'Garita','reception',120), (2,'Juan',2,'Garita','delivery',360),
  (3,'Eva',1,'Garita','reception',0), (3,'Leo',1,'Garita','reception',120), (3,'Juan',1,'Garita','reception',240), (3,'Juan',2,'Garita','delivery',360),
  (4,'Eva',1,'Garita','reception',0), (4,'Eva',2,'Garita','delivery',300), (4,'Leo',1,'Garita','reception',120), (4,'Leo',2,'Garita','delivery',230), (4,'Juan',1,'Garita','reception',240),
  (5,'Leo',1,'Garita','reception',0), (5,'Leo',2,'Portón','reception',100), (5,'Juan',1,'Garita','reception',120), (5,'Juan',2,'Portón','reception',200),
  (6,'Leo',1,'Garita','reception',0), (6,'Leo',2,'Garita','delivery',120), (6,'Juan',1,'Garita','reception',120), (6,'Juan',2,'Garita','delivery',360), (6,'Leo',3,'Garita','reception',360),
  (7,'Leo',1,'Garita','reception',0), (7,'Leo',2,'Portón','reception',130), (7,'Juan',1,'Garita','reception',120), (7,'Leo',3,'Garita','reception',300),
  (8,'Leo',1,'Garita','reception',0), (8,'Juan',1,'Garita','reception',120);
-- El turno de cada uno: sin él nadie recibe.
create temp table turno_de (e int, g text, p text, de numeric, a numeric);
insert into turno_de values (1,'Leo','Garita',0,120), (1,'Juan','Garita',120,400), (2,'Leo','Garita',0,120), (2,'Juan','Garita',120,400),
  (3,'Eva','Garita',0,120), (3,'Leo','Garita',120,240), (3,'Juan','Garita',240,400), (4,'Eva','Garita',0,120), (4,'Leo','Garita',120,240), (4,'Juan','Garita',240,600),
  (5,'Leo','Garita',0,100), (5,'Leo','Portón',100,200), (5,'Juan','Garita',120,200), (5,'Juan','Portón',200,600), (6,'Leo','Garita',0,120), (6,'Juan','Garita',120,360), (6,'Leo','Garita',360,600),
  (7,'Leo','Garita',0,120), (7,'Juan','Garita',120,300), (7,'Leo','Portón',130,300), (7,'Leo','Garita',300,600), (8,'Leo','Garita',0,120), (8,'Juan','Garita',120,600);
do $$
declare h record; x record; z record; v_n int; v_mal int; v_ej text; v_total int := 0; v_hay text; v_mal_uno boolean;
begin
  if current_setting('prueba.modo') <> '' then return; end if;  -- repartida por modos, esta parte ya corrió
  for h in select * from historia order by e loop
    v_n := 0; v_mal := 0; v_ej := null;
    for x in with recursive o (ks, n) as (
        select array[]::text[], 0
        union all select o.ks || (p.g || p.n), o.n + 1 from o join paso p on p.e = h.e and p.g || p.n <> all (o.ks) and (p.n = 1 or p.g || (p.n - 1) = any (o.ks)))
      select ks from o where n = (select count(*) from paso where e = h.e)
    loop
      perform est.mundo(false);
      insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at)
      select gen_random_uuid(), sp.company_id, sp.site_id, sp.id, est.i(d.g), est.hora(d.de), est.hora(d.a) from turno_de d join public.site_posts sp on sp.id = est.i(d.p) where d.e = h.e;
      for z in select p.*, u.i from unnest(x.ks) with ordinality u (k, i) join paso p on p.e = h.e and p.g || p.n = u.k order by u.i loop
        perform est.va(480 + z.i * 0.2);
        perform est.ya(z.g, format('select r_id from public.record_handover(gen_random_uuid(), %L, %L, ''[]'', p_happened_at => %L, p_clock => %L)', est.i(z.p), z.k, est.hora(z.t),
          jsonb_build_object('age_s', round((est.min() - z.t) * 60), 'sent', reloj.now())));
      end loop;
      v_n := v_n + 1; v_hay := est.hay();
      -- La misma historia, y quien contesta "quién está" dice las mismas personas que lo guardado.
      if v_hay <> h.queda or (select count(*) from public.site_posts sp cross join lateral private.post_people(sp.id) g where sp.company_id = est.i('empresa') and g.reception_id is not null)
                             <> (select count(*) from public.post_stays s where s.company_id = est.i('empresa') and s.ended_at is null)
        then v_mal := v_mal + 1; v_ej := coalesce(v_ej, array_to_string(x.ks, ', ') || ' → ' || v_hay); end if;
    end loop;
    v_total := v_total + v_n;
    insert into informe (renglon) values (format('C19 %s, en sus %s órdenes: una sola historia', h.nombre, v_n) || case when v_mal = 0 and v_n > 0 then ': ok' else format(' [%s distintas; la primera: %s]: FALLA', v_mal, v_ej) end);
  end loop;
  insert into informe (renglon) values ('C19 son 73 órdenes' || case when v_total = 73 then ': ok' else ' [' || v_total || ']: FALLA' end);

  -- C22 del mismo diseño: Juan tenía Garita y además la cubría; Beto la recibe.
  perform est.mundo(); perform est.entra('Juan', 'Garita'); perform est.va(25); perform est.manda('Juan'); perform est.va(30); perform est.llega('Juan');
  v_n := (select count(*) from public.post_stays s where s.guard_id = est.i('Juan') and s.ended_at is null);
  perform est.va(40); perform est.entra('Beto', 'Garita');
  v_mal := (select count(*) from public.push_outbox o where o.user_id = est.i('Juan') and o.kind = 'post_lost' and o.title = 'Ya no tiene el puesto');
  insert into informe (renglon) values ('C22 quien tenía y además cubría el mismo puesto, y otro lo recibe: queda desplazado, sale de los dos y se le avisa una vez'
    || case when v_n = 2 and v_mal = 1 and est.abiertas() = 'Beto tiene Garita'
                 and exists (select 1 from public.post_holder_ends n where n.guard_id = est.i('Juan') and n.reason = 'displaced' and n.by_guard_id = est.i('Beto')) then ': ok'
            else format(' [tenía %s; avisos %s; %s]: FALLA', v_n, v_mal, est.hay()) end);

  -- C31 de docs/disenos/entra-quien-tiene-turno.md: Garita es de Leo y Sahir mandó a Eva. Sin señal, Leo recibe a las 12:10 y Eva a las 12:20; cada uno
  -- entrega más tarde. Nunca están escritos los dos a la vez, y gana Leo, en los seis órdenes en que pueden entrar. Solo si lo de Eva entró completo,
  -- con su entrega, antes que lo de Leo, lo que ella ya terminó no se le quita: Leo queda hasta que ella recibió.
  v_n := 0; v_mal := 0; v_ej := null;
  for x in with recursive o (ks) as (select array[]::text[] union all
      select o.ks || q.k from o, (values ('Leo reception 10', null), ('Leo delivery 100', 'Leo reception 10'), ('Eva reception 20', null), ('Eva delivery 90', 'Eva reception 20')) q (k, antes)
       where q.k <> all (o.ks) and (q.antes is null or q.antes = any (o.ks))) select ks from o where cardinality(ks) = 4
  loop
    perform est.mundo(); perform est.manda('Eva'); v_hay := '';
    for z in select split_part(k, ' ', 1) as g, split_part(k, ' ', 2) as k, split_part(k, ' ', 3)::numeric as t, i from unnest(x.ks) with ordinality u (k, i) order by i loop
      perform est.va(110 + z.i * 0.2);
      perform est.pide(z.g, format('select r_id from public.record_handover(gen_random_uuid(), %L, %L, ''[]'', p_happened_at => %L, p_clock => %L)', est.i('Garita'), z.k, est.hora(z.t),
        jsonb_build_object('age_s', round((est.min() - z.t) * 60), 'sent', reloj.now())));
      if exists (select 1 from public.post_stays a join public.post_stays b on b.post_id = a.post_id and b.guard_id > a.guard_id
                  where a.company_id = est.i('empresa') and greatest(a.since, b.since) < least(coalesce(a.ended_at, 'infinity'), coalesce(b.ended_at, 'infinity'))) then v_hay := 'dos a la vez: ' || est.hay(); end if;
    end loop;
    v_n := v_n + 1;
    v_mal_uno := v_hay <> '' or est.hay() not like (case when array_position(x.ks, 'Eva delivery 90') < array_position(x.ks, 'Leo reception 10')
      then 'Leo tuvo Garita 12:10 a 12:20 displaced |%Eva tuvo Garita 12:20 a 13:30 delivered' else 'Leo tuvo Garita 12:10 a 13:40 delivered%' end);
    if v_mal_uno then v_mal := v_mal + 1; v_ej := coalesce(v_ej, array_to_string(x.ks, ', ') || ' → ' || coalesce(nullif(v_hay, ''), est.hay())); end if;
  end loop;
  insert into informe (renglon) values ('C31 (regla base 33) dos reciben sin señal el mismo puesto: gana quien recibió primero y nunca hay dos a la vez, en los seis órdenes'
    || case when v_n = 6 and v_mal = 0 then ': ok' else format(' [%s de %s; el primero: %s]: FALLA', v_mal, v_n, v_ej) end);
end $$;
do $$ begin raise exception E'\nINFORME:\n%', (select string_agg(renglon, E'\n' order by n) from informe); end $$;
rollback;
