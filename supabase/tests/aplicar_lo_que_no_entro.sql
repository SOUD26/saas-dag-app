-- El botón "Aplicar" (docs/disenos/aplicar-lo-que-no-entro.md, regla base 33): casos C1 a C10, C19 a C25, C35, C37 a C39 y C43.
-- Todo pasa en una transacción y se deshace al final. Esperado: todo "ok".
\ir replica/con_telefono.sql
\ir dos_conexiones/comun/latido.sql
\ir dos_conexiones/comun/puerta.sql
-- Beto trabajó sin señal en un sitio donde nadie le cargó el turno.
create function pg_temp.sin_turno() returns latido.caso language plpgsql as $f$
declare c latido.caso := latido.caso();
begin
  delete from public.post_handovers where site_id = c.s; delete from public.shifts where id = c.sh;
  update public.profiles set full_name = 'Beto Paz' where id = c.g;
  return c;
end $f$;
create function pg_temp.carga(c latido.caso, p_desde interval, p_hasta interval, p_g uuid default null) returns uuid language plpgsql as $f$
declare v uuid := gen_random_uuid();
begin
  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at) values (v, c.co, c.s, c.po, coalesce(p_g, c.g), now() - p_desde, now() - p_hasta);
  return v;
end $f$;
create function pg_temp.fila(p_id uuid) returns jsonb language plpgsql as $f$
declare j jsonb;
begin execute 'select to_jsonb(n) from private.note_inbox n where n.id = $1' into j using p_id; return j;
exception when undefined_table then return null; end $f$;
create function pg_temp.manda(c latido.caso, p_id uuid, p_kind text, d jsonb, p_hace interval) returns text language sql as $f$
  select puerta.manda(c.g, null, p_id, p_kind, d, p_hace, puerta.contador(p_hace)) ->> 'answer' $f$;
-- Otra persona recibe el puesto con señal, por su función de siempre.
create function pg_temp.recibe(c latido.caso, p_u uuid, p_sh uuid, p_hace interval) returns void language plpgsql as $f$
declare v_clock jsonb := puerta.contador(p_hace);
begin
  perform puerta.como(p_u); perform public.record_handover(gen_random_uuid(), c.po, 'reception', '[]', null, null, p_sh, true, null, null, now() - p_hace, null, v_clock);
  execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
end $f$;
do $$
declare
  c latido.caso; h latido.caso; r text := ''; e text; j jsonb; j2 jsonb; f jsonb; k uuid[]; adm uuid; ana uuid; sh uuid; al uuid; al2 uuid; n int; m int; i int; dev uuid; gk uuid; gs uuid; ph text; v timestamptz;
