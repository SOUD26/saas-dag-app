-- Prueba: cuando ya no se puede, el sistema dice qué pasó y qué hacer (docs/disenos/candado-del-puesto.md, "Textos exactos de los
-- mensajes que cambian"). Palabra por palabra y para cada rol que los lee.
--   C135. "Abrir caso" por segunda vez: no crea otro número y dice quién lo abrió, o que lo abrió el sistema.
--   C136. "Visto" y la decisión sobre "El relevo no llegó", "Recibir", iniciar turno, y aprobar o devolver un sitio.
--   C142. "Visto" cuando a quien estaba le alargaron el turno: dice que esa persona está en el puesto.
-- Con otra persona a la vez: dos_conexiones/candado_del_puesto.sh y dos_conexiones/abrir_caso_a_la_vez.sh.
-- Datos propios; se deshace sola (INFORME). Esperado: todo "ok".
\ir dos_conexiones/comun/mover_los_hechos.sql
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.como(u uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
-- Corre algo como esa persona y devuelve lo que leyó: el rechazo, o el resultado si se pudo.
create function pg_temp.lee(u uuid, q text) returns text language plpgsql as $f$
declare v text;
begin
  perform pg_temp.como(u);
  begin execute q into v; v := coalesce(v, 'listo');
  exception when others then v := sqlerrm; end;
  reset role;
  return v;
end $f$;
-- Compara y, si no es igual, enseña lo que salió.
create function pg_temp.dice(r text, nombre text, salio text, debe text) returns text language sql as $f$
  select pg_temp.t(r, nombre || '  [' || coalesce(salio, 'nada') || ']', salio = debe) $f$;
-- Un puesto con alguien que terminó su turno hace 20 minutos y sigue ahí, y su relevo que no llega.
create function pg_temp.puesto(co uuid, s uuid, nombre text, de uuid, rel uuid, out p uuid, out sh uuid) language plpgsql as $f$
begin
  p := gen_random_uuid(); sh := gen_random_uuid();
  insert into public.site_posts (id, company_id, site_id, name, guards_required) values (p, co, s, nombre, 1);
  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (sh, co, s, p, de, now() - interval '1 hour', now() + interval '7 hours');
  perform pg_temp.como(de);
  perform public.record_handover(gen_random_uuid(), p, 'reception', '[]'::jsonb);
  reset role;
  -- El tiempo pasa: el historial no se cambia por la puerta normal.
  set local session_replication_role = replica;
  update public.shifts set starts_at = now() - interval '8 hours', ends_at = now() - interval '20 minutes' where id = sh;
  update public.post_handovers set created_at = now() - interval '7 hours', happened_at = now() - interval '7 hours' where post_id = p;
  set local session_replication_role = origin;
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, s, p, rel, now() - interval '20 minutes', now() + interval '8 hours');
end $f$;

do $$
declare
  r text := ''; v text; x record; uid uuid; q text; rol text; n int; a uuid; hm text;
  co uuid := gen_random_uuid(); adm uuid := gen_random_uuid(); adm2 uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); mon uuid := gen_random_uuid();
  ana uuid := gen_random_uuid(); luis uuid := gen_random_uuid(); eva uuid := gen_random_uuid(); beto uuid := gen_random_uuid(); nora uuid := gen_random_uuid();
  portal uuid := gen_random_uuid(); norte uuid := gen_random_uuid(); sur uuid := gen_random_uuid();
