-- Vuelve a cargar las estancias (public.post_stays) desde los hechos, con la misma función que las escribe (private.post_stay_open).
-- Solo en la copia de la prueba, cuando corre horas atrás algo ya anotado. Ver mover_los_hechos.sql.
-- Con una empresa, recarga solo la suya: las pruebas que arman varios casos a la vez, cada uno en su empresa, no se borran lo del vecino.
create schema if not exists hechos;
create or replace function hechos.recarga(p_co uuid default null) returns void language plpgsql security definer set search_path to '' as $$
begin
  delete from public.post_stays where p_co is null or company_id = p_co;
  perform private.post_stay_open(h.id, null) from (select id from public.post_handovers where kind = 'reception' and post_id is not null and (p_co is null or company_id = p_co) order by created_at, id) h;
  perform private.post_stay_open(null, a.ref_id) from (select ref_id from public.shift_events where event = 'cover_arrived' and ref_id is not null and (p_co is null or company_id = p_co) order by created_at, id) a;
end $$;
