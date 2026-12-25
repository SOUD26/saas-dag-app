-- La ronda de cada guarda, para verla sobre el sitio (vista 3D). Monitoreo también la ve: contrato de rondas, P2.
-- Diseño: docs/disenos/vista-ver-su-ronda.md

-- Una ronda cerrada conserva los puntos que tenía al cerrarse. Hasta hoy private.patrol_round_point_ids miraba siempre los de hoy: con
-- quitar o mover el punto que faltó, una ronda no hecha quedaba "2 de 2". Lo escribe solo el disparador de abajo.
-- Con gente adentro: la columna va vacía y es instantánea, pero hay que tomar la tabla. Se espera 2 segundos por ella; si no se puede, se
-- suelta la fila, se dejan 3 segundos para que entre lo que estaba esperando y se vuelve a intentar, hasta 10 veces.
do $$
declare
  v_antes text := current_setting('lock_timeout');
begin
  perform set_config('lock_timeout', '2s', true);
  for i in 1..10 loop
    begin
      lock table public.patrol_rounds in access exclusive mode;
      perform set_config('lock_timeout', v_antes, true);
      return;
    exception when lock_not_available then
      raise notice 'La tabla de rondas está ocupada: intento % de 10', i;
    end;
    if i < 10 then perform pg_sleep(3); end if;
  end loop;
  raise exception 'La tabla de rondas siguió ocupada después de 10 intentos: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;
alter table public.patrol_rounds add column if not exists point_ids uuid[];
comment on column public.patrol_rounds.point_ids is 'Los puntos que tenía al cerrarse. Nulo: sigue abierta, o se cerró antes de que existiera esta columna.';

-- barrera: quita líneas de private.patrol_round_point_ids: la condición de siempre queda para la abierta; la cerrada usa los que guardó
create or replace function private.patrol_round_point_ids(p_round uuid) returns setof uuid
language sql stable security definer set search_path = '' as $$
  select p.id from public.patrol_rounds r
    join public.patrol_points p on p.site_id = r.site_id
   where r.id = p_round
     and case when r.point_ids is not null then p.id = any (r.point_ids)
              else p.active and (not r.zoned or p.post_id is not distinct from r.post_id) end
$$;

create or replace function private.trg_patrol_round_points() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  new.point_ids := array(select private.patrol_round_point_ids(new.id));
  return new;
end $$;
revoke all on function private.trg_patrol_round_points() from public, anon, authenticated;
drop trigger if exists patrol_round_points on public.patrol_rounds;
create trigger patrol_round_points before update of status on public.patrol_rounds
  for each row when (old.status = 'pending' and new.status <> 'pending') execute function private.trg_patrol_round_points();

-- Dueña de "quién puede ver las rondas de este sitio": quien lo administra o supervisa, y quien hace de monitoreo en su empresa.
-- El módulo se pregunta aquí: private.monitor_company no lo mira, y apagarlo no termina las coberturas abiertas.
create or replace function private.can_see_rounds(p_site uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select private.photo_manages_site(s.id)
        or (s.company_id = private.monitor_company() and private.module_on(s.company_id, 'monitoreo'))
      from public.sites s where s.id = p_site), false)
$$;
revoke all on function private.can_see_rounds(uuid) from public, anon;
grant execute on function private.can_see_rounds(uuid) to authenticated;

