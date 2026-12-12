-- Historial de visitas para el CLIENTE (administración del residencial).
-- Reglas: solo lectura, solo los sitios asignados a ese cliente, documento recortado a los últimos 4
-- caracteres, sin fotos del DPI/licencia y sin el nombre de quien atendió. El condómino no lo ve.
-- No toca search_visits (admin y supervisor siguen igual) ni abre access_entries a más roles.

create or replace function public.client_visits(
  p_site uuid default null, p_q text default null, p_from timestamptz default null, p_limit integer default 200)
returns table(id uuid, site_id uuid, site_name text, kind text, plate text, person_name text, doc_kind text,
  doc_last4 text, company_name text, destination text, status text, entered_at timestamptz, exited_at timestamptz)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_client uuid := private.user_client();
  v_co uuid := private.user_company();
  v_alnum text := upper(regexp_replace(coalesce(p_q, ''), '[^A-Za-z0-9]', '', 'g'));
  v_words text[] := array_remove(string_to_array(regexp_replace(private.fold(p_q), '\s+', ' ', 'g'), ' '), '');
begin
  if private.user_role() is distinct from 'client' or v_client is null or v_co is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  perform private.module_require('ingresos');

  return query
  select e.id, e.site_id, s.name, e.kind, e.plate, e.person_name, e.doc_kind,
         nullif(right(regexp_replace(coalesce(e.doc_number, ''), '[^A-Za-z0-9]', '', 'g'), 4), ''),
         coalesce(vc.name, e.visitor_company_text), e.destination, e.status, e.entered_at, e.exited_at
  from public.access_entries e
  join public.sites s on s.id = e.site_id
  left join public.visitor_companies vc on vc.id = e.visitor_company_id
  where s.client_id = v_client and s.company_id = v_co and e.company_id = v_co
    and s.active and s.status = 'approved'
    and (p_site is null or e.site_id = p_site)
    and (p_from is null or e.entered_at >= p_from)
    and (nullif(btrim(coalesce(p_q, '')), '') is null
         or (length(v_alnum) >= 3 and e.plate like '%' || v_alnum || '%')
         or (cardinality(v_words) > 0 and (
               not exists (select 1 from unnest(v_words) w where private.fold(e.person_name) not like '%' || w || '%')
            or not exists (select 1 from unnest(v_words) w
                           where private.fold(coalesce(vc.name, e.visitor_company_text)) not like '%' || w || '%')
            or not exists (select 1 from unnest(v_words) w where private.fold(e.destination) not like '%' || w || '%'))))
  order by e.entered_at desc
  limit greatest(1, least(coalesce(p_limit, 200), 500));
end $$;

revoke all on function public.client_visits(uuid, text, timestamptz, integer) from public, anon;
grant execute on function public.client_visits(uuid, text, timestamptz, integer) to authenticated;
