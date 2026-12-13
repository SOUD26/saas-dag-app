-- Formato de hora por empresa (Isaac, 2026-12-13): 12 h ("3:05 PM") o 24 h ("15:05").
-- Por defecto 12 h. Lo elige el administrador de la empresa (o el súper admin). Solo es cómo se MUESTRA la hora:
-- lo guardado (turnos, alertas, bitácora) no cambia. La app lo lee junto con la ficha de cada usuario.
-- Solo agrega.

alter table public.companies
  add column if not exists time_format text not null default '12h' check (time_format in ('12h', '24h'));

create or replace function public.set_time_format(p_company uuid, p_format text)
returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not coalesce(private.is_admin_of(p_company), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_format is null or p_format not in ('12h', '24h') then
    raise exception 'formato inválido' using errcode = '22023';
  end if;
  update public.companies set time_format = p_format
   where id = p_company and time_format is distinct from p_format;
  if found then
    insert into public.audit_log (company_id, actor, action, detail)
    values (p_company, (select auth.uid()), 'time_format_set', p_format);
  end if;
end $$;
revoke all on function public.set_time_format(uuid, text) from public, anon;
grant execute on function public.set_time_format(uuid, text) to authenticated;
