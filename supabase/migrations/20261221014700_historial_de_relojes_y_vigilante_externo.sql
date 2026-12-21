-- Historial de relojes (pg_cron) y vigilante externo. Auditoría 2026-12-20: H-13, H-14 y el reloj de sombra de H-52.
--
-- Causa raíz (capa SQL / plataforma):
--   * cron.job_run_details no se borraba nunca: 66 MB de 106 MB de la base real (medido 2026-12-21).
--   * private.cron_watch() la leía entera cada 10 min (la tabla es de Supabase: no se le puede crear índice) y el
--     18/12 se cayó por tiempo junto con los relojes que vigilaba. Además solo anotaba en app_errors: nadie era avisado.
--   * El reloj 'alert-ladder-shadow' corría cada 58 s y nadie lee lo que escribe.
--
-- Corrección estructural:
--   1. Regla única de qué historial se conserva (private.cron_history_cut): lo que salió bien, 3 días; todo lo demás
--      (fallos incluidos), 30 días. La usan la limpieza diaria y la compactación única de esta migración.
--   2. El vigilante ya no lee por fecha: guarda una marca por corrida (hasta qué runid había visto y a qué hora) y lee
--      solo las corridas posteriores a la marca, por la llave primaria. Su costo no depende del tamaño de la tabla.
--   3. Vigilante FUERA de la base ("hombre muerto"): cada corrida manda una señal a una dirección externa guardada en
--      Vault. Señal normal si todo corre; señal de fallo si un reloj falló o lleva 2 min sin arrancar. Si la base o
--      pg_cron se caen, la señal deja de llegar y el servicio externo avisa al teléfono. La dirección NO va en el
--      repositorio (es público): la pone el CI desde un secreto (private.cron_watch_set_url).
--   4. Se apaga el reloj de sombra. Su función y su tabla quedan (las usan pruebas); borrarlas es otro PR (H-52).
--
-- No toca avisos push, pánico, turnos ni permisos.

-- ───────────────────────── 1. Qué historial se conserva (una regla, un lugar) ─────────────────────────
-- Devuelve dos cortes por número de corrida (runid crece con el tiempo):
--   cut_ok  = última corrida terminada hace más de 3 días  → de ahí hacia atrás se borra lo que salió bien.
--   cut_all = última corrida terminada hace más de 30 días → de ahí hacia atrás se borra todo.
-- Los fallos se guardan 30 días: son la evidencia de una caída (p. ej. 18/12 y 19/12).
create function private.cron_history_cut()
returns table (cut_ok bigint, cut_all bigint)
language sql stable security definer set search_path = '' as $$
  select max(d.runid) filter (where coalesce(d.end_time, d.start_time) < now() - interval '3 days'),
         max(d.runid) filter (where coalesce(d.end_time, d.start_time) < now() - interval '30 days')
    from cron.job_run_details d
$$;
revoke all on function private.cron_history_cut() from public, anon, authenticated;

-- Limpieza diaria. Devuelve cuántas filas borró.
create function private.cron_history_cleanup() returns bigint
language plpgsql volatile security definer set search_path = '' as $$
declare
  c record;
  v_n bigint;
begin
  select * into c from private.cron_history_cut();
  delete from cron.job_run_details d
   where d.runid <= c.cut_all
      or (d.status = 'succeeded' and d.runid <= c.cut_ok);
  get diagnostics v_n = row_count;
  return v_n;
end $$;
revoke all on function private.cron_history_cleanup() from public, anon, authenticated;

-- ───────────────────────── 2. Marcas del vigilante ─────────────────────────
-- Una fila por corrida del vigilante: a qué hora miró y cuál era la última corrida registrada en ese momento.
-- "Lo que pasó en los últimos N minutos" = corridas con runid mayor que el de la marca de hace N minutos.
create table private.cron_watch_marks (
  at timestamptz primary key default now(),
  max_runid bigint not null
);
alter table private.cron_watch_marks enable row level security;  -- sin políticas: solo la usan las funciones
revoke all on private.cron_watch_marks from public, anon, authenticated;

