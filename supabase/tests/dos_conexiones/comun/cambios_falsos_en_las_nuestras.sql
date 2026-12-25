-- Más cambios malos a propósito (C126), ahora dentro de funciones que ya existen. SOLO para una copia de la base de pruebas.
-- Mismo trato que cambios_falsos.sql: después de "-- falso:" va lo que el guion tiene que decir en rojo.
create function pg_temp.cambia(p_fn regprocedure, p_era text, p_queda text) returns void language plpgsql as $$
declare d text := pg_get_functiondef(p_fn);
begin
  if strpos(d, p_era) = 0 then raise exception 'cambio falso sin efecto: % ya no dice %', p_fn, p_era; end if;
  execute replace(d, p_era, p_queda);
end $$;

-- falso: NO ESTÁ EN LA LISTA: duena private.cover_lock · de fábrica ya no espera: quien la llama con un solo dato deja de tener el candado
select pg_temp.cambia('private.cover_lock(uuid,boolean)', 'p_wait boolean DEFAULT true', 'p_wait boolean DEFAULT false');

-- falso: NO ESTÁ EN LA LISTA: duena private.site_rows_lock · la dueña ya no toma nada
create or replace function private.site_rows_lock(p_sites uuid[]) returns void language plpgsql security definer set search_path to '' as $$ begin return; end $$;

-- falso: NO ESTÁ EN LA LISTA: duena private.sites_lock · otra función con el nombre de una dueña
create function private.sites_lock(p_uno uuid) returns void language plpgsql as $$ begin return; end $$;

-- falso: NO ESTÁ EN LA LISTA: mide puesto: shift_rules_tick > temp_assign_tick > cover_lock · un reloj que se queda esperando
select pg_temp.cambia('private.temp_assign_tick()', 'if not private.cover_lock(t.site_id, false) then', 'perform private.cover_lock(t.site_id); if false then');

-- falso: NO ESTÁ EN LA LISTA: mide puesto: relief_tick > relief_tick|update shift_coverages · un reloj que no consiguió el candado, a través de otra función, y sigue
select pg_temp.cambia('private.relief_tick()', 'if v_open.id is null then continue; end if;', 'update public.shift_coverages set note = ''avisado'' where post_id = p.id and ended_at is null;');

-- falso: SIN CANDADO public.set_site_guards · escribe las asignaciones antes de pedir el sitio
select pg_temp.cambia('public.set_site_guards(uuid,jsonb)', 'perform private.sites_lock(array[p_site]);', 'update public.guard_sites set active = active where site_id = p_site; perform private.sites_lock(array[p_site]);');

-- falso: SIN CANDADO private.cover_release · un reloj programado sobre una función que solo es segura dentro de otra
select cron.schedule('falso_interna', '* * * * *', 'select private.cover_release(null, null, null)');
