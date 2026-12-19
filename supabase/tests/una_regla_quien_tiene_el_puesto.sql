-- Una sola regla de quién tiene el puesto (auditoría 2026-12-19). Reproduce la noche del 18/12 en Seguridad Guatemala:
-- un guarda "fantasma" (recibió hace 6 días y nunca entregó) y el guarda real con el teléfono mudo pasadas sus horas.
-- Antes: el fantasma contaba como "otro guarda" y la roja no salía; los avisos de los dos se mezclaban en uno.
-- Datos propios; se deshace sola (INFORME). Esperado: todo "ok".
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
  sup uuid; ga uuid; gb uuid; gc uuid; gd uuid; ge uuid;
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
  insert into public.guard_sites (guard_id, site_id, company_id) values (ga, s, co), (gb, s, co), (gc, s, co), (gd, s, co), (ge, s, co);
  insert into public.site_posts (id, company_id, site_id, name, shift_hours, guards_required) values
    (p1, co, s, 'Garita Regla', 8, 2), (p2, co, s, 'Portón Regla', 8, 1);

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
    n = 1 and exists (select 1 from public.post_holder_ends e where e.reception_id = ra and e.reason = 'abandoned')
    and not exists (select 1 from public.post_holder_ends e where e.reception_id = rb));
  r := pg_temp.t(r, 'C2 ya nadie lo ve con el puesto: ni la regla nueva ni las de antes',
    not exists (select 1 from private.post_guards(p1) pg where pg.guard_id = ga)
    and not exists (select 1 from private.post_occupants(p1) oc where oc.guard_id = ga)
    and not exists (select 1 from private.post_holders(s) h where h.guard_id = ga));
  r := pg_temp.t(r, 'C3 queda escrito en la bitácora del sitio y en el expediente de su aviso, que sigue abierto',
    exists (select 1 from public.site_log l where l.site_id = s and l.body like '%liberó el puesto%Guarda Fantasma%')
    and exists (select 1 from public.alert_messages m where m.alert_id = a.id and m.body like 'El sistema liberó el puesto%')
    and (select x.reviewed_at is null from public.alerts x where x.id = a.id));
  r := pg_temp.t(r, 'C4 la segunda vuelta no lo repite', private.post_release_tick() = 0);

  -- Un guarda vencido que SIGUE reportando dentro no se saca
  update public.post_handovers set created_at = now() - interval '20 hours' where id = rb;
  update public.guard_presence set last_beat_at = now(), happened_at = now() where guard_id = gb;
  r := pg_temp.t(r, 'C5 vencido pero reportando dentro: cuenta y no se libera',
    (select pg.stale and pg.counts from private.post_guards(p1) pg where pg.guard_id = gb) and private.post_release_tick() = 0);

  -- ── Cierres ──
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, p1, 'delivery', gb, now() - interval '3 minutes');
  r := pg_temp.t(r, 'D1 al entregar el guarda real se cierra SU alerta y no la del fantasma',
    (select x.reviewed_at is not null from public.alerts x where x.id = b.id)
    and (select x.reviewed_at is null from public.alerts x where x.id = a.id));
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, p1, 'reception', gc, now() - interval '2 minutes');
  r := pg_temp.t(r, 'D2 al llegar el relevo se cierra la del fantasma aunque su recepción sea de hace 6 días',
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
    (select x.reviewed_at is not null and x.review_note like '%volvió a tener sus 2 guardas%' from public.alerts x where x.id = a.id)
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
     and created_at > now() - interval '1 hour';
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, inside_site)
  values (gc, co, s, now() - interval '7 hours', now() - interval '7 hours', true);
  update public.guard_presence set last_beat_at = now() - interval '7 hours' where guard_id = gb;
  j := private.shift_end_tick();
  r := pg_temp.t(r, 'G1 los dos se fueron sin entregar: sale UNA roja "Puesto sin guarda"',
    (select count(*) from public.alerts x where x.post_id = p1 and x.title = 'Puesto sin guarda' and x.reviewed_at is null) = 1);

  -- La tarea de cada minuto corre completa
  j := private.shift_rules_tick();
  r := pg_temp.t(r, 'H1 la tarea de cada minuto incluye las reglas nuevas', j ? 'falta_guarda' and j ? 'liberados');

  raise exception E'\nINFORME:%', r;
end $$;
