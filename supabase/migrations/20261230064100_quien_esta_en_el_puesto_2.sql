-- "¿Quién está en el puesto?" se contesta en una sola función. Paso 2 de 2: borra las cinco que ya nadie llama.
-- Diseño: docs/disenos/quien-esta-en-el-puesto.md. Si este paso no entra, todo funciona igual con el 1 (20261230062300).
-- ───────────────────────── 1. Que termine lo que venía de antes ─────────────────────────
-- Una función que ya empezó sigue con su texto viejo, que llama a las que se borran aquí. Se espera a que terminen, sin ocupar ninguna tabla.
do $$
declare
  v_antes text[];
begin
  select array_agg(l.virtualtransaction) into v_antes
    from pg_locks l join pg_stat_activity s on s.pid = l.pid
   where l.locktype = 'virtualxid' and l.granted and l.virtualxid = l.virtualtransaction
     and l.pid <> pg_backend_pid() and s.datname = current_database() and s.backend_type <> 'autovacuum worker';
  for i in 1..600 loop
    if not exists (select 1 from pg_locks l where l.locktype = 'virtualxid' and l.granted and l.virtualxid = l.virtualtransaction
                                              and l.virtualtransaction = any (v_antes)) then return; end if;
    perform pg_sleep(0.1);
  end loop;
  raise exception 'Algo que empezó antes de publicar no terminó en un minuto: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;

-- ───────────────────────── 2. Borrar ─────────────────────────
drop function private.post_occupants(uuid);
drop function private.post_cover(uuid);
drop function private.post_held_since(uuid, uuid);
drop function private.reception_stale(uuid, uuid, timestamptz, integer);
drop function private.guard_duty_posts(uuid);
