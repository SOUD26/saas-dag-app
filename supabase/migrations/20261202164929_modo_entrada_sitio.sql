-- Modo de entrada del sitio: el guarda ya no elige el tipo de ingreso.
-- 'mixed' = una sola foto decide (placa = vehículo; sin placa = a pie) · 'vehicles' = abre en la placa · 'pedestrians' = abre en el documento.
-- Los sitios existentes quedan en 'mixed'. Va por sitio (no existe configuración por dispositivo de garita).
alter table public.sites
  add column if not exists entry_mode text not null default 'mixed'
  check (entry_mode in ('mixed', 'vehicles', 'pedestrians'));

create or replace function public.set_site_entry_mode(p_site_id uuid, p_mode text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_company uuid;
begin
  if p_mode is null or p_mode not in ('mixed', 'vehicles', 'pedestrians') then
    raise exception 'modo inválido' using errcode = '22023';
  end if;
  select company_id into v_company from public.sites where id = p_site_id;
  if v_company is null or not coalesce(private.is_admin_of(v_company), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  update public.sites set entry_mode = p_mode where id = p_site_id and entry_mode <> p_mode;
  if found then
    insert into public.audit_log (company_id, actor, action, detail)
    values (v_company, (select auth.uid()), 'site_entry_mode', p_site_id::text || ' → ' || p_mode);
  end if;
end $$;
revoke all on function public.set_site_entry_mode(uuid, text) from public, anon;
grant execute on function public.set_site_entry_mode(uuid, text) to authenticated;

-- El guarda y la garita reciben el modo de su sitio: se agrega una clave a su contexto (lo demás igual).
do $do$
declare
  v_def text;
  v_old constant text := $q$'vehicle_doc_rule', s.vehicle_doc_rule$q$;
  v_new constant text := $q$'vehicle_doc_rule', s.vehicle_doc_rule, 'entry_mode', s.entry_mode$q$;
  f text;
begin
  foreach f in array array['public.guard_context()', 'public.gate_context()'] loop
    v_def := pg_get_functiondef(f::regprocedure);
    if position('entry_mode' in v_def) = 0 then
      if position(v_old in v_def) = 0 then
        raise exception 'no se encontró vehicle_doc_rule en %', f;
      end if;
      execute replace(v_def, v_old, v_new);
    end if;
  end loop;
end $do$;
