-- Una sola regla de quién tiene el puesto (auditoría 2026-12-19). Reproduce la noche del 18/12 en Seguridad Guatemala:
-- un guarda "fantasma" (recibió hace 6 días y nunca entregó) y el guarda real con el teléfono mudo pasadas sus horas.
-- Antes: el fantasma contaba como "otro guarda" y la roja no salía; los avisos de los dos se mezclaban en uno.
-- Datos propios; se deshace sola (INFORME). Esperado: todo "ok".
\ir dos_conexiones/comun/cupo_de_dos.sql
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
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;

do $$
declare
  co uuid := gen_random_uuid(); s uuid := gen_random_uuid(); p1 uuid := gen_random_uuid(); p2 uuid := gen_random_uuid();
  sup uuid; ga uuid; gb uuid; gc uuid; gd uuid; ge uuid; gf uuid; gh uuid; gi uuid; gj uuid;
  p3 uuid := gen_random_uuid(); p4 uuid := gen_random_uuid(); p5 uuid := gen_random_uuid(); p6 uuid := gen_random_uuid();
  rf uuid := gen_random_uuid(); rj uuid := gen_random_uuid(); host uuid; falta uuid;
  ra uuid := gen_random_uuid(); rb uuid := gen_random_uuid();
  r text := ''; n int; a public.alerts%rowtype; b public.alerts%rowtype; j jsonb;
