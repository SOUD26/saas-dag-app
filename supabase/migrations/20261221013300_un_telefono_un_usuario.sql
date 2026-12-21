-- Un teléfono = un usuario (PR 1 del plan de arreglos, 2026-12-21).
--
-- Causa de raíz (sesión con el móvil real del 20/12 + auditoría H-02 y H-24): la "ficha de avisos" de un
-- teléfono (device_tokens) no tenía dueño de verdad. Solo cambiaba de persona si el MISMO token volvía a
-- registrarse; nada la quitaba al cerrar sesión, al dar de baja la cuenta, al cambiar la clave ni cuando el
-- guarda pasaba a otro teléfono. Una reinstalación dejaba la ficha anterior. Y nadie podía ver quién recibe
-- avisos: administración y monitoreo tenían 0 fichas y el sistema los anotaba como avisados.
--
-- Regla única, escrita en la tabla y no en cada función:
--   1. Una ficha pertenece a UNA sesión de entrada (auth.sessions). Si esa sesión se acaba por cualquier camino
--      (cerrar sesión, baja, clave cambiada, el guarda entró en otro teléfono), la base le quita la sesión a la
--      ficha y deja de recibir avisos. No depende de que la app avise.
--   2. Una sesión tiene una sola ficha y un teléfono (identidad estable, la misma de "teléfonos registrados")
--      tiene una sola ficha: al entrar otra persona, o al reinstalar, la anterior se borra.
--   3. Una ficha sin sesión solo sirve para el aviso de despedida ("su cuenta fue desactivada" / "su clave
--      cambió": kind session_revoked) y para callar una sirena de pánico que ya sonaba. `send-push` la borra al
--      entregar la despedida; si no, la limpia el siguiente registro de cualquier teléfono pasado un día (no hay
--      tarea programada para eso).
--   4. Cada persona puede preguntar si ESTE equipo recibe sus avisos y probarlo; la administración ve la lista
--      de quién recibe y quién no.
-- Quién lee device_tokens: `send-push` (por la función push_outbox_tokens, al final de este archivo) y
-- `send-panic-push` (filtra `session_id is not null` para hacer sonar).
-- Dependencia: auth.sessions es una tabla interna de Supabase Auth; la prueba un_telefono_un_usuario.sql avisa si cambia.

alter table public.device_tokens
  add column session_id uuid references auth.sessions(id) on delete set null,
  add column closed_at timestamptz,
  add column device_id uuid,
  add column device_label text,
  add column app_version text;

comment on column public.device_tokens.session_id is
  'Sesión de entrada dueña de la ficha. NULL = la sesión terminó: ya no recibe avisos (solo el de despedida).';
comment on column public.device_tokens.device_id is
  'Identidad estable del teléfono (PhoneId de la app, la misma de teléfonos registrados). NULL en APK anteriores.';

-- Las fichas que existen no tienen sesión conocida y no se puede saber cuáles siguen vivas (por eso sonaban en
-- el teléfono equivocado). Se borran una vez: cada teléfono vuelve a registrarse solo al abrir la app.
delete from public.device_tokens;

create unique index device_tokens_session_uidx on public.device_tokens (session_id) where session_id is not null;
create unique index device_tokens_device_uidx on public.device_tokens (device_id) where device_id is not null;

-- La hora en que la ficha se quedó sin sesión (para borrarla al día).
create function private.device_token_closed() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.session_id is null and old.session_id is not null then
    new.closed_at := now();
  elsif new.session_id is not null then
    new.closed_at := null;
  end if;
  return new;
end $$;
create trigger trg_device_token_closed before update of session_id on public.device_tokens
  for each row execute function private.device_token_closed();

-- Parámetros nuevos con valor por defecto: el APK anterior (que manda solo token y plataforma) sigue funcionando.
drop function public.register_device_token(text, text);
-- La app nunca la llamó; la regla 1 la reemplaza (la ficha sigue a la sesión).
drop function public.unregister_device_token(text);

create function public.register_device_token(
  p_token text, p_platform text default 'android',
  p_device_id uuid default null, p_device_label text default null, p_app_version text default null)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_sid uuid := nullif((select auth.jwt()) ->> 'session_id', '')::uuid;
  v_company uuid := private.user_company();
  v_token text := nullif(btrim(coalesce(p_token, '')), '');
  v_label text := nullif(left(btrim(coalesce(p_device_label, '')), 60), '');
  v_version text := nullif(left(btrim(coalesce(p_app_version, '')), 40), '');
begin
  if v_uid is null or private.user_role() is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if v_sid is null or not exists (select 1 from auth.sessions s where s.id = v_sid and s.user_id = v_uid) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if v_token is null or length(v_token) > 4096 then
    raise exception 'token inválido' using errcode = '22023';
  end if;
  if p_platform is null or p_platform not in ('android', 'ios', 'web') then
    raise exception 'plataforma inválida' using errcode = '22023';
  end if;
  -- Regla 2: esta sesión y este teléfono se quedan con una sola ficha (la de este token).
  delete from public.device_tokens d
   where d.token <> v_token
     and (d.session_id = v_sid or (p_device_id is not null and d.device_id = p_device_id));
  -- Regla 3: fichas sin sesión de más de un día (el aviso de despedida ya venció).
  delete from public.device_tokens d where d.session_id is null and d.closed_at < now() - interval '1 day';
  insert into public.device_tokens (user_id, company_id, token, platform, session_id, device_id, device_label, app_version)
  values (v_uid, v_company, v_token, p_platform, v_sid, p_device_id, v_label, v_version)
  on conflict (token) do update
    set user_id = excluded.user_id, company_id = excluded.company_id, platform = excluded.platform,
        session_id = excluded.session_id, device_id = excluded.device_id,
        device_label = excluded.device_label, app_version = excluded.app_version, updated_at = now();
end $$;
revoke all on function public.register_device_token(text, text, uuid, text, text) from public, anon;
grant execute on function public.register_device_token(text, text, uuid, text, text) to authenticated;

-- ¿Este equipo recibe MIS avisos? Lo usa la franja de cada rol. "here" = la sesión con la que pregunto tiene ficha.
create function public.my_push_status()
returns jsonb
language sql stable security definer set search_path = '' as $$
  select case when (select auth.uid()) is null then null else jsonb_build_object(
    'here', exists (select 1 from public.device_tokens d
                     where d.user_id = (select auth.uid())
                       and d.session_id = nullif((select auth.jwt()) ->> 'session_id', '')::uuid),
    'phones', coalesce((
      select jsonb_agg(jsonb_build_object('label', d.device_label, 'since', d.updated_at,
                                          'here', d.session_id = nullif((select auth.jwt()) ->> 'session_id', '')::uuid)
                       order by d.updated_at desc)
        from public.device_tokens d
       where d.user_id = (select auth.uid()) and d.session_id is not null), '[]'::jsonb)) end
$$;
revoke all on function public.my_push_status() from public, anon;
grant execute on function public.my_push_status() to authenticated;

-- Lista para la administración: cada persona activa de la cadena de avisos y si tiene un teléfono que reciba.
create function public.company_push_status(p_company uuid default null)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_company uuid := coalesce((select p.company_id from public.profiles p where p.id = v_uid), p_company);
begin
  if v_company is null or not coalesce(private.is_admin_of(v_company), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(x order by (x ->> 'phones')::int > 0, x ->> 'rank', x ->> 'name')
    from (
      select jsonb_build_object(
        'id', p.id, 'name', p.full_name, 'role', p.role,
        'rank', case p.role when 'company_admin' then 1 when 'monitoreo' then 2 when 'supervisor' then 3 else 4 end,
        'phones', (select count(*) from public.device_tokens d where d.user_id = p.id and d.session_id is not null),
        'labels', coalesce((select jsonb_agg(coalesce(d.device_label, 'Teléfono') order by d.updated_at desc)
                              from public.device_tokens d where d.user_id = p.id and d.session_id is not null), '[]'::jsonb),
        'since', (select max(d.updated_at) from public.device_tokens d where d.user_id = p.id and d.session_id is not null),
        'app_version', (select d.app_version from public.device_tokens d
                         where d.user_id = p.id and d.session_id is not null order by d.updated_at desc limit 1)) as x
      from public.profiles p
      where p.company_id = v_company and p.active
        and p.role in ('company_admin', 'monitoreo', 'supervisor', 'guard')) q), '[]'::jsonb);
