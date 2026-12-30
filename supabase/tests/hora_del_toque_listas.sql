-- Lo que llega tarde sale arriba, no enterrado (docs/disenos/la-hora-del-toque.md, caso C19). Las tres listas de bitácora ordenan y cortan por la
-- hora en que entró cada una, la misma con que cuenta public.novelty_counts. Las dos de la app (lib/) se miran aquí con su misma consulta,
-- y que la app pida ese orden lo mira test/hora_sin_comprobar_test.dart. Se deshace al final. Esperado: todo "ok".
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
\ir dos_conexiones/comun/latido.sql

do $$
declare
  c latido.caso; r text := ''; k uuid := gen_random_uuid(); v uuid; n int; p text;
begin
  c := latido.caso();
  -- 60 novedades de las últimas 29 horas, que ya estaban antes de que Beto recuperara la señal.
  insert into public.site_log (id, company_id, site_id, author_id, category, body, happened_at, created_at)
  select gen_random_uuid(), c.co, c.s, c.g, 'novedad', 'Novedad ' || i, now() - make_interval(mins => 5 + 25 * i), now() - make_interval(mins => 5 + 25 * i) from generate_series(1, 60) i;
  insert into public.site_log_seen (user_id, site_id, seen_at) values (c.sup, c.s, now() - interval '1 minute');
  perform set_config('request.jwt.claims', json_build_object('sub', c.g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.add_log_entry(k, c.s, null, 'novedad', 'La de hace 30 horas', now() - interval '30 hours');
  reset role;

  perform set_config('request.jwt.claims', json_build_object('sub', c.sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select s.id into v from public.site_novelties(c.s) s limit 1;
  select unseen into n from public.novelty_counts() where site_id = c.s;
  r := pg_temp.t(r, 'C19 la de hace 30 h, que entró recién, sale primera en las novedades del sitio', v = k);
  r := pg_temp.t(r, 'C19 ... y es la misma que cuenta el contador', n = 1 and (select count(*) = 1 and bool_and(s.id = k) from public.site_novelties(c.s) s where s.is_new));
  r := pg_temp.t(r, 'C19 ... y sigue diciendo a qué hora fue', (select s.happened_at = now() - interval '30 hours' from public.site_novelties(c.s) s where s.id = k));
  select l.id into v from public.site_log l where l.site_id = c.s order by l.created_at desc limit 1;
  r := pg_temp.t(r, 'C19 en la bitácora del sitio también', v = k);
  perform set_config('request.jwt.claims', json_build_object('sub', c.g, 'role', 'authenticated')::text, true);
  select l.id into v from public.site_log l where l.site_id = c.s order by l.created_at desc limit 1;
  reset role;
  r := pg_temp.t(r, 'C19 y en la del guarda', v = k);
  -- Con muchas filas de otros sitios, la lista sale por el índice y no ordenando todo.
  set local enable_seqscan = off;
  for p in execute format('explain select id from public.site_log where site_id = %L order by created_at desc limit 20', c.s) loop
    if p like '%site_log_entered_idx%' then n := -7; end if;
  end loop;
  r := pg_temp.t(r, 'C19 el orden nuevo tiene su índice', n = -7);

  raise exception E'\nINFORME la hora del toque, listas:%', r;
end $$;