-- Relojes EN FALLA. Un reloj entra cuando cron_problems lo marca (ring) y solo sale cuando ese mismo reloj vuelve a
-- terminar bien una corrida, o cuando se apaga o se quita. Mientras haya filas, la señal al vigilante externo es de
-- fallo: el teléfono recibe un solo aviso de caída mientras dure la falla y un "recuperado" solo cuando es verdad.
-- checked_runid = hasta qué corrida ya se miró este reloj (cada pasada lee solo las nuevas, por la llave primaria).
create table private.cron_failing (
  command text primary key,
  jobname text not null,
  problem text not null,
  since timestamptz not null default now(),
  checked_runid bigint not null
);
alter table private.cron_failing enable row level security;  -- sin políticas: solo la usan las funciones
revoke all on private.cron_failing from public, anon, authenticated;

-- ───────────────────────── 3. Qué relojes tienen problema (una regla, un lugar) ─────────────────────────
-- Ventana = corridas desde la marca de hace 15 min (o desde la más vieja, si el vigilante lleva menos).
-- "Ahora" = corridas desde la marca de hace 2 min.
--   failed  = reloj con corridas fallidas en la ventana.
--   stalled = reloj activo de cada minuto o menos que no arrancó ni una vez "ahora". Se compara por comando, así un
--             reloj reprogramado (cambia de jobid) no cuenta como parado. Sin una marca de hace 2 min o más no se
--             juzga (el vigilante acaba de empezar).
--   recent_runs = cuántas veces pasó "ahora" (corridas fallidas; un reloj parado cuenta 1).
--   ring    = el reloj ENTRA en falla (ver private.cron_failing: de ahí solo sale cuando vuelve a correr bien). La regla no depende de leer el horario de
--             cada reloj, sino de lo que se ve en la ventana:
--               a) reloj parado; o
--               b) la última corrida terminada del reloj falló, falló "ahora" y no es un tropiezo suelto: ya lleva 2 fallos o más en la ventana, o en la
--                  ventana no tiene ninguna otra corrida (corre cada mucho: cada hora, diario; no hay segunda corrida
--                  cercana que lo confirme ni lo desmienta); o
--               c) "ahora" fallaron 2 corridas o más entre todos los relojes (caída general: 79 en 9 min el 18/12);
--                  entran los relojes cuya última corrida terminada falló.
--             Así un reloj roto de forma persistente siempre avisa, corra cada cuánto corra: uno de 30 s o de 5 min,
--             en su segundo fallo seguido; uno de cada hora o diario, en el primero. Un fallo suelto de un reloj
--             frecuente solo se anota en app_errors.
create function private.cron_problems()
returns table (command text, jobname text, problem text, detail text, recent_runs int, ring boolean)
language sql stable security definer set search_path = '' as $$
  with lim as (
    select (select m.max_runid from private.cron_watch_marks m
             where m.at <= now() - interval '15 minutes' order by m.at desc limit 1) as r15,
           (select m.max_runid from private.cron_watch_marks m
             where m.at <= now() - interval '2 minutes' order by m.at desc limit 1) as r2,
           (select min(m.max_runid) from private.cron_watch_marks m) as r0
  ),
  runs as materialized (
    select d.runid, d.jobid, d.command, d.status, d.return_message
      from cron.job_run_details d, lim
     where d.runid > coalesce(lim.r15, lim.r0)
  ),
  -- Por comando (igual que "parado"): reprogramar un reloj a media racha de fallos no parte la cuenta en dos.
  per_cmd as (
    select r.command,
           count(*)::int as window_runs,
           (count(*) filter (where r.status = 'failed'))::int as window_failed,
           (count(*) filter (where r.status = 'failed' and r.runid > coalesce(lim.r2, lim.r0)))::int as recent_runs,
           (array_agg(r.return_message order by r.runid desc) filter (where r.status = 'failed'))[1] as detail,
           -- ¿Sigue roto? Solo si su última corrida TERMINADA falló. Un reloj que ya volvió a correr bien no entra
           -- (ni vuelve a entrar) en falla por fallos que todavía están en la ventana.
           (array_agg(r.status order by r.runid desc) filter (where r.status in ('succeeded', 'failed')))[1] = 'failed' as last_failed
      from runs r
      cross join lim
     group by r.command
  ),
  failed as (
    select p.command,
           coalesce((select min(j.jobname) from cron.job j where j.command = p.command), p.command) as jobname,
           p.detail, p.recent_runs, p.window_failed, p.window_runs, p.last_failed,
           sum(p.recent_runs) over () as recent_all
      from per_cmd p
     where p.window_failed > 0
  )
  select f.command, f.jobname, 'failed', f.detail, f.recent_runs,
         f.last_failed and f.recent_runs > 0 and (f.window_failed >= 2 or f.window_runs <= 1 or f.recent_all >= 2)
    from failed f
  union all
  select j.command, j.jobname, 'stalled', null, 1, true
    from cron.job j, lim
   where lim.r2 is not null
     and j.active
     and j.jobname is not null
     and (j.schedule ~ '^[0-9]+ seconds$' or j.schedule = '* * * * *')
     and not exists (select 1 from runs r where r.runid > lim.r2 and r.command = j.command)
