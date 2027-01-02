-- Prueba: un teléfono = un usuario (PR 1 del plan de arreglos, 2026-12-21).
-- Antes: en el Redmi del guarda sonaban los avisos del supervisor (su ficha de avisos nunca se quitó), el guarda
-- acumulaba fichas y administración y monitoreo tenían cero sin que nadie lo viera.
-- Regla: la ficha vive mientras viva la sesión que la registró; una sesión y un teléfono tienen una sola ficha.
-- Datos propios; se deshace sola (INFORME). Esperado: todo "ok".
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
-- Entra como la persona u con la sesión s (el permiso de entrada real siempre trae session_id).
create function pg_temp.como(u uuid, s uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated', 'session_id', s)::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.fails(q text, code text) returns boolean language plpgsql as $f$
begin execute q; return false;
exception when others then return sqlstate = code; end $f$;
-- Fichas que hoy reciben avisos de esa persona (lo mismo que filtran send-push y send-panic-push).
create function pg_temp.vivas(u uuid) returns int language sql as $f$
  select count(*)::int from public.device_tokens where user_id = u and session_id is not null $f$;

do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid();
  adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); mon uuid := gen_random_uuid();
  g uuid := gen_random_uuid(); g2 uuid := gen_random_uuid(); x uuid := gen_random_uuid(); huerfano uuid := gen_random_uuid();
  s_adm uuid := gen_random_uuid(); s_sup uuid := gen_random_uuid(); s_sup2 uuid := gen_random_uuid();
  s_g uuid := gen_random_uuid(); s_g_b uuid := gen_random_uuid(); s_g2 uuid := gen_random_uuid(); s_x uuid := gen_random_uuid();
  redmi uuid := gen_random_uuid(); otro uuid := gen_random_uuid();
  uid uuid; r text := ''; j jsonb; tid uuid; v_out uuid; v_out2 uuid; v_tok uuid;
