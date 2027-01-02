-- Con qué hora queda lo que entra por la puerta: private.note_read (docs/disenos/la-puerta-del-cuaderno.md), casos C2 a C6, C29 y C32. Lo que decide
-- private.note_hour está en hora_del_toque.sql. Aquí el reloj no avanza y las horas se comparan exactas. Se deshace al final. Esperado: todo "ok".
\ir replica/con_telefono.sql
\ir dos_conexiones/comun/latido.sql
\ir dos_conexiones/comun/puerta.sql
\ir dos_conexiones/comun/turnos.sql
do $$
declare
  c latido.caso; h latido.caso; r text := ''; e text; j jsonb; k uuid; k2 uuid; k3 uuid; al uuid; pt uuid; cod text; n int; q text; ses text; d jsonb; v timestamptz; x record; antes int;
  h10 constant timestamptz := now() - interval '10 hours'; c10 constant jsonb := puerta.contador('10 hours');
begin
  -- ── C2: hace 10 horas, con contador ──
  c := latido.caso(); perform puerta.modulos(c.co); update public.sites set visitor_control = true where id = c.s; pt := gen_random_uuid(); cod := 'PUERTA' || upper(left(replace(pt::text, '-', ''), 12));
  insert into public.patrol_points (id, company_id, site_id, name, code) values (pt, c.co, c.s, 'Portón', cod);
  foreach ses in array array['puerta', 'directo'] loop
    k := gen_random_uuid(); k2 := gen_random_uuid(); k3 := gen_random_uuid();
    if ses = 'puerta' then
      perform puerta.manda(c.g, null, k, 'log', puerta.novedad(c, k), '10 hours', c10);
      perform puerta.manda(c.g, null, k2, 'entry', jsonb_build_object('p_id', k2, 'p_site_id', c.s, 'p_data', '{"kind":"pedestrian","person_name":"Visita"}'::jsonb), '10 hours', c10);
      perform puerta.manda(c.g, null, k3, 'patrol_scan', jsonb_build_object('p_id', k3, 'p_code', cod, 'p_lat', 14.6, 'p_lng', -90.5, 'p_accuracy_m', 10, 'p_is_mocked', false), '10 hours', c10);
    else
      perform puerta.como(c.g);
      perform public.add_log_entry(k, c.s, null, 'novedad', 'La puerta', h10); perform public.register_entry(k2, c.s, null, '{"kind":"pedestrian","person_name":"Visita"}', h10);
      perform public.patrol_scan(k3, cod, 14.6, -90.5, h10, null, 10, false); execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
    end if;
    r := puerta.t(r, 'C2 novedad, ingreso y punto de ronda de hace 10 h, ' || case ses when 'puerta' then 'por la puerta con contador: su hora, segura' else 'sin puerta, como el APK de hoy: su hora, sin comprobar' end,
      (select happened_at = h10 and offline from public.site_log where id = k) and (select entered_at = h10 from public.access_entries where id = k2) and (select scanned_at = h10 and time_review = (ses = 'directo') from public.patrol_scans where id = k3)
      and puerta.constancias(k) + puerta.constancias(k2) + puerta.constancias(k3) = case ses when 'puerta' then 0 else 3 end);
  end loop;

  -- ── C3: las tres respuestas que hoy no llevan hora ──
  foreach q in array array['puerta', 'dudosa', 'directo'] loop
    c := latido.caso(); d := case q when 'puerta' then puerta.contador('90 minutes') else jsonb_build_object('good_at', now() - interval '1 hour') end;
    foreach e in array array['alert_reply', 'fault_reply', 'consequence_answer'] loop
      insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, kind) values (c.co, c.s, c.g, 'presence', gen_random_uuid(), 'orange', 'Sin señales del guarda', 'Prueba', 'sin_senales') returning id into al;
      insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, outcome) values (c.co, al, c.s, c.g, 'closed', 'fault');
      insert into public.case_consequences (alert_id, company_id, site_id, guard_id, kind, note, state) values (al, c.co, c.s, c.g, 'verbal', 'Prueba', 'notified');
      k := gen_random_uuid(); j := case e when 'consequence_answer' then jsonb_build_object('p_id', k, 'p_alert_id', al, 'p_action', 'disagree', 'p_comment', 'No fue mi culpa') else jsonb_build_object('p_id', k, 'p_alert_id', al, 'p_body', 'Me quedé sin batería') end;
      if q = 'directo' then
        perform puerta.como(c.g);
        case e when 'alert_reply' then perform public.alert_reply(al, 'Me quedé sin batería', k); when 'fault_reply' then perform public.fault_reply(al, 'Me quedé sin batería', k); else perform public.case_consequence_answer(al, 'disagree', 'No fue mi culpa', k); end case;
        execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
      else perform puerta.manda(c.g, null, k, e, j, '90 minutes', d); end if;
      v := case q when 'directo' then now() else now() - interval '90 minutes' end;
      r := puerta.t(r, 'C3 ' || e || ', ' || case q when 'puerta' then 'por la puerta: el mensaje dice a qué hora se escribió' when 'dudosa' then 'sin comprobar: dice qué hora marcaba, y queda la constancia' else 'sin puerta: igual que hoy' end
          || ' (' || coalesce((select body from public.alert_messages where id = k), 'nada') || ')',
        (select created_at = now() and body like case q when 'puerta' then '%(escrito a las ' || private.hora(c.co, v) || ')' when 'dudosa' then '%(su teléfono marcaba las ' || private.hora(c.co, v) || ', sin comprobar)' else '%a' end
           from public.alert_messages where id = k) and puerta.constancias(k) = case q when 'dudosa' then 1 else 0 end);
      if e = 'alert_reply' then r := puerta.t(r, 'C3 ... y en la bitácora y en la alerta va esa hora', (select happened_at = v and offline = (q <> 'directo') from public.site_log where site_id = c.s and category = 'respuesta') and (select guard_reply_at = v from public.alerts where id = al));
      elsif e = 'consequence_answer' then r := puerta.t(r, 'C3 ... y la consecuencia, contestada a esa hora', (select answered_at = v from public.case_consequences where alert_id = al)); end if;
    end loop;
  end loop;
  r := puerta.t(r, 'C3 un mensaje de 600 letras no se corta para agregarle la hora', puerta.dice(format('select length(private.note_said(repeat(''a'', 600), %L, now() - interval ''1 hour'', now(), true, true))', c.co)) = '600');
  -- Primero sin puerta y después con ella: un mensaje y ninguna constancia de más.
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, kind) values (c.co, c.s, c.g, 'presence', gen_random_uuid(), 'orange', 'Sin señales', 'Prueba', 'sin_senales') returning id into al;
  k := gen_random_uuid(); perform puerta.como(c.g); perform public.alert_reply(al, 'Aquí estoy', k); execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
  j := puerta.manda(c.g, null, k, 'alert_reply', jsonb_build_object('p_id', k, 'p_alert_id', al, 'p_body', 'Aquí estoy'), '5 hours', puerta.contacto('4 hours'));
  r := puerta.t(r, 'C5 una respuesta que ya había entrado sin puerta: un mensaje y ninguna constancia', j ->> 'answer' = 'aplicada' and (select count(*) = 1 from public.alert_messages where alert_id = al and author_id = c.g) and puerta.constancias(k) = 0);

  -- ── C4: un cambio de puesto son tres escrituras ──
  foreach q in array array['segura', 'dudosa', 'directo'] loop
    c := latido.caso(); k := gen_random_uuid(); k2 := gen_random_uuid(); insert into public.site_posts (id, company_id, site_id, name) values (k2, c.co, c.s, 'Portón'); perform pg_temp.sigue_en(c.g, k2, '10 minutes');
    d := case q when 'segura' then puerta.contador('10 minutes') else jsonb_build_object('good_at', now() - interval '5 minutes') end;
    if q = 'directo' then perform puerta.como(c.g); perform public.rotate_post(k, c.po, '[]', k2, '[]', true, c.sh, null, null, now() - interval '10 minutes', d); execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
    else perform puerta.manda(c.g, null, k, 'rotate', jsonb_build_object('p_client_id', k, 'p_from_post', c.po, 'p_from_items', '[]'::jsonb, 'p_to_post', k2, 'p_to_items', '[]'::jsonb, 'p_orders_seen', true, 'p_shift_id', c.sh), '10 minutes', d); end if;
    e := (select string_agg(kind || ' ' || (ref_id in (select client_id from public.post_handovers where site_id = c.s) or ref_id in (select id from public.site_log where site_id = c.s)) || ' ' || (said_at = now() - interval '10 minutes') || ' ' || (clock = d), ', ' order by kind) from private.note_receipts where company_id = c.co);
    select count(distinct t.x) into n from (select happened_at x from public.post_handovers where site_id = c.s and client_id is not null union all select happened_at from public.site_log where site_id = c.s and body like '%cambió de puesto%') t;
    r := puerta.t(r, 'C4 cambio de puesto, ' || q || ': una sola hora y ' || case q when 'segura' then 'ninguna constancia' else 'las tres constancias, con sus referencias' end || ' (' || coalesce(e, '') || ')', n = 1
      and e is not distinct from case when q <> 'segura' then 'handover true true true, handover true true true, rotate true true true' end
      and puerta.dice(format('select count(*) from private.note_inbox where person_id = %L', c.g)) = case q when 'directo' then '0' else '1' end);
  end loop;

  -- ── C5: primero sin puerta y después con ella; y el segundo envío con otra hora ──
  c := latido.caso(); k := gen_random_uuid();
  perform puerta.como(c.g); perform public.add_log_entry(k, c.s, null, 'novedad', 'La puerta', h10); execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
  j := puerta.manda(c.g, null, k, 'log', puerta.novedad(c, k), '10 hours');
  r := puerta.t(r, 'C5 la misma, primero sin puerta y después con ella: un registro y una constancia', j ->> 'answer' = 'aplicada' and (select count(*) = 1 from public.site_log where id = k) and puerta.constancias(k) = 1);
  k := gen_random_uuid(); delete from public.post_handovers where actor_id = c.g; update public.guard_sites set active = false where guard_id = c.g; perform puerta.manda(c.g, null, k, 'log', puerta.novedad(c, k), '3 hours', puerta.contador('3 hours'));
  update public.guard_sites set active = true where guard_id = c.g; perform puerta.manda(c.g, null, k, 'log', puerta.novedad(c, k), '1 hour', puerta.contador('1 hour')); j := puerta.aplica(c.sup, k);
  r := puerta.t(r, 'C5 el segundo envío dice otra hora: vale la del primero', j ->> 'answer' = 'aplicada' and (select happened_at = now() - interval '3 hours' from public.site_log where id = k));

  -- ── C6: el piso de "Llegué" ──
  foreach n in array array[40, 10] loop  -- lo mandaron hace 20 minutos; el teléfono se reinició y su último contacto fue hace una hora
    c := latido.caso(); h := latido.va_en_camino(c); k := gen_random_uuid();
    j := puerta.manda(h.g, null, k, 'cover_arrive', jsonb_build_object('p_shift', c.sh, 'p_lat', 14.6, 'p_lng', -90.5, 'p_accuracy_m', 10, 'p_is_mocked', false, 'p_ticket', h.tk, 'p_entry', jsonb_build_object('id', k)), make_interval(mins => n), puerta.contacto('1 hour'));
    r := puerta.t(r, 'C6 "Llegué" ' || case n when 40 then 'antes de que lo mandaran: la de entrada' else 'después: la suya' end || ' (' || (j ->> 'answer') || ')',
      (select happened_at = case n when 40 then now() else now() - interval '10 minutes' end from public.shift_events where shift_id = c.sh and event = 'cover_arrived') and puerta.constancias(c.sh) = case n when 40 then 1 else 0 end);
    r := puerta.t(r, 'C6 ... y en lo recibido la hora dicha está comprobada: si hay duda lo dice la constancia', puerta.dice(format('select sure::text from private.note_inbox where id = %L', k)) = 'true');
  end loop;

  -- ── C29: qué sale como dudoso ──
  c := latido.caso(); k := gen_random_uuid(); k2 := gen_random_uuid();
  perform puerta.manda(c.g, null, k, 'log', puerta.novedad(c, k), '10 hours', c10); perform puerta.manda(c.g, null, k2, 'log', puerta.novedad(c, k2), '10 hours', puerta.contacto('9 hours'));
  perform puerta.como(c.sup); select count(*) into n from public.note_doubts(array[k, k2]) x2 where x2.ref_id = k2 and x2.said_at = h10; select count(*) into antes from public.note_doubts(array[k, k2]); execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
  r := puerta.t(r, 'C29 la de hora comprobada no sale como dudosa; la otra, sí', n = 1 and antes = 1);
  k := gen_random_uuid(); if to_regclass('private.note_inbox') is not null then
    execute 'insert into private.note_inbox (id, person_id, company_id, kind, said_at, clock, arrived_at, answer, first_failed_at, told_failing) values ($1, $2, $3, ''log'', $4, $5, now() - interval ''1 hour'', ''otra_vez'', now() - interval ''1 hour'', true)' using k, c.g, c.co, now() - interval '70 minutes', puerta.contador('10 minutes'); end if;
  perform puerta.como(c.g); perform public.report_rejected_op(k, c.s, 'log', 'Novedad', 'x', now() - interval '70 minutes', true); execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
  j := puerta.manda(c.g, null, k, 'log', puerta.novedad(c, k), '70 minutes', puerta.contador('70 minutes'));
  r := puerta.t(r, 'C29 "Se guardó a las…" dice la hora en que se guardó, y la novedad conserva la suya', (select review_note = 'Se guardó a las ' || private.hora(c.co, now()) || '. No se perdió.' from public.alerts where company_id = c.co and kind = 'registro_reintentando')
    and (select happened_at = now() - interval '70 minutes' from public.site_log where id = k) and puerta.constancias(k) = 0);

  -- ── C32: el segundo intento, una hora después del primero, con un reloj 3 horas atrasado: vale lo contado hasta el primero ──
  foreach q in array array['cover_arrive', 'cover_cant', 'cover_delay', 'patrol_scan', 'evidence'] loop
    c := latido.caso(); perform puerta.modulos(c.co); h := latido.va_en_camino(c); k := gen_random_uuid(); pt := gen_random_uuid(); cod := 'PUERTA' || upper(left(replace(pt::text, '-', ''), 12));
    update public.shift_events set happened_at = now() - interval '2 hours', cover_from = now() - interval '2 hours' where shift_id = c.sh and event = 'covered';
    insert into public.patrol_points (id, company_id, site_id, name, code) values (pt, c.co, c.s, 'Portón', cod);
    d := case q when 'cover_arrive' then jsonb_build_object('p_shift', c.sh, 'p_lat', 14.6, 'p_lng', -90.5, 'p_accuracy_m', 10, 'p_is_mocked', false, 'p_ticket', h.tk, 'p_entry', jsonb_build_object('id', k))
                when 'cover_cant' then jsonb_build_object('p_shift', c.sh, 'p_reason', 'averia', 'p_note', 'x') when 'cover_delay' then jsonb_build_object('p_id', k, 'p_shift', c.sh, 'p_eta', now() + interval '30 minutes', 'p_note', 'Tráfico')
                when 'patrol_scan' then jsonb_build_object('p_id', k, 'p_code', cod, 'p_lat', 14.6, 'p_lng', -90.5, 'p_accuracy_m', 10, 'p_is_mocked', false)
                else jsonb_build_object('p_id', k, 'p_kind', 'log', 'p_ref_id', k, 'p_site_id', c.s, 'p_lat', 14.6, 'p_lng', -90.5, 'p_accuracy_m', 10, 'p_is_mocked', false) end;
    if to_regclass('private.note_inbox') is not null then
      execute 'insert into private.note_inbox (id, person_id, company_id, kind, said_at, clock, arrived_at, answer, tries, first_failed_at) values ($1, $2, $3, $4, $5, $6, now() - interval ''1 hour'', ''otra_vez'', 1, now() - interval ''1 hour'')'
        using k, h.g, c.co, q, now() - interval '4 hours 5 minutes', puerta.contador('5 minutes'); end if;
    j := puerta.manda(h.g, null, k, q, d, '4 hours 5 minutes', puerta.contador('5 minutes'));
    v := case q when 'patrol_scan' then (select scanned_at from public.patrol_scans where id = k) when 'evidence' then (select happened_at from public.location_evidence where id = k)
           else (select max(s.happened_at) from public.shift_events s where s.shift_id = c.sh and s.created_at >= now() and s.event in ('cover_arrived', 'cover_ended')) end;
    if q = 'cover_delay' then  -- no anota su hora: la usa para el plazo. Con 65 minutos ya no alcanza; con los 5 del reenvío, sí.
      r := puerta.t(r, 'C32 cover_delay, segundo intento: el plazo se cuenta desde la hora del primero (' || (j ->> 'answer') || ' ' || coalesce(j ->> 'reason', '') || ')', j ->> 'reason' like 'La hora de llegada debe ser dentro de los próximos%');
      continue;
    end if;
    r := puerta.t(r, 'C32 ' || q || ', segundo intento: la hora contada hasta el primero (' || (j ->> 'answer') || ' ' || coalesce(j ->> 'reason', '') || ', hace ' || coalesce(round(extract(epoch from now() - v) / 60)::text, 'nada') || ' min)', j ->> 'answer' = 'aplicada' and v = now() - interval '65 minutes');
  end loop;
  -- En el primero, el momento de cada función: con un toque sin hora dicha no hay puerta, y aquí se mira el "ahora" que usan.
  r := puerta.t(r, 'C32 "No puedo llegar" y "Voy tarde" siguen con clock_timestamp()', (select bool_and(prosrc like '%v_now constant timestamptz := clock_timestamp()%' and prosrc like '%private.note_read(p_happened_at, p_clock, null, v_now)%') from pg_proc where proname in ('cover_cant_arrive', 'cover_delay')));
  c := latido.caso(); h := latido.va_en_camino(c); k := gen_random_uuid();
  j := puerta.manda(h.g, null, k, 'cover_cant', jsonb_build_object('p_shift', c.sh, 'p_reason', 'averia'), '-1 minutes');
  select max(s.happened_at) into v from public.shift_events s where s.shift_id = c.sh and s.event = 'cover_ended';
  r := puerta.t(r, 'C32 ... y en el primer intento queda con el reloj corrido, no con el inicio de la llamada (' || (j ->> 'answer') || ')', v > now());

  raise exception E'\nINFORME la hora por la puerta:%', r;
end $$;
