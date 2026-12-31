-- Prueba (contrato de turnos v2.0): ajustes del inicio de turno. R5: la roja "sin ubicación" usa el tiempo del sitio. R18: llave del
-- teléfono vencida cuando ya mandaron a otro. R9: recibir, entregar y cambiar de puesto con la misma regla de hora de la llegada.
-- Se deshace sola (INFORME). Todo "ok".
\ir dos_conexiones/comun/mover_los_hechos.sql
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.como(u uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
\ir dos_conexiones/comun/turnos.sql
create function pg_temp.sitio(co uuid, sup uuid, p_min int, p_dos boolean, out s uuid, out garita uuid, out porton uuid,
                              out a uuid, out b uuid, out c uuid, out d uuid) language plpgsql as $f$
declare u uuid; t0 timestamptz := now() - make_interval(mins => p_min);
begin
  s := gen_random_uuid(); garita := gen_random_uuid(); porton := gen_random_uuid();
  a := gen_random_uuid(); b := gen_random_uuid(); c := gen_random_uuid(); d := gen_random_uuid();
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Sitio ' || left(s::text, 4), 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.site_posts (id, company_id, site_id, name) values (garita, co, s, 'Garita');
  if p_dos then insert into public.site_posts (id, company_id, site_id, name) values (porton, co, s, 'Portón'); else porton := null; end if;
  foreach u in array array[a, b, c, d] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
    insert into public.profiles (id, company_id, role, full_name, username)
    values (u, co, 'guard', 'Guarda ' || case u when a then 'A' when b then 'B' when c then 'C' else 'D' end, 'g' || left(replace(u::text, '-', ''), 12));
    insert into public.guard_sites (guard_id, site_id, company_id) values (u, s, co);
  end loop;
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values
    (co, s, garita, a, t0 - interval '8 hours', t0),
    (co, s, coalesce(porton, garita), b, t0, t0 + interval '8 hours');
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
  values (co, s, garita, 'reception', a, t0 - interval '8 hours', t0 - interval '8 hours');
end $f$;
create function pg_temp.falta(p_site uuid, p_post uuid, p_guard uuid default null) returns void language sql as $f$
  insert into public.alerts (company_id, site_id, post_id, source, severity, title, detail, kind)
  select s.company_id, s.id, p_post, 'relief', 'red', 'Puesto sin guarda', 'Prueba', 'puesto_sin_guarda' from public.sites s
   where s.id = p_site and not private.cover_allowed(p_site, p_post, p_guard) $f$;
create function pg_temp.cubre(quien uuid, p_shift uuid) returns void language plpgsql as $f$
begin
  -- Todos los sitios de esta prueba están en el mismo punto: lo que dejó "en camino" en otro caso no debe llegar con este.
  update public.shifts set cancelled = true where id in (select w.shift_id from private.cover_on_way(quien) w) and id <> p_shift;
  perform pg_temp.falta(sh.site_id, private.shift_post(sh.id), sh.guard_id) from public.shifts sh where sh.id = p_shift;
  perform pg_temp.como(quien);
  -- Si ya iba otra persona, quien cubre aquí lo hace confirmando el reemplazo ("Cambiar a quien va", 23 dic).
  perform public.shift_cover(p_shift, null, null, 'Voy yo', case when (select starts_at from public.shifts where id = p_shift) <= now() then now() + interval '10 minutes' end, true);
  execute 'reset role';
end $f$;
create function pg_temp.rechaza(quien uuid, q text, p_dice text) returns boolean language plpgsql as $f$
begin
  perform pg_temp.como(quien);
  execute q;
  execute 'reset role';
  return false;
exception when others then
  return sqlerrm like p_dice;
end $f$;
create function pg_temp.turno(s uuid, g uuid) returns uuid language sql as $f$
  select id from public.shifts where site_id = s and guard_id = g and ends_at > now() order by starts_at limit 1 $f$;
create function pg_temp.llave(quien uuid) returns text language plpgsql as $f$
declare v text;
begin
  perform pg_temp.como(quien);
  v := public.panic_ticket_issue(gen_random_uuid());
  execute 'reset role';
  update private.panic_tickets set issued_at = issued_at - interval '1 minute' where guard_id = quien;  -- aquí el reloj no avanza
  return v;
end $f$;
create function pg_temp.empieza(quien uuid, p_site uuid, p_entry jsonb, p_foto boolean default false, p_lat double precision default null, p_id uuid default gen_random_uuid(),
                                p_at timestamptz default now(), p_clock jsonb default null)
returns public.shift_verifications language plpgsql as $f$
declare v public.shift_verifications; st public.sites;
begin
  select * into st from public.sites where id = p_site;
  perform pg_temp.como(quien);
  perform public.record_verification(p_id, p_site, null, 'shift_start', 'password_fallback', null, null, p_lat, case when p_lat is not null then -90.5 end, null,
    case when p_foto then st.company_id || '/' || st.id || '/' || p_id || '.jpg' end, p_at, null, 10, p_entry, p_clock);
  execute 'reset role';
  select * into v from public.shift_verifications where client_id = p_id;
  return v;
end $f$;
-- Sin GPS: apagada "Guarda sin ubicación" (y, si se pide, "Guarda fuera del puesto").
create function pg_temp.sin_gps(p_site uuid, p_fuera boolean default true) returns void language sql as $f$
  insert into public.site_presence_timing (company_id, site_id, kind, orange_s, red_s, enabled)
  select s.company_id, s.id, k, 60, 600, false from public.sites s, unnest(case when p_fuera then array['gps', 'outside'] else array['gps'] end) k where s.id = p_site $f$;
create function pg_temp.qr(adm uuid, p_site uuid) returns text language plpgsql as $f$
declare v text;
begin
  perform pg_temp.como(adm);
  v := public.site_entry_qr_new(p_site) ->> 'code';
  execute 'reset role';
  update private.site_entry_qr set created_at = created_at - interval '1 day', replaced_at = replaced_at - interval '10 minutes' where site_id = p_site;
  return v;
end $f$;
create function pg_temp.alertas(p_site uuid, p_title text) returns int language sql as $f$
  select count(*)::int from public.alerts where site_id = p_site and title = p_title $f$;
-- Recibir o entregar como lo manda la app. En la base anterior la función no conoce p_clock: se llama sin él, para que la prueba falle por la regla.
create function pg_temp.sabe(p_fn text) returns boolean language sql as $f$
  select exists (select 1 from pg_proc p where p.proname = p_fn and 'p_clock' = any (p.proargnames)) $f$;
create function pg_temp.acta(quien uuid, p_post uuid, p_kind text, p_at timestamptz, p_clock jsonb default null) returns public.post_handovers language plpgsql as $f$
declare h public.post_handovers; k uuid := gen_random_uuid();
begin
  perform pg_temp.como(quien);
  execute format('select 1 from public.record_handover(p_client_id => %L, p_post_id => %L, p_kind => %L, p_items => ''[]''::jsonb, p_happened_at => %L%s)', k, p_post, p_kind, p_at,
    case when pg_temp.sabe('record_handover') then format(', p_clock => %L', p_clock) else '' end);
  execute 'reset role';
  select * into h from public.post_handovers where client_id = k;
  return h;
end $f$;
-- La hora con que quedó un hecho del turno, y si quedó "Hora por revisar".
create function pg_temp.hecho(h public.post_handovers, p_event text) returns timestamptz language sql as $f$
  select e.happened_at from public.shift_events e where e.event = p_event and e.source_id = h.id $f$;
create function pg_temp.por_revisar(h public.post_handovers) returns boolean language sql as $f$
  select exists (select 1 from public.shift_events e join public.shift_events c on c.event = 'clock_flag' and c.ref_id = e.id where e.event = 'arrival' and e.source_id = h.id) $f$;
create function pg_temp.manda(quien uuid, p_shift uuid, p_llave text, p_id uuid, p_code text) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.como(quien);
  j := public.shift_cover_arrive(p_shift, null, null, null, false, p_llave, jsonb_build_object('id', p_id, 'code', p_code, 'at', now() - interval '40 minutes'), '{"age_s":2400}');
  execute 'reset role';
  return j;
end $f$;
create function pg_temp.pide_llave(quien uuid) returns text language plpgsql as $f$
begin
  return pg_temp.llave(quien);
exception when insufficient_privilege then
  return null;
end $f$;
-- ¿Ve esa persona, en el detalle del turno, la llegada que no contó?
create function pg_temp.ve(quien uuid, p_shift uuid) returns boolean language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.como(quien);
  j := public.shift_entry_scans(p_shift);
  execute 'reset role';
  return j::text like '%el turno ya estaba cancelado%';
end $f$;
-- Quién cubre ahora ese puesto.
create function pg_temp.cubren(p_shift uuid) returns uuid[] language sql as $f$
  select coalesce(array_agg(c.guard_id), '{}') from private.post_people(private.shift_post(p_shift)) c where c.event_id is not null $f$;

do $$
declare
  co uuid := gen_random_uuid(); adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); sup2 uuid := gen_random_uuid(); sup3 uuid := gen_random_uuid();
  uid uuid; x record; j jsonb; j2 jsonb; r text := ''; c text; k text; kk text; t uuid; v public.shift_verifications; h public.post_handovers; h2 public.post_handovers;
  caso text; n int; m int; e uuid; b boolean; v_min int; k_a uuid; k_b uuid;