begin
  insert into public.companies (id, name) values (co, 'Empresa Fichas'), (co2, 'Otra Empresa');
  foreach uid in array array[adm, sup, mon, g, g2, x, huerfano] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, username, email) values
    (adm, co, 'company_admin', 'Admin Fichas', null, adm || '@prueba.invalid'),
    (sup, co, 'supervisor', 'Sup Fichas', null, sup || '@prueba.invalid'),
    (mon, co, 'monitoreo', 'Mon Fichas', null, mon || '@prueba.invalid'),
    (g, co, 'guard', 'Guarda Uno', 'fichag', null), (g2, co, 'guard', 'Guarda Dos', 'fichag2', null),
    (x, co2, 'guard', 'Guarda Ajena', 'fichax', null);
  insert into auth.sessions (id, user_id) values
    (s_adm, adm), (s_sup, sup), (s_sup2, sup), (s_g, g), (s_g_b, g), (s_g2, g2), (s_x, x);

  -- ===== A. El mismo teléfono cambia de persona =====
  -- El supervisor entra en el Redmi; después sale y entra el guarda (misma app: mismo token).
  perform pg_temp.como(sup, s_sup);
  perform public.register_device_token('tok-redmi-1', 'android', redmi, 'xiaomi Redmi Note', '2804');
  reset role;
  r := pg_temp.t(r, 'A1 el supervisor queda con una ficha viva en el Redmi', pg_temp.vivas(sup) = 1);
  perform pg_temp.como(g, s_g);
  perform public.register_device_token('tok-redmi-1', 'android', redmi, 'xiaomi Redmi Note', '2804');
  reset role;
  r := pg_temp.t(r, 'A2 entra el guarda en el mismo teléfono: la ficha pasa a él y el supervisor queda sin ninguna',
    pg_temp.vivas(g) = 1 and pg_temp.vivas(sup) = 0 and (select count(*) from public.device_tokens) = 1);

  -- ===== B. Reinstalar: token nuevo en el mismo teléfono =====
  perform pg_temp.como(sup, s_sup2);
  perform public.register_device_token('tok-redmi-2', 'android', redmi, 'xiaomi Redmi Note', '2805');
  reset role;
  r := pg_temp.t(r, 'B1 token nuevo en el mismo teléfono y con otra persona: queda UNA ficha, la del que entró',
    (select count(*) from public.device_tokens where device_id = redmi) = 1 and pg_temp.vivas(sup) = 1 and pg_temp.vivas(g) = 0);
  -- La misma sesión cambia de token (Firebase lo renueva): no se acumulan.
  perform pg_temp.como(sup, s_sup2);
  perform public.register_device_token('tok-redmi-3', 'android', redmi, 'xiaomi Redmi Note', '2805');
  reset role;
  r := pg_temp.t(r, 'B2 Firebase renueva el token: sigue habiendo una sola ficha', (select count(*) from public.device_tokens) = 1);
  -- APK anterior: manda solo token y plataforma (sin identidad del teléfono). Debe seguir funcionando.
  perform pg_temp.como(g, s_g);
  perform public.register_device_token('tok-viejo-1', 'android');
  perform public.register_device_token('tok-viejo-2', 'android');
  reset role;
  r := pg_temp.t(r, 'B3 APK anterior (sin identidad del teléfono): registra, y por sesión no acumula fichas', pg_temp.vivas(g) = 1);

  -- ===== C. La ficha sigue a la sesión =====
  -- Cerrar sesión borra la sesión en el servidor: la ficha deja de recibir sin que la app avise nada más.
  delete from auth.sessions where id = s_sup2;
  r := pg_temp.t(r, 'C1 el supervisor cierra sesión: su ficha deja de recibir avisos', pg_temp.vivas(sup) = 0);
  r := pg_temp.t(r, 'C2 la ficha sin sesión queda con la hora del cierre (para el aviso de despedida)',
    exists (select 1 from public.device_tokens where user_id = sup and session_id is null and closed_at is not null));
  -- El guarda entra en otro teléfono: el servidor cierra sus otras sesiones (guard_phone_claim) y la ficha vieja muere.
  perform pg_temp.como(g, s_g_b);
  perform public.register_device_token('tok-otro-1', 'android', otro, 'samsung A15', '2805');
  reset role;
  r := pg_temp.t(r, 'C3 el guarda con dos teléfonos tiene dos fichas mientras tenga dos sesiones', pg_temp.vivas(g) = 2);
  delete from auth.sessions where user_id = g and id <> s_g_b;
  r := pg_temp.t(r, 'C4 al cerrarse su otra sesión solo recibe en el teléfono donde está',
    pg_temp.vivas(g) = 1 and exists (select 1 from public.device_tokens where user_id = g and session_id = s_g_b and device_id = otro));
  -- Dar de baja la cuenta cierra sus sesiones (disparador de profiles): ninguna ficha viva.
  perform pg_temp.como(g2, s_g2);
  perform public.register_device_token('tok-g2', 'android', gen_random_uuid(), 'tecno Spark', '2805');
  reset role;
  perform pg_temp.como(adm, s_adm);
  update public.profiles set active = false where id = g2;
  reset role;
  r := pg_temp.t(r, 'C5 cuenta dada de baja: ninguna ficha recibe avisos de trabajo', pg_temp.vivas(g2) = 0);
  r := pg_temp.t(r, 'C6 pero su teléfono conserva la ficha de despedida para "Su cuenta fue desactivada"',
    exists (select 1 from public.device_tokens where user_id = g2 and session_id is null)
    and exists (select 1 from public.push_outbox where user_id = g2 and kind = 'session_revoked'));
  -- La regla de a qué fichas va cada aviso (la que usa send-push).
  select id into v_out from public.push_outbox where user_id = g2 and kind = 'session_revoked' order by created_at desc limit 1;
  r := pg_temp.t(r, 'C6a la despedida de la cuenta dada de baja SÍ tiene a dónde salir: su ficha sin sesión',
    (select count(*) from public.push_outbox_tokens(array[v_out]) where farewell and token = 'tok-g2') = 1);
  insert into public.push_outbox (user_id, company_id, kind, title, body, dedupe_key, expires_at)
    select g2, company_id, 'alert', 'Prueba', 'Aviso de trabajo', 'prueba-c6b', now() + interval '1 hour'
      from public.profiles where id = g2 returning id into v_out2;
  r := pg_temp.t(r, 'C6b un aviso de trabajo a la cuenta dada de baja no sale a ninguna ficha',
    (select count(*) from public.push_outbox_tokens(array[v_out2])) = 0);
  insert into public.push_outbox (user_id, company_id, kind, title, body, dedupe_key, expires_at)
    select sup, company_id, 'alert', 'Prueba', 'Aviso de trabajo', 'prueba-c6c', now() + interval '1 hour'
      from public.profiles where id = sup returning id into v_out2;
  r := pg_temp.t(r, 'C6c un aviso de trabajo sale solo a la ficha con sesión viva, nunca a la que quedó sin sesión',
    (select count(*) from public.push_outbox_tokens(array[v_out2])) = pg_temp.vivas(sup)
    and not exists (select 1 from public.push_outbox_tokens(array[v_out2]) t
                      join public.device_tokens d on d.id = t.token_id where d.session_id is null));
  perform pg_temp.como(g, s_g_b);
  r := pg_temp.t(r, 'C6d la app no puede leer a qué fichas va un aviso',
    pg_temp.fails($q$select * from public.push_outbox_tokens(array[gen_random_uuid()])$q$, '42501'));
  reset role;
  -- Entregada la despedida, send-push borra esa ficha; una ficha con sesión viva no se toca aunque se la pasen.
  select token_id into v_tok from public.push_outbox_tokens(array[v_out]) limit 1;
  r := pg_temp.t(r, 'C6e borrar la despedida entregada no toca una ficha con sesión viva',
    public.push_farewell_delivered(array(select id from public.device_tokens where user_id = g and session_id is not null)) = 0
    and pg_temp.vivas(g) = 1 and v_tok is not null);
  -- La ficha de despedida no vive más de un día: la limpia el siguiente registro de cualquiera.
  update public.device_tokens set closed_at = now() - interval '25 hours' where user_id = g2;
  perform pg_temp.como(sup, s_sup);
  perform public.register_device_token('tok-sup-nuevo', 'android', gen_random_uuid(), 'motorola G', '2805');
  reset role;
  r := pg_temp.t(r, 'C7 la ficha sin sesión de más de un día se borra sola',
    not exists (select 1 from public.device_tokens where user_id = g2));
  r := pg_temp.t(r, 'C8 la de despedida reciente del supervisor (C1) sigue ahí, sin recibir avisos de trabajo',
    exists (select 1 from public.device_tokens where user_id = sup and session_id is null) and pg_temp.vivas(sup) = 1);

  -- ===== D. Quién puede registrar =====
  r := pg_temp.t(r, 'D1 sin sesión en el permiso de entrada no se registra nada', pg_temp.fails(format(
    $q$select set_config('request.jwt.claims', '{"sub":"%s","role":"authenticated"}', true); set local role authenticated;
       select public.register_device_token('tok-x', 'android')$q$, sup), '42501'));
  reset role;
  perform pg_temp.como(sup, s_g_b);
  r := pg_temp.t(r, 'D2 con la sesión de OTRA persona tampoco',
    pg_temp.fails($q$select public.register_device_token('tok-y', 'android')$q$, '42501'));
  reset role;
  perform pg_temp.como(huerfano, gen_random_uuid());
  r := pg_temp.t(r, 'D3 una cuenta sin perfil no registra',
    pg_temp.fails($q$select public.register_device_token('tok-z', 'android')$q$, '42501'));
  reset role;
  r := pg_temp.t(r, 'D4 nada de lo rechazado dejó ficha',
    not exists (select 1 from public.device_tokens where token in ('tok-x', 'tok-y', 'tok-z')));

  -- ===== E. Cada persona ve si su equipo recibe avisos =====
  perform pg_temp.como(g, s_g_b);
  j := public.my_push_status();
  reset role;
  r := pg_temp.t(r, 'E1 el guarda en su teléfono: "este equipo recibe sus avisos"',
    (j ->> 'here')::boolean and jsonb_array_length(j -> 'phones') = 1 and j -> 'phones' -> 0 ->> 'label' = 'samsung A15');
  perform pg_temp.como(adm, s_adm);
  j := public.my_push_status();
  reset role;
  r := pg_temp.t(r, 'E2 la administradora en la web: este equipo NO recibe y no tiene ningún teléfono',
    not (j ->> 'here')::boolean and jsonb_array_length(j -> 'phones') = 0);
  insert into auth.sessions (id, user_id) values (s_sup2, sup);
  perform pg_temp.como(sup, s_sup2);
  j := public.my_push_status();
  reset role;
  r := pg_temp.t(r, 'E3 el supervisor en la web con su teléfono registrado: aquí no, pero ve su teléfono',
    not (j ->> 'here')::boolean and jsonb_array_length(j -> 'phones') = 1 and j -> 'phones' -> 0 ->> 'label' = 'motorola G');

  -- ===== F. La administración ve quién recibe avisos =====
  perform pg_temp.como(adm, s_adm);
  j := public.company_push_status();
  reset role;
  r := pg_temp.t(r, 'F1 lista: solo personas activas de la cadena (admin, monitoreo, supervisor, guarda)',
    jsonb_array_length(j) = 4 and not exists (select 1 from jsonb_array_elements(j) e where e ->> 'id' = g2::text));
  r := pg_temp.t(r, 'F2 primero los que NO reciben (administradora y monitoreo, con 0 teléfonos)',
    (j -> 0 ->> 'phones')::int = 0 and (j -> 1 ->> 'phones')::int = 0
    and (j -> 0 ->> 'role') = 'company_admin' and (j -> 1 ->> 'role') = 'monitoreo');
  r := pg_temp.t(r, 'F3 supervisor y guarda: 1 teléfono cada uno, con su nombre y versión de la app',
    exists (select 1 from jsonb_array_elements(j) e where e ->> 'id' = sup::text and (e ->> 'phones')::int = 1
                                                      and e -> 'labels' ->> 0 = 'motorola G' and e ->> 'app_version' = '2805')
    and exists (select 1 from jsonb_array_elements(j) e where e ->> 'id' = g::text and (e ->> 'phones')::int = 1));
  perform pg_temp.como(sup, s_sup);
  r := pg_temp.t(r, 'F4 el supervisor no puede pedir la lista de la empresa',
    pg_temp.fails('select public.company_push_status()', '42501'));
  reset role;
  perform pg_temp.como(x, s_x);
  r := pg_temp.t(r, 'F5 una guarda de OTRA empresa tampoco, ni pidiendo esta empresa',
    pg_temp.fails(format('select public.company_push_status(%L)', co), '42501'));
  reset role;

  -- ===== G. Probar aviso =====
  perform pg_temp.como(g, s_g_b);
  tid := public.push_test_self();
  j := public.push_test_result(tid);
  reset role;
  r := pg_temp.t(r, 'G1 el guarda prueba: el aviso entra a la cola para él y queda "pendiente"',
    exists (select 1 from public.push_outbox o where o.id = tid and o.user_id = g and o.kind = 'test') and j ->> 'state' = 'pending');
  update public.push_outbox set sent_at = now() where id = tid;
  perform pg_temp.como(g, s_g_b);
  j := public.push_test_result(tid);
  r := pg_temp.t(r, 'G2 cuando el servicio de avisos lo acepta, el resultado es "enviado"', j ->> 'state' = 'sent');
  r := pg_temp.t(r, 'G3a un segundo toque seguido devuelve la misma prueba', public.push_test_self() = tid);
  reset role;
  r := pg_temp.t(r, 'G3b y no manda dos avisos', (select count(*) from public.push_outbox where user_id = g and kind = 'test') = 1);
  perform pg_temp.como(adm, s_adm);
  r := pg_temp.t(r, 'G4 desde un equipo sin ficha (la web) no hay nada que probar y se dice',
    pg_temp.fails('select public.push_test_self()', '22023'));
  r := pg_temp.t(r, 'G5 nadie lee el resultado de la prueba de otro', public.push_test_result(tid) is null);
  reset role;

  -- ===== H. Las funciones viejas ya no existen (una sola regla) =====
  r := pg_temp.t(r, 'H1 no queda la función de quitar ficha a mano ni el registro de dos parámetros',
    not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 where n.nspname = 'public' and (p.proname = 'unregister_device_token'
                    or (p.proname = 'register_device_token' and p.pronargs = 2))));

  raise exception E'\nINFORME:%', r;
end $$;
