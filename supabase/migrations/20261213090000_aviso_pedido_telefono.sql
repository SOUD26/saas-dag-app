-- Aviso al administrador cuando un guarda pide registrar su teléfono.
-- Un aviso por pedido (llave = teléfono + hora del pedido): repetir el pedido mientras sigue
-- pendiente no avisa otra vez; volver a pedir tras una baja sí. Si el aviso falla, el pedido
-- queda guardado igual.
create or replace function public.phone_request(p_phone_key uuid, p_label text default null)
returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_co uuid;
  v_name text;
  v_status text;
  v_id uuid;
  v_at timestamptz;
  v_adm uuid;
begin
  if private.user_role() is distinct from 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_phone_key is null then raise exception 'parámetros inválidos' using errcode = '22023'; end if;
  select p.company_id, p.full_name into v_co, v_name from public.profiles p where p.id = v_uid and p.active;
  if v_co is null then raise exception 'no autorizado' using errcode = '42501'; end if;
  insert into public.company_phones (company_id, phone_key, label, requested_by, last_seen_at)
  values (v_co, p_phone_key, left(coalesce(nullif(trim(p_label), ''), 'Teléfono de ' || coalesce(v_name, 'guarda')), 80), v_uid, now())
  on conflict (company_id, phone_key) do update
    set last_seen_at = now(),
        status = case when public.company_phones.status = 'revoked' then 'pending' else public.company_phones.status end,
        requested_by = case when public.company_phones.status = 'revoked' then v_uid else public.company_phones.requested_by end,
        requested_at = case when public.company_phones.status = 'revoked' then clock_timestamp() else public.company_phones.requested_at end
  returning status, id, requested_at into v_status, v_id, v_at;

  if v_status = 'pending' then
    begin
      for v_adm in
        select p.id from public.profiles p
         where p.company_id = v_co and p.role = 'company_admin' and p.active
      loop
        perform private.push_enqueue(
          v_adm, v_co, 'phone_request',
          'Un guarda pide registrar su teléfono',
          coalesce(v_name, 'Un guarda') || ' pide autorización para iniciar turno con este teléfono.',
          'phone_request:' || v_adm::text || ':' || v_id::text || ':' || extract(epoch from v_at)::text,
          '{}'::jsonb, interval '7 days');
      end loop;
    exception when others then null;
    end;
  end if;
  return v_status;
end $$;

revoke all on function public.phone_request(uuid, text) from public, anon;
grant execute on function public.phone_request(uuid, text) to authenticated;
