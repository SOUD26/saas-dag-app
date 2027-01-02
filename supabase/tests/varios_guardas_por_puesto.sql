-- Prueba: varios guardas en un sitio, uno por puesto; reemplazo visible y "Cambiar de puesto".
-- Reproduce el caso real (2026-12-12): un segundo guarda recibió "Garita principal" y borró en silencio al primero.
-- Datos propios; se deshace sola (termina en error con el INFORME). Esperado: todo "ok".
\ir dos_conexiones/comun/turnos.sql
\ir dos_conexiones/comun/mover_los_hechos.sql
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.como(u uuid) returns void language sql as $f$
  select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true) $f$;
create function pg_temp.recibe(u uuid, p uuid) returns text language plpgsql as $f$
declare x record;
begin
  perform pg_temp.le_toca(u, p);
  perform pg_temp.como(u);
  select * into x from public.record_handover(gen_random_uuid(), p, 'reception', '[]'::jsonb);
  return x.r_severity;
end $f$;
create function pg_temp.entrega(u uuid, p uuid) returns void language plpgsql as $f$
begin
  perform pg_temp.como(u);
  perform public.record_handover(gen_random_uuid(), p, 'delivery', '[]'::jsonb);
end $f$;
create function pg_temp.tiene(s uuid, p uuid, u uuid) returns boolean language sql as $f$
  select exists (select 1 from private.post_holders(s) h where h.post_id = p and h.guard_id = u and not h.stale) $f$;

do $$
declare
  co uuid := gen_random_uuid(); s uuid := gen_random_uuid();
  garita uuid := gen_random_uuid(); garita2 uuid := gen_random_uuid(); entrada uuid := gen_random_uuid(); parqueo uuid := gen_random_uuid();
  a uuid := gen_random_uuid(); b uuid := gen_random_uuid(); c uuid := gen_random_uuid(); d uuid := gen_random_uuid();
  sha uuid := gen_random_uuid(); rid uuid := gen_random_uuid();
  uid uuid; r text := ''; sev text; j jsonb; j2 jsonb; n int;
