-- La empresa Demo del staging trabajando sola (supabase/staging/demo-viva.sql): guardas, turnos, relevos y rondas inventados.
--   V1 a V3: los guardas inventados no pueden entrar, y correr dos veces no repite nada.
--   V4 y V5: a cualquier hora de dos días cada puesto lo tiene un solo guarda, y hoy se ven tres estados distintos.
--   V6 a V9: lo que una persona hace o cambia a mano manda sobre el reloj.
--   V10: los relojes de alertas de verdad no le abren ninguna.
-- Se deshace al final: pasa si todas las líneas terminan en "ok" y no hay "FALLA".
begin;
-- Lo que la nube trae en auth y la réplica no.
alter table auth.users add column if not exists confirmation_token text, add column if not exists recovery_token text,
  add column if not exists email_change_token_new text, add column if not exists email_change text;
create table if not exists auth.identities (id uuid primary key, user_id uuid, provider_id text, provider text,
  identity_data jsonb, last_sign_in_at timestamptz, created_at timestamptz, updated_at timestamptz);
\set pw clave-inventada-1
\ir ../staging/demo.sql
\ir ../staging/demo-viva.sql
create temp view conteo as
  select (select count(*) from public.profiles where company_id = c.id) personas, (select count(*) from public.shifts where company_id = c.id) turnos,
         (select count(*) from public.post_handovers where company_id = c.id) relevos, (select count(*) from public.patrol_scans where company_id = c.id) lecturas,
         (select count(*) from cron.job where jobname = 'demo-viva') relojes
    from public.companies c where c.id = 'de300000-0000-4000-8000-000000000001';
create temp table primera as select * from conteo;
-- Tal como nace: al reloj de los números de emergencia no le queda nada que avisar.
select private.emergency_gap_tick() \g /dev/null
create temp table al_nacer as select count(*) as alertas from public.alerts where company_id = 'de300000-0000-4000-8000-000000000001';
-- Entre una publicación y otra, a mano: horario y número repuestos, y dado de baja el guarda inventado del Portón que ahora no está
-- de turno: dar de baja al que sí está deja el puesto vacío, y la app abre su alerta con razón.
create temp table de_baja as
  select g.id from demo.guardas() g
   where g.post_id = 'de300000-0000-4000-8000-000000000023' and g.id not in (select h.guard_id from private.post_holders(g.site_id) h);
update public.site_posts set cover_to = '19:00' where id = 'de300000-0000-4000-8000-000000000023';
update public.site_emergency_numbers set active = true where site_id = 'de300000-0000-4000-8000-000000000012' and kind = 'fire';
update public.profiles set active = false where id in (select id from de_baja);
\ir ../staging/demo.sql
\ir ../staging/demo-viva.sql

do $$
declare
  demo constant uuid := 'de300000-0000-4000-8000-000000000001';
  residencial constant uuid := 'de300000-0000-4000-8000-000000000011';
  garita constant uuid := 'de300000-0000-4000-8000-000000000021';
  persona constant uuid := 'de300000-0000-4000-8000-000000000045';
  hora constant time := (now() at time zone 'America/Guatemala')::time;
  entrando constant boolean := (hora >= '07:00' and hora < '07:20') or (hora >= '19:00' and hora < '19:20');
  toca record;
  turno uuid;
  n bigint;
  mal text := '';
  x jsonb;
  t timestamptz;
  reloj text;
  relojes int := 0;
  abiertas text;
  r text := '';