begin
  -- Empresa NUEVA: nace con fin de turno estricto y motor nuevo (company_birth_rules). Sin turnos programados.
  insert into public.companies (id, name, time_format) values (co, 'Empresa Regla Única', '12h');
  r := pg_temp.t(r, 'A0 la empresa nueva nace con fin de turno estricto', private.shift_rule(co, 'strict_end'));
  sup := pg_temp.mk('supervisor', co, 'Sup Regla');
  ga := pg_temp.mk('guard', co, 'Guarda Fantasma', 'reglaunica1');
  gb := pg_temp.mk('guard', co, 'Guarda Real', 'reglaunica2');
  gc := pg_temp.mk('guard', co, 'Guarda Relevo', 'reglaunica3');
  gd := pg_temp.mk('guard', co, 'Fantasma Dos', 'reglaunica4');
  ge := pg_temp.mk('guard', co, 'Guarda Entrega', 'reglaunica5');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Casa Regla', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  -- El supervisor tiene dónde oír: si no, la roja sube al administrador al nacer y entonces queda por decidir en vez de cerrarse sola.
  insert into auth.sessions (id, user_id) values (sup, sup);
  insert into public.device_tokens (user_id, company_id, token, session_id) values (sup, co, 'ficha-' || sup, sup);
  insert into public.guard_sites (guard_id, site_id, company_id) values (ga, s, co), (gb, s, co), (gc, s, co), (gd, s, co), (ge, s, co);
  insert into public.site_posts (id, company_id, site_id, name, shift_hours, guards_required) values
    (p1, co, s, 'Garita Regla', 8, 2), (p2, co, s, 'Portón Regla', 8, 1);
  -- En estas pruebas el número es el cupo: guardas a la vez.
  update public.site_posts set guards_on_duty = greatest(1, guards_required) where site_id = s;

  -- El fantasma recibió hace 6 días y su teléfono calló hace 5. El real recibió hace 9 h y calló hace 7 h.
  insert into public.post_handovers (id, company_id, site_id, post_id, kind, actor_id, created_at) values
    (ra, co, s, p1, 'reception', ga, now() - interval '6 days'),
    (rb, co, s, p1, 'reception', gb, now() - interval '9 hours');
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, inside_site) values
    (ga, co, s, now() - interval '5 days', now() - interval '5 days', true),
    (gb, co, s, now() - interval '7 hours', now() - interval '7 hours', true);

  -- ── La regla única ──
  select count(*) into n from private.post_guards(p1) pg where pg.counts;
  r := pg_temp.t(r, 'A1 ni el fantasma ni el guarda mudo pasado de horas cuentan como presentes', n = 0);
  r := pg_temp.t(r, 'A2 el fantasma está vencido; el real todavía no',
    (select pg.stale from private.post_guards(p1) pg where pg.guard_id = ga)
    and not (select pg.stale from private.post_guards(p1) pg where pg.guard_id = gb));
  r := pg_temp.t(r, 'A3 post_holders usa la misma definición de vencido',
    (select h.stale from private.post_holders(s) h where h.guard_id = ga)
    and not (select h.stale from private.post_holders(s) h where h.guard_id = gb));

  -- ── Fin de turno ──
  j := private.shift_end_tick();
  select * into a from public.alerts x where x.source = 'relief' and x.post_id = p1 and x.guard_id = ga;
  select * into b from public.alerts x where x.source = 'relief' and x.post_id = p1 and x.guard_id = gb;
  select count(*) into n from public.alerts x where x.source = 'relief' and x.post_id = p1;
  r := pg_temp.t(r, 'B1 cada guarda tiene SU caso (2 alertas, no una mezclada)', n = 2 and a.id is not null and b.id is not null);
  r := pg_temp.t(r, 'B2 la del fantasma queda amarilla "No entregó el puesto" y solo habla de él',
    a.severity = 'yellow' and a.title = 'No entregó el puesto' and a.detail like '%Guarda Fantasma%'
    and not exists (select 1 from public.alert_messages m where m.alert_id = a.id));
  r := pg_temp.t(r, 'B3 la roja "Puesto sin guarda" SÍ sale: el fantasma ya no la tapa',
    b.severity = 'red' and b.title = 'Puesto sin guarda');
  r := pg_temp.t(r, 'B4 una sola roja por puesto',
    (select count(*) from public.alerts x where x.post_id = p1 and x.severity = 'red') = 1);
  r := pg_temp.t(r, 'B5 la hora sale en el formato de la empresa (12 h) y con fecha si no es de hoy',
    a.detail ~ '\d\d/\d\d \d{1,2}:\d\d (AM|PM)' and a.detail !~ ' \d\d:\d\d[^ ]');
  r := pg_temp.t(r, 'B6 sin turno programado no inventa un horario ("debía terminar")',
    a.detail not like '%debía terminar%' and a.detail like '%8 horas del puesto%');
  j := private.shift_end_tick();
  r := pg_temp.t(r, 'B7 la segunda vuelta no repite nada',
    (select count(*) from public.alerts x where x.source = 'relief' and x.post_id = p1) = 2
    and (j ->> 'amarillas')::int = 0);

  -- Con turno programado sí dice "debía terminar"
  r := pg_temp.t(r, 'B8 hora(): hoy sin fecha, otro día con fecha, 24 h si la empresa no dice otra cosa',
    private.hora(co, now()) ~ '^\d{1,2}:\d\d (AM|PM)$'
    and private.hora(co, now() - interval '3 days') ~ '^\d\d/\d\d \d{1,2}:\d\d (AM|PM)$'
    and private.hora(null, now()) ~ '^\d\d:\d\d$');

  -- ── Puesto abandonado: se libera solo ──
  n := private.post_release_tick();
  r := pg_temp.t(r, 'C1 el fantasma sale del puesto (motivo abandoned); el real no',
    n = 1 and exists (select 1 from public.post_stays e where e.reception_id = ra and e.reason = 'abandoned')
    and not exists (select 1 from public.post_stays e where e.reception_id = rb and e.ended_at is not null));
  r := pg_temp.t(r, 'C2 ya nadie lo ve con el puesto: ni la regla nueva ni las de antes',
    not exists (select 1 from private.post_guards(p1) pg where pg.guard_id = ga)
    and not exists (select 1 from public.post_stays oc where oc.post_id = p1 and oc.ended_at is null and oc.guard_id = ga)
    and not exists (select 1 from private.post_holders(s) h where h.guard_id = ga));
  r := pg_temp.t(r, 'C3 queda escrito en la bitácora del sitio y en el expediente de su aviso, que sigue abierto',
    exists (select 1 from public.site_log l where l.site_id = s and l.body like '%liberó el puesto%Guarda Fantasma%')
    and exists (select 1 from public.alert_messages m where m.alert_id = a.id and m.body like 'El sistema liberó el puesto%')
    and (select x.reviewed_at is null from public.alerts x where x.id = a.id));
  r := pg_temp.t(r, 'C4 la segunda vuelta no lo repite', private.post_release_tick() = 0);

  -- Un guarda vencido que SIGUE reportando dentro no se saca
  update public.post_handovers set created_at = now() - interval '20 hours' where id = rb; update public.post_stays st set received_at = h.created_at, since = case when st.since = st.received_at then h.created_at else least(st.since, h.created_at) end, ended_at = case when h.kind = 'delivery' then now() end, reason = case when h.kind = 'delivery' then 'delivered' end from public.post_handovers h where h.id = st.reception_id and st.ended_at is null;
  update public.guard_presence set last_beat_at = now(), happened_at = now() where guard_id = gb;
  r := pg_temp.t(r, 'C5 vencido pero reportando dentro: cuenta y no se libera',
    (select pg.stale and pg.counts from private.post_guards(p1) pg where pg.guard_id = gb) and private.post_release_tick() = 0);

  -- ── Cierres ──
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, p1, 'delivery', gb, now() - interval '3 minutes');
  r := pg_temp.t(r, 'D1 entregar un puesto que ya estaba solo no apaga la roja (R19); la del fantasma tampoco se toca',
    (select private.relief_case_open(x) and x.severity = 'red' from public.alerts x where x.id = b.id)
    and (select x.reviewed_at is null from public.alerts x where x.id = a.id));
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, p1, 'reception', gc, now() - interval '2 minutes');
  r := pg_temp.t(r, 'D2 al llegar el relevo se cierran la roja y la del fantasma, aunque su recepción sea de hace 6 días',
    (select x.reviewed_at is not null from public.alerts x where x.id = b.id) and
    (select x.reviewed_at is not null and x.review_note like '%llegó el relevo%' from public.alerts x where x.id = a.id));

  -- ── Falta un guarda en el puesto (pide 2, hay 1) ──
  n := private.post_short_tick();
  r := pg_temp.t(r, 'E1 antes de 10 min solo se anota desde cuándo falta',
    n = 0 and exists (select 1 from private.post_short x where x.post_id = p1 and x.have = 1 and x.need = 2));
  update private.post_short set since = now() - interval '11 minutes' where post_id = p1;
  n := private.post_short_tick();
  select * into a from public.alerts x where x.post_id = p1 and x.title = 'Falta un guarda en el puesto';
  r := pg_temp.t(r, 'E2 a los 10 min sale la naranja "Falta un guarda en el puesto" (1 de 2)',
    n = 1 and a.severity = 'orange' and a.detail like '%hay 1 de 2 guardas%' and private.alert_kind(a) = 'puesto_incompleto');
  r := pg_temp.t(r, 'E3 no se repite en la siguiente vuelta',
    private.post_short_tick() = 0 and (select count(*) from public.alerts x where x.post_id = p1 and x.title = 'Falta un guarda en el puesto') = 1);
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, p1, 'reception', gb, now() - interval '1 minute');
  n := private.post_short_tick();
  r := pg_temp.t(r, 'E4 al completarse el puesto se cierra sola',
    (select x.reviewed_at is not null and x.review_note like '%ya tiene los guardas que pide a la vez (2)%' from public.alerts x where x.id = a.id)
    and not exists (select 1 from private.post_short x where x.post_id = p1));
  r := pg_temp.t(r, 'E5 un puesto de 1 guarda nunca entra en este aviso',
    not exists (select 1 from private.post_short x where x.post_id = p2));

  -- ── Relevo: entregar sin relevo con un fantasma en el puesto ──
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values
    (co, s, p2, 'reception', gd, now() - interval '6 days'),
    (co, s, p2, 'reception', ge, now() - interval '2 hours'),
    (co, s, p2, 'delivery', ge, now() - interval '6 minutes');
  j := private.relief_tick();
  r := pg_temp.t(r, 'F1 entregó sin relevo: la roja sale aunque un fantasma "tenga" el puesto',
    exists (select 1 from public.alerts x where x.post_id = p2 and x.title = 'Puesto sin guarda' and x.severity = 'red' and x.guard_id = ge));

  -- ── Dos guardas del mismo puesto que desaparecen a la vez: antes cada uno tapaba al otro ──
  update public.post_handovers set created_at = now() - interval '9 hours' where post_id = p1 and kind = 'reception' and actor_id in (gb, gc)
     and created_at > now() - interval '1 hour'; update public.post_stays st set received_at = h.created_at, since = case when st.since = st.received_at then h.created_at else least(st.since, h.created_at) end, ended_at = case when h.kind = 'delivery' then now() end, reason = case when h.kind = 'delivery' then 'delivered' end from public.post_handovers h where h.id = st.reception_id and st.ended_at is null;
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, inside_site)
  values (gc, co, s, now() - interval '7 hours', now() - interval '7 hours', true);
  update public.guard_presence set last_beat_at = now() - interval '7 hours' where guard_id = gb;
  j := private.shift_end_tick();
  r := pg_temp.t(r, 'G1 los dos se fueron sin entregar: sale UNA roja "Puesto sin guarda"',
    (select count(*) from public.alerts x where x.post_id = p1 and x.title = 'Puesto sin guarda' and x.reviewed_at is null) = 1);

  -- ── Revisión independiente (F1): la roja no se mete dentro de "Falta un guarda" y las dos se cierran solas ──
  gf := pg_temp.mk('guard', co, 'Guarda Efe', 'reglaunica6');
  gh := pg_temp.mk('guard', co, 'Guarda Hache', 'reglaunica7');
  gi := pg_temp.mk('guard', co, 'Guarda I', 'reglaunica8');
  gj := pg_temp.mk('guard', co, 'Guarda Jota', 'reglaunica9');
  insert into public.guard_sites (guard_id, site_id, company_id) values (gf, s, co), (gh, s, co), (gi, s, co), (gj, s, co);
  insert into public.site_posts (id, company_id, site_id, name, shift_hours, guards_required) values
    (p3, co, s, 'Puesto Tres', 8, 2), (p4, co, s, 'Puesto Cuatro', 8, 1), (p5, co, s, 'Puesto Cinco', 8, 1), (p6, co, s, 'Puesto Seis', 12, 1);
  -- En estas pruebas el número es el cupo: guardas a la vez.
  update public.site_posts set guards_on_duty = greatest(1, guards_required) where site_id = s;
  -- Pasado de horas pero reportando dentro: cuenta. El puesto pide 2 y hay 1.
  insert into public.post_handovers (id, company_id, site_id, post_id, kind, actor_id, created_at) values (rf, co, s, p3, 'reception', gf, now() - interval '9 hours');
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, inside_site) values (gf, co, s, now(), now(), true);
  j := private.shift_end_tick();
  -- Como en la base real: el guarda NO tiene amarillo propio abierto (ya fue revisado).
  update public.alerts set reviewed_at = now(), review_outcome = 'justified', review_note = 'prueba'
   where post_id = p3 and title = 'No entregó el puesto';
  n := private.post_short_tick();
  update private.post_short set since = now() - interval '11 minutes' where post_id = p3;
  n := private.post_short_tick();
  select id into falta from public.alerts x where x.post_id = p3 and x.title = 'Falta un guarda en el puesto' and x.reviewed_at is null;
  r := pg_temp.t(r, 'I1 "Falta un guarda" abierta y con aviso al teléfono del supervisor',
    falta is not null and exists (select 1 from public.push_outbox o where o.user_id = sup and o.dedupe_key = 'alert:' || falta || ':' || sup));
  update public.guard_presence set last_beat_at = now() - interval '7 minutes' where guard_id = gf;
  j := private.shift_end_tick();
  r := pg_temp.t(r, 'I2 la roja "Puesto sin guarda" sale como alerta propia, con su llave; "Falta un guarda" no cambia',
    exists (select 1 from public.alerts x where x.source_id = md5(rf::text || '|left')::uuid and x.severity = 'red' and x.reviewed_at is null)
    and (select x.title = 'Falta un guarda en el puesto' and x.severity = 'orange' from public.alerts x where x.id = falta)
    and not exists (select 1 from public.alert_merged g where g.case_alert = falta));
  n := private.post_short_tick();
  r := pg_temp.t(r, 'I3 con 0 guardas "Falta un guarda" se cierra sola (queda la roja)',
    (select x.reviewed_at is not null from public.alerts x where x.id = falta));
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id) values (co, s, p3, 'delivery', gf);
  r := pg_temp.t(r, 'I4 entrega y no hay nadie más: la roja sigue abierta (R19)',
    (select private.relief_case_open(x) from public.alerts x where x.source_id = md5(rf::text || '|left')::uuid));

  -- ── (F2) Un naranja del mismo guarda se junta con su amarillo SIN cambiarle el título: entregar lo sigue cerrando ──
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, p4, 'reception', gh, now() - interval '9 hours');
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, inside_site) values (gh, co, s, now(), now(), true);
  j := private.shift_end_tick();
  insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail, kind)
  values (co, s, p4, gh, 'relief', gen_random_uuid(), 'orange', 'El relevo no llegó', 'Puesto Cuatro: prueba.', 'relevo_no_llego')
  on conflict (source, source_id) do nothing;
  select count(*) into n from public.alerts x where x.post_id = p4;
  r := pg_temp.t(r, 'J1 el naranja se junta con el amarillo y el caso conserva título y nivel',
    n = 1 and (select x.title = 'No entregó el puesto' and x.severity = 'yellow' from public.alerts x where x.post_id = p4));
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id) values (co, s, p4, 'delivery', gh);
  r := pg_temp.t(r, 'J2 al entregar se cierra', (select x.reviewed_at is not null from public.alerts x where x.post_id = p4));

  -- ── La roja que se juntó con otro caso del puesto también se cierra (el cierre mira alert_merged) ──
  insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail, kind)
  values (co, s, p5, gi, 'relief', gen_random_uuid(), 'orange', 'El relevo no llegó', 'Puesto Cinco: prueba.', 'relevo_no_llego') returning id into host;
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, p5, 'reception', gi, now() - interval '9 hours');
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, inside_site)
  values (gi, co, s, now() - interval '7 minutes', now() - interval '7 minutes', true);
  j := private.shift_end_tick();
  r := pg_temp.t(r, 'K1 la roja se juntó con el caso abierto del puesto: una sola fila, roja "Puesto sin guarda"',
    (select count(*) from public.alerts x where x.post_id = p5) = 1
    and (select x.severity = 'red' and x.title = 'Puesto sin guarda' from public.alerts x where x.id = host));
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id) values (co, s, p5, 'delivery', gi);
  r := pg_temp.t(r, 'K2 entrega el puesto que ya estaba solo: sigue abierta y no nace otra (R19)',
    (select private.relief_case_open(x) from public.alerts x where x.id = host)
    and (select count(*) from public.alerts x where x.post_id = p5) = 1);
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id) values (co, s, p5, 'reception', gh);
  r := pg_temp.t(r, 'K3 al recibir otro se cierra aunque la llave de la fila sea otra',
    (select x.reviewed_at is not null from public.alerts x where x.id = host));

  -- ── (F3) Turno programado de 24 h en un puesto de 12: no se libera antes de que salga la roja ──
  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (gen_random_uuid(), co, s, p6, gj, now() - interval '24 hours', now() - interval '2 minutes');
  insert into public.post_handovers (id, company_id, site_id, post_id, kind, actor_id, created_at) values (rj, co, s, p6, 'reception', gj, now() - interval '24 hours');
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, inside_site)
  values (gj, co, s, now() - interval '40 minutes', now() - interval '40 minutes', true);
  r := pg_temp.t(r, 'L1 su turno acaba de terminar: vencido y mudo, pero todavía NO se libera',
    (select pg.stale from private.post_guards(p6) pg where pg.guard_id = gj) and private.post_release_tick() = 0
    and exists (select 1 from private.post_guards(p6) pg where pg.guard_id = gj));
  update public.shifts set ends_at = now() - interval '31 minutes' where post_id = p6;
  j := private.shift_rules_tick();
  r := pg_temp.t(r, 'L2 pasados 30 min del fin: primero sale la roja con "terminó su turno" y después se libera',
    exists (select 1 from public.alerts x join public.alert_messages m on m.alert_id = x.id
             where x.post_id = p6 and x.severity = 'red' and x.title = 'Puesto sin guarda' and x.detail like '%terminó su turno%'
               and m.body like '%debía terminar a las%')
    and exists (select 1 from public.post_stays e where e.reception_id = rj and e.reason = 'abandoned'));

  -- La tarea de cada minuto corre completa
  j := private.shift_rules_tick();
  r := pg_temp.t(r, 'H1 la tarea de cada minuto incluye las reglas nuevas', j ? 'falta_guarda' and j ? 'liberados');

  raise exception E'\nINFORME:%', r;
end $$;