$$;
revoke all on function private.cron_problems() from public, anon, authenticated;

-- ───────────────────────── 4. Señal al vigilante externo ─────────────────────────
-- Guarda (o cambia) la dirección del vigilante externo en Vault. La llama el CI con el secreto de GitHub.
-- Convención de la dirección (healthchecks.io y compatibles): POST a <dirección> = todo bien;
-- POST a <dirección>/fail = hay un problema.
create function private.cron_watch_set_url(p_url text) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_url text := rtrim(btrim(coalesce(p_url, '')), '/');
  v_id uuid;
begin
  if v_url !~ '^https://[^[:space:]]+$' then
    raise exception 'cron_watch_set_url: se espera una dirección https' using errcode = '22023';
  end if;
  select s.id into v_id from vault.secrets s where s.name = 'cron_watch_url';
  if v_id is null then
    perform vault.create_secret(v_url, 'cron_watch_url', 'Dirección del vigilante externo de los relojes');
  else
    perform vault.update_secret(v_id, v_url);
  end if;
end $$;
revoke all on function private.cron_watch_set_url(text) from public, anon, authenticated;

-- Manda la señal. p_problems = relojes en falla (vacía = todo bien). Al servicio externo solo viaja el
-- nombre del reloj y el tipo de problema: el texto del error puede traer datos y se queda en app_errors.
-- Devuelve 'ok', 'fail' o 'sin_direccion'. No atrapa errores: quien la llama decide qué hacer con ellos.
create function private.cron_watch_signal(p_problems jsonb) returns text
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_url text;
begin
  select s.decrypted_secret into v_url from vault.decrypted_secrets s where s.name = 'cron_watch_url';
  if v_url is null then
    return 'sin_direccion';
  end if;
  if jsonb_array_length(p_problems) = 0 then
    perform net.http_post(url := v_url, body := '{}'::jsonb, timeout_milliseconds := 8000);
    return 'ok';
  end if;
  perform net.http_post(url := v_url || '/fail', body := jsonb_build_object('problemas', p_problems),
                        timeout_milliseconds := 8000);
  return 'fail';
end $$;
revoke all on function private.cron_watch_signal(jsonb) from public, anon, authenticated;

