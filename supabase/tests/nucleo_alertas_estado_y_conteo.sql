-- Núcleo de alertas, pasos 0 y 1 (contrato v2): estado único, conteo por rol, catálogo de tipos, interruptor por
-- empresa y sombra del pánico con los tiempos reales. Todo EN SOMBRA: nada de esto lo lee ninguna pantalla todavía.
-- Datos propios; se deshace sola (termina con el INFORME). Esperado: todo "ok".
create function pg_temp.mk(p_role text, p_co uuid, p_name text, p_user text default null) returns uuid
language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email, username)
  values (u, p_co, p_role::public.app_role, p_name, case when p_role = 'guard' then null else u || '@prueba.invalid' end, p_user);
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
create function pg_temp.st(p uuid) returns text language sql as $f$
  select private.alert_status(a) from public.alerts a where a.id = p $f$;
create function pg_temp.col(p uuid) returns text language sql as $f$
  select private.alert_status_color(a) from public.alerts a where a.id = p $f$;
create function pg_temp.cnt(p_co uuid, p_role text, p_user uuid, p_col text) returns int language sql as $f$
  select coalesce(sum(case p_col when 'numero' then c.numero when 'por_atender' then c.por_atender when 'con_admin' then c.con_admin
                                when 'en_curso' then c.en_curso when 'cuando_se_pueda' then c.cuando_se_pueda
                                when 'por_decidir' then c.por_decidir end), 0)::int
    from private.alert_counts(p_co, p_role, p_user) c $f$;

create function pg_temp.fake(p_src text, p_title text, p_kind text) returns public.alerts language plpgsql as $f$
declare a public.alerts;
begin
  a.source := p_src; a.title := p_title; a.kind := p_kind; a.severity := 'red'; a.case_state := 'open';
  return a;
end $f$;

do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid();
  s1 uuid := gen_random_uuid(); s2 uuid := gen_random_uuid(); s3 uuid := gen_random_uuid();
  adm uuid; sup uuid; sup2 uuid; mon uuid; g uuid; adm2 uuid;
  n1 uuid; n2 uuid; n3 uuid; n4 uuid; n5 uuid; n6 uuid; n7 uuid; n8 uuid; n9 uuid; n10 uuid; n11 uuid;
  p1 uuid; p2 uuid; p3 uuid;
  r text := ''; n int; ok boolean; aud text;