-- Los puntos de ronda de un sitio, sus rondas de 24 horas con cada punto leído, y las lecturas sueltas. Solo lee, y nunca da el código
-- de un QR. Guarda lo que se leyó y a qué hora: por dónde caminó el guarda no está en la base.
create or replace function public.site_rounds(p_site uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_company uuid;
  v_desde constant timestamptz := now() - interval '24 hours';
begin
  if not private.can_see_rounds(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select company_id into v_company from public.sites where id = p_site;
  if not private.module_on(v_company, 'rondas') then
    return jsonb_build_object('estado', 'sin_modulo', 'by_post', false, 'manages', private.photo_manages_site(p_site), 'puntos', '[]'::jsonb, 'rondas', '[]'::jsonb, 'lecturas', '[]'::jsonb);
  end if;
  return jsonb_build_object(
    'estado', case when exists (select 1 from public.patrol_settings ps where ps.site_id = p_site and ps.enabled)
                   then 'encendidas' else 'apagadas' end,
    'by_post', private.patrol_zoned(p_site),
    'manages', private.photo_manages_site(p_site),
    'puntos', coalesce((
      select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'post_id', p.post_id, 'lat', p.lat, 'lng', p.lng)
                       order by p.sort_order, p.created_at, p.id)
        from public.patrol_points p where p.site_id = p_site and p.active), '[]'::jsonb),
    'rondas', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', r.id, 'post_id', r.post_id, 'post', (select sp.name from public.site_posts sp where sp.id = r.post_id), 'guard_id', r.guard_id, 'due_at', r.due_at, 'expires_at', r.expires_at,
               'status', r.status, 'held', r.status = 'pending' and r.held_at is not null,
               'total', case when r.status = 'pending' then jsonb_array_length(x.puntos) else r.points_total end,
               'alert_open', (select private.alert_status(a) not in ('cerrada', 'resuelta') from public.alerts a where a.id = r.alert_id),
               'points', x.puntos)
             order by r.due_at desc, r.id)
        from (select pr.*, row_number() over (partition by pr.post_id order by pr.due_at desc, pr.id) as n
                from public.patrol_rounds pr
               where pr.site_id = p_site and pr.status <> 'cancelled' and (pr.due_at > v_desde or pr.status = 'pending')) r
       cross join lateral (
         select coalesce(jsonb_agg(jsonb_build_object(
                  'id', p.id, 'name', p.name, 'lat', p.lat, 'lng', p.lng,
                  'at', l.scanned_at, 'by', l.guard_id, 'method', l.method, 'late', coalesce(l.offline, false), 'far', coalesce(l.outside, false),
                  'attempt', f.intento)
                order by p.sort_order, p.created_at, p.id), '[]'::jsonb) as puntos
           from public.patrol_points p
           left join lateral (select s.scanned_at, s.guard_id, s.method, s.offline, s.outside from public.patrol_scans s
                               where s.round_id = r.id and s.point_id = p.id order by s.scanned_at, s.id limit 1) l on true
           -- La última lectura que no contó, y por qué. private.patrol_record ya lo decidió al recibirla: aquí solo se lee lo que anotó.
           left join lateral (
             select jsonb_build_object('at', s.scanned_at, 'by', s.guard_id, 'why', y.why) as intento
               from public.patrol_scans s
              cross join lateral (select case
                      when s.is_mocked then 'ubicacion_falsa' when s.time_review then 'hora_vieja'
                      when s.attempt_round_id = r.id then 'lejos' when s.attempt_round_id is null then 'otro_puesto' end as why) y
              where s.site_id = p_site and s.round_id is null and s.point_id = p.id and y.why is not null
                and s.scanned_at >= r.due_at and s.created_at >= r.created_at
                -- De una con hora vieja no se sabe la hora, solo que fue antes de la anotada: puede ser de cualquiera que ya había empezado.
                and s.scanned_at <= r.expires_at + case y.why when 'hora_vieja' then interval '12 hours' else interval '5 minutes' end
              order by s.scanned_at desc, s.id limit 1) f on l.scanned_at is null
          where p.id in (select private.patrol_round_point_ids(r.id))) x
       where r.n <= 12), '[]'::jsonb),
    'lecturas', coalesce((
      select jsonb_agg(jsonb_build_object('guard_id', s.guard_id, 'name', p.name, 'scanned_at', s.scanned_at, 'lat', s.lat, 'lng', s.lng)
                       order by s.scanned_at desc, s.id)
        from (select * from public.patrol_scans ps where ps.site_id = p_site and ps.scanned_at >= v_desde
               order by ps.scanned_at desc, ps.id limit 500) s
        join public.patrol_points p on p.id = s.point_id), '[]'::jsonb));
end $$;
revoke all on function public.site_rounds(uuid) from public, anon;
grant execute on function public.site_rounds(uuid) to authenticated;