-- ───────────────────────── 5. El vigilante (reescrito completo) ─────────────────────────
-- Corre cada 56 s. En orden:
--   (a) anota en app_errors cada reloj con problema, una vez por hora y por reloj;
--   (b) pone en private.cron_failing a los que entran en falla (ring) y saca a los que ya corrieron bien o se apagaron;
--   (c) deja su marca;
--   (d) manda la señal al vigilante externo: de fallo mientras quede algún reloj en falla; normal si no queda ninguno.
-- Devuelve cuántas anotaciones nuevas hizo.
create or replace function private.cron_watch() returns int
language plpgsql volatile security definer set search_path = '' as $$
declare
  r record;
  f record;
  v_fp text;
  v_n int := 0;
  v_max bigint;
  v_last text;
  v_failing jsonb;
  v_sent text;
  v_err text;
begin
  select coalesce(max(d.runid), 0) into v_max from cron.job_run_details d;
  -- Referencias de "otra vida" (base restaurada o copiada: los números de corrida volvieron atrás) no sirven.
  delete from private.cron_watch_marks where max_runid > v_max;
  delete from private.cron_failing where checked_runid > v_max;

  for r in select * from private.cron_problems() loop
    if r.ring then
      insert into private.cron_failing (command, jobname, problem, checked_runid)
      values (r.command, r.jobname, r.problem, v_max)
      on conflict (command) do update set jobname = excluded.jobname, problem = excluded.problem;
    end if;
    v_fp := md5(case r.problem when 'failed' then 'cron:' else 'cron-parado:' end || r.jobname);
    -- Una anotación por hora y por tarea: una tarea que falla cada 30 s no llena la base.
    continue when exists (select 1 from public.app_errors where fp = v_fp and created_at > now() - interval '1 hour');
    insert into public.app_errors (platform, area, build, fp, message)
    values ('servidor', 'cron', 'servidor', v_fp,
            left(case r.problem
                   when 'failed' then 'Falló la tarea automática "' || r.jobname || '": ' || coalesce(r.detail, 'sin detalle')
                   else 'La tarea automática "' || r.jobname || '" lleva más de 2 minutos sin arrancar'
                 end, 400));
    v_n := v_n + 1;
  end loop;

  -- Quién sale de falla: el reloj que ya no está activo (apagado o quitado), o aquel cuya última corrida terminada
  -- desde la pasada anterior salió bien. Sin corridas nuevas, o si volvió a fallar, se queda.
  delete from private.cron_failing c
   where not exists (select 1 from cron.job j where j.command = c.command and j.active);
  for f in select c.command, c.checked_runid from private.cron_failing c loop
    select d.status into v_last
      from cron.job_run_details d
     where d.runid > f.checked_runid and d.runid <= v_max
       and d.command = f.command and d.status in ('succeeded', 'failed')
     order by d.runid desc limit 1;
    if v_last = 'succeeded' then
      delete from private.cron_failing where command = f.command;
    else
      -- Lo que aún no terminó (starting, running) se vuelve a mirar en la próxima pasada.
      update private.cron_failing c
         set checked_runid = coalesce((select min(d.runid) - 1 from cron.job_run_details d
                                        where d.runid > f.checked_runid and d.runid <= v_max
                                          and d.command = f.command and d.status not in ('succeeded', 'failed')), v_max)
       where c.command = f.command;
    end if;
  end loop;

  insert into private.cron_watch_marks (at, max_runid) values (now(), v_max) on conflict (at) do nothing;
  delete from private.cron_watch_marks where at < now() - interval '1 hour';

  select coalesce(jsonb_agg(jsonb_build_object('tarea', c.jobname, 'problema', c.problem) order by c.since, c.jobname), '[]'::jsonb)
    into v_failing from private.cron_failing c;

  -- La señal va en su propio bloque: si no se puede mandar, lo anterior (anotaciones, relojes en falla y marca) no
  -- se pierde y el motivo queda anotado. El servicio externo avisará de todos modos, porque la señal no le llega.
  begin
    v_sent := private.cron_watch_signal(v_failing);
  exception when others then
    v_sent := 'error';
    v_err := sqlerrm;
  end;
  if v_sent in ('error', 'sin_direccion') then
    v_fp := md5('cron-vigilante:' || v_sent);
    -- 'sin_direccion' se recuerda una vez al día; un error de envío, una vez por hora.
    if not exists (select 1 from public.app_errors where fp = v_fp
                    and created_at > now() - case v_sent when 'error' then interval '1 hour' else interval '1 day' end) then
      insert into public.app_errors (platform, area, build, fp, message)
      values ('servidor', 'cron', 'servidor', v_fp,
              left(case v_sent
                     when 'error' then 'No se pudo mandar la señal al vigilante externo de los relojes: ' || v_err
                     else 'El vigilante externo de los relojes no tiene dirección: si los relojes se caen, nadie será avisado'
                   end, 400));
      v_n := v_n + 1;
    end if;
  end if;
  return v_n;
