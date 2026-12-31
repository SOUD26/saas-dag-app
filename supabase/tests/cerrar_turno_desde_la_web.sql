-- Prueba (contrato de turnos R15): el administrador cierra desde la web el turno de un guarda que se fue sin entregar.
-- Antes no existía: el puesto seguía "ocupado" hasta vencer. Datos propios; se deshace sola (INFORME). Esperado: todo "ok".
\ir replica/con_telefono.sql
\ir dos_conexiones/comun/cupo_de_dos.sql
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.como(u uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.acta(u uuid, p uuid, k text) returns void language plpgsql as $f$
begin
  perform pg_temp.como(u);
  perform public.record_handover(gen_random_uuid(), p, k, '[]'::jsonb);
  execute 'reset role';
end $f$;
create function pg_temp.fails(q text, code text) returns boolean language plpgsql as $f$
begin execute q; return false;
exception when others then return sqlstate = code; end $f$;
-- Lo que hace la web: mira (preview) y cierra ESA recepción.
create function pg_temp.cierra(adm uuid, s uuid, g uuid, why text) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.como(adm);
  j := public.duty_close_by_admin((public.duty_close_preview(s, g) ->> 'reception_id')::uuid, why);
  execute 'reset role';
  return j;
end $f$;

do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid(); s uuid := gen_random_uuid();
  garita uuid := gen_random_uuid(); entrada uuid := gen_random_uuid(); porton uuid := gen_random_uuid(); patio uuid := gen_random_uuid();
  adm uuid := gen_random_uuid(); adm2 uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); mon uuid := gen_random_uuid();
  a uuid := gen_random_uuid(); b uuid := gen_random_uuid(); c uuid := gen_random_uuid(); d uuid := gen_random_uuid();
  e uuid := gen_random_uuid(); f uuid := gen_random_uuid();
  sha uuid := gen_random_uuid(); shd uuid := gen_random_uuid(); shd2 uuid := gen_random_uuid(); pid uuid := gen_random_uuid();
  uid uuid; r text := ''; n int; al record; j jsonb; ra uuid; rb uuid; tk text;
