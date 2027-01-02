-- Seguridad S8: freno de intentos en las dos puertas públicas (gate-link y resident-invite).
-- Las dos funciones de borde se llaman SIN sesión; su "llave" es un código/enlace. Sin freno se pueden probar claves
-- sin parar. Este contador lo decide la base (solo service_role, que es lo que usan las funciones de borde):
--   · por IP:  15 intentos cada 10 min por puerta
--   · global: 200 intentos por minuto por puerta (protege si el atacante cambia de IP)
-- Solo cuenta los intentos que dejó pasar (la tabla no crece sin límite aunque lo golpeen) y se limpia sola.
create table if not exists private.door_attempts (
  id   bigint generated always as identity primary key,
  door text not null check (door in ('gate-link', 'resident-invite')),
  ip   text not null,
  at   timestamptz not null default now()
);
create index if not exists door_attempts_lookup_idx on private.door_attempts (door, ip, at desc);
create index if not exists door_attempts_at_idx on private.door_attempts (door, at desc);
alter table private.door_attempts enable row level security;
revoke all on private.door_attempts from public, anon, authenticated;

create or replace function public.door_attempt(p_door text, p_ip text) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  v_ip text := left(coalesce(nullif(trim(p_ip), ''), '?'), 64);
begin
  if p_door is null or p_door not in ('gate-link', 'resident-invite') then
    raise exception 'puerta inválida' using errcode = '22023';
  end if;
  -- Serializa por puerta para que dos llamadas a la vez no se cuelen por encima del tope.
  perform pg_advisory_xact_lock(hashtext('door:' || p_door));
  if (select count(*) from private.door_attempts where door = p_door and ip = v_ip and at > now() - interval '10 minutes') >= 15
     or (select count(*) from private.door_attempts where door = p_door and at > now() - interval '1 minute') >= 200 then
    return false;
  end if;
  insert into private.door_attempts (door, ip) values (p_door, v_ip);
  if random() < 0.02 then
    delete from private.door_attempts where at < now() - interval '1 day';
  end if;
  return true;
end $$;
revoke execute on function public.door_attempt(text, text) from public, anon, authenticated;
grant execute on function public.door_attempt(text, text) to service_role;