end $$;
revoke all on function private.cron_watch() from public, anon, authenticated;

-- ───────────────────────── 6. Compactación única del historial ─────────────────────────
-- Borrar filas no devuelve el espacio al disco; vaciar la tabla sí. Se conserva lo que manda la regla del punto 1.
-- Si el candado no se consigue en 3 s, la migración falla sin haber tocado nada y se vuelve a correr (mientras
-- espera, pg_cron hace fila detrás: por eso la espera es corta).
-- Para no frenar a pg_cron: primero se copia lo que se conserva SIN candado (es la lectura lenta); el candado solo
-- dura lo que tarda vaciar y volver a meter esas filas. Las corridas que entraron o terminaron entre la copia y el
-- candado se releen por la llave primaria ya con el candado puesto.
do $mig$
declare
  c record;
  v_max bigint;
  v_open bigint[];
begin
  perform set_config('lock_timeout', '3s', true);
  select coalesce(max(d.runid), 0) into v_max from cron.job_run_details d;
  select * into c from private.cron_history_cut();

  create temp table _cron_keep on commit drop as
    select d.* from cron.job_run_details d
     where d.runid <= v_max
       and d.runid > coalesce(c.cut_all, 0)
       and (d.status <> 'succeeded' or d.runid > coalesce(c.cut_ok, 0));

  lock table cron.job_run_details in access exclusive mode;
  select array_agg(k.runid) into v_open from _cron_keep k where k.status not in ('succeeded', 'failed');
  delete from _cron_keep k where k.status not in ('succeeded', 'failed');
  insert into _cron_keep
    select d.* from cron.job_run_details d
     where d.runid > v_max or d.runid = any (coalesce(v_open, '{}'));

  truncate table cron.job_run_details;
  insert into cron.job_run_details select k.* from _cron_keep k;
end $mig$;

-- Punto de partida del vigilante: desde aquí mira.
insert into private.cron_watch_marks (at, max_runid)
select now(), coalesce(max(d.runid), 0) from cron.job_run_details d;

-- ───────────────────────── 7. Relojes ─────────────────────────
do $mig$
declare
  t record;
begin
  -- Reloj de sombra: nadie lee lo que escribe (H-52).
  perform cron.unschedule('alert-ladder-shadow') where exists (select 1 from cron.job where jobname = 'alert-ladder-shadow');

  for t in select * from (values
    -- 02:23 de Guatemala, lejos de las demás tareas diarias (03:17).
    ('cron-history-cleanup', '23 8 * * *', 'select private.cron_history_cleanup()'),
    -- Antes cada 10 min. 56 s: no coincide con los relojes de 55, 57 y 59 s ni con el minuto en punto.
    ('cron-watch',           '56 seconds', 'select private.cron_watch()')
  ) as v(jobname, schedule, command)
  loop
    perform cron.unschedule(t.jobname) where exists (select 1 from cron.job where jobname = t.jobname);
    perform cron.schedule(t.jobname, t.schedule, t.command);
  end loop;
end $mig$;
