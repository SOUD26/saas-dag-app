\ir recargar_estancias.sql
create schema cruces;
-- Sin limpieza automática, como todas las tablas de la réplica (replica/correr_todo.sh lo vigila).
create table cruces.caso (pareja text, i int, co uuid, adm uuid, sup uuid, sup2 uuid, s uuid, p1 uuid, p2 uuid,
  titular uuid, beto uuid, ana uuid, nuevo uuid, sh uuid, sh_ana uuid, s2 uuid, sh2 uuid, primary key (pareja, i)) with (autovacuum_enabled = false);
create function cruces.persona(p_co uuid, p_rol text, p_nombre text) returns uuid language plpgsql as $$
declare v uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (v, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', v || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, username, email)
  values (v, p_co, p_rol::public.app_role, p_nombre, case when p_rol = 'guard' then 'cr' || left(replace(v::text, '-', ''), 14) end,
          case when p_rol <> 'guard' then v || '@prueba.invalid' end);
  if p_rol <> 'guard' then  -- con su teléfono: sin nadie que oiga, las alertas no tienen a quién sonar
    insert into auth.sessions (id, user_id) values (v, v);
    insert into public.device_tokens (user_id, company_id, token, session_id) values (v, p_co, 'ficha-' || v, v);
  end if;
  return v;
end $$;
create function cruces.soy(p uuid) returns void language sql as
$$ select set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true) $$;
-- El turno de quien todavía no ha llegado (solo para "marca").
create function cruces.tarde(c cruces.caso) returns uuid language sql as $$ select md5(c.sh::text || 'tarde')::uuid $$;
-- El tercer puesto, que es de Luis (solo para "mueve").
create function cruces.patio(c cruces.caso) returns uuid language sql as $$ select md5(c.s::text || 'patio')::uuid $$;
create function cruces.nota(c cruces.caso) returns uuid language sql as $$ select md5(c.s::text || 'nota')::uuid $$;
-- Un sitio con dos puestos: en Garita el titular no llegó y Beto va en camino a cubrirla; en Fase 1 está Ana, que recibió.
-- Entra quien tiene turno: Nuevo es el siguiente de Garita y ya está en su margen para relevar. Con "rota", "cuaderno" o "aplica", Ana es quien
-- sigue en Garita después de él: por eso puede pasarse mientras esté sola.
create function cruces.montar(p_pareja text, p_n int) returns void language plpgsql as $$
declare c cruces.caso; v_co uuid := gen_random_uuid(); v_adm uuid; v_q uuid; v_sh uuid; v_luis uuid;
  v_rota boolean := p_pareja ~ '(rota|cuaderno|aplica)';