begin
  insert into public.companies (id, name) values (co, 'Empresa Núcleo'), (co2, 'Empresa Núcleo Dos');
  adm := pg_temp.mk('company_admin', co, 'Admin N');
  -- Con teléfono y sesión viva: sin dónde recibir, el aviso subiría de inmediato (PR 2 del plan).
  with ses as (insert into auth.sessions (id, user_id) values (gen_random_uuid(), adm) returning id)
  insert into public.device_tokens (user_id, company_id, token, session_id) select adm, co, 'ficha-' || adm, id from ses;
  sup := pg_temp.mk('supervisor', co, 'Sup N');
  sup2 := pg_temp.mk('supervisor', co, 'Sup sin sitios');
  mon := pg_temp.mk('monitoreo', co, 'Monitoreo N');
  g := pg_temp.mk('guard', co, 'Guarda N', 'guardanucleo');
  adm2 := pg_temp.mk('company_admin', co2, 'Admin Dos');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values
    (s1, co, 'Casa N', 14.6, -90.5, 100), (s2, co, 'Bodega N', 14.6, -90.5, 100), (s3, co2, 'Sitio Dos', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s1, co);
  -- Con teléfono y sesión viva: sin dónde recibir, el aviso subiría de inmediato al administrador (PR 2 del plan).
  with ses as (insert into auth.sessions (id, user_id) values (gen_random_uuid(), sup) returning id)
  insert into public.device_tokens (user_id, company_id, token, session_id) select sup, co, 'ficha-' || sup, id from ses;
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s1, co);

  -- ── Catálogo ──
  select count(*) into n from public.alert_rules where kind in ('panic', 'sin_senales', 'puesto_sin_guarda', 'puesto_sigue_sin_guarda') and not can_disable;
  r := pg_temp.t(r, 'C1 los tipos que protegen al guarda no se pueden apagar (pánico, sin señales, puesto sin guarda)', n = 4);
  begin
    update public.alert_rules set enabled = false where kind = 'panic';
    ok := false;
  exception when check_violation then ok := true;
  end;
  r := pg_temp.t(r, 'C2 apagar el pánico lo impide la base', ok);
  select count(*) into n from public.alert_rules where level is null;
  r := pg_temp.t(r, 'C3 todo tipo tiene su nivel de hoy', n = 0);
  select count(*) into n from public.alert_rules r2 where r2.alarm and not exists (select 1 from public.alert_alarm_steps s where s.kind = r2.kind);
  r := pg_temp.t(r, 'C4 todo tipo con alarma tiene su escalera', n = 0);
  select count(*) into n from (values
      ('relief', 'Puesto sin guarda', 'puesto_sin_guarda', 'puesto_sin_guarda'), ('relief', 'El relevo no llegó (1 hora sin decisión)', 'relevo_sin_decision', 'relevo_no_llego'),
      ('late_start', 'El puesto sigue sin guarda (30 min)', 'puesto_sigue_sin_guarda', 'puesto_sigue_sin_guarda'), ('late_start', 'El guarda no ha iniciado su turno', 'no_inicio_turno', 'no_inicio_turno'),
      ('presence', 'Sin señales del guarda', 'sin_senales', 'sin_senales'), ('presence', 'Guarda fuera del puesto', 'fuera_del_puesto', 'fuera_del_puesto'),
      ('presence', 'Guarda sin ubicación', 'sin_ubicacion', 'sin_ubicacion'), ('handover', 'Relevo sin entrega · Garita', 'relevo_sin_entrega', 'relevo_sin_entrega'),
      ('photo', 'Foto pedida: Puerta', 'foto_pedida', 'foto_pedida'), ('photo', 'El guarda no pudo tomar la foto: x', 'foto_no_tomada', 'foto_no_tomada'),
      ('verification', 'Inicio de turno', 'verificacion_inicio', 'verificacion_inicio'), ('works', 'Permiso de obra por aprobar', 'permiso_obra', 'permiso_obra'),
      ('other', 'Registro no aceptado: Inicio de turno', 'registro_no_aceptado', 'registro_no_aceptado'), ('other', 'Incidente reportado', 'incidente', 'incidente'),
      ('other', 'Parte del incidente', 'incidente', 'incidente'), ('other', 'Supervisor sin actividad: Juan', 'supervisor_sin_actividad', 'supervisor_sin_actividad'),
      ('other', 'Sin monitoreo', 'sin_monitoreo', 'sin_monitoreo'), ('other', 'Sitio sin números de emergencia', 'sitio_sin_emergencia', 'sitio_sin_emergencia'),
      ('other', 'Ubicación imprecisa', 'ubicacion_imprecisa', 'ubicacion_imprecisa'), ('other', 'Teléfono sin permiso «No molestar»', 'telefono_no_molestar', 'telefono_no_molestar'),
      ('panic', 'PÁNICO', 'panic', 'panic'), ('other', 'Algo nuevo', 'otro', 'otro')) v(src, ttl, hecho, k)
   where private.alert_kind(pg_temp.fake(v.src, v.ttl, v.hecho)) is distinct from v.k;
  r := pg_temp.t(r, 'C5 cada hecho cae en su tipo (y lo desconocido en "otro")', n = 0);

  -- ── Estado único ──
  n1 := pg_temp.al(co, s1, g, 'presence', 'red', 'Sin señales del guarda', p_kind => 'sin_senales');            -- nueva
  n2 := pg_temp.al(co, s1, g, 'other', 'orange', 'Incidente reportado', p_kind => 'incidente');               -- "Entendido" = Recibido
  n3 := pg_temp.al(co, s1, g, 'other', 'red', 'Incidente reportado', p_kind => 'incidente');                  -- "Voy en camino" con hora
  n4 := pg_temp.al(co, s1, null, 'works', 'yellow', 'Permiso de obra por aprobar', p_kind => 'permiso_obra');    -- cuando se pueda
  n5 := pg_temp.al(co, s1, g, 'other', 'orange', 'Registro no aceptado: x', p_kind => 'registro_no_aceptado');           -- pasada al admin
  n6 := pg_temp.al(co, s1, g, 'late_start', 'orange', 'El guarda no ha iniciado su turno', p_kind => 'no_inicio_turno'); -- por decidir
  n7 := pg_temp.al(co, s1, g, 'other', 'red', 'Incidente reportado', p_kind => 'incidente');                  -- cerrada sin "revisada" (#1922)
  n8 := pg_temp.al(co, s1, g, 'presence', 'red', 'Guarda fuera del puesto', p_kind => 'fuera_del_puesto');           -- vieja (30 días), sigue abierta
  n9 := pg_temp.al(co, s2, null, 'other', 'red', 'Sitio sin números de emergencia', p_kind => 'sitio_sin_emergencia');   -- sitio sin supervisor
  n10 := pg_temp.al(co, s1, g, 'other', 'red', 'Incidente reportado', p_kind => 'incidente');                 -- compromiso vencido
  n11 := pg_temp.al(co, s1, g, 'other', 'red', 'Incidente reportado', p_kind => 'incidente');                 -- llegó al sitio
  update public.alerts set case_state = 'escalated', escalated_at = now() where id = n5;
  update public.alerts set review_pending = true, resolved_at = now() where id = n6;
  update public.alerts set case_state = 'closed', closed_at = now() where id = n7;
  update public.alerts set created_at = now() - interval '30 days' where id = n8;
  update public.alerts set attend_state = 'tarde', severity = 'red' where id = n10;
  update public.alerts set attend_state = 'en_sitio', attend_arrived_at = now() where id = n11;
  perform pg_temp.as_user(sup);
  perform public.alert_respond(n2, 'ack');
  perform public.alert_respond(n3, 'on_way', null, now() + interval '20 minutes');
  reset role;

  r := pg_temp.t(r, 'E1 alerta nueva roja: nueva y roja', pg_temp.st(n1) = 'nueva' and pg_temp.col(n1) = 'rojo');
  r := pg_temp.t(r, 'E2 "Entendido" = Recibido: sigue nueva y naranja aunque hoy la app la pinte amarilla',
                 pg_temp.st(n2) = 'nueva' and pg_temp.col(n2) = 'naranja'
                 and (select severity = 'yellow' and attend_state = 'tomada' from public.alerts where id = n2));
  r := pg_temp.t(r, 'E3 "Voy en camino" con hora: tomada y amarilla', pg_temp.st(n3) = 'tomada' and pg_temp.col(n3) = 'amarillo');
  r := pg_temp.t(r, 'E4 amarilla sin tomar: cuando_se_pueda', pg_temp.st(n4) = 'cuando_se_pueda' and pg_temp.col(n4) = 'amarillo');
  r := pg_temp.t(r, 'E5 escalada sigue sin tomar (estado nueva, dueño admin)',
                 pg_temp.st(n5) = 'nueva' and (select private.alert_owner(a) from public.alerts a where a.id = n5) = 'admin');
  r := pg_temp.t(r, 'E6 el guarda llegó y falta decidir la falta: por_decidir (naranja)', pg_temp.st(n6) = 'por_decidir' and pg_temp.col(n6) = 'naranja');
  r := pg_temp.t(r, 'E7 REGLA DE ORO: caso cerrado aunque no esté "revisado" = cerrada y gris', pg_temp.st(n7) = 'cerrada' and pg_temp.col(n7) = 'gris');
  r := pg_temp.t(r, 'E8 compromiso vencido: tomada_vencida y roja', pg_temp.st(n10) = 'tomada_vencida' and pg_temp.col(n10) = 'rojo');
  r := pg_temp.t(r, 'E9 llegada con GPS: en_sitio y amarilla', pg_temp.st(n11) = 'en_sitio' and pg_temp.col(n11) = 'amarillo');
  update public.alerts set cover_state = 'cubierto' where id = n1;
  r := pg_temp.t(r, 'E10 cover_state cubierto también es en_sitio', pg_temp.st(n1) = 'en_sitio');
  update public.alerts set cover_state = null where id = n1;
  update public.alerts set case_state = 'closed', attend_state = 'en_camino', review_pending = true, resolved_at = now() where id = n7;
  r := pg_temp.t(r, 'E11 REGLA DE ORO con todas las columnas en contra: sigue cerrada', pg_temp.st(n7) = 'cerrada');
  r := pg_temp.t(r, 'E12 el nivel original de la alerta se conserva aunque la app la repinte', (select private.alert_level(a) from public.alerts a where a.id = n2) = 'orange');

  -- ── Conteo por rol (decisiones de Isaac 2026-12-16; sin ventanas de tiempo) ──
  -- Sitio Casa N: por atender = n1, n2, n8 (30 días), n10 = 4 · con admin = n5 · en curso = n3, n11 · cuando se pueda = n4 · por decidir = n6
  r := pg_temp.t(r, 'R1 supervisor: número = solo lo que nadie tomó en SUS sitios (4)', pg_temp.cnt(co, 'supervisor', sup, 'numero') = 4);
  r := pg_temp.t(r, 'R2 supervisor: la pasada al admin no suma (gris, aparte = 1)', pg_temp.cnt(co, 'supervisor', sup, 'con_admin') = 1);
  r := pg_temp.t(r, 'R3 supervisor: en curso (2) y cuando se pueda (1) aparte; por decidir no es suyo (0)',
                 pg_temp.cnt(co, 'supervisor', sup, 'en_curso') = 2 and pg_temp.cnt(co, 'supervisor', sup, 'cuando_se_pueda') = 1
                 and pg_temp.cnt(co, 'supervisor', sup, 'por_decidir') = 0);
  r := pg_temp.t(r, 'R4 supervisor sin sitios: 0', pg_temp.cnt(co, 'supervisor', sup2, 'numero') = 0);
  r := pg_temp.t(r, 'R5 monitoreo: todos los sitios de la empresa (4 + 1 de Bodega = 5)', pg_temp.cnt(co, 'monitoreo', mon, 'numero') = 5);
  r := pg_temp.t(r, 'R6 admin: sin tomar + pasadas a él + por decidir (5 + 1 + 1 = 7)', pg_temp.cnt(co, 'admin', adm, 'numero') = 7);
  r := pg_temp.t(r, 'R7 la alerta de 30 días SIGUE contando (sin ventana de 7 días)',
                 (select c.por_atender from private.alert_counts(co, 'supervisor', sup) c where c.site_id = s1) = 4);
  n := pg_temp.cnt(co, 'admin', adm, 'numero') + pg_temp.cnt(co, 'supervisor', sup, 'numero') + pg_temp.cnt(co, 'monitoreo', mon, 'numero');
  update public.alerts set case_state = 'closed', closed_at = now() where id = n1;  -- cerrada sin "revisada", como #1922
  r := pg_temp.t(r, 'R8 cerrar un caso lo saca del número de los 3 roles al mismo tiempo (resta 3 en total)',
                 pg_temp.cnt(co, 'admin', adm, 'numero') + pg_temp.cnt(co, 'supervisor', sup, 'numero') + pg_temp.cnt(co, 'monitoreo', mon, 'numero') = n - 3);
  -- Reabrir a mano limpia también las fechas que el cierre completa (desde 2026-12-19 un caso cerrado queda completo).
  update public.alerts set case_state = 'open', closed_at = null, resolved_at = null, resolved_name = null,
                           reviewed_at = null, review_outcome = null where id = n1;
  r := pg_temp.t(r, 'R9 otra empresa no ve nada de esta', pg_temp.cnt(co2, 'admin', adm2, 'numero') = 0);
  update public.alert_rules set seen_by = array['supervisor', 'admin'] where kind = 'sitio_sin_emergencia';
  r := pg_temp.t(r, 'R10 quién la ve por tipo: si monitoreo no está en seen_by, no la cuenta (5 → 4)', pg_temp.cnt(co, 'monitoreo', mon, 'numero') = 4);
  update public.alert_rules set seen_by = array['supervisor', 'monitoreo', 'admin'] where kind = 'sitio_sin_emergencia';
  -- Coherencia: el mismo conjunto da el mismo número a todos (sin escaladas ni por decidir, admin = supervisor en su sitio)
  r := pg_temp.t(r, 'R11 mismo sitio, misma cuenta de "por atender" para supervisor, monitoreo y admin',
                 (select c.por_atender from private.alert_counts(co, 'supervisor', sup) c where c.site_id = s1)
                 = (select c.por_atender from private.alert_counts(co, 'monitoreo', mon) c where c.site_id = s1)
                 and (select c.por_atender from private.alert_counts(co, 'monitoreo', mon) c where c.site_id = s1)
                 = (select c.por_atender from private.alert_counts(co, 'admin', adm) c where c.site_id = s1));
  perform pg_temp.as_user(sup);
  begin
    perform * from private.alert_counts(co, 'admin', adm);
    ok := false;
  exception when insufficient_privilege then ok := true;
  end;
  reset role;
  r := pg_temp.t(r, 'R12 nadie con sesión puede llamar el conteo en sombra (solo la base)', ok);

  -- ── Interruptor por empresa ──
  -- Desde 2026-12-19 toda empresa nueva nace con el motor nuevo (trigger trg_company_birth_rules).
  r := pg_temp.t(r, 'I1 empresa nueva nace con el motor nuevo ENCENDIDO', private.new_alert_engine(co) and private.new_alert_engine(co2));
  update public.company_alert_engine set new_engine = false where company_id = co;
  insert into public.company_alert_engine (company_id, new_engine) values (co2, true)
  on conflict (company_id) do update set new_engine = excluded.new_engine;
  r := pg_temp.t(r, 'I2 se enciende solo para la empresa elegida', private.new_alert_engine(co2) and not private.new_alert_engine(co));
  perform pg_temp.as_user(adm2);
  select count(*) into n from public.company_alert_engine;
  begin
    update public.company_alert_engine set new_engine = false where company_id = co2;
    get diagnostics n = row_count;
    ok := n = 0;
  exception when insufficient_privilege then ok := true;
  end;
  reset role;
  r := pg_temp.t(r, 'I3 el admin ve su interruptor pero NO lo puede cambiar', ok and private.new_alert_engine(co2));
  perform pg_temp.as_user(adm);
  select count(*) into n from public.company_alert_engine where company_id = co2;
  reset role;
  r := pg_temp.t(r, 'I4 el admin de otra empresa no ve interruptores ajenos', n = 0);
  perform pg_temp.as_user(adm);
  begin perform 1 from public.alert_rules; ok := false; exception when insufficient_privilege then ok := true; end;
  reset role;
  r := pg_temp.t(r, 'I5 el catálogo sigue cerrado a la app (se abre en el paso 2)', ok);

  -- ── Paso 0: sombra del pánico con tiempos reales ──
  p1 := pg_temp.al(co, s1, g, 'panic', 'red', 'PÁNICO', p_kind => 'panic');
  select string_agg(audience, ',' order by step) into aud from private.alert_alarm_plan(p1);
  r := pg_temp.t(r, 'P1 pánico al instante: supervisor Y monitoreo a la vez', aud = 'supervisor,monitoreo');
  r := pg_temp.t(r, 'P2 ... y pasan al admin a los 2 min',
                 (select bool_and(due_at = (select created_at from public.alerts where id = p1) + interval '2 minutes') from private.alert_alarm_plan(p1)));
  update public.alerts set created_at = now() - interval '150 seconds' where id = p1;
  select string_agg(audience, ',' order by step) into aud from private.alert_alarm_plan(p1);
  r := pg_temp.t(r, 'P3 a los 2,5 min sin atender suena al admin', aud = 'admin');
  p2 := pg_temp.al(co, s2, null, 'panic', 'red', 'PÁNICO', p_kind => 'panic');  -- Bodega: sin supervisor
  select string_agg(audience, ',' order by step) into aud from private.alert_alarm_plan(p2);
  r := pg_temp.t(r, 'P4 sitio sin supervisor: monitoreo al instante y admin a los 2 min',
                 aud = 'monitoreo' and (select due_at from private.alert_alarm_plan(p2)) = (select created_at from public.alerts where id = p2) + interval '2 minutes');
  update public.profiles set active = false where id = mon;
  select string_agg(audience, ',' order by step) into aud from private.alert_alarm_plan(p2);
  r := pg_temp.t(r, 'P5 sin supervisor ni monitoreo: admin al instante (como el motor real)', aud = 'admin');
  select string_agg(audience, ',' order by step) into aud from private.alert_alarm_plan(p1);
  update public.alerts set created_at = now() where id = p1;
  select string_agg(audience, ',' order by step) into aud from private.alert_alarm_plan(p1);
  r := pg_temp.t(r, 'P6 con supervisor y sin monitoreo: supervisor al instante, admin igual a los 2 min',
                 aud = 'supervisor' and (select due_at from private.alert_alarm_plan(p1)) = (select created_at from public.alerts where id = p1) + interval '2 minutes');
  update public.profiles set active = true where id = mon;
  perform private.alert_ladder_tick();
  select string_agg(audience, ',' order by step) into aud from public.alert_ladder_shadow where alert_id = p1;
  r := pg_temp.t(r, 'P7 el reloj de la sombra anota a los dos que suenan a la vez', aud = 'supervisor,monitoreo');
  p3 := pg_temp.al(co, s1, null, 'relief', 'red', 'Puesto sin guarda', p_kind => 'puesto_sin_guarda');
  select string_agg(audience || ':' || extract(epoch from due_at - (select created_at from public.alerts where id = p3))::int / 60, ',') into aud
    from private.alert_alarm_plan(p3);
  r := pg_temp.t(r, 'P8 la escalera de "Puesto sin guarda" no cambió (supervisor 15 min)', aud = 'supervisor:15');
  -- Desde el paso 2 las PANTALLAS leen lo nuevo detrás del interruptor; los RELOJES todavía no (paso 4).
  r := pg_temp.t(r, 'P9 ningún reloj ni aviso lee lo nuevo (solo pantallas del paso 2 y el número del paso 3)',
                 not exists (select 1 from pg_proc p join pg_namespace s on s.oid = p.pronamespace
                              where s.nspname in ('public', 'private') and p.prokind = 'f'
                                and p.proname not in ('alert_counts', 'alert_status', 'alert_status_color', 'alert_level', 'alert_owner',
                                                      'supervisor_overview', 'sites_attention', 'my_alert_counts', 'alert_motor_estado', 'alert_group', 'alert_card', 'alarm_repeats',
                                                      'alert_engine_on', 'counts_role', 'alert_born_case',
                                                      'site_rounds', -- pantalla: si la alerta de una ronda sigue abierta (docs/disenos/vista-ver-su-ronda.md)
                                                      'track_cleanup_tick', -- borrado de la ubicación a los 90 días: si el caso de ese turno sigue abierto, la deja (docs/disenos/ubicacion-real-del-guarda.md)
                                                      'alarm_repeat_tick') -- PR 2 del plan: el reloj que repite las rojas usa el estado único
                                and p.prosrc ~ '(alert_status\(|alert_counts\(|new_alert_engine\(|alert_status_color\()'));

  raise exception E'\nINFORME:%', r;
end $$;
