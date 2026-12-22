-- Qué urge y qué puesto es: una sola respuesta del servidor para administrador, supervisor y monitoreo.
--
-- Causa: el servidor ya sabía si una alerta todavía urge (private.alert_status y private.alert_status_color), pero a las
-- pantallas solo les daba el estado; el color y el grupo los volvía a decidir cada una mirando `severity`, que es el nivel con
-- que nació. Por eso un puesto ya cubierto, donde solo falta decidir la falta, seguía rojo y en "Urgente · actuar ya".
-- Y "Puesto sin guarda" trae su puesto (post_id) desde siempre, pero ninguna fila lo mostraba: dos puestos solos, dos filas iguales.
--
-- Dueñas: private.alert_group (en qué grupo va), private.alert_status_color (color, ya existía), private.alert_post_name
-- (puesto). Las pantallas las leen juntas en public.alert_card; no las vuelven a calcular.

-- Grupo en que se muestra una alerta. null = ya no está abierta.
--   actuar_ya        nadie la tiene y es roja, venció un compromiso, o la pasaron al administrador
--   hoy              naranja sin tomar
--   por_decidir      lo urgente terminó y una persona decide si fue falta (también si el caso ya estaba con el administrador)
--   en_curso         alguien va en camino o ya está en el sitio
--   volvio_sola      la señal volvió y se espera la respuesta del guarda
--   cuando_se_pueda  amarilla
create or replace function private.alert_group(a public.alerts)
returns text language sql immutable set search_path = ''
as $$
  select case s.st
    when 'por_decidir' then 'por_decidir'
    when 'volvio_sola' then 'volvio_sola'
    when 'tomada' then 'en_curso'
    when 'en_sitio' then case when a.review_pending and a.cover_state = 'cubierto' then 'por_decidir' else 'en_curso' end
    when 'tomada_vencida' then 'actuar_ya'
    when 'nueva' then case when private.alert_owner(a) = 'admin' or private.alert_status_color(a) = 'rojo' then 'actuar_ya' else 'hoy' end
    when 'cuando_se_pueda' then case when private.alert_owner(a) = 'admin' then 'actuar_ya' else 'cuando_se_pueda' end
  end
  from (select private.alert_status(a) as st) s
$$;
revoke all on function private.alert_group(public.alerts) from public, anon;
grant execute on function private.alert_group(public.alerts) to authenticated;
grant execute on function private.alert_status_color(public.alerts) to authenticated;

-- Puesto del que habla la alerta, solo si es sobre un puesto (relevo o inicio de turno) y su título no lo dice ya.
create or replace function private.alert_post_name(p_alert uuid)
returns text language sql stable security definer set search_path = ''
as $$
  select sp.name from public.alerts a join public.site_posts sp on sp.id = a.post_id
   where a.id = p_alert and a.source in ('relief', 'late_start') and position(sp.name in a.title) = 0
$$;
revoke all on function private.alert_post_name(uuid) from public, anon;
grant execute on function private.alert_post_name(uuid) to authenticated;

-- Lo que toda lista de alertas necesita para pintar su fila. Con el motor nuevo apagado no trae grupo ni color (regla de
-- siempre). El puesto se busca por la alerta que esta persona PUEDE ver (RLS): una fila inventada no entrega nada.
create or replace function public.alert_card(a public.alerts)
returns jsonb language sql stable set search_path = ''
as $$
  select jsonb_build_object(
    'group', case when e.motor then private.alert_group(a) end,
    'color', case when e.motor then private.alert_status_color(a) end,
    'post', case when a.source in ('relief', 'late_start') and a.post_id is not null
                 then (select private.alert_post_name(x.id) from public.alerts x where x.id = a.id) end)
  from (select private.new_alert_engine(a.company_id) as motor) e
$$;
revoke all on function public.alert_card(public.alerts) from public, anon;
grant execute on function public.alert_card(public.alerts) to authenticated;
