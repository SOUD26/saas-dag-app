-- Bitácora del guarda: solo las anotaciones de trabajo del puesto (Isaac 2026-12-19).
--
-- Causa raíz: site_log es el cuaderno único del sitio; ahí escriben guarda, supervisor, admin, monitoreo y el
-- sistema (cierres de casos con su nota, pánico, "vuelve a rojo", respuestas a alertas). La regla de lectura
-- del guarda (site_log_select) dejaba ver TODO lo del sitio de los últimos 3 días, así que cada tipo nuevo de
-- anotación interna le llegaba sin que nadie lo decidiera (p. ej. "Sin señales del guarda · RESUELTA:
-- Justificada · <nota del admin>"). El PR 150 quitó el aviso de cierre al guarda, pero la nota seguía aquí.
--
-- Corrección estructural: lista CERRADA de categorías que el guarda puede leer, en un solo lugar
-- (private.guard_sees_log). La usan la regla de la tabla y el detalle (guard_log_detail). Toda categoría
-- nueva queda oculta al guarda hasta que alguien la agregue aquí a propósito.
-- Admin, supervisor y monitoreo no cambian. Cliente y condómino nunca leyeron site_log (siguen igual).

create or replace function private.guard_sees_log(p_category text)
returns boolean
language sql immutable set search_path = ''
as $$
  select p_category in ('sin_novedad', 'novedad', 'incidente', 'mantenimiento', 'relevo', 'visita_supervisor')
$$;
revoke all on function private.guard_sees_log(text) from public, anon;
grant execute on function private.guard_sees_log(text) to authenticated;

drop policy if exists site_log_select on public.site_log;
create policy site_log_select on public.site_log for select to authenticated
  using (private.is_admin_of(company_id)
         or (private.user_role() = 'supervisor' and private.sees_site(site_id))
         or (private.user_role() = 'guard' and private.sees_site(site_id)
             and happened_at > now() - interval '3 days'
             and private.guard_sees_log(category)));

create or replace function public.guard_log_detail(p_id uuid)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'id', l.id,
    'category', l.category,
    'body', l.body,
    'happened_at', l.happened_at,
    'offline', l.offline,
    'author_name', coalesce(l.author_name, (select p.full_name from public.profiles p where p.id = l.author_id)),
    'author_label', l.author_label,
    'mine', l.author_id = (select auth.uid()),
    'site', (select s.name from public.sites s where s.id = l.site_id),
    'post', (select sp.name from public.site_posts sp where sp.id = l.post_id),
    'photo_path', l.photo_path,
    'case_no', al.case_no,
    'case_state', al.case_state,
    'case_outcome', case when al.case_state = 'closed' then al.case_outcome end,
    'case_closed_at', case when al.case_state = 'closed' then al.closed_at end
  )
  from public.site_log l
  left join lateral (
    select a.case_no, a.case_state, a.case_outcome, a.closed_at
      from public.alerts a
     where a.source = 'other' and a.source_id = l.id
     order by a.created_at desc limit 1
  ) al on true
  where l.id = p_id
    and private.user_role() = 'guard'
    and private.sees_site(l.site_id)
    and l.happened_at > now() - interval '3 days'
    and private.guard_sees_log(l.category)
$$;
revoke all on function public.guard_log_detail(uuid) from public, anon;
grant execute on function public.guard_log_detail(uuid) to authenticated;
