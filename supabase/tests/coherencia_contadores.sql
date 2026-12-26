-- Prueba de COHERENCIA (paso 0 del núcleo de alertas): hoy hay 6 lugares que deciden si una alerta está "pendiente"
-- (mapa: planes/estado-unico-alertas/mapa-pendiente.md). Con UN mismo conjunto de alertas, esta prueba calcula lo que
-- muestra cada lugar y lo que daría el motor nuevo (private.alert_counts), y DEJA ESCRITO cuánto difieren.
-- Las reglas 1 y 2 viven en la app (Dart); aquí se copian tal cual para poder medirlas. Se borran en el paso 2.
-- Datos propios; se deshace sola (termina con el INFORME). Esperado: todo "ok".
create function pg_temp.mk(p_role text, p_co uuid, p_name text) returns uuid
language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email, username)
  values (u, p_co, p_role::public.app_role, p_name, case when p_role = 'guard' then null else u || '@prueba.invalid' end,
          case when p_role = 'guard' then 'g' || left(replace(u::text, '-', ''), 10) end);
  return u;
end $f$;
create function pg_temp.as_user(p uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.al(p_co uuid, p_site uuid, p_guard uuid, p_source text, p_sev text, p_title text, p_kind text) returns uuid
language plpgsql as $f$
declare v uuid := gen_random_uuid();
begin
  insert into public.alerts (id, company_id, site_id, guard_id, source, source_id, severity, title, kind)
  values (v, p_co, p_site, p_guard, p_source, gen_random_uuid(), p_sev, p_title, p_kind);
  return v;
end $f$;

-- Regla 2 de hoy (lib/screens/sites/site_alerts_card.dart, _pending + ventana de 7 días de su consulta).
create function pg_temp.card_pending(a public.alerts, p_include_escalated boolean) returns boolean language sql as $f$
  select a.created_at >= now() - interval '7 days' and a.reviewed_at is null
     and not (a.severity = 'yellow' and a.case_state not in ('closed', 'escalated') and a.cover_state is null and a.attend_state is null)
     and case
           when a.case_state = 'escalated' then p_include_escalated
           when a.guard_id is not null then
             not (a.review_pending and a.resolved_at is not null and a.case_state = 'open') and a.case_state <> 'closed'
           else a.response_kind is null or a.response_kind = 'text'
                or (a.guard_reply_at is not null and (a.response_at is null or a.guard_reply_at > a.response_at))
         end $f$;

do $$
declare
  co uuid := gen_random_uuid(); s1 uuid := gen_random_uuid();
  adm uuid; sup uuid; mon uuid; g uuid;
  c1 uuid; c2 uuid; c3 uuid; c4 uuid; c5 uuid; c6 uuid; c7 uuid; c8 uuid; c9 uuid;
  l1 int; l2a int; l2s int; l3a int; l3s int; l4 int; l5 int; l6 int; na int; ns int; nm int;
  r text := '';
begin
  insert into public.companies (id, name) values (co, 'Empresa Coherencia');
  -- Esta prueba mide el motor VIEJO de alertas (numeración y conteos de antes); desde 2026-12-19 las empresas nacen
  -- con el motor nuevo, así que se apaga a propósito para estas empresas de prueba.
  update public.company_alert_engine set new_engine = false where company_id in (co);
  adm := pg_temp.mk('company_admin', co, 'Admin C');
  sup := pg_temp.mk('supervisor', co, 'Sup C');
  mon := pg_temp.mk('monitoreo', co, 'Monitoreo C');
  g := pg_temp.mk('guard', co, 'Guarda C');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s1, co, 'Casa C', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s1, co);
  -- Con teléfono y sesión viva: sin dónde recibir, el aviso subiría de inmediato al administrador (PR 2 del plan).
  with ses as (insert into auth.sessions (id, user_id) values (gen_random_uuid(), sup) returning id)
  insert into public.device_tokens (user_id, company_id, token, session_id) select sup, co, 'ficha-' || sup, id from ses;
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s1, co);

  -- Un caso de cada tipo que hoy se cuenta distinto según la pantalla:
  c1 := pg_temp.al(co, s1, g, 'presence', 'red', 'Sin señales del guarda', p_kind => 'sin_senales');               -- nueva, del guarda
  c2 := pg_temp.al(co, s1, null, 'other', 'orange', 'Sitio sin números de emergencia', p_kind => 'sitio_sin_emergencia');   -- del sitio, con "Entendido"
  c3 := pg_temp.al(co, s1, g, 'other', 'red', 'Incidente reportado', p_kind => 'incidente');                     -- cerrada sin "revisada" (#1922)
  c4 := pg_temp.al(co, s1, null, 'other', 'orange', 'Supervisor sin actividad: x', p_kind => 'supervisor_sin_actividad');       -- pasada al admin
  c5 := pg_temp.al(co, s1, g, 'presence', 'red', 'Guarda fuera del puesto', p_kind => 'fuera_del_puesto');              -- abierta hace 10 días
  c6 := pg_temp.al(co, s1, null, 'works', 'yellow', 'Permiso de obra por aprobar', p_kind => 'permiso_obra');       -- cuando se pueda
  c7 := pg_temp.al(co, s1, g, 'late_start', 'orange', 'El guarda no ha iniciado su turno', p_kind => 'no_inicio_turno'); -- por decidir falta
  c8 := pg_temp.al(co, s1, g, 'other', 'red', 'Incidente reportado', p_kind => 'incidente');                     -- "Voy en camino" con hora
  c9 := pg_temp.al(co, s1, g, 'panic', 'red', 'PÁNICO', p_kind => 'panic');                                  -- pánico con ayuda en camino
  update public.alerts set case_state = 'closed', closed_at = now() where id = c3;
  update public.alerts set case_state = 'escalated', escalated_at = now(), escalated_auto = true where id = c4;
  update public.alerts set created_at = now() - interval '10 days' where id = c5;
  update public.alerts set review_pending = true, resolved_at = now() where id = c7;
  update public.alerts set attend_state = 'en_camino', attend_eta = now() + interval '15 minutes', attend_since = now() where id = c9;
  perform pg_temp.as_user(sup);
  perform public.alert_respond(c2, 'ack');
  perform public.alert_respond(c8, 'on_way', null, now() + interval '20 minutes');
  reset role;

  -- 1. App del admin (AAlert.pending): "no tiene marca de revisada" (carga lo de 7 días + todo lo no revisado).
  select count(*) into l1 from public.alerts a where a.company_id = co and a.reviewed_at is null;
  -- 2. Tarjeta de alertas del sitio: admin (cuenta las escaladas) y supervisor/monitoreo (no las cuentan).
  select count(*) filter (where pg_temp.card_pending(a, true)), count(*) filter (where pg_temp.card_pending(a, false))
    into l2a, l2s from public.alerts a where a.company_id = co;
  -- 3. supervisor_overview (burbuja del supervisor, Sitios del admin y monitoreo), llamada real como cada rol.
  perform pg_temp.as_user(sup);
  select coalesce(sum((x ->> 'pending_alerts')::int), 0) into l3s from jsonb_array_elements(public.supervisor_overview()) x;
  reset role;
  perform pg_temp.as_user(adm);
  select coalesce(sum((x ->> 'pending_alerts')::int), 0) into l3a from jsonb_array_elements(public.supervisor_overview()) x;
  -- 4. sites_attention (tarjetas de Sitios: "sin respuesta"), llamada real como admin.
  select coalesce(sum(t.unanswered), 0) into l4 from public.sites_attention() t;
  reset role;
  -- 5. alert_unread (globo de mensajes): alertas que considera "vivas".
  select count(*) into l5 from public.alerts a where a.company_id = co and a.resolved_at is null and a.case_state <> 'closed';
  -- 6. private.alert_state (sombra anterior): todo lo que no está resuelto ni cerrado.
  select count(*) into l6 from public.alerts a where a.company_id = co and private.alert_state(a) not in ('resuelta', 'caso_cerrado');
  -- Motor nuevo
  select coalesce(sum(c.numero), 0) into na from private.alert_counts(co, 'admin', adm) c;
  select coalesce(sum(c.numero), 0) into ns from private.alert_counts(co, 'supervisor', sup) c;
  select coalesce(sum(c.numero), 0) into nm from private.alert_counts(co, 'monitoreo', mon) c;

  r := r || E'\nTABLA (mismas 9 alertas): lugar = admin / supervisor';
  r := r || E'\n  1 app admin (revisada)      = ' || l1 || ' / -';
  r := r || E'\n  2 tarjeta del sitio         = ' || l2a || ' / ' || l2s;
  r := r || E'\n  3 supervisor_overview       = ' || l3a || ' / ' || l3s;
  r := r || E'\n  4 sites_attention (sin resp)= ' || l4 || ' / -';
  r := r || E'\n  5 alert_unread (vivas)      = ' || l5 || ' / -';
  r := r || E'\n  6 alert_state (sombra vieja)= ' || l6 || ' / -';
  r := r || E'\n  MOTOR NUEVO alert_counts    = ' || na || ' / ' || ns || ' (monitoreo ' || nm || ')';

  -- Lo que se espera HOY (las diferencias quedan escritas para que nadie las "arregle" sin querer en el paso 2):
  -- Desde 2026-12-19 un caso cerrado queda completo (alert_case_sync): ya no existe la "cerrada sin revisada" (#1922),
  -- así que la app del admin deja de contarla (antes 9).
  r := pg_temp.t(r, 'H1 app admin cuenta 8: la cerrada ya no cuenta (cerrado = completo); sí la amarilla, la de por decidir y las tomadas', l1 = 8);
  r := pg_temp.t(r, 'H2 tarjeta del sitio: admin 4 / supervisor 3 (pierde la de 10 días y la de "Entendido"; cuenta pánico y "Voy en camino")', l2a = 4 and l2s = 3);
  r := pg_temp.t(r, 'H3 supervisor_overview: 2 para los dos (no cuenta la escalada ni para el admin; la de "Voy en camino" se muestra amarilla)', l3a = 2 and l3s = 2);
  r := pg_temp.t(r, 'H4 sites_attention: 3 sin respuesta (solo 48 h, sin pánico; "Entendido" calla solo su teléfono, no es respuesta)', l4 = 3);
  r := pg_temp.t(r, 'H5 alert_unread: 7 vivas', l5 = 7);
  r := pg_temp.t(r, 'H6 alert_state: 7 abiertas (cuenta la amarilla y las tomadas)', l6 = 7);
  -- Motor nuevo (contrato v2 §9 + decisiones de Isaac):
  --   supervisor = c1, c2 ("Entendido" = Recibido, sigue sin tomar), c5 (sin ventana) = 3
  --   admin      = esas 3 + c4 (pasada a él) + c7 (por decidir) = 5 · monitoreo = 3 (igual que el supervisor)
  r := pg_temp.t(r, 'N1 motor nuevo: supervisor 3, monitoreo 3, admin 5', ns = 3 and nm = 3 and na = 5);
  r := pg_temp.t(r, 'N2 con el motor nuevo supervisor y monitoreo dan EL MISMO número', ns = nm);
  r := pg_temp.t(r, 'N3 la cerrada sin "revisada" (#1922) no cuenta en el motor nuevo',
                 not exists (select 1 from public.alerts a where a.id = c3 and private.alert_status(a) <> 'cerrada'));
  r := pg_temp.t(r, 'N4 hoy los 6 lugares NO coinciden entre sí (esto es lo que arregla el paso 2)',
                 (select count(distinct v) from unnest(array[l1, l2a, l3a, l4, l5, l6]) v) > 1);

  raise exception E'\nINFORME:%', r;
end $$;
