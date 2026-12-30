-- PARA PRUEBAS QUE CAMBIAN LA HORA DE UN ACTA O DE UNA LLEGADA YA ANOTADA (así simulan que pasaron horas) o anotan un hecho en el pasado.
-- La app nunca cambia ni borra un hecho: solo agrega. Por eso la base no vuelve a calcular las estancias (public.post_stays) cuando pasa,
-- y aquí, solo en la copia de la prueba, se vuelven a cargar con la misma función que las escribe (private.post_stay_open).
\ir recargar_estancias.sql
create or replace function hechos.al_cambiar() returns trigger language plpgsql security definer set search_path to '' as $$ begin perform hechos.recarga(); return null; end $$;
create or replace trigger z_hechos after update or delete on public.post_handovers for each statement execute function hechos.al_cambiar();
create or replace trigger z_hechos after update or delete on public.post_holder_ends for each statement execute function hechos.al_cambiar();
create or replace trigger z_hechos after update or delete on public.shift_events for each statement execute function hechos.al_cambiar();
-- También cuando la prueba corre las horas con los disparadores apagados (session_replication_role = replica).
alter table public.post_handovers enable always trigger z_hechos;
alter table public.post_holder_ends enable always trigger z_hechos;
alter table public.shift_events enable always trigger z_hechos;
