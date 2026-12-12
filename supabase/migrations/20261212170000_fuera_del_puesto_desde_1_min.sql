-- "Fuera del puesto" se puede bajar hasta 1 minuto por sitio (Isaac, 2026-12-12). Con tan poco tiempo el margen del
-- GPS puede dar falsas alarmas: la pantalla lo avisa. El rojo sigue llegando al menos 5 minutos después del naranja,
-- así que su mínimo baja a 6 min. Por defecto no cambia (10/20 min). "Sin señales" y GPS no se tocan.
create or replace function private.presence_limits(p_kind text)
returns table (title text, def_orange int, def_red int, min_orange int, max_orange int, min_red int, max_red int)
language sql immutable set search_path = ''
as $$
  select v.t, v.d_o, v.d_r, v.mn_o, v.mx_o, v.mn_r, v.mx_r from (values
    ('gps',     'Guarda sin ubicación',      30,  600,   30, 3600,  600, 7200),
    ('outside', 'Guarda fuera del puesto',  600, 1200,   60, 3600,  360, 7200),
    ('silent',  'Sin señales del guarda',   600, 1800,  600, 3600,  900, 7200)
  ) v(k, t, d_o, d_r, mn_o, mx_o, mn_r, mx_r) where v.k = p_kind
$$;
revoke all on function private.presence_limits(text) from public, anon, authenticated;
