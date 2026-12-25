-- La empresa Demo del staging trabajando sola (supabase/staging/demo-viva.sql): guardas, turnos, relevos y rondas inventados.
--   V1 a V3: los guardas inventados no pueden entrar, y correr dos veces no repite nada.
--   V4 y V5: a cualquier hora de dos días cada puesto lo tiene un solo guarda, y hoy se ven tres estados distintos.
--   V6 a V9: lo que una persona cambia a mano manda sobre el reloj.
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
-- Entre una publicación y otra, a mano: horario y número repuestos, y un guarda inventado dado de baja.
update public.site_posts set cover_to = '19:00' where id = 'de300000-0000-4000-8000-000000000023';
update public.site_emergency_numbers set active = true where site_id = 'de300000-0000-4000-8000-000000000012' and kind = 'fire';
update public.profiles set active = false where id = 'de300000-0000-4000-8000-000000000053';
\ir ../staging/demo.sql
\ir ../staging/demo-viva.sql

do $$
declare
  demo constant uuid := 'de300000-0000-4000-8000-000000000001';
  recorrido constant uuid := 'de300000-0000-4000-8000-000000000022';
  persona constant uuid := 'de300000-0000-4000-8000-000000000045';
  hora constant time := (now() at time zone 'America/Guatemala')::time;
  entrando constant boolean := (hora >= '07:00' and hora < '07:20') or (hora >= '19:00' and hora < '19:20');
  de_turno uuid;
  turno uuid;
  n bigint;
  mal text := '';
  x jsonb;
  t timestamptz;
  r text := '';
begin
  select count(*) into n from public.profiles p join auth.users a on a.id = p.id
   where p.company_id = demo and p.username like 'inventado%' and p.role = 'guard' and a.banned_until > now() + interval '100 years' and a.encrypted_password = '';
  r := r || E'\nV1 ocho guardas inventados, ninguno puede entrar: ' || case when n = 8 then 'ok' else 'FALLA ' || n end;
  r := r || E'\nV2 correr dos veces no repite nada: ' || case when (select p = c from primera p, conteo c) then 'ok'
         else 'FALLA ' || (select row(p.*)::text || row(c.*)::text from primera p, conteo c) end;
  select count(*) into n from public.site_posts sp, public.site_emergency_numbers e, public.profiles p
   where sp.id = 'de300000-0000-4000-8000-000000000023' and sp.cover_to = '19:00' and e.site_id = 'de300000-0000-4000-8000-000000000012'
     and e.kind = 'fire' and e.active and p.id = 'de300000-0000-4000-8000-000000000053' and not p.active;
  r := r || E'\nV3 lo cambiado a mano sigue igual tras publicar otra vez: ' || case when n = 1 then 'ok' else 'FALLA' end;
  update public.profiles set active = true where id = 'de300000-0000-4000-8000-000000000053';
  update public.site_emergency_numbers set active = false where site_id = 'de300000-0000-4000-8000-000000000012' and kind = 'fire';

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

  -- Una persona toma el puesto del inventado: el reloj no se lo quita ni reporta por él.
  select h.guard_id into de_turno from private.post_holders('de300000-0000-4000-8000-000000000011') h where h.post_id = recorrido;
  select h.shift_id into turno from public.post_handovers h where h.actor_id = de_turno and h.kind = 'reception' order by h.created_at desc limit 1;
  delete from public.post_handovers where actor_id = de_turno and shift_id = turno;
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at)
  values (demo, 'de300000-0000-4000-8000-000000000011', recorrido, 'reception', persona, now() - interval '20 minutes');
  perform demo.poner_al_dia();
  select count(*) into n from private.post_holders('de300000-0000-4000-8000-000000000011') h where h.post_id = recorrido and h.guard_id = persona;
  r := r || E'\nV6 el puesto que tomó una persona sigue siendo suyo: ' || case when n = 1 then 'ok' else 'FALLA' end;
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at)
  values (demo, 'de300000-0000-4000-8000-000000000011', recorrido, 'delivery', persona, now() - interval '5 minutes');
  perform demo.poner_al_dia();
  select count(*) into n from private.post_holders('de300000-0000-4000-8000-000000000011') h
   where h.post_id = recorrido and h.guard_id = de_turno and h.since = now() - interval '3 minutes';
  r := r || E'\nV7 cuando la persona lo entrega, vuelve el inventado, después de ella: ' || case when n = 1 then 'ok' else 'FALLA' end;

  update public.shifts set cancelled = true where id = turno;
  select id into turno from public.shifts where company_id = demo and starts_at > now() order by starts_at limit 1;
  update public.shifts set cancelled = true where id = turno;
  update public.sites set active = false where id = 'de300000-0000-4000-8000-000000000013';
  delete from public.shifts where site_id = 'de300000-0000-4000-8000-000000000013' and starts_at > now();
  perform demo.poner_al_dia();
  r := r || E'\nV8 un turno cancelado sigue cancelado: ' || case when (select cancelled from public.shifts where id = turno) then 'ok' else 'FALLA' end;
  select count(*) into n from public.shifts where site_id = 'de300000-0000-4000-8000-000000000013' and starts_at > now();
  r := r || E'\nV9 un sitio apagado no recibe turnos nuevos: ' || case when n = 0 then 'ok' else 'FALLA ' || n end;
  select count(*) into n from public.alerts where company_id = demo;
  r := r || E'\nV10 nada de esto abre una alerta: ' || case when n = 0 then 'ok' else 'FALLA ' || n end;
  raise exception 'INFORME%', r;
end $$;
rollback;