end $$;
revoke all on function public.company_push_status(uuid) from public, anon;
grant execute on function public.company_push_status(uuid) to authenticated;

-- "Probar aviso": manda un aviso de prueba a quien lo pide, por la misma cola que los avisos de trabajo.
-- Solo desde un equipo con ficha (si no, no hay nada que probar y se dice). Como mucho uno cada 20 segundos.
create function public.push_test_self()
returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_sid uuid := nullif((select auth.jwt()) ->> 'session_id', '')::uuid;
  v_company uuid := private.user_company();
  v_key text;
  v_id uuid;
begin
  if v_uid is null or private.user_role() is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if v_sid is null or not exists (select 1 from public.device_tokens d where d.user_id = v_uid and d.session_id = v_sid) then
    raise exception 'Este equipo no está registrado para recibir avisos.' using errcode = '22023';
  end if;
  v_key := 'test:' || v_uid::text || ':' || floor(extract(epoch from now()) / 20)::bigint::text;
  perform private.push_enqueue(v_uid, v_company, 'test', 'Prueba de aviso',
    'Este teléfono recibe sus avisos. Enviado a las ' || private.hora(v_company, now()) || '.',
    v_key, '{}'::jsonb, interval '2 minutes');
  select o.id into v_id from public.push_outbox o where o.dedupe_key = v_key;
  return v_id;