begin
  insert into public.companies (id, name) values (co, 'Empresa Cupo');
  foreach uid in array array[a, b, c, d] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, username) values
    (a, co, 'guard', 'Guarda A', 'cupoa'), (b, co, 'guard', 'Guarda B', 'cupob'),
    (c, co, 'guard', 'Guarda C', 'cupoc'), (d, co, 'guard', 'Guarda D', 'cupod');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Sitio cupo', 14.6, -90.5, 100);
  insert into public.guard_sites (guard_id, site_id, company_id) values (a, s, co), (b, s, co), (c, s, co), (d, s, co);
  insert into public.site_posts (id, company_id, site_id, name, guards_required) values
    (garita, co, s, 'Garita principal', 1), (garita2, co, s, 'Garita 2', 1), (entrada, co, s, 'Entrada', 1), (parqueo, co, s, 'Parqueo', 1);

  -- ===== El caso real. B recibe donde estaba A sin que A entregara =====
  perform pg_temp.recibe(a, entrada);
  update public.post_handovers set created_at = created_at - interval '10 minutes' where actor_id = a and site_id = s;
  sev := pg_temp.recibe(b, entrada);
  r := pg_temp.t(r, 'R1 el nuevo (B) queda con el puesto', pg_temp.tiene(s, entrada, b));
  r := pg_temp.t(r, 'R2 el anterior (A) ya no aparece (igual que antes)', not pg_temp.tiene(s, entrada, a));
  r := pg_temp.t(r, 'R3 sigue saliendo "Relevo sin entrega" al supervisor (naranja)', sev = 'orange'
     and exists (select 1 from public.alerts where site_id = s and title like 'Relevo sin entrega%'));
  r := pg_temp.t(r, 'R4 ya NO es silencioso: queda escrito a quién reemplazó', exists (
     select 1 from public.post_holder_ends where post_id = entrada and guard_id = a and by_guard_id = b and reason = 'displaced'));
  r := pg_temp.t(r, 'R5 el reemplazado recibe aviso en su teléfono', exists (
     select 1 from public.push_outbox where user_id = a and kind = 'post_lost'));
  r := pg_temp.t(r, 'R6 queda en la bitácora del sitio', exists (
     select 1 from public.site_log where site_id = s and category = 'relevo' and body like '%quedó sin puesto%'));
  j := private.guard_duty_lost(a);
  r := pg_temp.t(r, 'R7 el teléfono de A sabe por qué perdió el puesto (quién y cuál)',
     j ->> 'post' = 'Entrada' and j ->> 'by' = 'Guarda B');
  r := pg_temp.t(r, 'R8 y A ya no figura de turno en un puesto', private.guard_duty_now(a) is null);

  -- ===== Dos guardas en la entrada: son dos puestos, uno para cada uno (regla base 1) =====
  sev := pg_temp.recibe(c, garita);
  sev := pg_temp.recibe(d, garita2);
  r := pg_temp.t(r, 'C1 dos lugares, dos puestos: C y D quedan de turno', pg_temp.tiene(s, garita, c) and pg_temp.tiene(s, garita2, d));
  r := pg_temp.t(r, 'C2 llenar el segundo lugar NO es "relevo sin entrega"', sev is null);
  r := pg_temp.t(r, 'C3 nadie fue reemplazado', not exists (select 1 from public.post_holder_ends where post_id in (garita, garita2)));
  r := pg_temp.t(r, 'C4 la ficha del sitio muestra a los dos, cada uno en su puesto',
     (select count(distinct x ->> 'post_id') from jsonb_array_elements(private.site_on_duty(s)) x where x ->> 'post_id' in (garita::text, garita2::text)) = 2);
  r := pg_temp.t(r, 'C5 Pedir foto ofrece a los dos', (select count(*) from private.photo_on_duty(s) where guard_id in (c, d)) = 2);
  r := pg_temp.t(r, 'C6 pánico de C avisa a D (compañero del mismo sitio)', exists (select 1 from private.panic_peers(s, c) where user_id = d));

  -- Relevo normal de uno: D entrega y A recibe; C no se toca.
  perform pg_temp.entrega(d, garita2);
  r := pg_temp.t(r, 'C8 D entregó: C sigue en lo suyo', pg_temp.tiene(s, garita, c) and not pg_temp.tiene(s, garita2, d));
  sev := pg_temp.recibe(a, garita2);
  r := pg_temp.t(r, 'C9 A llena el lugar de D: C y A de turno, sin alerta', pg_temp.tiene(s, garita, c) and pg_temp.tiene(s, garita2, a) and sev is null);
  r := pg_temp.t(r, 'C10 A volvió a moverse: su aviso de "perdió el puesto" desaparece', private.guard_duty_lost(a) is null);

  update public.post_handovers set created_at = created_at - interval '10 minutes' where actor_id = c and site_id = s;
  -- B recibe Garita: sale quien estaba ahí (C), no el de al lado (A).
  sev := pg_temp.recibe(b, garita);
  r := pg_temp.t(r, 'C11 sale el que estaba en ese puesto (C) y nadie más', not pg_temp.tiene(s, garita, c)
     and pg_temp.tiene(s, garita2, a) and pg_temp.tiene(s, garita, b));
  r := pg_temp.t(r, 'C12 alerta "Relevo sin entrega" contra C', sev = 'orange' and exists (
     select 1 from public.alerts where site_id = s and post_id = garita and related_guard_id = c));
  r := pg_temp.t(r, 'C13 B dejó Entrada al pasar a Garita (un puesto a la vez)', not pg_temp.tiene(s, entrada, b));
  perform pg_temp.entrega(b, garita);
  r := pg_temp.t(r, 'C14 el reemplazado (C) no "revive" cuando otro entrega', not pg_temp.tiene(s, garita, c));

  -- ===== Cambiar de puesto (A: Garita 2 → Parqueo) =====
  select x.id into sha from public.shifts x where x.guard_id = a and not x.cancelled;
  perform private.shift_apply(sha, 'arrival', 'app', now() - interval '50 minutes', a);
  perform pg_temp.sigue_en(a, parqueo, '0');  -- lo cambia quien manda
  perform pg_temp.como(a);
  j := public.rotate_post(rid, garita2, '[]'::jsonb, parqueo, '[]'::jsonb);
  r := pg_temp.t(r, 'P1 rotar: A queda en Parqueo y sale de Garita 2', pg_temp.tiene(s, parqueo, a) and not pg_temp.tiene(s, garita2, a));
  r := pg_temp.t(r, 'P2 rotar: entrega y recepción quedan marcadas como rotación', (j ->> 'delivered')::boolean
     and (select bool_and(rotation) and count(*) = 2 from public.post_handovers
           where client_id in (rid, md5(rid::text || '|to')::uuid)));
  r := pg_temp.t(r, 'P3 rotar NO cierra el turno (sin "entregado")', not exists (
     select 1 from public.shift_events where shift_id = sha and event = 'delivered'));
  r := pg_temp.t(r, 'P4 rotar sigue "de turno" para el latido y las alertas', private.guard_duty_now(a) ->> 'post_id' = parqueo::text);
  r := pg_temp.t(r, 'P5 rotar queda en la bitácora', exists (
     select 1 from public.site_log where site_id = s and body like '%cambió de puesto: Garita 2 → Parqueo%'));
  select count(*) into n from public.post_handovers where site_id = s;
  j2 := public.rotate_post(rid, garita2, '[]'::jsonb, parqueo, '[]'::jsonb);
  r := pg_temp.t(r, 'P6 reintento de la cola sin señal: no duplica', (select count(*) from public.post_handovers where site_id = s) = n);
  begin
    perform public.rotate_post(gen_random_uuid(), parqueo, '[]'::jsonb, parqueo, '[]'::jsonb);
    r := pg_temp.t(r, 'P7 no se rota al mismo puesto', false);
  exception when sqlstate '22023' then
    r := pg_temp.t(r, 'P7 no se rota al mismo puesto', true);
  end;
  -- C perdió Garita estando sin señal y su teléfono pide rotar desde Garita: solo recibe el nuevo.
  perform pg_temp.le_toca(c, entrada);
  perform pg_temp.como(c);
  j := public.rotate_post(gen_random_uuid(), garita, '[]'::jsonb, entrada, '[]'::jsonb);
  r := pg_temp.t(r, 'P8 rotar desde un puesto que ya no tenía: solo recibe el nuevo', not (j ->> 'delivered')::boolean
     and pg_temp.tiene(s, entrada, c));

  raise exception E'\nINFORME:%', r;
end $$;
