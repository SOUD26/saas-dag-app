-- Prueba: desactivar la cuenta de un guarda en turno (prueba real de Isaac, 2026-12-18).
-- Antes: la cuenta quedaba "Inactivo" pero el turno seguía abierto (Sitios "1 de 1 en turno"), sin "Puesto sin guarda",
-- el teléfono seguía con sesión y su pánico se rechazaba. Datos propios; se deshace sola (INFORME). Esperado: todo "ok".
\ir dos_conexiones/comun/cupo_de_dos.sql
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.como(u uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.recibe(u uuid, p uuid) returns void language plpgsql as $f$
begin
  perform pg_temp.como(u);
  perform public.record_handover(gen_random_uuid(), p, 'reception', '[]'::jsonb);
  execute 'reset role';
end $f$;
create function pg_temp.fails(q text, code text) returns boolean language plpgsql as $f$
begin execute q; return false;
exception when others then return sqlstate = code; end $f$;

do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid(); s uuid := gen_random_uuid(); s2 uuid := gen_random_uuid();
  garita uuid := gen_random_uuid(); entrada uuid := gen_random_uuid();
  adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid();
  a uuid := gen_random_uuid(); b uuid := gen_random_uuid(); c uuid := gen_random_uuid(); d uuid := gen_random_uuid();
  x uuid := gen_random_uuid(); sha uuid := gen_random_uuid(); pid uuid := gen_random_uuid(); pid2 uuid := gen_random_uuid();
  uid uuid; r text := ''; n int; al record; tk text;
begin
  insert into public.companies (id, name) values (co, 'Empresa Baja'), (co2, 'Otra Empresa');
  foreach uid in array array[adm, sup, a, b, c, d, x] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, username, email) values
    (adm, co, 'company_admin', 'Admin Baja', null, adm || '@prueba.invalid'),
    (sup, co, 'supervisor', 'Sup Baja', null, sup || '@prueba.invalid'),
    (a, co, 'guard', 'Guarda A', 'bajaa', null), (b, co, 'guard', 'Guarda B', 'bajab', null),
    (c, co, 'guard', 'Guarda C', 'bajac', null), (d, co, 'guard', 'Guarda D', 'bajad', null),
    (x, co2, 'guard', 'Guarda Ajena', 'bajax', null);
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values
    (s, co, 'Casa', 14.6, -90.5, 100), (s2, co2, 'Sitio Ajeno', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  -- El supervisor tiene dónde oír: si no, la roja sube al administrador al nacer y entonces queda por decidir en vez de cerrarse sola.
  insert into auth.sessions (id, user_id) values (sup, sup);
  insert into public.device_tokens (user_id, company_id, token, session_id) values (sup, co, 'ficha-' || sup, sup);
  insert into public.guard_sites (guard_id, site_id, company_id) values (a, s, co), (b, s, co), (c, s, co), (d, s, co), (x, s2, co2);
  insert into public.site_posts (id, company_id, site_id, name, guards_required) values
    (garita, co, s, 'Garita principal', 1), (entrada, co, s, 'Entrada', 2);
  -- En estas pruebas el número es el cupo: guardas a la vez.
  update public.site_posts set guards_on_duty = greatest(1, guards_required) where site_id = s;
  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (sha, co, s, garita, a, now() - interval '1 hour', now() + interval '7 hours');
  insert into auth.sessions (user_id) values (a), (a), (b);

  perform pg_temp.recibe(a, garita);
  perform pg_temp.recibe(b, entrada);
  perform pg_temp.recibe(c, entrada);
  r := pg_temp.t(r, 'D0 antes: A tiene la garita', exists (select 1 from private.post_holders(s) h where h.guard_id = a));

  -- ===== El administrador desactiva a A (en turno, solo en su puesto) =====
  perform pg_temp.como(adm);
  r := pg_temp.t(r, 'D1 el administrador ve "está en turno en Casa · Garita principal" antes de confirmar',
    exists (select 1 from public.guard_duty_for_admin(a) g where g.site_name = 'Casa' and g.post_name = 'Garita principal'));
  update public.profiles set active = false where id = a;
  reset role;

  r := pg_temp.t(r, 'D2 se cierran TODAS sus sesiones (no las de otro)',
    not exists (select 1 from auth.sessions where user_id = a) and exists (select 1 from auth.sessions where user_id = b));
  r := pg_temp.t(r, 'D3 su teléfono recibe el aviso "cuenta desactivada"',
    exists (select 1 from public.push_outbox where user_id = a and kind = 'session_revoked' and title like '%desactivada%'));
  r := pg_temp.t(r, 'D4 ya NO está en turno (Sitios deja de contarlo)',
    not exists (select 1 from private.post_holders(s) h where h.guard_id = a)
    and not exists (select 1 from private.guard_post_held(a)));
  r := pg_temp.t(r, 'D5 queda escrito por qué: baja por el administrador, con hora',
    exists (select 1 from public.post_holder_ends where guard_id = a and reason = 'deactivated' and by_guard_id = adm
            and note ~ '^Cuenta desactivada por Admin Baja a las [0-9]{1,2}:[0-9]{2}( [AP]M)?$'));
  r := pg_temp.t(r, 'D6 su turno queda terminado con el motivo',
    private.shift_state(sha) ->> 'delivered_at' is not null
    and exists (select 1 from public.shift_events where shift_id = sha and event = 'delivered' and via = 'manual'
                and reason like 'Cuenta desactivada por Admin Baja%'));
  select * into al from public.alerts where site_id = s and post_id = garita and title = 'Puesto sin guarda';
  r := pg_temp.t(r, 'D7 roja "Puesto sin guarda" EN EL ACTO, con el motivo', al.id is not null and al.severity = 'red'
    and al.source = 'relief' and al.detail like '%Cuenta desactivada por Admin Baja%' and al.reviewed_at is null);
  r := pg_temp.t(r, 'D8 una sola (sin duplicado)',
    (select count(*) from public.alerts where site_id = s and post_id = garita and title = 'Puesto sin guarda') = 1);
  r := pg_temp.t(r, 'D9 queda en la bitácora del sitio',
    exists (select 1 from public.site_log where site_id = s and category = 'relevo' and body like 'Guarda A dejó Garita principal: Cuenta desactivada%'));
  r := pg_temp.t(r, 'D10 en su teléfono NO sale "otro guarda recibió su puesto"', private.guard_duty_lost(a) is null);

  -- Reactivar y volver a desactivar: nada se duplica.
  update public.profiles set active = true where id = a;
  update public.profiles set active = false where id = a;
  r := pg_temp.t(r, 'D11 reactivar y desactivar otra vez no duplica nada',
    (select count(*) from public.alerts where site_id = s and post_id = garita and title = 'Puesto sin guarda') = 1
    and (select count(*) from public.post_holder_ends where guard_id = a) = 1);

  -- El relevo llega: la roja se cierra sola, como siempre.
  perform pg_temp.recibe(d, garita);
  r := pg_temp.t(r, 'D12 al llegar el relevo la roja se cierra sola',
    (select reviewed_at is not null from public.alerts where id = al.id));

  -- Puesto con cupo 2: si queda otro guarda NO es "Puesto sin guarda".
  update public.profiles set active = false where id = c;
  r := pg_temp.t(r, 'D13 cupo 2 y queda otro guarda: sale del puesto pero sin roja',
    not exists (select 1 from private.post_holders(s) h where h.guard_id = c)
    and exists (select 1 from private.post_holders(s) h where h.guard_id = b)
    and not exists (select 1 from public.alerts where post_id = entrada and title = 'Puesto sin guarda'));

  -- Guarda desactivado ANTES de esta corrección (sin disparador): la limpieza de la migración lo cierra igual.
  alter table public.profiles disable trigger trg_account_deactivated;
  update public.profiles set active = true where id = a;
  perform pg_temp.recibe(a, garita);  -- vuelve a tener la garita
  perform set_config('request.jwt.claims', '{}', true);
  update public.profiles set active = false where id = a;
  alter table public.profiles enable trigger trg_account_deactivated;
  r := pg_temp.t(r, 'D14 antes de la corrección quedaba "en turno" (lo que vio Isaac)',
    exists (select 1 from private.post_holders(s) h where h.guard_id = a and not h.stale));
  perform private.close_duty_on_deactivation(a, adm, now());
  r := pg_temp.t(r, 'D15 la limpieza lo saca del turno y abre la roja',
    not exists (select 1 from private.post_holders(s) h where h.guard_id = a)
    and (select count(*) from public.alerts where post_id = garita and title = 'Puesto sin guarda' and reviewed_at is null) = 1);
  r := pg_temp.t(r, 'D16 repetir la limpieza no duplica nada', private.close_duty_on_deactivation(a, adm, now()) = 0
    and (select count(*) from public.alerts where post_id = garita and title = 'Puesto sin guarda' and reviewed_at is null) = 1);

  -- ===== El pánico NO depende de la sesión (caso real: clave cambiada, teléfono sin sesión) =====
  perform pg_temp.como(b);
  tk := public.panic_ticket_issue(gen_random_uuid());
  reset role;
  r := pg_temp.t(r, 'K1 el guarda con sesión recibe su llave de pánico; en la base solo queda la huella',
    length(tk) = 64 and not exists (select 1 from private.panic_tickets where token_hash = tk)
    and exists (select 1 from private.panic_tickets where guard_id = b));
  -- Se cierran sus sesiones (cambio de clave): ya no hay boleto. Llama como anon, sin nadie identificado.
  delete from auth.sessions where user_id = b;
  perform set_config('request.jwt.claims', '{}', true);
  execute 'set local role anon';
  perform public.trigger_panic_ticket(tk, pid, s, entrada, 14.6, -90.5, now() - interval '15 minutes');
  perform public.trigger_panic_ticket(tk, pid, s, entrada, 14.6, -90.5, now() - interval '15 minutes');  -- reintento
  reset role;
  r := pg_temp.t(r, 'K2 SIN sesión el pánico LLEGA, una sola vez, a nombre del guarda',
    (select count(*) from public.panic_events where id = pid and sender_id = b and sender_name = 'Guarda B') = 1);
  r := pg_temp.t(r, 'K3 dice la causa real: llegó sin sesión (no "volvió la señal")',
    exists (select 1 from public.panic_events where id = pid and late_reason = 'sesion_cerrada'));
  r := pg_temp.t(r, 'K4 alerta roja de pánico normal para supervisor y administrador, con la causa',
    exists (select 1 from public.alerts where source = 'panic' and source_id = pid and severity = 'red' and title = 'PÁNICO'
            and detail like 'Guarda B presionó%sesión cerrada%'));
  execute 'set local role anon';
  r := pg_temp.t(r, 'K5 una llave inventada no sirve',
    pg_temp.fails(format('select public.trigger_panic_ticket(%L, %L, %L)', repeat('a', 64), gen_random_uuid(), s), '42501'));
  -- PR 4 del plan (2026-12-21): un sitio que no es suyo ya no rechaza el pánico; va a SU sitio, nunca al ajeno.
  perform public.trigger_panic_ticket(tk, gen_random_uuid(), s2);
  reset role;
  r := pg_temp.t(r, 'K6 con la llave, solo en SUS sitios: pedido para un sitio ajeno, cae en el suyo',
    (select site_id from public.panic_events where sender_id = b order by created_at desc limit 1) = s
    and not exists (select 1 from public.panic_events where site_id = s2));
  r := pg_temp.t(r, 'K7 anon no puede pedir llaves',
    pg_temp.fails('set local role anon; select public.panic_ticket_issue(null)', '42501'));
  reset role;
  -- Pánico normal con sesión y atraso de señal: causa "atraso".
  perform pg_temp.como(d);
  perform public.trigger_panic(pid2, s, garita, 14.6, -90.5, now() - interval '9 minutes');
  reset role;
  r := pg_temp.t(r, 'K8 con sesión y atraso: causa "atraso", sin marca de sesión',
    exists (select 1 from public.panic_events where id = pid2 and late_reason = 'atraso' and offline));
  -- Cuenta desactivada (Isaac, opción 1): rechazado siempre, por los dos caminos, y la baja borra su llave.
  perform pg_temp.como(a);
  r := pg_temp.t(r, 'K9 cuenta desactivada: pánico con boleto todavía vigente, rechazado',
    pg_temp.fails(format('select public.trigger_panic(%L, %L)', gen_random_uuid(), s), '42501'));
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  update public.profiles set active = false where id = b;
  r := pg_temp.t(r, 'K10 desactivar borra su llave de pánico', not exists (select 1 from private.panic_tickets where guard_id = b));
  execute 'set local role anon';
  r := pg_temp.t(r, 'K11 cuenta desactivada: con la llave también rechazado (no puede molestar por días)',
    pg_temp.fails(format('select public.trigger_panic_ticket(%L, %L, %L)', tk, gen_random_uuid(), s), '42501'));
  reset role;

  -- Pánico presionado con la cuenta desactivada que se queda en la cola: al reactivar NO revive.
  -- Bitácora simulada: baja hace 2 h, alta hace 1 h (en una transacción todas las horas serían iguales).
  perform set_config('request.jwt.claims', '{}', true);
  update public.profiles set active = true where id = a;
  update public.audit_log set at = now() - interval '2 hours' where target_user = a and action = 'user_deactivated';
  update public.audit_log set at = now() - interval '1 hour' where target_user = a and action = 'user_activated';
  perform pg_temp.como(a);
  r := pg_temp.t(r, 'K12 reactivada: el pánico presionado mientras estaba desactivada se rechaza para siempre (22023)',
    pg_temp.fails(format('select public.trigger_panic(%L, %L, null, null, null, %L)',
                         gen_random_uuid(), s, now() - interval '90 minutes'), '22023'));
  perform public.trigger_panic(gen_random_uuid(), s, null, null, null, now() - interval '10 minutes');
  perform public.trigger_panic(gen_random_uuid(), s, null, null, null, now() - interval '3 hours');
  reset role;
  r := pg_temp.t(r, 'K13 reactivada: el pánico presionado después del alta sí llega',
    exists (select 1 from public.panic_events where sender_id = a and happened_at > now() - interval '11 minutes'));
  r := pg_temp.t(r, 'K14 el presionado ANTES de la baja (sin señal) también llega',
    exists (select 1 from public.panic_events where sender_id = a and happened_at <= now() - interval '2 hours'));
  r := pg_temp.t(r, 'K15 el rechazado no dejó pánico ni alerta',
    (select count(*) from public.panic_events where sender_id = a) = 2);
  -- El caso que preguntó Isaac: baja hace 40 días, alta ayer, pánico de la cola presionado hace 35 días.
  update public.audit_log set at = now() - interval '40 days' where target_user = a and action = 'user_deactivated';
  update public.audit_log set at = now() - interval '1 day' where target_user = a and action = 'user_activated';
  perform pg_temp.como(a);
  r := pg_temp.t(r, 'K16 reactivada un mes después: el pánico viejo de la cola NO suena',
    pg_temp.fails(format('select public.trigger_panic(%L, %L, null, null, null, %L)',
                         gen_random_uuid(), s, now() - interval '35 days'), '22023'));
  reset role;

  raise exception E'\nINFORME:%', r;
end $$;
