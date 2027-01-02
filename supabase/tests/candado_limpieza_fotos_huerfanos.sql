-- Prueba: candado de photo-cleanup y storage-orphans. Las tareas programadas de la base mandan un boleto de un solo
-- uso atado a SU función; el boleto de una no sirve para la otra ni para otro tipo, y la llave pública no lo canjea.
-- Se deshace sola: termina en error con el INFORME. Esperado: todo "ok".
do $$
declare
  r text := ''; t1 text; t2 text; ok boolean; h1 jsonb; h2 jsonb;
begin
  create temp table llamadas (url text, headers jsonb, body jsonb) on commit drop;
  grant all on llamadas to public;
  create or replace function net.http_post(url text, body jsonb default '{}', params jsonb default '{}', headers jsonb default '{}', timeout_milliseconds int default 5000)
  returns bigint language plpgsql as $f$ begin insert into pg_temp.llamadas values (url, headers, body); return 1; end $f$;
  -- Hay "algo que borrar" (solo dentro de esta prueba) para que las tareas llamen a la función de servidor.
  create or replace function public.photo_cleanup_batch(p_limit integer default 200)
  returns table (kind text, id uuid, bucket text, path text) language sql stable security definer set search_path = ''
  as $f$ select 'report'::text, gen_random_uuid(), 'photo_reports'::text, 'x/y.jpg'::text $f$;
  create or replace function public.storage_orphans_batch(p_limit int default 500)
  returns table (bucket text, path text) language sql stable security definer set search_path = ''
  as $f$ select 'avatars'::text, 'x/y.jpg'::text $f$;

  perform private.photo_cleanup_tick();
  perform private.storage_orphans_tick();
  select headers into h1 from pg_temp.llamadas where url like '%/photo-cleanup';
  select headers into h2 from pg_temp.llamadas where url like '%/storage-orphans';
  t1 := h1 ->> 'x-push-ticket'; t2 := h2 ->> 'x-push-ticket';
  r := r || ' | 1a photo-cleanup manda boleto: ' || case when t1 is not null and h1 ->> 'Authorization' like 'Bearer %' then 'ok' else 'FALLA' end;
  r := r || ' | 1b storage-orphans manda boleto: ' || case when t2 is not null and h2 ->> 'Authorization' like 'Bearer %' then 'ok' else 'FALLA' end;

  set local role anon;
  begin perform public.push_ticket_use(t1::uuid, 'photo-cleanup', null, 'tick'); ok := false; exception when insufficient_privilege then ok := true; end;
  r := r || ' | 2 la llave pública no canjea: ' || case when ok then 'ok' else 'FALLA' end;
  reset role;

  set local role service_role;
  r := r || ' | 3a el boleto de photo-cleanup no sirve en storage-orphans: ' || case when not public.push_ticket_use(t1::uuid, 'storage-orphans', null, 'tick') then 'ok' else 'FALLA' end;
  r := r || ' | 3b ni con otro tipo: ' || case when not public.push_ticket_use(t1::uuid, 'photo-cleanup', null, 'flush') then 'ok' else 'FALLA' end;
  r := r || ' | 3c el correcto sirve una vez: ' || case when public.push_ticket_use(t1::uuid, 'photo-cleanup', null, 'tick') then 'ok' else 'FALLA' end;
  r := r || ' | 3d y no otra vez: ' || case when not public.push_ticket_use(t1::uuid, 'photo-cleanup', null, 'tick') then 'ok' else 'FALLA' end;
  r := r || ' | 3e storage-orphans canjea el suyo: ' || case when public.push_ticket_use(t2::uuid, 'storage-orphans', null, 'tick') then 'ok' else 'FALLA' end;
  reset role;

  raise exception E'\nINFORME:\n%', replace(r, ' | ', E'\n');
end $$;