begin
  insert into public.companies (id, name) values (co, 'Empresa de los Mensajes');
  insert into public.company_modules (company_id, module, enabled) values (co, 'monitoreo', true)
    on conflict (company_id, module) do update set enabled = true;
  foreach uid in array array[adm, adm2, sup, mon, ana, luis, eva, beto, nora] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, username, email) values
    (adm, co, 'company_admin', 'Josefa', null, adm || '@prueba.invalid'), (adm2, co, 'company_admin', 'Admin Dos', null, adm2 || '@prueba.invalid'),
    (sup, co, 'supervisor', 'Sahir', null, sup || '@prueba.invalid'), (mon, co, 'monitoreo', 'Monica', null, mon || '@prueba.invalid'),
    (ana, co, 'guard', 'Ana', 'mr' || left(replace(ana::text, '-', ''), 12), null), (luis, co, 'guard', 'Luis', 'mr' || left(replace(luis::text, '-', ''), 12), null),
    (eva, co, 'guard', 'Eva', 'mr' || left(replace(eva::text, '-', ''), 12), null), (beto, co, 'guard', 'Beto', 'mr' || left(replace(beto::text, '-', ''), 12), null),
    (nora, co, 'guard', 'Nora', 'mr' || left(replace(nora::text, '-', ''), 12), null);
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values
    (portal, co, 'Portal', 14.6, -90.5, 100), (norte, co, 'Norte', 14.7, -90.6, 100), (sur, co, 'Sur', 14.8, -90.7, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, portal, co), (sup, norte, co), (sup, sur, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (ana, portal, co), (luis, portal, co), (eva, portal, co), (nora, portal, co);

  -- ══════════ C136 y C142. "Visto" y la decisión, cuando ya no hay nada pendiente ══════════
  x := pg_temp.puesto(co, portal, 'Garita', ana, luis);
  r := pg_temp.t(r, 'C136 preparación: con el relevo pendiente, "Visto" se acepta', pg_temp.lee(sup, format('select public.relief_ack(%L) ->> %L', x.p, 'acked')) = 'true');
  perform pg_temp.como(luis);
  perform public.record_handover(gen_random_uuid(), x.p, 'reception', '[]'::jsonb);
  reset role;
  foreach uid in array array[sup, adm] loop
    rol := case uid when sup then 'supervisor' else 'administrador' end;
    foreach q in array array[format('select public.relief_ack(%L)::text', x.p), format('select public.relief_decide(%L, %L)::text', x.p, 'stay')] loop
      r := pg_temp.dice(r, 'C136 ' || case when q ~ 'ack' then '"Visto"' else 'la decisión' end || ' del ' || rol || ' cuando el relevo ya recibió', pg_temp.lee(uid, q),
        'Ese aviso ya se cerró: Luis está en Garita. No tiene que hacer nada más.');
    end loop;
  end loop;
  -- Le alargan el turno a Eva, que seguía en el puesto, y Nora entra después: nadie "recibió".
  x := pg_temp.puesto(co, portal, 'Caseta', eva, nora);
  update public.shifts set starts_at = now() + interval '2 hours' where post_id = x.p and guard_id = nora;
  update public.shifts set ends_at = now() + interval '2 hours' where id = x.sh;
  foreach uid in array array[sup, adm] loop
    foreach q in array array[format('select public.relief_ack(%L)::text', x.p), format('select public.relief_decide(%L, %L)::text', x.p, 'stay')] loop
      r := pg_temp.dice(r, 'C142 a quien estaba le alargaron el turno, ' || case when q ~ 'ack' then '"Visto"' else 'la decisión' end || ' del ' || case uid when sup then 'supervisor' else 'administrador' end,
        pg_temp.lee(uid, q), 'Ese aviso ya se cerró: Eva está en Caseta. No tiene que hacer nada más.');
    end loop;
  end loop;
  -- La administración le cierra el turno a quien estaba: no queda nadie.
  perform pg_temp.lee(adm, format('select public.duty_close_by_admin(%L, %L)::text', (select h.id from public.post_handovers h where h.post_id = x.p and h.kind = 'reception'), 'Se fue a su casa'));
  foreach uid in array array[sup, adm] loop
    foreach q in array array[format('select public.relief_ack(%L)::text', x.p), format('select public.relief_decide(%L, %L)::text', x.p, 'stay')] loop
      r := pg_temp.dice(r, 'C136 no quedó nadie, ' || case when q ~ 'ack' then '"Visto"' else 'la decisión' end || ' del ' || case uid when sup then 'supervisor' else 'administrador' end,
        pg_temp.lee(uid, q), 'El relevo de Caseta ya se cerró y en este momento nadie tiene el puesto. Mire la alerta de ese puesto para mandar a alguien.');
    end loop;
  end loop;

  -- ══════════ C136. "Recibir" e iniciar turno en un sitio que ya no es suyo ══════════
  insert into public.site_posts (id, company_id, site_id, name, guards_required) values (gen_random_uuid(), co, norte, 'Reja', 1), (gen_random_uuid(), co, sur, 'Muelle', 1);
  insert into public.guard_sites (guard_id, site_id, company_id, active) values (beto, norte, co, false), (beto, sur, co, true);
  update public.sites set active = false where id = sur;
  insert into public.site_posts (id, company_id, site_id, name, guards_required) values (gen_random_uuid(), co, portal, 'Torre', 1);
  for x in select * from (values (norte, 'Reja', 'le quitaron el sitio', 'Usted ya no tiene asignado el sitio Norte.'), (sur, 'Muelle', 'apagaron el sitio', 'El sitio Sur fue desactivado.'),
                                 (portal, 'Torre', 'nunca fue suyo', 'Este sitio no está entre los suyos.')) z(s, puesto, caso, texto) loop
    r := pg_temp.dice(r, 'C136 "Recibir", ' || x.caso,
      pg_temp.lee(beto, format('select public.record_handover(gen_random_uuid(), %L, %L, %L::jsonb)::text', (select sp.id from public.site_posts sp where sp.site_id = x.s and sp.name = x.puesto), 'reception', '[]')),
      x.texto || ' Llame a su supervisor para recibir nuevas instrucciones.');
    r := pg_temp.dice(r, 'C136 iniciar turno, ' || x.caso,
      pg_temp.lee(beto, format('select public.record_verification(gen_random_uuid(), %L, null, %L, %L, null, null, 14.6, -90.5, %L, null, now())::text', x.s, 'shift_start', 'password_fallback', 'x')),
      x.texto || ' Llame a su supervisor para recibir nuevas instrucciones.');
  end loop;

  -- ══════════ C136. Aprobar o devolver un sitio que otro administrador ya resolvió ══════════
  foreach v in array array['approved', 'returned', 'draft'] loop
    insert into public.sites (id, company_id, name, lat, lng, radius_m, status, active, proposed_by, client_id)
    values (gen_random_uuid(), co, 'Lago ' || v, 14.9, -90.8, 100, case v when 'draft' then 'draft' else 'pending' end, false, sup, null) returning id into a;
    insert into public.site_posts (company_id, site_id, name, guards_required) values (co, a, 'Muelle', 1);
    if v = 'approved' then hm := pg_temp.lee(adm, format('select public.approve_site(%L)::text', a));
    elsif v = 'returned' then hm := pg_temp.lee(adm, format('select public.return_site(%L, %L)::text', a, 'Falta la entrada')); end if;
    foreach q in array array[format('select public.approve_site(%L)::text', a), format('select public.return_site(%L, %L)::text', a, 'Falta la salida')] loop
      r := pg_temp.dice(r, 'C136 ' || case when q ~ 'approve' then 'aprobar' else 'devolver' end || ' un sitio ' || case v when 'approved' then 'ya aprobado' when 'returned' then 'ya devuelto' else 'en borrador' end,
        pg_temp.lee(adm2, q), 'Lago ' || v || case v when 'approved' then ' ya fue aprobado por Josefa. No tiene que hacer nada más.'
          when 'returned' then ' ya se le devolvió al supervisor para que lo corrija. Le saldrá aquí otra vez cuando lo envíe.'
          else ' todavía es un borrador: el supervisor no lo ha enviado. Le saldrá aquí cuando lo envíe.' end);
    end loop;
  end loop;

  -- ══════════ C135. "Abrir caso" por segunda vez ══════════
  foreach uid in array array[sup, mon, adm] loop
    insert into public.alerts (company_id, site_id, source, source_id, severity, title, detail, kind) values (co, portal, 'relief', gen_random_uuid(), 'orange', 'Aviso de prueba', 'prueba', 'viejo_relevo') returning id into a;
    set local session_replication_role = replica;
    update public.alerts set case_no = null where id = a;
    set local session_replication_role = origin;
    v := pg_temp.lee(uid, format('select public.alert_case_open(%L) ->> %L', a, 'message'));
    select z.case_no into n from public.alerts z where z.id = a;
    rol := (select p.full_name from public.profiles p where p.id = uid);
    r := pg_temp.dice(r, 'C135 lo abre ' || rol, v, 'Se abrió el caso #' || n || '.');
    hm := private.hora(co, now());
    foreach q in array array[sup::text, mon::text, adm2::text] loop
      r := pg_temp.dice(r, 'C135 ... y ' || (select p.full_name from public.profiles p where p.id = q::uuid) || ' lo vuelve a tocar', pg_temp.lee(q::uuid, format('select public.alert_case_open(%L) ->> %L', a, 'message')),
        'El caso #' || n || ' ya estaba abierto: lo abrió ' || rol || ' a las ' || hm || '. No se creó otro: siga en este mismo caso.');
    end loop;
    r := pg_temp.dice(r, 'C135 con el nombre viejo sale solo el número', pg_temp.lee(sup, format('select public.alert_open_case(%L)::text', a)), n::text);
    r := pg_temp.t(r, 'C135 el número no cambió', (select z.case_no from public.alerts z where z.id = a) = n);
  end loop;
  -- Un pánico nace con número.
  a := gen_random_uuid();
  perform pg_temp.lee(ana, format('select public.trigger_panic(%L, %L)::text', a, portal));
  perform private.panic_finish_tick();
  select z.case_no, z.id into n, a from public.alerts z where z.source = 'panic' and z.source_id = a;
  r := pg_temp.dice(r, 'C135 un caso que nació con número lo abrió el sistema', pg_temp.lee(sup, format('select public.alert_case_open(%L) ->> %L', a, 'message')),
    'El caso #' || n || ' ya estaba abierto: lo abrió el sistema. No se creó otro: siga en este mismo caso.');

  raise exception E'\nINFORME:%', r;
end $$;