begin
  insert into public.companies (id, name) values (co, 'Empresa Cierre'), (co2, 'Otra Empresa');
  foreach uid in array array[adm, adm2, sup, mon, a, b, c, d, e, f] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, username, email) values
    (adm, co, 'company_admin', 'Admin Cierre', null, adm || '@prueba.invalid'),
    (adm2, co2, 'company_admin', 'Admin Ajeno', null, adm2 || '@prueba.invalid'),
    (sup, co, 'supervisor', 'Sup Cierre', null, sup || '@prueba.invalid'),
    (mon, co, 'monitoreo', 'Mon Cierre', null, mon || '@prueba.invalid'),
    (a, co, 'guard', 'Guarda A', 'cierrea', null), (b, co, 'guard', 'Guarda B', 'cierreb', null),
    (c, co, 'guard', 'Guarda C', 'cierrec', null), (d, co, 'guard', 'Guarda D', 'cierred', null),
    (e, co, 'guard', 'Guarda E', 'cierree', null), (f, co, 'guard', 'Guarda F', 'cierref', null);
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Casa', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.guard_sites (guard_id, site_id, company_id) select x, s, co from unnest(array[a, b, c, d, e, f]) x;
  insert into public.site_posts (id, company_id, site_id, name, guards_required) values
    (garita, co, s, 'Garita', 1), (entrada, co, s, 'Entrada', 2), (porton, co, s, 'Portón', 1), (patio, co, s, 'Patio', 1);
  update public.site_posts set guards_on_duty = greatest(1, guards_required) where site_id = s;
  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (sha, co, s, garita, a, now() - interval '3 hours', now() + interval '5 hours');

  -- ===== Quién puede =====
  perform pg_temp.acta(a, garita, 'reception');
  select id into ra from public.post_handovers where actor_id = a;
  foreach uid in array array[sup, mon, a, adm2] loop
    perform pg_temp.como(uid);
    r := pg_temp.t(r, 'P1 ' || (select role::text from public.profiles where id = uid) || ' no autorizado (ver ni cerrar)',
      pg_temp.fails(format('select public.duty_close_preview(%L, %L)', s, a), '42501')
      and pg_temp.fails(format('select public.duty_close_by_admin(%L, %L)', ra, 'se fue sin entregar'), '42501'));
    reset role;
  end loop;
  perform pg_temp.como(adm);
  r := pg_temp.t(r, 'P2 sin motivo no se cierra',
    pg_temp.fails(format('select public.duty_close_by_admin(%L, %L)', ra, '    '), '22023')
    and pg_temp.fails(format('select public.duty_close_by_admin(%L, null)', ra), '22023'));
  reset role;
  r := pg_temp.t(r, 'P3 los intentos rechazados no cambiaron nada', not exists (select 1 from public.post_holder_ends where guard_id = a));

  -- ===== Se fue: su teléfono reportó por última vez fuera del sitio =====
  perform pg_temp.como(a);
  tk := public.panic_ticket_issue(gen_random_uuid());
  reset role;
  perform private.guard_beat_store(a, gen_random_uuid(), now(), 14.7, -90.5, 10::real, 50, false,
    '{"location":"ok","gps_on":true}'::jsonb, false, null, '900', null, 'Prueba', '16', null);
  -- En la prueba todo pasa en una sola transacción (now() no avanza): el latido es posterior a recibir el puesto.
  update public.guard_presence set last_beat_at = clock_timestamp() where guard_id = a;
  perform pg_temp.como(adm);
  j := public.duty_close_preview(s, a);
  reset role;
  r := pg_temp.t(r, 'V1 antes de confirmar ve el puesto, desde cuándo, que está fuera y que quedaría solo',
    j ->> 'post' = 'Garita' and j ->> 'since' is not null and (j ->> 'inside')::boolean is false
    and j ->> 'last_beat_at' is not null and (j ->> 'alone')::boolean);
  j := pg_temp.cierra(adm, s, a, '  Se fue   sin entregar ');
  r := pg_temp.t(r, 'C1 cierra y dice que el puesto quedó solo', (j ->> 'closed')::boolean and (j ->> 'empty')::boolean);
  r := pg_temp.t(r, 'C2 ya no tiene el puesto en ninguna lectura (tablero, reglas, teléfono)',
    not exists (select 1 from private.post_guards(garita)) and not exists (select 1 from private.post_holders(s) h where h.guard_id = a)
    and private.guard_duty_now(a) is null and private.site_on_duty(s) = '[]'::jsonb);
  r := pg_temp.t(r, 'C3 historial del puesto: motivo, quién, hora y último reporte',
    exists (select 1 from public.post_holder_ends x where x.reception_id = ra and x.reason = 'admin_closed' and x.by_guard_id = adm
            and x.note like 'Cerrado por admin: Se fue sin entregar (Admin Cierre, %Último reporte de su teléfono: %, fuera del sitio'));
  r := pg_temp.t(r, 'C4 historial del turno: terminado a mano, con quién y motivo; no es una entrega del guarda',
    private.shift_state(sha) ->> 'delivered_at' is not null and private.shift_state(sha) ->> 'state' <> 'en_puesto'
    and exists (select 1 from public.shift_events x where x.shift_id = sha and x.event = 'delivered' and x.via = 'manual'
                and x.actor_id = adm and x.reason like 'Cerrado por admin: Se fue sin entregar%')
    and not exists (select 1 from public.post_handovers x where x.actor_id = a and x.kind = 'delivery'));
  select * into al from public.alerts x where x.post_id = garita and x.title = 'Puesto sin guarda';
  r := pg_temp.t(r, 'C5 roja "Puesto sin guarda" en el acto, con el motivo', al.severity = 'red' and al.guard_id = a
    and al.reviewed_at is null and al.detail like '%Cerrado por admin: Se fue sin entregar%');
  r := pg_temp.t(r, 'C6 la falta NO se registra sola', al.case_outcome is null and al.case_state <> 'closed'
    and not exists (select 1 from public.alerts x where x.guard_id = a and x.case_outcome = 'fault'));
  r := pg_temp.t(r, 'C7 bitácora del sitio: dice el cierre SIN el motivo (la leen otros guardas)',
    exists (select 1 from public.site_log x where x.site_id = s and x.body like 'Guarda A dejó Garita: la administración cerró su turno a las%')
    and not exists (select 1 from public.site_log x where x.site_id = s and x.body like '%Se fue sin entregar%'));
  r := pg_temp.t(r, 'C8 registro de auditoría con quién, a quién y motivo',
    (select count(*) from public.audit_log x where x.action = 'duty_closed_by_admin' and x.actor = adm and x.target_user = a
      and x.detail like 'Casa · Garita · Se fue sin entregar') = 1);
  r := pg_temp.t(r, 'C9 aviso al teléfono del guarda, sin el motivo',
    (select count(*) from public.push_outbox x where x.user_id = a and x.kind = 'duty_closed' and x.body not like '%sin entregar%') = 1);

  -- ===== Teléfono =====
  perform pg_temp.como(a);
  r := pg_temp.t(r, 'T1 su teléfono sabe que lo cerró la administración (y no "otro guarda lo recibió")',
    public.guard_duty_ended() ->> 'reason' = 'admin_closed' and public.guard_duty_ended() ->> 'by' is null
    and public.guard_duty_ended() ->> 'post' = 'Garita' and public.guard_context() -> 'duty_lost' = 'null'::jsonb
    and public.guard_context() -> 'duty' = 'null'::jsonb);
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  set local role anon;
  j := public.guard_beat_ticket(tk, gen_random_uuid(), now(), 14.7, -90.5);
  reset role;
  r := pg_temp.t(r, 'T2 el siguiente latido le dice "sin puesto": el servicio se apaga (NoDutyRule)', (j ->> 'on_post')::boolean is false);
  perform pg_temp.como(a);
  perform public.trigger_panic(pid, s, garita, 14.6, -90.5, now());
  reset role;
  r := pg_temp.t(r, 'T3 el pánico sigue funcionando después del cierre', exists (select 1 from public.panic_events x where x.id = pid));

  -- ===== Sin repetir =====
  perform pg_temp.como(adm);
  j := public.duty_close_by_admin(ra, 'Se fue sin entregar');
  r := pg_temp.t(r, 'R1 repetir el toque no repite nada', not (j ->> 'closed')::boolean and public.duty_close_preview(s, a) is null);
  reset role;
  perform private.shift_rules_tick(); perform private.relief_tick();
  r := pg_temp.t(r, 'R2 un solo caso del puesto tras los relojes, un solo aviso',
    (select count(*) from public.alerts x where x.post_id = garita and x.source = 'relief') = 1
    and (select count(*) from public.push_outbox x where x.user_id = a and x.kind = 'duty_closed') = 1);

  -- ===== El relevo llega; el guarda cerrado vuelve =====
  perform pg_temp.acta(b, garita, 'reception');
  r := pg_temp.t(r, 'L1 llega el relevo: la roja termina y su falta queda por decidir',
    (select private.alert_status(x) = 'por_decidir' and x.review_pending and x.resolved_at is not null and private.alert_hold(x) = 'infinity' from public.alerts x where x.id = al.id));
  perform pg_temp.acta(b, garita, 'delivery');
  perform pg_temp.acta(a, garita, 'reception');
  perform pg_temp.como(a);
  r := pg_temp.t(r, 'L2 si vuelve a recibir, tiene turno otra vez y el aviso desaparece',
    public.guard_duty_ended() is null and public.guard_context() -> 'duty' ->> 'post_id' = garita::text);
  reset role;
  -- El administrador tenía abierta la ventana de una recepción vieja: el guarda entregó mientras escribía.
  select x.id into rb from public.post_handovers x where x.actor_id = a and x.kind = 'reception' order by x.created_at desc limit 1;
  perform pg_temp.acta(a, garita, 'delivery');
  perform pg_temp.como(adm);
  j := public.duty_close_by_admin(rb, 'Se fue sin entregar');
  reset role;
  r := pg_temp.t(r, 'L3 entregó mientras el administrador escribía: no se toca nada y se le dice',
    not (j ->> 'closed')::boolean and not exists (select 1 from public.post_holder_ends x where x.reception_id = rb));

  -- ===== Puesto de 2 y queda otro =====
  perform pg_temp.acta(b, entrada, 'reception');
  perform pg_temp.acta(c, entrada, 'reception');
  j := pg_temp.cierra(adm, s, c, 'Se fue sin entregar');
  r := pg_temp.t(r, 'D1 queda otro guarda: sin roja, y el caso amarillo queda abierto para decidir la falta',
    (j ->> 'closed')::boolean and not (j ->> 'empty')::boolean
    and not exists (select 1 from public.alerts x where x.post_id = entrada and x.title = 'Puesto sin guarda')
    and (select count(*) from public.alerts x where x.post_id = entrada and x.guard_id = c and x.title = 'No entregó el puesto'
          and x.severity = 'yellow' and x.reviewed_at is null and x.case_state <> 'closed') = 1
    and exists (select 1 from private.post_guards(entrada) g where g.guard_id = b and g.counts));

  -- ===== Un guarda fantasma (vencido y mudo) no tapa la roja =====
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at)
  values (co, s, patio, 'reception', f, now() - interval '5 days');
  update public.site_posts set guards_on_duty = 2, guards_required = 2 where id = patio;
  perform pg_temp.acta(e, patio, 'reception');
  j := pg_temp.cierra(adm, s, e, 'Se fue sin entregar');
  r := pg_temp.t(r, 'F1 con un fantasma en el puesto la roja SÍ sale', (j ->> 'empty')::boolean
    and exists (select 1 from public.alerts x where x.post_id = patio and x.title = 'Puesto sin guarda' and x.guard_id = e and x.severity = 'red'));
  -- Lo mismo al desactivar la cuenta (antes el fantasma la tapaba).
  update public.alerts set reviewed_at = now(), review_outcome = 'justified', review_note = 'prueba' where post_id = patio;
  perform pg_temp.acta(e, patio, 'reception');
  perform pg_temp.como(adm);
  update public.profiles set active = false where id = e;
  reset role;
  r := pg_temp.t(r, 'F2 la baja de la cuenta usa la misma regla: el fantasma tampoco la tapa',
    exists (select 1 from public.alerts x where x.post_id = patio and x.title = 'Puesto sin guarda' and x.reviewed_at is null
            and x.detail like '%Cuenta desactivada%'));

  -- ===== Terminó su turno hace 6 h, el relevo no llegó y nadie lo cerró =====
  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at) values
    (shd, co, s, porton, d, now() - interval '13 hours', now() - interval '6 hours'),
    (shd2, co, s, porton, d, now() + interval '1 hour', now() + interval '9 hours');
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, s, porton, b, now() - interval '6 hours', now() - interval '1 hour');
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
  values (co, s, porton, 'reception', d, now() - interval '13 hours', now() - interval '13 hours');
  -- Sigue ahí: su teléfono reporta.
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, inside_site) values (d, co, s, now(), now(), true)
  on conflict (guard_id) do update set site_id = excluded.site_id, happened_at = excluded.happened_at, last_beat_at = excluded.last_beat_at, inside_site = true, outside_since = null;
  perform private.relief_tick();
  r := pg_temp.t(r, 'E1 antes: hay un tramo de relevo abierto a su nombre',
    exists (select 1 from public.shift_coverages x where x.post_id = porton and x.covering_id = d and x.ended_at is null));
  j := pg_temp.cierra(adm, s, d, 'Se fue sin entregar');
  r := pg_temp.t(r, 'E2 el cierre queda en el turno que trabajó, no en el de mañana',
    exists (select 1 from public.shift_events x where x.shift_id = shd and x.event = 'delivered' and x.via = 'manual')
    and not exists (select 1 from public.shift_events x where x.shift_id = shd2 and x.event = 'delivered'));
  r := pg_temp.t(r, 'E3 el tramo de relevo termina', not exists (select 1 from public.shift_coverages x where x.post_id = porton and x.ended_at is null));
  perform private.relief_tick();
  r := pg_temp.t(r, 'E4 el reloj del relevo ya no dice que sigue en el puesto',
    not exists (select 1 from private.relief_check(porton))
    and not exists (select 1 from public.shift_coverages x where x.post_id = porton and x.ended_at is null));
  r := pg_temp.t(r, 'E5 el puesto queda con un solo caso rojo "Puesto sin guarda"',
    (select count(*) from public.alerts x where x.post_id = porton and x.source = 'relief' and x.case_state <> 'closed') = 1
    and exists (select 1 from public.alerts x where x.post_id = porton and x.title = 'Puesto sin guarda' and x.severity = 'red' and x.case_state <> 'closed'
                and x.detail not like '%sigue en el puesto%'));
  perform pg_temp.acta(b, porton, 'reception');
  r := pg_temp.t(r, 'E6 y al llegar el relevo nada sigue sonando; queda la falta por decidir',
    not exists (select 1 from public.alerts x where x.post_id = porton and x.title = 'Puesto sin guarda' and private.alert_unattended(x))
    and exists (select 1 from public.alerts x where x.post_id = porton and x.review_pending and x.resolved_at is not null and x.guard_id = d));

  raise exception E'\nINFORME:%', r;
end $$;
