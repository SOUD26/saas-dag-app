-- Turnos para las pruebas: nadie recibe ni inicia sin uno (docs/disenos/entra-quien-tiene-turno.md). Van a pg_temp y no dejan nada en la base.

-- Le carga un turno en ese puesto, de hace una hora a dentro de ocho si no se dice otra cosa.
create or replace function pg_temp.con_turno(p_guarda uuid, p_puesto uuid, p_desde interval default '-1 hour', p_hasta interval default '8 hours') returns uuid language sql as $$
  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at)
  select gen_random_uuid(), sp.company_id, sp.site_id, sp.id, p_guarda, now() + p_desde, now() + p_hasta from public.site_posts sp where sp.id = p_puesto returning id $$;

-- Los turnos de dos guardas quedan cruzados, como si se hubieran cargado así desde el principio: para medir solo lo que hacen sus teléfonos.
create or replace function pg_temp.cruza(p_uno uuid, p_otro uuid) returns void language plpgsql as $$
declare a public.shifts; b public.shifts;
begin
  select * into a from public.shifts where id = p_uno; select * into b from public.shifts where id = p_otro;
  set local session_replication_role = replica;
  update public.shifts set starts_at = starts_at + interval '9 years', ends_at = ends_at + interval '9 years' where id = a.id;
  update public.shifts set post_id = a.post_id where id = b.id;
  update public.shifts set post_id = b.post_id, starts_at = a.starts_at, ends_at = a.ends_at where id = a.id;
  set local session_replication_role = origin;
end $$;

-- Quien manda le da a este guarda el puesto desde ya: el turno que otro tenga ahí termina ahora, y el suyo empieza; a quien van a relevar por estar cubriendo no se le toca, como en la app. Si ya puede entrar (lo tiene, tiene su turno o lo mandaron a cubrir), nada.
create or replace function pg_temp.dale_turno(p_guarda uuid, p_puesto uuid, p_hasta interval default '8 hours') returns void language plpgsql as $$
declare v_quien text := current_setting('request.jwt.claims', true);
begin
  if not exists (select 1 from public.site_posts sp cross join lateral (select count(*) filter (where e.ok and e.post_id = sp.id) as n from private.post_entry(p_guarda, sp.site_id, now()) e) q
                  where sp.id = p_puesto and q.n = 0) then return; end if;
  perform set_config('request.jwt.claims', '{}', true);
  set local session_replication_role = replica;
  update public.shifts set ends_at = now() where post_id = p_puesto and not cancelled and not is_cover and starts_at < now() and ends_at > now();
  update public.shifts set cancelled = true where (post_id = p_puesto or guard_id = p_guarda) and not cancelled and starts_at >= now() and starts_at < now() + p_hasta;
  set local session_replication_role = origin;
  update public.site_posts set guards_required = 1 where id = p_puesto and guards_required = 0;  -- un puesto que no pide a nadie no lleva turno
  perform pg_temp.con_turno(p_guarda, p_puesto, '0', p_hasta);
  perform set_config('request.jwt.claims', v_quien, true);
end $$;

-- La administración le pasa ese turno a otro guarda. Vale desde siempre: dentro de una sola transacción no hay un "antes" del cambio.
create or replace function pg_temp.pasa_turno(p_turno uuid, p_guarda uuid) returns void language plpgsql as $$
begin
  set local session_replication_role = replica;
  update public.shifts set guard_id = p_guarda where id = p_turno;
  set local session_replication_role = origin;
end $$;
-- El turno que este guarda tiene ahora es de este otro puesto. Como pasa_turno, vale desde siempre.
create or replace function pg_temp.turno_en(p_guarda uuid, p_puesto uuid) returns void language plpgsql as $$
begin
  set local session_replication_role = replica;
  update public.shifts set post_id = p_puesto where guard_id = p_guarda and not cancelled and starts_at <= now() and ends_at > now();
  set local session_replication_role = origin;
end $$;
-- El puesto le toca a este guarda, a cualquier hora: su turno de ahora y el que otro tenga ahí quedan cancelados, y el suyo vale desde hace una hora.
-- Sin mirar el horario del puesto ni quién la llama: para pruebas que miden otra cosa y corren con la sesión de la persona.
create or replace function pg_temp.le_toca(p_guarda uuid, p_puesto uuid) returns void language plpgsql security definer as $$
begin
  set local session_replication_role = replica;
  update public.shifts set cancelled = true where (guard_id = p_guarda or post_id = p_puesto) and not cancelled and starts_at <= now() and ends_at > now();
  perform pg_temp.con_turno(p_guarda, p_puesto);
  set local session_replication_role = origin;
end $$;
-- El turno que este guarda tiene ahora sigue en este otro puesto desde hace ese rato, como queda cuando se lo cambia quien manda.
create or replace function pg_temp.sigue_en(p_guarda uuid, p_puesto uuid, p_hace interval) returns void language plpgsql as $$
declare v public.shifts;
begin
  select * into v from public.shifts where guard_id = p_guarda and not cancelled and starts_at < now() - p_hace and ends_at > now() - p_hace;
  set local session_replication_role = replica;
  update public.shifts set ends_at = now() - p_hace, part_of = v.id where id = v.id;
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at, part_of) values (v.company_id, v.site_id, p_puesto, p_guarda, now() - p_hace, v.ends_at, v.id);
  set local session_replication_role = origin;
end $$;
-- Nadie recibe sin turno: si a este guarda no le toca ese puesto desde hace tantos minutos, quien manda lo envía a cubrir el turno que haya ahí,
-- y si no hay ninguno le carga el suyo. Se anota sin que ninguna alerta reaccione: para pruebas que miden lo que pasa al recibir.
create or replace function pg_temp.le_dan(g uuid, p_post uuid, p_min int default 0) returns void language plpgsql as $f$
declare c public.shifts; v_at timestamptz := now() - make_interval(mins => p_min);
begin
  if exists (select 1 from public.site_posts sp cross join lateral private.post_entry(g, sp.site_id, v_at) e where sp.id = p_post and e.post_id = p_post and e.ok) then return; end if;
  select * into c from public.shifts where post_id = p_post and not cancelled and starts_at <= v_at and ends_at > v_at;
  set local session_replication_role = replica;
  if found then
    insert into public.shift_events (company_id, site_id, shift_id, event, via, happened_at, actor_id, covered_by, covered_by_name, cover_kind, needs_arrival)
    select c.company_id, c.site_id, c.id, 'covered', 'app', v_at, g, g, p.full_name, 'guard', true from public.profiles p where p.id = g;
  else
    update public.shifts set cancelled = true where (guard_id = g or post_id = p_post) and not cancelled and ends_at > v_at - interval '1 minute' and starts_at < now() + interval '8 hours';
    perform pg_temp.con_turno(g, p_post, make_interval(mins => -p_min - 1));
  end if;
  set local session_replication_role = origin;
end $f$;
