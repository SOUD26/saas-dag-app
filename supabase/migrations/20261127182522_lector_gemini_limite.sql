-- Conteo diario de lecturas del lector con Gemini, por empresa (lo usa solo la función ocr-reader).
create table if not exists public.ocr_usage (
  company_id uuid not null references public.companies(id),
  day date not null,
  n integer not null default 0,
  primary key (company_id, day)
);
alter table public.ocr_usage enable row level security;
-- Sin políticas: nadie la lee ni escribe desde la app; solo el servidor (service_role).
revoke all on public.ocr_usage from anon, authenticated;

-- Consume una lectura si la empresa no llegó al límite del día (hora de Guatemala).
create or replace function public.ocr_consume(p_company uuid, p_limit integer)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_day date := (now() at time zone 'America/Guatemala')::date;
begin
  loop
    update public.ocr_usage set n = n + 1
      where company_id = p_company and day = v_day and n < p_limit;
    if found then return true; end if;
    if exists (select 1 from public.ocr_usage where company_id = p_company and day = v_day) then
      return false;
    end if;
    begin
      insert into public.ocr_usage (company_id, day, n) values (p_company, v_day, 1);
      return coalesce(p_limit >= 1, false);
    exception when unique_violation then
      -- otro pedido la creó al mismo tiempo: reintentar
    end;
  end loop;
end;
$$;
revoke all on function public.ocr_consume(uuid, integer) from public, anon, authenticated;
grant execute on function public.ocr_consume(uuid, integer) to service_role;
