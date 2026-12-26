-- Una sola escalera para todas las alertas, 4 de 4: se borra lo que solo sirvió para el cambio.
-- Diseño: docs/disenos/una-alerta-no-se-calla-gratis.md ("Publicar con gente adentro").
-- Va aparte de la 3 porque la 2 las llama en tres funciones: una acción que se quedó esperando mientras la 3 se publicaba todavía las llama.
-- No toca ninguna tabla.

-- ---------------------------------------------------------------- Que termine lo que venía de antes, sin ocupar ninguna tabla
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

drop function private.alert_old_settle(uuid, boolean);
drop function private.alert_settled(public.alerts);