begin
  -- ── C1 ──
  c := pg_temp.sin_turno(); adm := puerta.persona(c.co, 'company_admin', 'Josselyn'); select array_agg(gen_random_uuid()) into k from generate_series(1, 5);
  select count(*) into n from public.alerts where company_id = c.co;
  e := concat_ws(' ', pg_temp.manda(c, k[1], 'verification', puerta.inicio(c, k[1]), '10 hours'), pg_temp.manda(c, k[2], 'handover', puerta.acta(c, k[2], 'reception'), '9 hours 55 minutes'),
    pg_temp.manda(c, k[3], 'log', puerta.novedad(c, k[3]) || jsonb_build_object('p_site_id', c.s), '8 hours'));
  r := puerta.t(r, 'C1 inicio y recepción sin turno, tarde: quedan por revisar (' || e || ')', e like 'por_revisar por_revisar%');
  r := puerta.t(r, 'C1 ... completos, con su sitio, su teléfono y la marca', (pg_temp.fila(k[1]) -> 'body') = puerta.inicio(c, k[1]) and pg_temp.fila(k[1]) ->> 'site_id' = c.s::text
    and pg_temp.fila(k[1]) ->> 'phone_key' = c.k::text and pg_temp.fila(k[1]) ->> 'unassigned' = 'true' and pg_temp.fila(k[2]) ->> 'unassigned' = 'true');
  r := puerta.t(r, 'C1 ... no se mueve ningún puesto, ni suena nada', not exists (select 1 from public.post_handovers where site_id = c.s) and not exists (select 1 from public.shift_verifications where site_id = c.s)
    and (select count(*) = n from public.alerts where company_id = c.co));

  -- ── C4: sin corregir la causa ──
  j := puerta.aplica(c.sup, k[1]);
  r := puerta.t(r, 'C4 sin cargarle el turno no entra, dice qué hacer y no deja nada a medias (' || coalesce(j ->> 'message', j ->> 'answer') || ')', j ->> 'answer' = 'por_revisar' and j ->> 'message' = 'No tiene turnos asignados en Casa. Pídale a la administración que le cargue el turno de esa hora.'
    and pg_temp.fila(k[1]) ->> 'answer' = 'por_revisar' and pg_temp.fila(k[1]) ->> 'resolved_by' is null and not exists (select 1 from public.shift_verifications where site_id = c.s)
    and not exists (select 1 from private.note_receipts where person_id = c.g));

  -- ── C2 y C3 ──
  sh := pg_temp.carga(c, '10 hours', '1 hour');
  e := pg_temp.manda(c, k[1], 'verification', puerta.inicio(c, k[1]), '10 hours');
  r := puerta.t(r, 'C2 ya con el turno cargado no entra solo, tampoco si el teléfono lo repite (' || e || ')', e = 'por_revisar' and not exists (select 1 from public.shift_verifications where site_id = c.s));
  j := puerta.aplica(c.sup, k[1]); f := pg_temp.fila(k[1]);
  r := puerta.t(r, 'C3 al aplicar entra a nombre de Beto, con su hora y en su turno (' || (j ->> 'answer') || ')', j ->> 'answer' = 'aplicada'
    and exists (select 1 from public.shift_verifications x where x.client_id = k[1] and x.guard_id = c.g and x.shift_id = sh and x.happened_at = now() - interval '10 hours'));
  r := puerta.t(r, 'C3 ... y queda quién lo tocó, con qué papel y cuándo, también en la bitácora', f ->> 'answer' = 'aplicada' and f ->> 'resolved_by' = c.sup::text and f ->> 'resolved_role' = 'supervisor' and f ->> 'resolved_at' is not null
    and f ->> 'unassigned' = 'true' and exists (select 1 from public.audit_log where company_id = c.co and actor = c.sup and action = 'note_applied' and target_user = c.g));
  j := puerta.aplica(adm, k[1]);
  r := puerta.t(r, 'C3 ... y a quien llega después le dice quién fue (' || coalesce(j ->> 'message', '') || ')', j ->> 'answer' = 'ya' and j ->> 'message' like 'Sahir ya lo aplicó a las %' and (select count(*) = 1 from public.shift_verifications where site_id = c.s));

  -- ── C7: la jornada entera, en su orden ──
  c := pg_temp.sin_turno(); select array_agg(gen_random_uuid()) into k from generate_series(1, 5); update public.guard_sites set active = false where guard_id = c.g;
  e := concat_ws(' ', pg_temp.manda(c, k[1], 'verification', puerta.inicio(c, k[1]), '10 hours'), pg_temp.manda(c, k[2], 'handover', puerta.acta(c, k[2], 'reception'), '9 hours 55 minutes'),
    pg_temp.manda(c, k[3], 'log', puerta.novedad(c, k[3]), '8 hours'), pg_temp.manda(c, k[4], 'log', puerta.novedad(c, k[4]), '7 hours'), pg_temp.manda(c, k[5], 'handover', puerta.acta(c, k[5], 'delivery'), '1 hour'));
  update public.guard_sites set active = true where guard_id = c.g; sh := pg_temp.carga(c, '10 hours', '50 minutes');
  j := puerta.aplica(c.sup, k[5]);
  r := puerta.t(r, 'C7 las cinco quedan por revisar, y la entrega no entra antes que la recepción (' || e || ')', e = 'por_revisar por_revisar por_revisar por_revisar por_revisar' and j ->> 'answer' = 'por_revisar');
  e := ''; for i in 1..5 loop e := e || (puerta.aplica(c.sup, k[i]) ->> 'answer') || ' '; end loop;
  r := puerta.t(r, 'C7 en su orden entran las cinco y el puesto queda libre (' || e || ')', e = 'aplicada aplicada aplicada aplicada aplicada ' and not exists (select 1 from public.post_stays where post_id = c.po and ended_at is null)
    and (select array_agg(happened_at order by happened_at) from public.site_log where id in (k[3], k[4])) = array[now() - interval '8 hours', now() - interval '7 hours']
    and (select count(*) = 2 from public.post_handovers where post_id = c.po and actor_id = c.g));

  -- ── C5: tres días después, la misma hora ──
  c := pg_temp.sin_turno(); k[1] := gen_random_uuid(); perform pg_temp.manda(c, k[1], 'verification', puerta.inicio(c, k[1]), '10 hours'); v := (pg_temp.fila(k[1]) ->> 'at')::timestamptz;
  begin execute 'update private.note_inbox set arrived_at = arrived_at - interval ''3 days'', said_at = said_at - interval ''3 days'', at = at - interval ''3 days'' where id = $1' using k[1]; exception when others then null; end;
  sh := pg_temp.carga(c, '3 days 10 hours', '2 days 23 hours'); j := puerta.aplica(c.sup, k[1]);
  r := puerta.t(r, 'C5 aplicada tres días después: la hora del toque (' || (j ->> 'answer') || ')', v = now() - interval '10 hours' and exists (select 1 from public.shift_verifications where client_id = k[1] and shift_id = sh and happened_at = now() - interval '3 days 10 hours'));

  -- ── C6: hora sin comprobar, y cuando se aplica ya está Juan ──
  c := pg_temp.sin_turno(); ana := puerta.otro_guarda(c); select array_agg(gen_random_uuid()) into k from generate_series(1, 2);
  f := jsonb_build_object('sent', now(), 'good_at', now() - interval '2 minutes');
  perform puerta.manda(c.g, null, k[1], 'verification', puerta.inicio(c, k[1]), '15 minutes', f); perform puerta.manda(c.g, null, k[2], 'handover', puerta.acta(c, k[2], 'reception'), '14 minutes', f);
  r := puerta.t(r, 'C6 la hora no se pudo comprobar: por revisar, y la lista lo dice', pg_temp.fila(k[1]) ->> 'answer' = 'por_revisar' and puerta.lista(c.sup) -> k[1]::text ->> 'sure' = 'false' and pg_temp.fila(k[2]) ->> 'answer' = 'por_revisar');
  begin execute 'update private.note_inbox set arrived_at = arrived_at - interval ''3 hours'', said_at = said_at - interval ''3 hours'', at = at - interval ''3 hours'',
    clock = jsonb_build_object(''sent'', now() - interval ''3 hours'', ''good_at'', now() - interval ''3 hours 2 minutes'') where id = any ($1)' using k; exception when others then null; end;
  perform pg_temp.carga(c, '4 hours', '1 hour'); sh := pg_temp.carga(c, '1 hour', '-6 hours', ana); perform pg_temp.recibe(c, ana, sh, '55 minutes'); j := puerta.aplica(c.sup, k[1]);
  r := puerta.t(r, 'C6 entra y queda la constancia de su hora (' || coalesce(j ->> 'message', j ->> 'answer') || ')', j ->> 'answer' = 'aplicada' and puerta.constancias(k[1]) = 1);
  j := puerta.aplica(c.sup, k[2]);
  r := puerta.t(r, 'C6 y no saca a Juan, que ya está en el puesto (' || coalesce(j ->> 'message', j ->> 'answer') || ')', j ->> 'answer' = 'aplicada' and (select array_agg(guard_id) = array[ana] from public.post_stays where post_id = c.po and ended_at is null));

  -- ── C8: Ana tenía Garita ──
  c := pg_temp.sin_turno(); ana := puerta.otro_guarda(c, 'Ana'); sh := pg_temp.carga(c, '1 hour', '-6 hours', ana); k[1] := gen_random_uuid();
  perform pg_temp.recibe(c, ana, sh, '55 minutes');
  al := pg_temp.carga(c, '-6 hours', '-10 hours');
  e := pg_temp.manda(c, k[1], 'handover', puerta.acta(c, k[1], 'reception'), '30 minutes'); j := puerta.aplica(c.sup, k[1]);
  r := puerta.t(r, 'C8 no entra, dice quién tenía el puesto, y Ana no pierde nada (' || coalesce(j ->> 'message', j ->> 'answer') || ')', e = 'por_revisar' and j ->> 'answer' = 'por_revisar' and j ->> 'message' like 'Ana tiene Garita%. Avise a la administración.' and j ->> 'message' not like '%Usted%'
    and (select guard_id = ana from public.post_stays where post_id = c.po and ended_at is null) and pg_temp.fila(k[1]) ->> 'unassigned' = 'false');

  -- ── C9 y C10: en el momento ──
  c := pg_temp.sin_turno(); select array_agg(gen_random_uuid()) into k from generate_series(1, 5);
  j := puerta.manda(c.g, null, k[1], 'handover', puerta.acta(c, k[1], 'reception'), '3 seconds', puerta.contador('3 seconds'));
  e := concat_ws(' ', j ->> 'answer', pg_temp.manda(c, k[2], 'handover', puerta.acta(c, k[2], 'reception'), '5 minutes'), pg_temp.manda(c, k[3], 'handover', puerta.acta(c, k[3], 'reception'), '5 minutes 1 second'));
  r := puerta.t(r, 'C9 recibir en el momento, rechazado: se le contesta y no llega a la lista; a los 5 minutos y un segundo, sí (' || e || ': ' || coalesce(j ->> 'reason', '') || ')', e = 'no_aplicada no_aplicada por_revisar' and length(j ->> 'reason') > 10
    and puerta.lista(c.sup) ? k[3]::text and not puerta.lista(c.sup) ?| array[k[1]::text, k[2]::text]);
  update public.guard_sites set active = false where guard_id = c.g; e := pg_temp.manda(c, k[4], 'log', puerta.novedad(c, k[4]), '3 seconds'); update public.guard_sites set active = true where guard_id = c.g;
  r := puerta.t(r, 'C10 una novedad rechazada en el momento sí queda en la lista (' || e || ')', e = 'por_revisar' and puerta.lista(c.sup) ? k[4]::text);

  -- ── C19: dejarla sin aplicar no borra nada ──
  j := puerta.lista(c.sup) -> k[4]::text; adm := puerta.persona(c.co, 'company_admin', 'Josselyn'); perform puerta.deja(adm, k[4], 'Lo anotó en otro sitio'); f := pg_temp.fila(k[4]);
  r := puerta.t(r, 'C19 sale de por revisar y queda completa en Resueltos, con quién y por qué', not puerta.lista(adm) ? k[4]::text and puerta.lista(adm, null, true) -> k[4]::text ->> 'resolved_why' = 'Lo anotó en otro sitio'
    and puerta.lista(adm, null, true) -> k[4]::text ->> 'resolved_by' = 'Josselyn' and f ->> 'body' is not null and not exists (select 1 from public.site_log where id = k[4]));
  j := puerta.aplica(adm, k[4]);
  r := puerta.t(r, 'C19 y después se puede aplicar (' || (j ->> 'answer') || ')', j ->> 'answer' = 'aplicada' and exists (select 1 from public.site_log where id = k[4] and author_id = c.g));

  -- ── C20: su cuenta está desactivada ──
  c := pg_temp.sin_turno(); adm := puerta.persona(c.co, 'company_admin', 'Josselyn'); k[1] := gen_random_uuid(); perform pg_temp.manda(c, k[1], 'verification', puerta.inicio(c, k[1]), '10 hours'); perform pg_temp.carga(c, '10 hours', '1 hour');
  update public.profiles set active = false where id = c.g; j := puerta.aplica(adm, k[1]); j2 := puerta.aplica(c.sup, k[1]);
  r := puerta.t(r, 'C20 cuenta desactivada: no entra, lo dice y no se pierde (' || coalesce(j ->> 'message', '') || ' / ' || coalesce(j2 ->> 'message', '') || ')', j ->> 'message' = 'Su cuenta está desactivada. Actívelo para aplicar, o déjelo sin aplicar.'
    and j2 ->> 'message' like '%Avise a la administración.' and pg_temp.fila(k[1]) -> 'body' = puerta.inicio(c, k[1]));

  -- ── C21: la garita ──
  c := latido.caso(); dev := gen_random_uuid(); gk := gen_random_uuid(); gs := gen_random_uuid(); k[1] := gen_random_uuid(); update public.sites set visitor_control = false where id = c.s;
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (dev, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', dev || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.devices (id, company_id, site_id, label, kind, auth_user_id) values (dev, c.co, c.s, 'Garita principal', 'gate', dev);
  insert into public.gatekeepers (id, company_id, site_id, full_name, pin_hash) values (gk, c.co, c.s, 'Portero', 'x'); insert into public.gate_sessions (id, company_id, site_id, device_id, gatekeeper_id) values (gs, c.co, c.s, dev, gk);
  j := puerta.manda(dev, null, k[1], 'gate_entry', jsonb_build_object('p_id', k[1], 'p_session_id', gs, 'p_data', '{"kind":"pedestrian","person_name":"Visita"}'::jsonb), '1 hour', puerta.contador('1 hour'));
  perform puerta.modulos(c.co); update public.sites set visitor_control = true where id = c.s; f := puerta.lista(c.sup) -> k[1]::text; j2 := puerta.aplica(c.sup, k[1]);
  r := puerta.t(r, 'C21 un ingreso de la garita se aplica a nombre de la garita (' || (j ->> 'answer') || ', ' || (j2 ->> 'answer') || ')', j ->> 'answer' = 'por_revisar' and f ->> 'person' = 'Garita principal' and f ->> 'site_id' = c.s::text and j2 ->> 'answer' = 'aplicada'
    and exists (select 1 from public.access_entries where id = k[1] and entry_device_id = dev and entered_at = now() - interval '1 hour'));

  -- ── C22: una foto ──
  c := pg_temp.sin_turno(); k[1] := gen_random_uuid(); k[2] := gen_random_uuid(); update public.guard_sites set active = false where guard_id = c.g;
  perform pg_temp.manda(c, k[1], 'log', puerta.novedad(c, k[1]) || '{"p_category":"incidente"}', '20 minutes'); ph := c.co || '/' || c.s || '/' || k[1] || '.jpg'; insert into storage.objects (bucket_id, name) values ('incident_photos', ph);
  e := pg_temp.manda(c, k[2], 'log_photo', jsonb_build_object('p_log_id', k[1], 'path', ph), '20 minutes'); update public.guard_sites set active = true where guard_id = c.g;
  j := puerta.aplica(c.sup, k[2]); f := puerta.lista(c.sup) -> k[2]::text;
  r := puerta.t(r, 'C22 una foto sin su registro no entra y lo dice (' || e || ': ' || coalesce(j ->> 'message', '') || ')', e = 'por_revisar' and j ->> 'answer' = 'por_revisar' and length(j ->> 'message') > 10 and f ->> 'has_photo' = 'true');
  e := (puerta.aplica(c.sup, k[1]) ->> 'answer') || ' ' || (puerta.aplica(c.sup, k[2]) ->> 'answer');
  r := puerta.t(r, 'C22 con su registro adentro, queda en él (' || e || ')', e = 'aplicada aplicada' and (select photo_path = ph from public.site_log where id = k[1]));

  -- ── C23: el aviso "No se guardó" ──
  c := latido.caso(); select array_agg(gen_random_uuid()) into k from generate_series(1, 2);
  for i in 1..2 loop j := puerta.manda(c.g, null, k[i], 'log', puerta.novedad(c, k[i]) || jsonb_build_object('p_category', 'no existe'), '20 minutes', puerta.contador('20 minutes')); end loop;
  select count(*) into n from public.alerts where company_id = c.co and kind = 'registro_no_guardado' and private.relief_case_open(alerts);
  r := puerta.t(r, 'C23 rechazada con 22023 o 23514: por revisar, y suena su aviso como hoy (' || (j ->> 'answer') || ', ' || n || ' avisos)', j ->> 'answer' = 'por_revisar' and n = 2);
  begin execute 'update private.note_inbox set body = body || ''{"p_category":"novedad"}'' where id = $1' using k[1]; exception when others then null; end;
  j := puerta.aplica(c.sup, k[1]);
  r := puerta.t(r, 'C23 al aplicar se cierra solo su aviso, con quién lo aplicó; el otro no se toca (' || (j ->> 'answer') || ')', j ->> 'answer' = 'aplicada'
    and exists (select 1 from public.alerts where source = 'other' and source_id = k[1] and case_state = 'closed' and closed_by = c.sup and case_note like 'Ya está guardado: lo aplicó Sahir%')
    and exists (select 1 from public.alerts a where a.source = 'other' and a.source_id = k[2] and private.relief_case_open(a)));

  -- ── C24: una llegada a cubrir por revisar ──
  c := latido.caso(); h := latido.va_en_camino(c); adm := puerta.persona(c.co, 'company_admin', 'Josselyn'); ana := puerta.otro_guarda(c); k[1] := gen_random_uuid();
  j := puerta.manda(ana, null, k[1], 'cover_arrive', jsonb_build_object('p_shift', c.sh, 'p_lat', 14.6, 'p_lng', -90.5, 'p_ticket', h.tk), '50 hours', puerta.contador('50 hours'), h.g);
  j2 := puerta.aplica(c.sup, k[1]); f := puerta.lista(adm) -> k[1]::text;
  r := puerta.t(r, 'C24 nadie la puede aplicar y dice por qué (' || (j ->> 'answer') || ': ' || coalesce(j2 ->> 'message', '') || ' / ' || coalesce(f ->> 'fix', '') || ')', j ->> 'answer' = 'por_revisar' and j2 ->> 'answer' = 'por_revisar' and j2 ->> 'message' like '%La revisa la administración.'
    and f ->> 'can_apply' = 'false' and f ->> 'can_leave' = 'true' and f ->> 'fix' like '%Llame a Eva y déjela sin aplicar%' and pg_temp.fila(k[1])::text not like '%' || h.tk || '%');
  j := puerta.deja(adm, k[1], 'Dice que sí llegó');
  r := puerta.t(r, 'C24 administración la deja sin aplicar, y no mueve el puesto ni la cobertura', j ->> 'answer' = 'sin_aplicar' and not exists (select 1 from public.shift_events where shift_id = c.sh and event = 'cover_arrived'));

  j := puerta.aplica(c.sup, k[1]);
  r := puerta.t(r, 'C24 ya dejada, tampoco dice que administración sí podría aplicarla (' || coalesce(j ->> 'message', j ->> 'answer') || ')', j ->> 'answer' = 'por_revisar' and j ->> 'message' like '%Esta llegada ya no se puede aplicar.%' and j ->> 'message' not like '%solo ella%');

  -- ── C25: 91 días ──
  c := pg_temp.sin_turno(); adm := puerta.persona(c.co, 'company_admin', 'Josselyn'); select array_agg(gen_random_uuid()) into k from generate_series(1, 4); update public.guard_sites set active = false where guard_id = c.g;
  for i in 1..3 loop perform pg_temp.manda(c, k[i], 'log', puerta.novedad(c, k[i]), '20 minutes'); end loop; update public.guard_sites set active = true where guard_id = c.g;
  perform pg_temp.manda(c, k[4], 'log', puerta.novedad(c, k[4]), '20 minutes'); perform puerta.aplica(c.sup, k[2]); perform puerta.deja(adm, k[3], 'No corresponde');
  begin execute 'update private.note_inbox set arrived_at = arrived_at - interval ''91 days'' where person_id = $1' using c.g; perform private.note_cleanup(); exception when others then null; end;
  r := puerta.t(r, 'C25 a los 91 días siguen completas la pendiente y la dejada sin aplicar; de la aplicada a mano queda quién, qué y cuándo; la que entró sola se borra',
    pg_temp.fila(k[1]) -> 'body' <> 'null' and pg_temp.fila(k[3]) -> 'body' <> 'null' and pg_temp.fila(k[2]) -> 'body' = 'null' and pg_temp.fila(k[2]) ->> 'resolved_by' = c.sup::text and pg_temp.fila(k[2]) ->> 'kind' = 'log' and pg_temp.fila(k[4]) is null);

  -- ── C43: recibió "otra vez" y entró sola horas después ──
  c := pg_temp.sin_turno(); k[1] := gen_random_uuid();
  create function pg_temp.cruce() returns trigger language plpgsql as $f$ begin raise exception 'cruce' using errcode = '40P01'; end $f$;
  create trigger cruce before insert on public.site_log for each row execute function pg_temp.cruce();
  e := puerta.manda(c.g, null, k[1], 'log', puerta.novedad(c, k[1]), '20 minutes') ->> 'answer'; drop trigger cruce on public.site_log;
  begin execute 'update private.note_inbox set arrived_at = arrived_at - interval ''3 hours'' where id = $1 returning arrived_at' into v using k[1]; exception when others then v := null; end;
  e := concat_ws(' ', e, puerta.manda(c.g, null, k[1], 'log', puerta.novedad(c, k[1]), '20 minutes') ->> 'answer');
  r := puerta.t(r, 'C43 su constancia dice cuándo llegó la primera vez, no cuándo se guardó (' || e || ')', e = 'otra_vez aplicada' and (select bool_and(x.arrived_at = v) and count(*) = 1 from private.note_receipts x where x.ref_id = k[1]));

  -- ── C35: no hay lugar, o la base corta la llamada ──
  c := pg_temp.sin_turno(); k[1] := gen_random_uuid(); update public.guard_sites set active = false where guard_id = c.g; perform pg_temp.manda(c, k[1], 'log', puerta.novedad(c, k[1]), '20 minutes'); update public.guard_sites set active = true where guard_id = c.g;
  f := pg_temp.fila(k[1]);
  create function pg_temp.corta() returns trigger language plpgsql as $f$ begin raise exception 'cortada' using errcode = '57014'; end $f$;
  create trigger corta before insert on public.site_log for each row execute function pg_temp.corta();
  j := puerta.aplica(c.sup, k[1]); drop trigger corta on public.site_log;
  r := puerta.t(r, 'C35 la base corta la llamada: falla entera y el renglón queda igual (' || coalesce(j ->> 'code', j ->> 'answer') || ')', j ->> 'code' = '57014' and pg_temp.fila(k[1]) = f);
  create function pg_temp.sin_lugar() returns boolean language sql as 'select false';
  if to_regprocedure('private.note_turn(uuid)') is not null then alter function private.note_turn(uuid) rename to note_turn_de_verdad; create function private.note_turn(p_company uuid) returns boolean language sql as 'select false'; end if;
  j := puerta.aplica(c.sup, k[1]);
  drop function if exists private.note_turn(uuid); if to_regprocedure('private.note_turn_de_verdad(uuid)') is not null then alter function private.note_turn_de_verdad(uuid) rename to note_turn; end if;
  j2 := puerta.aplica(c.sup, k[1]);
  r := puerta.t(r, 'C35 sin lugar: dice que espere, y al repetir entra una sola vez (' || (j ->> 'answer') || ', ' || (j2 ->> 'answer') || ')', j ->> 'answer' = 'otra_vez' and (j ->> 'wait_s')::int > 0 and j2 ->> 'answer' = 'aplicada' and (select count(*) = 1 from public.site_log where id = k[1]));

  -- ── C37: "no ha iniciado su turno" sigue abierta ──
  c := pg_temp.sin_turno(); ana := puerta.otro_guarda(c, 'Ana'); k[1] := gen_random_uuid(); perform pg_temp.manda(c, k[1], 'verification', puerta.inicio(c, k[1]), '45 minutes'); sh := pg_temp.carga(c, '50 minutes', '-5 hours');
  perform private.start_tick(); select id into al from public.alerts where source = 'late_start' and source_id = private.late_key(sh, 'late');
  select id into al2 from public.alerts where source = 'late_start' and source_id = private.late_key(sh, '30'); j := puerta.aplica(c.sup, k[1]);
  r := puerta.t(r, 'C37 con el puesto todavía vacío, la roja sigue y dice que inició (' || (j ->> 'answer') || ')', j ->> 'answer' = 'aplicada' and al is not null and (select resolved_at is null from public.alerts where id = coalesce(al2, al))
    and exists (select 1 from public.alert_messages where alert_id = coalesce(al2, al) and body like 'El guarda inició turno a las %Su puesto sigue sin nadie%'));
  r := puerta.t(r, 'C37 y la que solo decía que no inició se cierra, como si hubiera entrado tarde solo', al2 is null or (select resolved_at is not null from public.alerts where id = al));

  -- ── C38: el caso ya estaba cerrado, con falta ──
  c := pg_temp.sin_turno(); adm := puerta.persona(c.co, 'company_admin', 'Josselyn'); k[1] := gen_random_uuid(); perform pg_temp.manda(c, k[1], 'verification', puerta.inicio(c, k[1]), '45 minutes'); sh := pg_temp.carga(c, '50 minutes', '-5 hours');
  perform private.start_tick(); select id into al from public.alerts where source = 'late_start' and site_id = c.s order by created_at desc limit 1;
  perform puerta.como(adm); perform public.case_close(al, 'fault', 'late', 'No llegó a su hora'); execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
  update public.alerts set closed_at = now() - interval '1 minute' where id = al;
  select count(*) into n from public.push_outbox; select count(*) into m from public.alerts where company_id = c.co;
  j := puerta.aplica(c.sup, k[1]); al := (pg_temp.fila(k[1]) ->> 'case_id')::uuid;
  r := puerta.t(r, 'C38 no se reabre, la falta no cambia y queda la línea (' || coalesce((select body from public.alert_messages where alert_id = al order by created_at desc limit 1), 'sin línea') || ')', j ->> 'answer' = 'aplicada'
    and (select bool_and(case_state = 'closed' and case_outcome = 'fault' and fault_type = 'late') from public.alerts where source = 'late_start' and site_id = c.s)
    and exists (select 1 from public.alert_messages where alert_id = al and author_role = 'system' and body ~ '^Beto Paz sí inició a las .*\. El registro entró tarde y lo aplicó Sahir a las .*\.$'));
  perform puerta.como(adm); execute 'select count(*) from public.alert_unread()' into i; execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
  r := puerta.t(r, 'C38 y nada suena ni cuenta como sin leer', (select count(*) = n from public.push_outbox) and (select count(*) = m from public.alerts where company_id = c.co) and i = 0);

  -- ── C39: "Puesto sin guarda" ya la tenía administración. Ana entregó hace una hora ──
  e := '';
  for i in 1..3 loop
    c := pg_temp.sin_turno(); ana := puerta.otro_guarda(c, 'Ana'); k[1] := gen_random_uuid(); v := now() - case i when 2 then interval '40 minutes' else interval '56 minutes' end;
    perform puerta.manda(c.g, null, k[1], 'handover', puerta.acta(c, k[1], 'reception'), now() - v, case when i = 3 then jsonb_build_object('sent', now(), 'good_at', now() - interval '2 minutes') else puerta.contador(now() - v) end);
    al2 := pg_temp.carga(c, '8 hours', '1 hour', ana); sh := pg_temp.carga(c, '1 hour', '-5 hours');
    insert into public.post_handovers (company_id, site_id, post_id, actor_id, shift_id, kind, created_at, happened_at)
    select c.co, c.s, c.po, ana, al2, x.kind, now() - x.h, now() - x.h from (values ('reception', interval '8 hours'), ('delivery', interval '1 hour')) x(kind, h);
    insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail, kind, created_at, cause_from, case_state, escalated_at)
    values (c.co, c.s, c.po, c.g, 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'prueba', 'puesto_sin_guarda', now() - interval '59 minutes', now() - interval '1 hour', 'escalated', now() - interval '40 minutes') returning id into al;
    j := puerta.aplica(c.sup, k[1]);
    e := e || (j ->> 'answer') || ' ' || (select case_state || case when review_pending then ' por decidir' else '' end from public.alerts where id = al) || '; ';
  end loop;
  r := puerta.t(r, 'C39 solo menos de 5 minutos con hora comprobada, se cierra; más, o sin comprobar, queda por decidir (' || e || ')', e ~ '^aplicada closed; aplicada escalated[^;]*; aplicada escalated[^;]*; $');

  raise exception E'\nINFORME el botón "Aplicar":%', r;
end $$;
