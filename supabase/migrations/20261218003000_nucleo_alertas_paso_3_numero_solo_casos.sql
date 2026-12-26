-- Núcleo de alertas, paso 3 (contrato v2): el número de caso es SOLO para casos reales, detrás del interruptor por empresa.
-- Con el motor nuevo encendido, una alerta nace SIN número salvo pánico e incidente. Recibe número cuando se vuelve caso:
--   * pasa al administrador (case_state 'escalated', a mano o porque llegó al último paso),
--   * queda "por decidir" (review_pending con resolución y sin revisar),
--   * alguien toca "Abrir caso" (public.alert_open_case),
--   * se cierra con falta (fault_type) o con consecuencia.
-- Apagado = regla de siempre (todo se numera al nacer). Lo ya numerado no se toca; el historial no se limpia.

create or replace function private.alert_born_case(a public.alerts)
returns boolean language sql stable set search_path = ''
as $$ select not private.new_alert_engine(a.company_id) or private.alert_kind(a) in ('panic', 'incidente') $$;
revoke all on function private.alert_born_case(public.alerts) from public, anon, authenticated;

-- Numerar = una sola función (mismo candado y contador de siempre).
create or replace function private.next_case_no(p_company uuid)
returns int language plpgsql security definer set search_path = '' as $$
declare v int;
begin
  perform pg_advisory_xact_lock(hashtextextended('saasdag.numeracion_casos', 0));
  insert into public.company_case_counter (company_id, last_no) values (p_company, 1)
  on conflict (company_id) do update set last_no = public.company_case_counter.last_no + 1
  returning last_no into v;
  return v;
end $$;
revoke all on function private.next_case_no(uuid) from public, anon, authenticated;

create or replace function private.alert_assign_case_no()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.case_no is null then
    if new.source_id is not null and exists (
         select 1 from public.alerts a where a.source = new.source and a.source_id = new.source_id) then
      return new;
    end if;
    if private.alert_born_case(new) then
      new.case_no := private.next_case_no(new.company_id);
    end if;
  end if;
  return new;
end $$;

-- Al volverse caso (solo motor nuevo; con el viejo ya nació numerada).
create or replace function private.alert_becomes_case()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.case_no is null and (
       new.case_state = 'escalated'
    or (new.review_pending and new.resolved_at is not null and new.reviewed_at is null and new.case_state = 'open')
    or (new.case_state = 'closed' and new.fault_type is not null)
  ) then
    new.case_no := private.next_case_no(new.company_id);
  end if;
  return new;
end $$;

drop trigger if exists trg_alert_becomes_case on public.alerts;
create trigger trg_alert_becomes_case before update of case_state, review_pending, resolved_at, reviewed_at, fault_type
  on public.alerts for each row execute function private.alert_becomes_case();

-- Consecuencia sobre una alerta sin número (caso cerrado sin falta marcada): le da número.
create or replace function private.consequence_gives_case_no()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  update public.alerts set case_no = private.next_case_no(company_id)
   where id = new.alert_id and case_no is null;
  return new;
end $$;
do $$ begin
  if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'case_consequences' and column_name = 'alert_id') then
    execute 'drop trigger if exists trg_consequence_case_no on public.case_consequences';
    execute 'create trigger trg_consequence_case_no after insert on public.case_consequences for each row execute function private.consequence_gives_case_no()';
  end if;
end $$;

-- "Abrir caso": supervisor, monitoreo o admin que ve la alerta le da número a mano. Devuelve el número.
create or replace function public.alert_open_case(p_alert uuid)
returns int language plpgsql security definer set search_path = '' as $$
declare
  a public.alerts;
  v_role text := private.user_role();
  v_no int;
begin
  if v_role not in ('company_admin', 'super_admin', 'supervisor', 'monitoreo') then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into a from public.alerts where id = p_alert;
  if not found then raise exception 'no existe' using errcode = '22023'; end if;
  if not (v_role = 'super_admin'
       or (v_role = 'company_admin' and a.company_id = private.user_company())
       or (v_role = 'monitoreo' and a.company_id = private.monitor_company())
       or (v_role = 'supervisor' and private.sees_site(a.site_id))) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.case_no is not null then return a.case_no; end if;
  v_no := private.next_case_no(a.company_id);
  update public.alerts set case_no = v_no where id = p_alert and case_no is null;
  insert into public.audit_log (company_id, actor, action, detail)
  values (a.company_id, auth.uid(), 'alert_open_case', 'Caso #' || v_no || ' · ' || coalesce(a.title, ''));
  return v_no;
end $$;
revoke all on function public.alert_open_case(uuid) from public, anon;
grant execute on function public.alert_open_case(uuid) to authenticated;
