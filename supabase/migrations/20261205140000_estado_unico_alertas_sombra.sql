-- Estado único de la alerta, paso 1 (en SOMBRA): solo se LEE; no cambia ninguna pantalla ni escribe nada.
-- Hoy el avance de una alerta está repartido en severity, attend_state, cover_state, resolved_at, reviewed_at y case_state.
-- Estas funciones lo resumen en UN estado y UN color derivados de esas columnas. Cuando las pantallas y los relojes
-- pasen a usarlas (pasos siguientes, un tipo de alerta por vez), las columnas viejas dejarán de hacer falta.
--
-- Estados:   abierta -> en_camino -> en_sitio -> resuelta -> caso_cerrado
-- "Tomada" (Entendido / Lo llamo) cuenta como en_camino: alguien se hizo cargo y corre un plazo.
-- "Tarde" no es un estado: es la misma alerta con el reloj vencido (vencida = true) y se ve roja.
-- Color (se deriva, no se guarda): gris = caso cerrado, verde = resuelta, rojo = vencida o urgente sin tomar,
--   amarillo = en camino o en el sitio, naranja/rojo/amarillo originales = abierta.

create or replace function private.alert_state(a public.alerts)
returns text language sql immutable set search_path = ''
as $$
  select case
    when a.case_state = 'closed' then 'caso_cerrado'
    when a.resolved_at is not null or a.reviewed_at is not null then 'resuelta'
    when a.cover_state = 'cubierto' or a.attend_state = 'en_sitio' then 'en_sitio'
    when a.cover_state = 'en_camino' or a.attend_state in ('en_camino', 'tomada') then 'en_camino'
    else 'abierta'
  end
$$;

create or replace function private.alert_overdue(a public.alerts)
returns boolean language sql immutable set search_path = ''
as $$
  select private.alert_state(a) = 'abierta' and (a.attend_state = 'tarde' or a.cover_state = 'tarde')
$$;

create or replace function private.alert_color(a public.alerts)
returns text language sql immutable set search_path = ''
as $$
  select case private.alert_state(a)
    when 'caso_cerrado' then 'gray'
    when 'resuelta' then 'green'
    when 'en_camino' then 'yellow'
    when 'en_sitio' then 'yellow'
    else case when private.alert_overdue(a) then 'red' else coalesce(a.attend_orig_sev, a.severity) end
  end
$$;

revoke all on function private.alert_state(public.alerts), private.alert_overdue(public.alerts), private.alert_color(public.alerts) from public, anon;
grant execute on function private.alert_state(public.alerts), private.alert_overdue(public.alerts), private.alert_color(public.alerts) to authenticated;
