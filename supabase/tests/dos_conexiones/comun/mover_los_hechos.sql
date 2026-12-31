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
-- Un hecho tiene dos horas: la del toque (happened_at) y la de entrada (created_at). Quien corre una sola corre las dos, con la misma
-- distancia entre ellas: si no, la prueba dice sin querer que el dato entró tarde.
create or replace function hechos.las_dos_horas() returns trigger language plpgsql set search_path to '' as $$
begin
  -- Un acta anotada con otra hora de entrada y sin decir la del toque: se tocó cuando entró. Sirve igual para una anotada en el pasado y para
  -- varias peticiones en una sola transacción, donde now() es el mismo para todas.
  if tg_op = 'INSERT' then
    if new.happened_at = now() and new.created_at <> now() then new.happened_at := new.created_at; end if;
    return new;
  end if;
  if new.created_at <> old.created_at and new.happened_at is not distinct from old.happened_at then new.happened_at := old.happened_at + (new.created_at - old.created_at);
  elsif new.happened_at <> old.happened_at and new.created_at is not distinct from old.created_at then new.created_at := old.created_at + (new.happened_at - old.happened_at); end if;
  return new;
end $$;
create or replace trigger a_las_dos_horas before insert or update on public.post_handovers for each row execute function hechos.las_dos_horas();
create or replace trigger a_las_dos_horas before update on public.shift_events for each row execute function hechos.las_dos_horas();
alter table public.post_handovers enable always trigger a_las_dos_horas;
alter table public.shift_events enable always trigger a_las_dos_horas;