begin
  insert into public.companies (id, name) values (v_co, 'Cruces ' || p_pareja);
  insert into public.clients (company_id, name) values (v_co, 'Cliente');
  if p_pareja ~ 'recorrido' then insert into public.company_modules (company_id, module, enabled) values (v_co, 'rondas', true) on conflict (company_id, module) do update set enabled = true; end if;
  if p_pareja ~ '^estricto:' then insert into public.company_shift_rules (company_id, strict_start, strict_end) values (v_co, true, true)
    on conflict (company_id) do update set strict_start = true, strict_end = true; end if;
  if p_pareja ~ '^numera' then insert into public.company_alert_engine (company_id, new_engine) values (v_co, true)
    on conflict (company_id) do update set new_engine = true; end if;
  v_adm := cruces.persona(v_co, 'company_admin', 'Admin');
  for k in 1 .. p_n loop
    c := null; c.pareja := p_pareja; c.i := k; c.co := v_co; c.adm := v_adm;
    c.sup := cruces.persona(v_co, 'supervisor', 'Sahir'); c.sup2 := cruces.persona(v_co, 'supervisor', 'Sonia');
    c.titular := cruces.persona(v_co, 'guard', 'Titular'); c.beto := cruces.persona(v_co, 'guard', 'Beto');
    c.ana := cruces.persona(v_co, 'guard', 'Ana'); c.nuevo := cruces.persona(v_co, 'guard', 'Nuevo');
    c.s := gen_random_uuid(); c.p1 := gen_random_uuid(); c.p2 := gen_random_uuid(); c.sh := gen_random_uuid(); c.sh_ana := gen_random_uuid();
    insert into public.sites (id, company_id, name, lat, lng, radius_m) values (c.s, v_co, 'Portal ' || k, 14.6, -90.5, 100);
    insert into public.site_posts (id, company_id, site_id, name, guards_required) values (c.p1, v_co, c.s, 'Garita', 1), (c.p2, v_co, c.s, 'Fase 1', 1);
    insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (c.sup, c.s, v_co), (c.sup2, c.s, v_co);
    insert into public.guard_sites (guard_id, site_id, company_id) values (c.titular, c.s, v_co), (c.ana, c.s, v_co), (c.nuevo, c.s, v_co);
    insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at) values
      (c.sh, v_co, c.s, c.p1, c.titular, now() - interval '1 hour', now() + interval '25 minutes'),
      (c.sh_ana, v_co, c.s, c.p2, c.ana, now() - interval '1 hour', now() + case when v_rota then interval '85 minutes' when p_pareja ~ ':primero' then interval '25 minutes' else interval '7 hours' end);
    if p_pareja !~ 'recibe_otro' or p_pareja ~ ':primero' then
      insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
      values (v_co, c.s, case when p_pareja ~ ':primero' then c.p2 else c.p1 end, c.nuevo, now() + interval '25 minutes', now() + case when v_rota then interval '85 minutes' else interval '8 hours' end);
    end if;
    if v_rota then
      insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values (v_co, c.s, c.p1, c.ana, now() + interval '85 minutes', now() + interval '8 hours');
    end if;
    insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail, kind)
    values (v_co, c.s, c.p1, c.titular, 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'prueba', 'puesto_sin_guarda');
    if p_pareja ~ '^estricto:' then  -- con inicio estricto, para recibir hay que haber iniciado turno: Ana y Nuevo ya lo hicieron
      perform set_config('session_replication_role', 'replica', true);
      insert into public.shift_verifications (id, company_id, site_id, guard_id, kind, method, within_perimeter, location_state, created_at)
      select gen_random_uuid(), v_co, c.s, g, 'shift_start', 'password_fallback', true, 'confirmed', now() from unnest(array[c.ana, c.nuevo]) g;
      perform set_config('session_replication_role', 'origin', true);
    end if;
    perform cruces.soy(c.sup);
    -- "Me voy" y pasar a otro sitio son de quien ya cubre Garita: ahí llegó Sahir, y no va Beto.
    perform public.shift_cover(c.sh, case when p_pareja ~ '(se_va|cambia_sitio|cruza|latido_cubre|reloj_fuera)' then c.sup else c.beto end, null, 'voy', now() + interval '10 minutes');
    if p_pareja ~ '(se_va|cambia_sitio|cruza|latido_cubre|reloj_fuera)' then perform public.shift_cover_arrive(c.sh, 14.6, -90.5); end if;
    -- cambia_sitio: Sahir cubre Garita y va para Norte. cruza: Sonia cubre Norte y va para Garita de este sitio.
    if p_pareja ~ '(cambia_sitio|cruza)' then
      c.s2 := gen_random_uuid(); c.sh2 := gen_random_uuid(); v_q := gen_random_uuid();
      insert into public.sites (id, company_id, name, lat, lng, radius_m) values (c.s2, v_co, 'Norte ' || k, 14.7, -90.6, 100);
      insert into public.site_posts (id, company_id, site_id, name, guards_required) values (v_q, v_co, c.s2, 'Caseta', 1);
      insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (c.sup, c.s2, v_co), (c.sup2, c.s2, v_co);
      insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at)
      values (c.sh2, v_co, c.s2, v_q, cruces.persona(v_co, 'guard', 'Luis'), now() - interval '1 hour', now() + interval '7 hours');
      insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail, kind)
      values (v_co, c.s2, v_q, null, 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'prueba', 'puesto_sin_guarda'),
             (v_co, c.s, c.p2, null, 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'prueba', 'puesto_sin_guarda');
      if p_pareja ~ 'cruza' then
        v_sh := gen_random_uuid();
        v_q := gen_random_uuid();  -- Eva es de otro puesto de Norte: un puesto no tiene dos turnos a la vez
        insert into public.site_posts (id, company_id, site_id, name, guards_required) values (v_q, v_co, c.s2, 'Patio', 1);
        insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail, kind)
        values (v_co, c.s2, v_q, null, 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'prueba', 'puesto_sin_guarda');
        insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at)
        values (v_sh, v_co, c.s2, v_q, cruces.persona(v_co, 'guard', 'Eva'), now() - interval '1 hour', now() + interval '7 hours');
        perform cruces.soy(c.sup2);
        perform public.shift_cover(v_sh, c.sup2, null, 'voy', now() + interval '10 minutes');
        perform public.shift_cover_arrive(v_sh, 14.7, -90.6);
        perform public.shift_cover(c.sh_ana, c.sup2, null, 'voy', now() + interval '10 minutes');
      end if;
      perform cruces.soy(c.sup);
      perform public.shift_cover(c.sh2, c.sup, null, 'voy', now() + interval '10 minutes');
    end if;
    if p_pareja ~ 'relevo' then  -- Ana se quedó en Garita porque el titular no llegó: la tarjeta de relevo le pregunta al supervisor
      insert into public.shift_coverages (company_id, site_id, post_id, shift_id, covering_id, kind, missing_guard_id, missing_shift_id, started_at)
      values (v_co, c.s, c.p1, c.sh_ana, c.ana, 'stayed', c.titular, c.sh, now());
    end if;
    -- Con Ana en Fase 1 no se puede apagar el sitio: para "apagar" el puesto queda solo, salvo que el otro lado sea ella.
    if p_pareja !~ '(apagar|cruza)' or p_pareja ~ '(desactiva_dos|recibe_otro|visto|ausente|entrega|rota|aplica|arrastra|cierra_turno|desactiva)' then
      perform cruces.soy(c.ana);
      perform public.record_handover(gen_random_uuid(), c.p2, 'reception', '[]'::jsonb);
    end if;
    if p_pareja ~ '(aplica|arrastra)' then  -- el cambio de Ana a Garita no entró solo: quedó por revisar y lo aplica la administración, o Ana ya se va
      insert into private.note_inbox (id, person_id, company_id, site_id, kind, said_at, at, sure, answer, reason, body)
      select cruces.nota(c), c.ana, v_co, c.s, 'rotate', h, h, true, 'por_revisar', 'prueba', jsonb_build_object('p_client_id', gen_random_uuid(), 'p_from_post', c.p2, 'p_from_items', '[]'::jsonb, 'p_to_post', c.p1, 'p_to_items', '[]'::jsonb) from clock_timestamp() h;
    end if;
    if p_pareja ~ '(^|:)qr(:|$)' then  -- el QR de la entrada solo existe en sitios sin GPS
      insert into public.site_presence_timing (company_id, site_id, kind, orange_s, red_s, enabled) values (v_co, c.s, 'gps', 60, 600, false);
    end if;
    if p_pareja ~ '(aprobar|devolver)' then  -- un sitio por aprobar (se arma sin disparadores: con gente adentro no se deja apagar)
      perform set_config('session_replication_role', 'replica', true);
      update public.sites set status = 'pending', active = false where id = c.s;
      perform set_config('session_replication_role', 'origin', true);
    end if;
    if p_pareja ~ 'reabre_caso' then
      perform set_config('session_replication_role', 'replica', true);
      insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail, case_state, case_outcome, case_note, closed_at, resolved_at, kind)
      values (v_co, c.s, c.p2, c.ana, 'relief', gen_random_uuid(), 'orange', 'Caso cerrado', 'prueba', 'closed', 'justified', 'prueba', now(), now(), 'viejo_relevo');
      perform set_config('session_replication_role', 'origin', true);
    end if;
    if p_pareja ~ '^estricto:.*relojes' then  -- el permiso de Beto ya venció: el reloj se lo quita en el cruce
      perform set_config('session_replication_role', 'replica', true);
      update public.guard_temp_assignments set valid_until = now() - interval '1 minute' where site_id = c.s and ended_at is null;
      perform set_config('session_replication_role', 'origin', true);
    end if;
    if p_pareja ~ 'reloj_fuera' then  -- quien cubre Garita salió hace 40 minutos y no volvió
      update private.cover_presence set inside_site = false, outside_since = now() - interval '40 minutes', last_fix_at = now(), happened_at = now() - interval '1 hour' where user_id = c.sup;
    end if;
    if p_pareja ~ '(desactiva_dos|recibe_otro)' then  -- Ana tiene además un puesto en otro sitio, con los puestos en orden contrario al de los sitios
      c.s2 := gen_random_uuid(); v_q := (case when c.s2 < c.s then 'ffffffff' else '00000000' end || substr(gen_random_uuid()::text, 9))::uuid;
      insert into public.sites (id, company_id, name, lat, lng, radius_m) values (c.s2, v_co, 'Norte ' || k, 14.6, -90.5, 100);
      insert into public.site_posts (id, company_id, site_id, name, guards_required) values (v_q, v_co, c.s2, 'Caseta', 1);
      insert into public.guard_sites (guard_id, site_id, company_id) values (c.ana, c.s2, v_co), (c.nuevo, c.s2, v_co);
      perform set_config('session_replication_role', 'replica', true);  -- este puesto lo tenía de antes: se recibió cuando nadie preguntaba por el turno
      insert into public.post_handovers (id, company_id, site_id, post_id, actor_id, kind, created_at, happened_at) values (gen_random_uuid(), v_co, c.s2, v_q, c.ana, 'reception', now(), now());
      perform hechos.recarga(v_co);
      perform set_config('session_replication_role', 'origin', true);
      if p_pareja ~ 'recibe_otro' and p_pareja !~ ':primero' then  -- el turno de allá es de Nuevo
        insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values (v_co, c.s2, v_q, c.nuevo, now() - interval '5 minutes', now() + interval '8 hours');
      end if;
      if p_pareja ~ '^estricto:' then  -- y Nuevo ya inició su turno también allá
        perform set_config('session_replication_role', 'replica', true);
        insert into public.shift_verifications (id, company_id, site_id, guard_id, kind, method, within_perimeter, location_state, created_at)
        values (gen_random_uuid(), v_co, c.s2, c.nuevo, 'shift_start', 'password_fallback', true, 'confirmed', now());
        perform set_config('session_replication_role', 'origin', true);
      end if;
    end if;
    if p_pareja ~ '(visto|ausente)' then
      perform set_config('session_replication_role', 'replica', true);
      if p_pareja ~ 'ausente' then  -- Ana se fue hace horas sin entregar: el reloj anota que está ausente
        update public.shifts set starts_at = now() - interval '40 hours', ends_at = now() - interval '30 hours' where id = c.sh_ana;
        update public.post_handovers set created_at = now() - interval '40 hours', happened_at = now() - interval '40 hours' where actor_id = c.ana;
        perform hechos.recarga(v_co);
        insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, lat, lng, inside_site, distance_m, outside_since)
        values (c.ana, v_co, c.s, now() - interval '3 hours', now() - interval '3 hours', 14.6, -90.5, false, 400, now() - interval '5 hours')
        on conflict (guard_id) do update set site_id = excluded.site_id, last_beat_at = excluded.last_beat_at, outside_since = excluded.outside_since, inside_site = false;
      else  -- el turno de Ana terminó hace 20 minutos y su relevo no llega
        update public.shifts set starts_at = now() - interval '8 hours', ends_at = now() - interval '20 minutes' where id = c.sh_ana;
        update public.post_handovers set created_at = now() - interval '7 hours', happened_at = now() - interval '7 hours' where actor_id = c.ana;
        perform hechos.recarga(v_co);
        insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
        values (v_co, c.s, c.p2, cruces.persona(v_co, 'guard', 'Luis'), now() - interval '20 minutes', now() + interval '8 hours');
      end if;
      perform set_config('session_replication_role', 'origin', true);
    end if;
    if p_pareja ~ '^cierra_caso:' then  -- ya la tiene la administración: aunque llegue alguien, la decide y la cierra ella
      perform private.alert_climb(a.id, 'directo') from public.alerts a where a.site_id = c.s and a.post_id = c.p1 and a.case_state <> 'closed';
    end if;
    if p_pareja ~ '^numera' then  -- la alerta de Garita, abierta y sin número; y otra del mismo puesto que nació después
      perform set_config('session_replication_role', 'replica', true);
      update public.alerts set case_no = null, case_state = 'open', escalated_at = null, escalated_name = null, escalated_auto = false, guard_id = c.titular where company_id = v_co and site_id = c.s and case_state <> 'closed';
      update public.alerts set case_no = null where company_id = v_co and site_id = c.s;
      if p_pareja !~ '^numera:\w+_caso:\w+_caso$' then
        insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail, created_at, kind)
        values (v_co, c.s, c.p1, c.titular, 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'otra', now() + interval '1 second', 'puesto_sin_guarda');
      end if;
      perform set_config('session_replication_role', 'origin', true);
    end if;
    if p_pareja ~ '^numera_sup:' then  -- en vez de Beto va una supervisora: al recibir otro, su cobertura termina y toca las dos alertas
      perform cruces.soy(c.sup2);
      perform public.shift_cover(c.sh, c.sup2, null, 'voy', now() + interval '10 minutes', true);
    end if;
    if p_pareja ~ '(^|:)marca(:|$)' then  -- Luis entra a Fase 1 y no ha llegado: su aviso está abierto, y Ana sigue en el puesto
      v_luis := cruces.persona(v_co, 'guard', 'Luis'); insert into public.guard_sites (guard_id, site_id, company_id) values (v_luis, c.s, v_co);
      update public.shifts set starts_at = now() - interval '9 hours', ends_at = now() - interval '25 minutes' where id = c.sh_ana;  -- el turno de Ana termina cuando empieza el de Luis
      insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at)
      values (cruces.tarde(c), v_co, c.s, c.p2, v_luis, now() - interval '25 minutes', now() + interval '7 hours');
      insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail, kind)
      values (v_co, c.s, c.p2, v_luis, 'late_start', md5(cruces.tarde(c)::text || '|late')::uuid, 'orange', 'El guarda no ha iniciado su turno', 'prueba', 'no_inicio_turno')
      on conflict do nothing;
    end if;
    if p_pareja ~ '(^|:)mueve(:|$)' then  -- Luis tiene turno en Patio y no ha llegado: la orden lo intercambia con Ana
      insert into public.site_posts (id, company_id, site_id, name, guards_required) values (cruces.patio(c), v_co, c.s, 'Patio', 1);
      insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
      values (v_co, c.s, cruces.patio(c), cruces.persona(v_co, 'guard', 'Luis'), now() - interval '1 hour', now() + interval '7 hours');
    end if;
    if p_pareja ~ '(relojes|pendiente)' then  -- Beto reportó una ubicación falsa y lo que va después de guardar quedó pendiente
      insert into public.guard_beats (id, guard_id, company_id, site_id, happened_at, accuracy_m, is_mocked, settled)
      values (gen_random_uuid(), c.beto, v_co, c.s, now() - interval '3 minutes', 5, true, false);
    end if;
    insert into cruces.caso select c.*;
  end loop;