end $$;
revoke all on function public.push_test_self() from public, anon;
grant execute on function public.push_test_self() to authenticated;

-- Resultado de MI prueba: 'sent' solo cuando el servicio de avisos la aceptó para al menos un teléfono.
create function public.push_test_result(p_id uuid)
returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
           'state', case when o.sent_at is not null then 'sent'
                         when o.tries >= 3 or o.expires_at < now() then 'failed'
                         else 'pending' end,
           'error', o.last_error)
    from public.push_outbox o
   where o.id = p_id and o.user_id = (select auth.uid()) and o.kind = 'test'
$$;
revoke all on function public.push_test_result(uuid) from public, anon;
grant execute on function public.push_test_result(uuid) to authenticated;

-- ---------------------------------------------------------------------------------------------------------
-- A qué fichas va cada aviso de la cola. La regla vive AQUÍ y no en la función de borde, para que se pueda
-- probar en SQL (supabase/tests/un_telefono_un_usuario.sql) y no se copie en otro lugar:
--   - Aviso normal: solo si la cuenta está ACTIVA y solo a fichas con sesión viva.
--   - Despedida (session_revoked: "Su cuenta fue desactivada" / "Su clave cambió"): va a quien YA NO tiene
--     sesión, y en la baja la cuenta ya está inactiva. No exige cuenta activa y usa solo las fichas cuya
--     sesión terminó (una ficha con sesión viva es de una entrada posterior: a esa persona no se la sacó).
-- Solo la usa `send-push` (llave de servicio).
create function public.push_outbox_tokens(p_ids uuid[])
returns table (outbox_id uuid, token_id uuid, token text, farewell boolean)
language sql stable security definer set search_path = '' as $$
  select o.id, d.id, d.token, o.kind = 'session_revoked'
    from public.push_outbox o
    join public.device_tokens d on d.user_id = o.user_id and d.platform = 'android'
   where o.id = any (p_ids)
     and case when o.kind = 'session_revoked' then d.session_id is null
              else d.session_id is not null
                   and exists (select 1 from public.profiles p where p.id = o.user_id and p.active)
         end;
$$;
revoke all on function public.push_outbox_tokens(uuid[]) from public, anon, authenticated;
grant execute on function public.push_outbox_tokens(uuid[]) to service_role;

-- La despedida ya se entregó: esas fichas no sirven para nada más. Solo borra las que SIGUEN sin sesión (si
-- entre la entrega y este borrado alguien entró en ese teléfono, la ficha ya es suya y no se toca).
create function public.push_farewell_delivered(p_token_ids uuid[])
returns integer
language sql volatile security definer set search_path = '' as $$
  with gone as (
    delete from public.device_tokens where id = any (p_token_ids) and session_id is null returning 1
  ) select count(*)::integer from gone;
$$;
revoke all on function public.push_farewell_delivered(uuid[]) from public, anon, authenticated;
grant execute on function public.push_farewell_delivered(uuid[]) to service_role;
