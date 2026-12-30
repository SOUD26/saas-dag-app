-- Vuelve a cargar las estancias (public.post_stays) desde los hechos, con la misma función que las escribe (private.post_stay_open).
-- Solo en la copia de la prueba, cuando corre horas atrás algo ya anotado. Ver mover_los_hechos.sql.
create schema if not exists hechos;
create or replace function hechos.recarga() returns void language plpgsql security definer set search_path to '' as $$
begin
  delete from public.post_stays;
  perform private.post_stay_open(h.id, null) from (select id from public.post_handovers where kind = 'reception' and post_id is not null order by created_at, id) h;
  perform private.post_stay_open(null, a.ref_id) from (select ref_id from public.shift_events where event = 'cover_arrived' and ref_id is not null order by created_at, id) a;
end $$;