end $$;
-- Quién toca cada puerta (nulo = un reloj del servidor).
create function cruces.quien(c cruces.caso, p text) returns uuid language sql as $$
  select case when p = 'sube_caso' and c.pareja ~ '^numera_sup:' then c.sup when p in ('manda', 'abre', 'relevo', 'cruza', 'responde', 'sube_caso', 'abre_caso') then c.sup2 when p in ('llega', 'no_llega', 'atrasa', 'cierra_aviso', 'latido', 'panico_suelto') then c.beto
              when p in ('se_va', 'cambia_sitio') then c.sup when p in ('visto', 'latido_cubre') then c.sup when p in ('inicia', 'panico', 'escribe_caso') then c.titular when p in ('recibe', 'recibe_otro', 'no_entra') then c.nuevo when p = 'inicia_tarde' then (select x.guard_id from public.shifts x where x.id = cruces.tarde(c)) when p = 'marca' then c.sup
              when p in ('entrega', 'rota', 'cuaderno', 'arrastra') then c.ana when p in ('relojes', 'reloj_fuera', 'ausente') then null else c.adm end $$;
-- El caso de Garita sobre el que se escribe; para "reabrir", el que se cerró en Fase 1.
-- El envío de Beto a Garita: él no puede leer shift_events, la app se lo da en public.my_cover_off.
create function cruces.envio(c cruces.caso) returns uuid language sql security definer as $$
  select e.id from public.shift_events e where e.shift_id = c.sh and e.event = 'covered' and e.covered_by = c.beto order by e.happened_at desc limit 1