begin
  insert into public.companies (id, name) values (co, 'Empresa Ajustes');
  foreach uid in array array[adm, sup, sup2, sup3] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email) values (adm, co, 'company_admin', 'Admin', adm || '@prueba.invalid'),
    (sup, co, 'supervisor', 'Ana', sup || '@prueba.invalid'), (sup2, co, 'supervisor', 'Beto', sup2 || '@prueba.invalid'), (sup3, co, 'supervisor', 'Caro', sup3 || '@prueba.invalid');
  insert into public.company_shift_rules (company_id, strict_start, strict_end) values (co, true, true)
    on conflict (company_id) do update set strict_start = true;

  -- ═══ 1. R5: el tiempo rojo de "Guarda sin ubicación" de cada sitio ═══
  foreach m in array array[0, 20, 60] loop   -- 0 = el sitio no lo cambió (10 min de fábrica)
    x := pg_temp.sitio(co, sup, 20, true);
    if m > 0 then insert into public.site_presence_timing (company_id, site_id, kind, orange_s, red_s, enabled) values (co, x.s, 'gps', 60, m * 60, true); end if;
    n := case when m = 0 then 10 else m end;
    c := ' (' || n || ' min)';
    v := pg_temp.empieza(x.b, x.s, null, true);
    r := pg_temp.t(r, 'U1 la naranja dice el tiempo de ese sitio' || c, exists (select 1 from public.alerts where source_id = v.id
      and detail like '%si pasan ' || n || ' minutos sin ubicación pasa a roja%'));
    update public.shift_verifications set happened_at = now() - make_interval(mins => n) + interval '30 seconds' where id = v.id;
    perform private.shift_location_tick();
    r := pg_temp.t(r, 'U2 medio minuto antes no suena' || c, not exists (select 1 from public.alerts where site_id = x.s and title like 'Inicio de turno sin ubicación%'));
    update public.shift_verifications set happened_at = now() - make_interval(mins => n) where id = v.id;
    perform private.shift_location_tick();
    perform private.shift_location_tick();
    r := pg_temp.t(r, 'U3 al cumplirse, una sola roja con ese tiempo escrito' || c, pg_temp.alertas(x.s, 'Inicio de turno sin ubicación' || c) = 1
      and (select count(*) from public.alerts where site_id = x.s and title like 'Inicio de turno sin ubicación%') = 1
      and exists (select 1 from public.alerts where site_id = x.s and severity = 'red' and detail like '% en ' || n || ' minutos no mandó%')
      and (select location_state from public.shift_verifications where id = v.id) = 'timeout');
  end loop;
  -- Cambiar el tiempo mientras espera: vale el de ahora.
  x := pg_temp.sitio(co, sup, 20, true);
  insert into public.site_presence_timing (company_id, site_id, kind, orange_s, red_s, enabled) values (co, x.s, 'gps', 60, 3600, true);
  v := pg_temp.empieza(x.b, x.s, null, true);
  update public.shift_verifications set happened_at = now() - interval '15 minutes' where id = v.id;
  perform private.shift_location_tick();
  b := not exists (select 1 from public.alerts where site_id = x.s and title like 'Inicio de turno sin ubicación%');
  delete from public.site_presence_timing where site_id = x.s;
  perform private.shift_location_tick();
  r := pg_temp.t(r, 'U4 si el administrador baja el tiempo mientras espera, vale el nuevo', b and pg_temp.alertas(x.s, 'Inicio de turno sin ubicación (10 min)') = 1);
  -- Dentro del plazo largo, la primera ubicación sigue decidiendo.
  foreach b in array array[true, false] loop
    x := pg_temp.sitio(co, sup, 20, true);
    insert into public.site_presence_timing (company_id, site_id, kind, orange_s, red_s, enabled) values (co, x.s, 'gps', 60, 3600, true);
    v := pg_temp.empieza(x.b, x.s, null, true);
    update public.shift_verifications set happened_at = now() - interval '25 minutes' where id = v.id;
    perform private.shift_location_tick();
    insert into public.guard_beats (id, company_id, guard_id, site_id, happened_at, inside_site, distance_m)
    values (gen_random_uuid(), co, x.b, x.s, now() - interval '2 minutes', b, case when b then 10 else 5000 end);
    perform private.shift_location_tick();
    r := pg_temp.t(r, 'U5 a los 23 min manda su ubicación: ' || case when b then 'adentro, se confirma solo' else 'afuera, sale "fuera del perímetro"' end,
      (select location_state from public.shift_verifications where id = v.id) = case when b then 'confirmed' else 'outside' end
      and pg_temp.alertas(x.s, 'Inicio de turno fuera del perímetro') = case when b then 0 else 1 end
      and not exists (select 1 from public.alerts where site_id = x.s and title like 'Inicio de turno sin ubicación%'));
  end loop;

  -- ═══ 2. R18: escaneó sin internet, su llave venció y mientras tanto pasó otra cosa ═══
  update public.company_shift_rules set strict_start = false where company_id = co;
  foreach caso in array array['mandaron a otro', 'el otro ya llegó', 'un guarda recibió el puesto'] loop
    foreach c in array array['vencida', 'vacía'] loop
      update public.shift_events set happened_at = happened_at - interval '1 day' where event = 'cover_arrived';
      x := pg_temp.sitio(co, sup, 60, true);
      perform pg_temp.sin_gps(x.s);
      insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup2, x.s, co);
      k := pg_temp.qr(adm, x.s);
      t := pg_temp.turno(x.s, x.b);
      perform pg_temp.cubre(sup, t);
      update public.shift_events set happened_at = happened_at - interval '50 minutes' where shift_id = t and event = 'covered';
      delete from private.panic_tickets where guard_id = sup;
      if c = 'vencida' then
        insert into private.panic_tickets (token_hash, guard_id, company_id, issued_at)
        values (encode(extensions.digest('vieja' || t::text, 'sha256'), 'hex'), sup, co, now() - interval '31 days');
      end if;
      perform pg_temp.cubre(sup2, t);
      update public.shift_events set happened_at = happened_at - interval '10 minutes' where shift_id = t and event = 'covered' and covered_by = sup2;
      if caso = 'el otro ya llegó' then j := pg_temp.manda(sup2, t, pg_temp.llave(sup2), gen_random_uuid(), k); end if;
      if caso = 'un guarda recibió el puesto' then h := pg_temp.acta(x.b, x.porton, 'reception', now()); end if;
      e := gen_random_uuid();
      j := pg_temp.manda(sup, t, case when c = 'vencida' then 'vieja' || t::text else '' end, e, k);
      r := pg_temp.t(r, 'V1 ' || caso || ', llave ' || c || ': pide otra y todavía no decide nada', j ->> 'need_key' = 'true'
        and not exists (select 1 from private.site_entry_scans where id = e) and not (sup = any (pg_temp.cubren(t))));
      kk := pg_temp.pide_llave(sup);
      r := pg_temp.t(r, 'V2 ' || caso || ', llave ' || c || ': se la da', kk is not null);
      j := pg_temp.manda(sup, t, coalesce(kk, ''), e, k);
      if caso = 'mandaron a otro' then
        r := pg_temp.t(r, 'V3 ' || caso || ', llave ' || c || ': ya había llegado, sigue cubriendo y su silencio cuenta', j ->> 'ok' = 'true' and j -> 'late' is null
          and pg_temp.cubren(t) = array[sup] and (select by_phone from private.cover_presence where user_id = sup and site_id = x.s));
      else
        r := pg_temp.t(r, 'V3 ' || caso || ', llave ' || c || ': no cuenta, queda registrada y se le dice', j ->> 'late' = 'true' and not (sup = any (pg_temp.cubren(t)))
          and exists (select 1 from private.site_entry_scans where id = e and late is not null));
      end if;
      j2 := pg_temp.manda(sup, t, coalesce(kk, ''), e, k);
      r := pg_temp.t(r, 'V4 ' || caso || ', llave ' || c || ': repetir el envío no cambia nada', j2 ->> 'already' = 'true' and (select count(*) from private.site_entry_scans where id = e) = 1);
    end loop;
  end loop;
  -- Turno cancelado (Isaac, 22 dic): la llegada escaneada sin internet no cuenta, ni antes ni después de la cancelación, con llave o sin ella.
  -- Queda anotada con su hora y a la persona se le dice. No se le da otra llave por ese turno.
  foreach caso in array array['escaneó antes de la cancelación', 'escaneó después', 'mandaron a otro y luego cancelaron'] loop
    foreach c in array array['buena', 'vencida', 'vacía'] loop
      update public.shift_events set happened_at = happened_at - interval '1 day' where event = 'cover_arrived';
      x := pg_temp.sitio(co, sup, 60, true);
      perform pg_temp.sin_gps(x.s);
      insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup2, x.s, co);
      k := pg_temp.qr(adm, x.s);
      t := pg_temp.turno(x.s, x.b);
      perform pg_temp.cubre(sup, t);
      update public.shift_events set happened_at = happened_at - interval '50 minutes' where shift_id = t and event = 'covered';
      kk := case c when 'buena' then pg_temp.llave(sup) when 'vencida' then 'vieja' || t::text else '' end;
      if c <> 'buena' then delete from private.panic_tickets where guard_id = sup; end if;
      if caso = 'mandaron a otro y luego cancelaron' then
        perform pg_temp.cubre(sup2, t);
        update public.shift_events set happened_at = happened_at - interval '10 minutes' where shift_id = t and event = 'covered' and covered_by = sup2;
      end if;
      update public.shifts set cancelled = true where id = t;
      update private.shift_cancellations set cancelled_at = now() - case when caso = 'escaneó después' then interval '45 minutes' else interval '5 minutes' end where shift_id = t;
      e := gen_random_uuid();
      j := pg_temp.manda(sup, t, kk, e, k);
      r := pg_temp.t(r, 'X1 cancelado, ' || caso || ', llave ' || c || ': no cuenta y se le dice por qué', j ->> 'late' = 'true' and j -> 'need_key' is null
        and j ->> 'message' like '%el turno ya estaba cancelado%' and pg_temp.cubren(t) = '{}'
        and not exists (select 1 from public.shift_events where shift_id = t and event = 'cover_arrived'));
      r := pg_temp.t(r, 'X2 cancelado, ' || caso || ', llave ' || c || ': queda con su hora y la administración la ve en el turno',
        exists (select 1 from private.site_entry_scans where id = e and late = 'el turno ya estaba cancelado' and happened_at = now() - interval '40 minutes')
        and pg_temp.ve(adm, t) and pg_temp.ve(sup2, t));
      if c <> 'buena' then
        r := pg_temp.t(r, 'X3 cancelado, ' || caso || ', llave ' || c || ': por ese turno no se le da otra llave', not private.cover_arrival_due(sup, t));
      end if;
    end loop;
  end loop;
  -- A quién se le da: a quien dijo que cubría y no ha marcado su llegada. A nadie más.
  r := pg_temp.t(r, 'V5 a un supervisor que nunca dijo que cubría, no', pg_temp.pide_llave(sup3) is null);
  x := pg_temp.sitio(co, sup3, 60, true);
  perform pg_temp.sin_gps(x.s);
  k := pg_temp.qr(adm, x.s);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup2, x.s, co);
  t := pg_temp.turno(x.s, x.b);
  perform pg_temp.cubre(sup3, t);
  update public.shift_events set happened_at = happened_at - interval '50 minutes' where shift_id = t and event = 'covered';
  perform pg_temp.cubre(sup2, t);
  kk := pg_temp.pide_llave(sup3);
  r := pg_temp.t(r, 'V6 a quien reemplazaron antes de llegar, sí; y no le sirve para el pánico', kk is not null
    and pg_temp.rechaza(sup3, format('select public.trigger_panic_ticket(p_ticket => %L, p_id => gen_random_uuid(), p_site_id => %L, p_post_id => null, p_lat => 14.6, p_lng => -90.5, p_happened_at => now())', kk, x.s), '%'));
  -- Pasó más de un día del turno: ni otra llave ni un teléfono que pregunta para siempre.
  foreach b in array array[true, false] loop
    if not b then
      x := pg_temp.sitio(co, sup3, 60, true);
      perform pg_temp.sin_gps(x.s);
      k := pg_temp.qr(adm, x.s);
      t := pg_temp.turno(x.s, x.b);
      perform pg_temp.cubre(sup3, t);
    end if;
    update public.shifts set starts_at = now() - interval '40 hours', ends_at = now() - interval '25 hours' where id = t;
    delete from private.panic_tickets where guard_id = sup3;
    e := gen_random_uuid();
    j := pg_temp.manda(sup3, t, '', e, k);
    r := pg_temp.t(r, 'V7 más de un día después no pide llave: queda registrada y termina' || case when b then ' (reemplazada)' else ' (nadie la reemplazó)' end,
      j -> 'need_key' is null and j ->> 'late' = 'true' and pg_temp.pide_llave(sup3) is null
      and exists (select 1 from private.site_entry_scans where id = e and late is not null));
  end loop;
  x := pg_temp.sitio(co, sup3, 60, true);
  perform pg_temp.sin_gps(x.s);
  k := pg_temp.qr(adm, x.s);
  t := pg_temp.turno(x.s, x.b);
  perform pg_temp.cubre(sup3, t);
  j := pg_temp.manda(sup3, t, pg_temp.llave(sup3), gen_random_uuid(), k);
  b := sup3 = any (pg_temp.cubren(t));
  perform pg_temp.como(sup3);
  perform public.shift_cover_leave(t);
  execute 'reset role';
  r := pg_temp.t(r, 'V8 a quien llegó y ya se fue, no', b and pg_temp.pide_llave(sup3) is null);

  -- ═══ 3. R9: recibir, entregar y cambiar de puesto con la hora de la llegada ═══
  -- El turno de A terminó hace 5 h 20; entregó a tiempo, sin señal, y su aviso entra ahora.
  x := pg_temp.sitio(co, sup, 320, true);
  t := (select id from public.shifts where site_id = x.s and guard_id = x.a);
  h := pg_temp.acta(x.a, x.garita, 'delivery', now() - interval '320 minutes', '{"age_s":19200}');
  r := pg_temp.t(r, 'W1 entregó hace 5 h sin señal: el acta y el turno dicen la hora de verdad', h.happened_at = now() - interval '320 minutes' and h.offline
    and pg_temp.hecho(h, 'delivered') = h.happened_at and (private.shift_facts(t) ->> 'delivered_at')::timestamptz = h.happened_at);
  r := pg_temp.t(r, 'W2 y el puesto queda suelto', not exists (select 1 from private.post_guards(x.garita) g where g.guard_id = x.a));
  -- Recibió hace 4 h sin señal, sin haber tocado "Iniciar turno".
  x := pg_temp.sitio(co, sup, 240, true);
  t := pg_temp.turno(x.s, x.b);
  h := pg_temp.acta(x.b, x.porton, 'reception', now() - interval '238 minutes', '{"age_s":14280}');
  r := pg_temp.t(r, 'W3 recibió hace 4 h sin señal: llegó a esa hora, no tarde', h.happened_at = now() - interval '238 minutes'
    and pg_temp.hecho(h, 'arrival') = h.happened_at and (private.shift_facts(t) ->> 'late_min')::int = 0 and not pg_temp.por_revisar(h));
  -- El reloj estaba adelantado al tocar y lo corrigieron antes de enviar: manda el contador.
  x := pg_temp.sitio(co, sup, 60, true);
  h := pg_temp.acta(x.b, x.porton, 'reception', now() + interval '2 hours', '{"age_s":3600}');
  r := pg_temp.t(r, 'W4 con el reloj mal vale el contador del teléfono', h.happened_at = now() - interval '1 hour' and pg_temp.hecho(h, 'arrival') = h.happened_at and not pg_temp.por_revisar(h));
  x := pg_temp.sitio(co, sup, 300, true);
  h := pg_temp.acta(x.b, x.porton, 'reception', now() - interval '290 minutes', jsonb_build_object('sent', now(), 'good_at', now() - interval '6 hours'));
  r := pg_temp.t(r, 'W5 teléfono reiniciado, con la hora vista bien antes: vale', h.happened_at = now() - interval '290 minutes' and not pg_temp.por_revisar(h));
  -- APK anterior (sin contador): hasta 2 horas se cree; más, vale la hora en que entró y queda por revisar. Lo mismo que al iniciar turno.
  x := pg_temp.sitio(co, sup, 300, true);
  h := pg_temp.acta(x.b, x.porton, 'reception', now() - interval '90 minutes');
  r := pg_temp.t(r, 'W6 APK anterior, 90 min: se cree', h.happened_at = now() - interval '90 minutes' and h.offline and pg_temp.hecho(h, 'arrival') = h.happened_at and not pg_temp.por_revisar(h));
  x := pg_temp.sitio(co, sup, 300, true);
  h := pg_temp.acta(x.b, x.porton, 'reception', now() - interval '280 minutes');
  v := pg_temp.empieza(x.a, x.s, null, false, 14.6, gen_random_uuid(), now() - interval '280 minutes');
  r := pg_temp.t(r, 'W7 APK anterior, casi 5 h: la hora en que entró y "Hora por revisar", igual que el inicio', h.happened_at in (now(), h.created_at) and pg_temp.por_revisar(h) and abs(extract(epoch from v.happened_at - h.happened_at)) < 60);
  h2 := pg_temp.acta(x.b, x.porton, 'delivery', now() - interval '10 minutes', '{"age_s":600}');
  r := pg_temp.t(r, 'W8 nadie entrega antes de recibir', h2.happened_at >= h.happened_at and pg_temp.hecho(h2, 'delivered') >= pg_temp.hecho(h, 'arrival'));
  x := pg_temp.sitio(co, sup, 5, true);
  h := pg_temp.acta(x.b, x.porton, 'reception', now(), jsonb_build_object('sent', now(), 'age_s', 0));
  r := pg_temp.t(r, 'W9 con señal: la hora de ahora, sin marcas', h.happened_at in (now(), h.created_at) and not h.offline and not pg_temp.por_revisar(h));
  -- Cambiar de puesto: actas y bitácora con la misma hora.
  x := pg_temp.sitio(co, sup, 300, true);
  h := pg_temp.acta(x.a, x.garita, 'delivery', now() - interval '300 minutes', '{"age_s":18000}');
  h := pg_temp.acta(x.b, x.porton, 'reception', now() - interval '290 minutes', '{"age_s":17400}');
  perform pg_temp.sigue_en(x.b, x.garita, interval '200 minutes');  -- quien manda le pasó el turno a Garita
  perform pg_temp.como(x.b);
  execute format('select public.rotate_post(p_client_id => gen_random_uuid(), p_from_post => %L, p_from_items => ''[]'', p_to_post => %L, p_to_items => ''[]'', p_happened_at => %L%s)',
    x.porton, x.garita, now() - interval '200 minutes', case when pg_temp.sabe('rotate_post') then format(', p_clock => %L', '{"age_s":12000}') else '' end);
  execute 'reset role';
  r := pg_temp.t(r, 'W10 cambió de puesto hace 3 h 20 sin señal: entrega, recepción y bitácora a esa hora',
    (select count(*) from public.post_handovers where actor_id = x.b and rotation and happened_at = now() - interval '200 minutes') = 2
    and exists (select 1 from public.site_log where site_id = x.s and body like '%cambió de puesto%' and happened_at = now() - interval '200 minutes'));
  -- Puesto lleno: el que lo pierde lee la hora en que el otro recibió.
  x := pg_temp.sitio(co, sup, 300, false);
  h := pg_temp.acta(x.b, x.garita, 'reception', now() - interval '290 minutes', '{"age_s":17400}');
  r := pg_temp.t(r, 'W11 el aviso a quien perdió el puesto dice esa hora', exists (select 1 from public.site_log where site_id = x.s and body like '%quedó sin puesto sin haberlo entregado%'
    and position(' a las ' || private.hora(co, now() - interval '290 minutes') || '.' in body) > 0 and happened_at = now() - interval '290 minutes'));
  -- El puesto manda: el teléfono con el que recibió es el del turno, con señal o con un acta que entró tarde. Otro teléfono suyo no se lo queda.
  foreach v_min in array array[0, 45] loop
    x := pg_temp.sitio(co, sup, 60, true);
    k_a := gen_random_uuid();
    k_b := gen_random_uuid();
    perform pg_temp.como(x.b);
    perform public.record_handover(p_client_id => gen_random_uuid(), p_post_id => x.porton, p_kind => 'reception', p_items => '[]'::jsonb,
      p_happened_at => now() - make_interval(mins => v_min), p_phone_key => k_a);
    execute 'reset role';
    r := pg_temp.t(r, 'W14 recibir (hace ' || v_min || ' min) deja su teléfono como el del turno',
      exists (select 1 from private.guard_duty_phone where guard_id = x.b and phone_key = k_a));
    perform pg_temp.como(x.b);
    perform public.guard_beat(gen_random_uuid(), now(), 14.6, -90.5, 10, 80, false, '{}'::jsonb, false, k_b);
    execute 'reset role';
    r := pg_temp.t(r, 'W15 otro teléfono suyo (acta de hace ' || v_min || ' min) no se queda con el turno y sale la amarilla',
      exists (select 1 from private.guard_duty_phone where guard_id = x.b and phone_key = k_a)
      and (select count(*) from public.alerts where guard_id = x.b and title = 'Guarda en otro teléfono' and severity = 'yellow') = 1);
  end loop;
  -- El candado de teléfonos no se salta atrasando el reloj para parecer un registro sin señal.
  x := pg_temp.sitio(co, sup, 60, true);
  update public.companies set phones_required = true where id = co;
  r := pg_temp.t(r, 'W12 el candado de teléfonos no se salta atrasando el reloj', pg_temp.rechaza(x.b,
    format('select * from public.record_handover(p_client_id => gen_random_uuid(), p_post_id => %L, p_kind => ''reception'', p_items => ''[]'', p_happened_at => now() - interval ''50 minutes'', p_phone_key => gen_random_uuid()%s)',
      x.porton, case when pg_temp.sabe('record_handover') then format(', p_clock => %L', '{"age_s":0}') else '' end), '%teléfono no registrado%'));
  r := pg_temp.t(r, 'W13 la hora de un acta sale solo de private.note_hour', not exists (select 1 from pg_proc
    where proname in ('record_handover', 'rotate_post', 'submit_handover', 'submit_handover_do') and prosrc ~ 'device_time|entry_at'));

  raise exception E'\nINFORME:%', r;
end $$;