begin
  select count(*) into n from public.profiles p join auth.users a on a.id = p.id
   where p.company_id = demo and p.username like 'inventado%' and p.role = 'guard' and a.banned_until > now() + interval '100 years' and a.encrypted_password = '';
  r := r || E'\nV1 ocho guardas inventados, ninguno puede entrar: ' || case when n = 8 then 'ok' else 'FALLA ' || n end;
  r := r || E'\nV2 correr dos veces no repite nada: ' || case when (select p = c from primera p, conteo c) then 'ok'
         else 'FALLA ' || (select row(p.*)::text || row(c.*)::text from primera p, conteo c) end;
  select count(*) into n from public.site_posts sp, public.site_emergency_numbers e, public.profiles p
   where sp.id = 'de300000-0000-4000-8000-000000000023' and sp.cover_to = '19:00' and e.site_id = 'de300000-0000-4000-8000-000000000012'
     and e.kind = 'fire' and e.active and p.id = (select id from de_baja) and not p.active;
  r := r || E'\nV3 lo cambiado a mano sigue igual tras publicar otra vez: ' || case when n = 1 then 'ok' else 'FALLA' end;
  update public.profiles set active = true where id = (select id from de_baja);
  update public.site_emergency_numbers set active = false where site_id = 'de300000-0000-4000-8000-000000000012' and kind = 'fire';
  -- Reponer el número borró su aviso ya dado: otra vez como nació.
  insert into private.site_emergency_gap (site_id) values ('de300000-0000-4000-8000-000000000012') on conflict do nothing;

  -- Dos días completos, minuto a minuto del reloj: dos relevos por puesto y por día.
  delete from public.post_handovers where company_id = demo;
  delete from public.shifts where company_id = demo;
  for t in select generate_series(now() - interval '2 days', now(), interval '3 minutes') loop
    perform demo.poner_al_dia(t);
    select count(*) into n
      from (select distinct on (h.actor_id) h.post_id, h.kind from public.post_handovers h
             where h.company_id = demo order by h.actor_id, h.created_at desc) u where u.kind = 'reception';
    if n <> 4 or exists (select 1 from public.post_handovers h where h.company_id = demo and h.created_at > t) then mal := mal || format(' %s: %s', t, n); end if;
  end loop;
  r := r || E'\nV4 en dos días, siempre un guarda en cada puesto y nada con hora futura: ' || case when mal = '' then 'ok' else 'FALLA' || left(mal, 300) end;

  perform set_config('request.jwt.claims', '{"sub":"de300000-0000-4000-8000-000000000041","role":"authenticated"}', true);
  select jsonb_object_agg(o ->> 'name', jsonb_build_object('guardas', jsonb_array_length(o -> 'on_duty'), 'llegada', o -> 'punctuality' ->> 'status',
           'falta', o ->> 'missing_emergency', 'alertas', (o ->> 'pending_alerts')::int)) into x
    from jsonb_array_elements(public.supervisor_overview()) o;
  mal := case when x -> 'Residencial Demo' = '{"guardas": 2, "llegada": "on_time", "falta": null, "alertas": 0}' then '' else ' Residencial' end
      || case when x -> 'Bodegas Demo' = '{"guardas": 1, "llegada": "on_time", "falta": "Bomberos", "alertas": 0}' then '' else ' Bodegas' end
      -- A la hora del cambio de turno el que llega tarde todavía viene: ahí no se mira su llegada.
      || case when (x -> 'Oficinas Demo') - 'llegada' = '{"guardas": 1, "falta": null, "alertas": 0}' and (entrando or x -> 'Oficinas Demo' ->> 'llegada' = 'late') then '' else ' Oficinas' end;
  r := r || E'\nV5 en orden, por completar y llegada tarde: ' || case when mal = '' then 'ok' else 'FALLA' || mal || ' ' || x::text end;

  -- Una persona recibe la Garita con el inventado de turno, y después la entrega: por la función de la app, sin borrar nada.
  perform set_config('request.jwt.claims', json_build_object('sub', persona, 'role', 'authenticated')::text, true);
  perform public.record_handover(gen_random_uuid(), garita, 'reception', '[]', null, null, null, true, 14.6418, -90.5133);
  mal := '';
  for i in 0..10 loop
    perform demo.poner_al_dia(clock_timestamp() + i * interval '3 minutes');
    if (select array_agg(h.guard_id) from private.post_holders(residencial) h where h.post_id = garita) is distinct from array[persona] then mal := mal || ' ' || i * 3; end if;
  end loop;
  r := r || E'\nV6 el puesto que recibió una persona es suyo media hora después: ' || case when mal = '' then 'ok' else 'FALLA, a los' || mal || ' min' end;
  perform public.record_handover(gen_random_uuid(), garita, 'delivery', '[]', null, null, null, true, 14.6418, -90.5133);
  select h.created_at into t from public.post_handovers h where h.post_id = garita order by h.created_at desc limit 1;
  -- Solo la Garita: cerca de un cambio de turno, V6 ya hizo pasar el relevo de los otros puestos.
  perform demo.poner_al_dia(t + interval '20 seconds');
  mal := case when exists (select 1 from public.post_handovers h where h.post_id = garita and h.created_at > t) then ' anotó una hora futura' else '' end;
  -- Vuelve quien toca a esa hora: si justo entonces llega el del turno siguiente, es él, a su hora.
  select g.id, greatest(sh.starts_at + g.llega, t + interval '2 minutes') as desde into toca
    from demo.guardas() g join public.shifts sh on sh.guard_id = g.id
   where g.post_id = garita and sh.starts_at + g.llega <= t + interval '3 minutes' order by sh.starts_at desc limit 1;
  for i in 1..2 loop -- la segunda vuelta no repite nada
    perform demo.poner_al_dia(t + interval '3 minutes');
  end loop;
  select count(*) into n from private.post_holders(residencial) h where h.post_id = garita and h.guard_id = toca.id and h.since = toca.desde;
  if n <> 1 or (select count(*) from public.post_handovers h where h.post_id = garita and h.created_at > t) <> 1 then mal := mal || ' no volvió'; end if;
  r := r || E'\nV7 cuando la persona lo entrega, el inventado vuelve a los 2 minutos, una sola vez: ' || case when mal = '' then 'ok' else 'FALLA' || mal end;

  -- Los relojes de alertas de verdad, dos veces, con la Demo como queda después de todo lo anterior.
  for i in 1..2 loop
    for reloj in select j.command from cron.job j where j.command ~ '^select private\.\w+_tick\(\)$' order by j.jobname loop
      execute reloj;
      relojes := relojes + 1;
    end loop;
  end loop;
  select count(*), string_agg(s.name || ': ' || a.title, ', ') into n, abiertas from public.alerts a join public.sites s on s.id = a.site_id
   -- A la hora de entrar, la de Oficinas es de verdad: su guarda viene tarde. Se cierra sola cuando llega.
   where a.company_id = demo and not (entrando and s.name = 'Oficinas Demo' and a.title = 'El guarda no ha iniciado su turno')
     -- La persona recibió la Garita sin que el de turno se la entregara: la app avisa, como con cualquier guarda.
     and a.title <> 'Relevo sin entrega · Garita principal';
  r := r || E'\nV10 con los relojes de alertas corriendo no se abre ninguna: ' || case when n = 0 and relojes >= 20 and (select alertas from al_nacer) = 0 then 'ok' else format('FALLA (%s relojes) ', relojes) || coalesce(abiertas, '') end;

  select id into turno from public.shifts where company_id = demo and starts_at < now() and ends_at > now() order by starts_at limit 1;
  update public.shifts set cancelled = true where id = turno;
  select id into turno from public.shifts where company_id = demo and starts_at > now() order by starts_at limit 1;
  update public.shifts set cancelled = true where id = turno;
  -- Con alguien en un puesto el sitio no se apaga (turnos R20): primero se cierra su turno, como lo pide la app.
  perform private.duty_end(g.reception_id, 'admin_closed', (select p.id from public.profiles p where p.company_id = demo and p.role = 'company_admin' order by p.id limit 1),
      now(), 'Cierre de la prueba', 'se cerró su turno para apagar el sitio')
     from public.site_posts sp cross join lateral private.post_guards(sp.id) g
    where sp.site_id = 'de300000-0000-4000-8000-000000000013' and g.reception_id is not null;
  update public.sites set active = false where id = 'de300000-0000-4000-8000-000000000013';
  delete from public.shifts where site_id = 'de300000-0000-4000-8000-000000000013' and starts_at > now();
  perform demo.poner_al_dia();
  r := r || E'\nV8 un turno cancelado sigue cancelado: ' || case when (select cancelled from public.shifts where id = turno) then 'ok' else 'FALLA' end;
  select count(*) into n from public.shifts where site_id = 'de300000-0000-4000-8000-000000000013' and starts_at > now();
  r := r || E'\nV9 un sitio apagado no recibe turnos nuevos: ' || case when n = 0 then 'ok' else 'FALLA ' || n end;
  raise exception 'INFORME%', r;
end $$;
rollback;