$$;
create function cruces.caso_abierto(c cruces.caso, p_cerrado boolean default false) returns uuid language sql security definer as $$
  select a.id from public.alerts a where a.site_id = c.s and (a.post_id = case when p_cerrado then c.p2 else c.p1 end or a.post_id is null)
     and a.title = case when p_cerrado then 'Caso cerrado' else 'Puesto sin guarda' end order by a.detail = 'otra' desc, a.created_at limit 1 $$;
create function cruces.hace(c cruces.caso, p text) returns void language plpgsql as $$
begin
  case p
    when 'ficha' then perform public.save_site(c.s, jsonb_build_object('name', 'Portal ' || c.i, 'lat', 14.6, 'lng', -90.5, 'radius_m', 100, 'assign_guards', true,
        'posts', jsonb_build_array(
          jsonb_build_object('id', c.p1, 'name', 'Garita', 'cover_from', '00:00', 'cover_to', '00:00', 'shift_hours', 12, 'guards_required', 1, 'guards', jsonb_build_array(c.titular, c.nuevo)),
          jsonb_build_object('id', c.p2, 'name', 'Fase 1', 'cover_from', '00:00', 'cover_to', '00:00', 'shift_hours', 12, 'guards_required', 1, 'guards', jsonb_build_array(c.ana)))), false);
    when 'apagar' then update public.sites set active = false where id = c.s;  -- así apaga la app (site_data.dart, setSiteActive)
    when 'aprobar' then perform public.approve_site(c.s);
    when 'orden' then perform public.set_sites_order(c.co, (select array_agg(x.s order by random()) from cruces.caso x where x.co = c.co));
    when 'cliente' then perform public.set_client_sites((select id from public.clients where company_id = c.co), (select array_agg(x.s order by random()) from cruces.caso x where x.co = c.co and x.i % 2 = c.i % 2));
    when 'recorrido' then perform public.save_patrol_points(c.s, (select jsonb_agg(x) from (  -- lo que ya había, un punto nuevo en cada puesto
      select jsonb_build_object('id', id, 'name', name, 'post_id', post_id) x from public.patrol_points where site_id = c.s and active
      union all select jsonb_build_object('id', gen_random_uuid(), 'name', 'Punto', 'post_id', sp.id, 'map_lat', 14.6, 'map_lng', -90.5) from public.site_posts sp where sp.id in (c.p1, c.p2)) y));
    when 'marcas' then perform public.save_site_marks(c.s, jsonb_build_array(jsonb_build_object('id', gen_random_uuid(), 'kind', 'entrada', 'name', 'Portón', 'lat', 14.6, 'lng', -90.5, 'heading', 0)),
      null, public.site_marks_view(c.s) ->> 'marca');  -- la segunda de dos a la vez recibe "Otra persona cambió…": es la respuesta, no un choque
    when 'contorno' then perform public.save_site_outline(c.s, jsonb_build_array(jsonb_build_array(14.599, -90.501), jsonb_build_array(14.599, -90.499), jsonb_build_array(14.601 + random() / 10000, -90.5)), true,
      public.site_outline_view(c.s) ->> 'marca');
    when 'guardas' then perform public.set_site_guards(c.s, (select jsonb_agg(jsonb_build_object('guard_id', g, 'post_id', null)) from unnest(array[c.titular, c.beto, c.ana, c.nuevo]) g));
    when 'quitar' then perform public.set_site_guards(c.s, (select jsonb_agg(jsonb_build_object('guard_id', g, 'post_id', null)) from unnest(array[c.titular, c.ana]) g));
    when 'supervisores' then perform public.set_site_supervisors(c.s, array[c.sup2]);
    when 'guarda_sitios' then perform public.set_guard_sites(c.beto, '[]'::jsonb);
    when 'supervisor_sitios' then perform public.set_supervisor_sites(c.sup, '{}'::uuid[]);
    when 'manda' then perform public.shift_cover(c.sh, c.nuevo, null, 'va él', now() + interval '10 minutes', true);
    when 'abre' then perform public.site_cover_open(p_site => c.s, p_covered_by => c.nuevo, p_until => now() + interval '3 hours', p_note => 'va él',
        p_eta => now() + interval '10 minutes', p_post => c.p1, p_replace => true);
    when 'llega' then perform public.shift_cover_arrive(c.sh, 14.6, -90.5);
    when 'no_llega' then perform public.cover_cant_arrive(c.sh, 'averia');
    when 'atrasa' then perform public.cover_delay(gen_random_uuid(), c.sh, now() + interval '20 minutes', 'Hay tráfico');
    when 'cierra_aviso' then perform public.my_cover_off_close(cruces.envio(c));
    when 'recibe' then perform public.record_handover(gen_random_uuid(), c.p1, 'reception', '[]'::jsonb);
    when 'entrega' then perform public.record_handover(gen_random_uuid(), c.p2, 'delivery', '[]'::jsonb);
    when 'rota' then perform public.rotate_post(gen_random_uuid(), c.p2, '[]'::jsonb, c.p1, '[]'::jsonb);
    when 'mueve' then perform public.post_move(c.sh_ana, cruces.patio(c), true);
    when 'cuaderno' then  -- lo mismo que "rota", guardado en el teléfono. Si espera más de un segundo cede la llamada entera y el teléfono la repite: eso no es un choque
      begin
        perform public.note_send(gen_random_uuid(), 'rotate', jsonb_build_object('p_client_id', gen_random_uuid(), 'p_from_post', c.p2, 'p_from_items', '[]'::jsonb, 'p_to_post', c.p1, 'p_to_items', '[]'::jsonb), now());
      exception when lock_not_available then null; end;
    when 'aplica' then  -- lo mismo, aplicado después por otra persona. También cede si espera más de un segundo, y la pantalla lo repite
      begin perform public.note_apply(cruces.nota(c)); exception when lock_not_available then null; end;
    when 'arrastra' then  -- Ana entrega Garita con ese cambio todavía por revisar: la base entrega antes Fase 1, que era donde la tenía (docs/disenos/la-app-sube-por-la-puerta.md, C66)
      begin
        perform public.note_send(gen_random_uuid(), 'handover', jsonb_build_object('p_client_id', gen_random_uuid(), 'p_post_id', c.p1, 'p_kind', 'delivery', 'p_items', '[]'::jsonb, '_after', cruces.nota(c)), now());
      exception when lock_not_available then null; end;
    when 'no_entra' then perform public.guard_no_entry(gen_random_uuid(), c.s, 14.6, -90.5, 10);
    when 'cierra_turno' then perform public.duty_close_by_admin((select h.id from public.post_handovers h where h.post_id = c.p2 and h.actor_id = c.ana and h.kind = 'reception' limit 1), 'prueba de cruces');
    when 'desactiva' then update public.profiles set active = false where id = c.ana;
    when 'alta_turno' then insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
        values (c.co, c.s, case when current_setting('cruces.lado', true) = 'b' then c.p2 else c.p1 end, case when current_setting('cruces.lado', true) = 'b' then c.ana else c.nuevo end, now() + interval '1 day', now() + interval '32 hours');
    when 'cambia_turno' then update public.shifts set guard_id = c.beto, ends_at = ends_at - interval '5 minutes' where id = c.sh;
    when 'se_va' then perform public.shift_cover_leave(c.sh);
    when 'cambia_sitio' then perform public.shift_cover_arrive(c.sh2, 14.7, -90.6);
    when 'cruza' then perform public.shift_cover_arrive(c.sh_ana, 14.6, -90.5);
    when 'inicia' then perform public.record_verification(gen_random_uuid(), c.s, null, 'shift_start', 'password_fallback', null, null, 14.6, -90.5, 'x', null, now());
    when 'marca' then perform public.mark_arrival(cruces.tarde(c), 'prueba de cruces');
    when 'inicia_tarde' then perform public.record_verification(gen_random_uuid(), c.s, null, 'shift_start', 'password_fallback', null, null, 14.6, -90.5, 'x', null, now());
    when 'cierra_tarde' then perform public.case_close((select a.id from public.alerts a where a.source_id = md5(cruces.tarde(c)::text || '|late')::uuid), 'fault', 'late', 'prueba de cruces');
    when 'visto' then perform public.relief_ack(c.p2);
    when 'latido_cubre' then perform public.guard_beat(gen_random_uuid(), now(), 14.6, -90.5, 5, 80, false, '{}'::jsonb, false, null);
    when 'reloj_fuera' then perform private.cover_left_check(sp.id) from public.site_posts sp where sp.site_id = c.s;
    when 'ausente' then perform private.post_absent_tick();
    when 'desactiva_dos' then update public.profiles set active = false where id = c.ana;
    when 'recibe_otro' then perform public.record_handover(gen_random_uuid(), (select sp.id from public.site_posts sp where sp.site_id = c.s2), 'reception', '[]'::jsonb);
    when 'latido' then perform public.guard_beat(gen_random_uuid(), now(), 14.6, -90.5, 5, 80, false, '{}'::jsonb, false, null);
    when 'relevo' then perform public.relief_decide(c.p1, 'supervisor', 'El relevo no llegó', true);
    when 'panico' then perform public.trigger_panic(gen_random_uuid(), c.s, null, 14.6, -90.5);
    when 'panico_suelto' then perform public.trigger_panic(gen_random_uuid(), null, null, 14.6, -90.5);
    when 'devolver' then perform public.return_site(c.s, 'corrija');
    when 'qr' then perform public.site_entry_qr_new(c.s);
    when 'encuesta' then perform public.save_site_survey(c.s, '{}'::jsonb);
    when 'modo' then perform public.set_site_entry_mode(c.s, 'vehicles');
    when 'cierra_caso' then perform public.case_close(cruces.caso_abierto(c), case when c.pareja ~ '^numera' then 'fault' else 'justified' end,
        case when c.pareja ~ '^numera' then 'absent' end, 'prueba de cruces');
    when 'responde' then perform public.alert_respond(cruces.caso_abierto(c), 'ack', null);
    when 'escribe_caso' then perform public.alert_reply(cruces.caso_abierto(c), 'prueba de cruces');
    when 'sube_caso' then perform public.case_escalate(cruces.caso_abierto(c), 'prueba de cruces');
    when 'abre_caso' then perform public.alert_case_open(cruces.caso_abierto(c));
    when 'reabre_caso' then perform public.case_reopen(cruces.caso_abierto(c, true), 'prueba de cruces');
    when 'relojes' then
      perform private.temp_assign_tick(); perform private.alert_ladder_tick(); perform private.cover_arrival_tick();
      perform private.relief_tick(); perform private.shift_end_tick();
      -- Lo que hace private.beat_finish con cada latido pendiente (un procedimiento que guarda uno por uno no se puede llamar aquí dentro).
      perform private.beat_settle(b.id, false) from public.guard_beats b where b.company_id = c.co and not b.settled;
  end case;
end $$;
grant usage on schema cruces to authenticated;
grant select on cruces.caso to authenticated;
grant execute on all functions in schema cruces to authenticated;
