-- Cambiar la clave de alguien cierra su sesión en el teléfono (Isaac, 2026-12-18).
-- Problema: al cambiar la clave el servidor revoca las sesiones, pero el teléfono sigue con su token de acceso
-- (vale ~1 hora) y con la ficha guardada, así que la app seguía abierta. Ahora:
--   1. Cada usuario tiene un "número de sesión" (public.session_epochs.epoch). Sube solo cada vez que cambia su clave,
--      sea quien sea quien la cambie (el administrador desde la app, el súper admin, o la propia persona).
--   2. La app lo pregunta (my_session_epoch) al abrir, al volver a primer plano y cada minuto; si cambió desde que
--      entró, pasa a la pantalla "Su clave cambió" (sin cerrar el turno: el turno sigue abierto en el servidor).
--   3. Al guarda además le llega un aviso de datos kind='wake' (mismo carril que "despertar el latido") para que lo
--      compruebe al instante aunque tenga la app en segundo plano.
-- No cambia permisos: la tabla no la lee nadie directo; solo la función my_session_epoch() da el número propio.
-- Nunca bloquea el cambio de clave: todo lo de aviso/bitácora va en begin…exception.

create table if not exists public.session_epochs (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  epoch      int not null default 0,
  changed_at timestamptz not null default now()
);
alter table public.session_epochs enable row level security;
revoke all on public.session_epochs from anon, authenticated;

create or replace function public.my_session_epoch()
returns int
language sql stable security definer set search_path = '' as $$
  select coalesce((select e.epoch from public.session_epochs e where e.user_id = auth.uid()), 0)
$$;
revoke execute on function public.my_session_epoch() from public, anon;
grant execute on function public.my_session_epoch() to authenticated;

create or replace function private.password_changed()
returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_epoch int;
  v_company uuid;
  v_role public.app_role;
begin
  insert into public.session_epochs as e (user_id, epoch, changed_at)
  values (new.id, 1, now())
  on conflict (user_id) do update set epoch = e.epoch + 1, changed_at = now()
  returning e.epoch into v_epoch;

  begin
    select p.company_id, p.role into v_company, v_role from public.profiles p where p.id = new.id;
    if v_company is not null then
      -- Quién la cambió no se sabe aquí (la función de administración usa la llave de servicio): solo el hecho, nunca la clave.
      insert into public.audit_log (company_id, actor, action, target_user, detail)
      values (v_company, auth.uid(), 'password_changed', new.id, 'sesión del teléfono invalidada (número ' || v_epoch || ')');
    end if;
    if v_role = 'guard' then
      perform private.push_enqueue(new.id, v_company, 'wake', 'Despertar', '',
                                   'session-epoch:' || new.id || ':' || v_epoch,
                                   '{}'::jsonb, interval '30 minutes');
    end if;
  exception when others then
    null; -- el número de sesión ya subió; el aviso y la bitácora nunca deshacen el cambio de clave
  end;
  return null;
end $$;
revoke execute on function private.password_changed() from public, anon, authenticated;

drop trigger if exists trg_password_changed on auth.users;
create trigger trg_password_changed
  after update of encrypted_password on auth.users
  for each row
  when (old.encrypted_password is distinct from new.encrypted_password)
  execute function private.password_changed();
