-- Paso 2 de 2 (el 1 es 20261226031700_con_que_papel_mira_y_actua.sql). Se borran las dos funciones que decidían con qué papel
-- actúa una persona por el rol de su cuenta. Diseño: docs/disenos/sitios-al-cubrir-monitoreo.md.
-- Una función que ya empezó sigue con su texto viejo hasta el final, y ese texto todavía las llama: se espera a que terminen
-- todas, sin ocupar ninguna tabla. Las que empiezan desde aquí ya usan el paso 1. Si alguna no termina en un minuto, no se
-- cambia nada: las dos quedan sin que nadie las use, y se vuelve a publicar.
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

drop function private.alert_actor_role();
drop function private.counts_role(text, uuid);
