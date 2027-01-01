-- Quién ve, aplica y deja sin aplicar un registro por revisar (docs/disenos/aplicar-lo-que-no-entro.md): casos C13 a C18, C29 y C40 a C42. Dueña: private.note_can.
-- Todo pasa en una transacción y se deshace al final. Esperado: todo "ok".
\ir replica/con_telefono.sql
\ir dos_conexiones/comun/latido.sql
\ir dos_conexiones/comun/puerta.sql
-- Una novedad de Beto que la base no aceptó, y ya se corrigió la causa.
create function pg_temp.rechazada(c latido.caso, d jsonb default '{}') returns uuid language plpgsql as $f$
declare k uuid := gen_random_uuid();
begin
  delete from public.post_handovers where site_id = c.s;
  update public.guard_sites set active = false where guard_id = c.g and site_id = c.s;
  perform puerta.manda(c.g, null, k, 'log', puerta.novedad(c, k) || d, '20 minutes', puerta.contador('20 minutes'));
  update public.guard_sites set active = true where guard_id = c.g and site_id = c.s;
  return k;
end $f$;
create function pg_temp.cuenta(p_u uuid) returns int language plpgsql as $f$
declare n int;
begin
  perform puerta.como(p_u);
  begin execute 'select public.notes_review_count()' into n; exception when undefined_function then n := null; end;
  execute 'reset role'; perform set_config('request.jwt.claims', '{}', true); return n;
end $f$;
do $$
declare
  c latido.caso; o latido.caso; r text := ''; e text; j jsonb; f jsonb; k uuid; k2 uuid; k3 uuid; adm uuid; u uuid; q record; ve boolean; n int; sh uuid; s2 uuid; dev uuid; gk uuid; gs uuid;
begin
  -- ── C13: cada papel ──
  c := latido.caso(); o := latido.caso(); perform puerta.modulos(c.co); adm := puerta.persona(c.co, 'company_admin', 'Josselyn'); k := pg_temp.rechazada(c);
  s2 := gen_random_uuid(); insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s2, c.co, 'Bodega', 14.7, -90.5, 100);
  for q in select * from (values
      ('el guarda que lo anotó', c.g, false), ('otro guarda', puerta.otro_guarda(c), false), ('monitoreo', puerta.persona(c.co, 'monitoreo', 'Mario'), false), ('un cliente', puerta.persona(c.co, 'client', 'Clara'), false),
      ('un condómino', puerta.persona(c.co, 'resident', 'Rita'), false), ('un supervisor sin ese sitio', puerta.persona(c.co, 'supervisor', 'Saúl'), false), ('el supervisor de otra empresa', o.sup, false),
      ('la administración de otra empresa', puerta.persona(o.co, 'company_admin', 'Otra'), false), ('el supervisor del sitio', c.sup, true), ('administración', adm, true),
      ('el súper administrador', puerta.persona(null, 'super_admin', 'Isa'), true)) v(quien, u, si) loop
    f := puerta.lista(q.u); n := pg_temp.cuenta(q.u); ve := f ? k::text; e := coalesce(n::text, 'no existe');
    -- Los que no pueden, lo intentan de verdad. A los que sí, basta con lo que dice la lista: solo entra una vez.
    j := case when q.si then f -> k::text else puerta.aplica(q.u, k) end;
    r := puerta.t(r, 'C13 ' || q.quien || case when q.si then ': lo ve y lo puede aplicar' else ': ni lo ve ni lo aplica' end || ' (' || e || ', ' || coalesce(j ->> 'message', j ->> 'can_apply', j ->> 'answer', '') || ')',
      case when q.si then ve and n >= 1 and j ->> 'can_apply' = 'true' else not ve and n = 0 and j ->> 'code' = '42501' and j ->> 'message' = 'Esto lo aplica el supervisor del sitio o la administración.' end);
  end loop;
  perform puerta.como(null); begin execute 'select public.note_apply($1)' using k; e := 'entra'; exception when insufficient_privilege then e := 'no'; when undefined_function then e := 'no existe'; end; execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
  r := puerta.t(r, 'C13 un visitante, tampoco (' || e || ')', e = 'no');

  -- ── C14: cubre monitoreo ──
  u := puerta.persona(c.co, 'supervisor', 'Celia'); insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (u, s2, c.co);
  insert into public.monitor_covers (company_id, user_id, expires_at) values (c.co, u, now() + interval '2 hours');
  perform puerta.como(u); execute 'reset role'; execute format('select private.site_role(%L)', c.s) into e; perform set_config('request.jwt.claims', '{}', true);
  r := puerta.t(r, 'C14 cubre monitoreo en un sitio que no es suyo (' || coalesce(e, 'nada') || '): no lo ve ni lo aplica', e = 'monitor' and not puerta.lista(u) ? k::text and pg_temp.cuenta(u) = 0 and puerta.aplica(u, k) ->> 'code' = '42501');

  -- ── C17 y C15 ──
  j := puerta.deja(c.sup, k, 'No corresponde');
  r := puerta.t(r, 'C17 el supervisor no puede dejarlo sin aplicar (' || coalesce(j ->> 'message', j ->> 'answer') || ')', j ->> 'code' = '42501' and puerta.lista(c.sup) -> k::text ->> 'can_leave' = 'false');
  j := puerta.deja(adm, k, '  a b. 12345 ');
  r := puerta.t(r, 'C17 administración sin motivo tampoco (' || coalesce(j ->> 'message', j ->> 'answer') || ')', j ->> 'code' = '22023' and j ->> 'message' = 'Escriba por qué no se aplica (5 letras o más).');
  j := puerta.deja(adm, k, 'Lo anotó en otro sitio');
  r := puerta.t(r, 'C17 con motivo sí, y queda en la bitácora', j ->> 'answer' = 'sin_aplicar' and pg_temp.cuenta(adm) = 0 and exists (select 1 from public.audit_log where company_id = c.co and actor = adm and action = 'note_left' and target_user = c.g));
  j := puerta.deja(adm, k, 'Otra vez lo mismo');
  r := puerta.t(r, 'C17 y la segunda vez dice quién fue (' || coalesce(j ->> 'message', '') || ')', j ->> 'answer' = 'ya' and j ->> 'message' like 'Josselyn ya lo dejó sin aplicar a las %');

  c := latido.caso(); delete from public.supervisor_sites where site_id = c.s; adm := puerta.persona(c.co, 'company_admin', 'Josselyn'); k := pg_temp.rechazada(c); k2 := pg_temp.rechazada(c);
  j := puerta.lista(adm); f := puerta.aplica(adm, k);
  r := puerta.t(r, 'C15 un solo administrador y sitio sin supervisor: ve, aplica y deja sin aplicar', j ? k::text and f ->> 'answer' = 'aplicada' and puerta.deja(adm, k2, 'No corresponde') ->> 'answer' = 'sin_aplicar'
    and puerta.lista(adm, null, true) -> k::text ->> 'resolved_same' = 'false');
  -- Lo que él mismo anotó: fue a cubrir y su aviso de que se atrasaba lo entregó otra persona desde ese teléfono.
  c := latido.caso(); o := latido.va_en_camino(c); u := o.g; update public.profiles set role = 'supervisor', full_name = 'Sara', username = null, email = u || '@prueba.invalid' where id = u;
  delete from public.guard_sites where guard_id = u; insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (u, c.s, c.co); k := gen_random_uuid(); dev := puerta.otro_guarda(c);
  j := puerta.manda(dev, null, k, 'cover_delay', jsonb_build_object('p_id', k, 'p_shift', c.sh, 'p_eta', now() + interval '25 minutes', 'p_note', 'Tráfico en la calzada'), '50 hours', puerta.contador('50 hours'), u);
  f := puerta.lista(u) -> k::text; e := puerta.aplica(u, k) ->> 'answer';
  r := puerta.t(r, 'C15 quien lo anotó puede aplicarlo si es supervisor del sitio, y queda escrito que fue la misma persona (' || coalesce(j ->> 'answer', '') || ', ' || coalesce(e, '') || ')', j ->> 'answer' = 'por_revisar' and f ->> 'delivered_by' = 'Juan' and f ->> 'can_apply' = 'true'
    and e = 'aplicada' and puerta.lista(u, null, true) -> k::text ->> 'resolved_same' = 'true');

  -- ── C16: el teléfono dice un sitio de otra empresa ──
  c := latido.caso(); o := latido.caso(); adm := puerta.persona(c.co, 'company_admin', 'Josselyn'); u := puerta.persona(o.co, 'company_admin', 'Otra');
  k := pg_temp.rechazada(c, jsonb_build_object('p_site_id', o.s, '_site', o.s));
  r := puerta.t(r, 'C16 un sitio de otra empresa: lo ve solo la administración de Beto, sin sitio', puerta.lista(adm) ? k::text and puerta.lista(adm) -> k::text ->> 'site_id' is null and not puerta.lista(c.sup) ? k::text and not puerta.lista(o.sup) ? k::text and not puerta.lista(u) ? k::text);

  -- Lo mismo si nombra una falta de otra empresa: para la suya esa falta no existe, y la dueña de esa falta no manda sobre lo de Beto.
  k2 := gen_random_uuid(); k3 := gen_random_uuid();
  insert into public.alerts (id, company_id, site_id, guard_id, source, source_id, kind, severity, title, case_state) values (k2, o.co, o.s, o.g, 'other', k2, 'otro', 'orange', 'Se fue antes', 'open');
  e := puerta.manda(c.g, null, k3, 'fault_reply', jsonb_build_object('p_id', k3, 'p_alert_id', k2, 'p_body', 'Fui al baño y avisé'), '20 minutes', puerta.contador('20 minutes')) ->> 'answer';
  f := puerta.aplica(u, k3); j := puerta.deja(u, k3, 'No corresponde');
  r := puerta.t(r, 'C16 su versión de una falta de otra empresa: la de esa empresa no la ve, no la aplica ni la deja (' || coalesce(e, '') || ', ' || concat_ws(', ', f ->> 'code', f ->> 'answer', j ->> 'code', j ->> 'answer') || ')', e = 'por_revisar' and not puerta.lista(u) ? k3::text
    and pg_temp.cuenta(u) = 0 and f ->> 'code' = '42501' and j ->> 'code' = '42501' and not puerta.lista(o.sup) ? k3::text and not puerta.lista(c.sup) ? k3::text);
  n := pg_temp.cuenta(adm); f := puerta.lista(adm); j := puerta.deja(adm, k3, 'No corresponde');
  r := puerta.t(r, 'C16 y la administración de Beto la ve, la cuenta y la puede dejar sin aplicar (' || n || ', ' || coalesce(j ->> 'message', j ->> 'answer') || ')', f ? k3::text and n = 2 and j ->> 'answer' = 'sin_aplicar');

  -- ── C18: lo que la lista nunca trae ──
  c := latido.caso(); perform puerta.modulos(c.co); delete from public.post_handovers where site_id = c.s; update public.guard_sites set active = false where guard_id = c.g; k := gen_random_uuid();
  j := puerta.manda(null, puerta.llave(c.g, c.k), k, 'entry', jsonb_build_object('p_id', k, 'p_site_id', c.s, 'p_data', '{"kind":"vehicle","person_name":"Luis Mora","plate":"P123ABC","doc_kind":"dpi","doc_number":"2998877660101"}'::jsonb), '20 minutes', puerta.contador('20 minutes'));
  update public.guard_sites set active = true where guard_id = c.g; f := puerta.lista(c.sup) -> k::text;
  r := puerta.t(r, 'C18 de una visita se ve el nombre y la placa, nunca el documento ni una llave (' || coalesce(f ->> 'data', '') || ')', j ->> 'answer' = 'por_revisar' and f -> 'data' ->> 'name' = 'Luis Mora' and f -> 'data' ->> 'plate' = 'P123ABC' and f::text not like '%2998877660101%'
    and f::text not like '%doc_%' and puerta.dice(format('select (position(key_hash in %L) = 0)::text from private.note_inbox where id = %L', f::text, k)) = 'true');

  -- ── C40: la versión del guarda sobre una falta (regla base 36) ──
  c := latido.caso(); adm := puerta.persona(c.co, 'company_admin', 'Josselyn'); u := gen_random_uuid(); k := gen_random_uuid(); k2 := gen_random_uuid(); k3 := gen_random_uuid();
  insert into public.alerts (id, company_id, site_id, guard_id, source, source_id, kind, severity, title, case_state, closed_at, resolved_at, suggested_fault)
  values (u, c.co, c.s, c.g, 'other', u, 'otro', 'orange', 'Se fue antes', 'open', null, null, null);
  e := concat_ws(' ', puerta.manda(c.g, null, k, 'fault_reply', jsonb_build_object('p_id', k, 'p_alert_id', u, 'p_body', 'Fui al baño y avisé'), '20 minutes', puerta.contador('20 minutes')) ->> 'answer',
    puerta.manda(c.g, null, k2, 'consequence_answer', jsonb_build_object('p_id', k2, 'p_alert_id', u, 'p_action', 'disagree', 'p_comment', 'No fue mi culpa'), '20 minutes', puerta.contador('20 minutes')) ->> 'answer');
  f := puerta.lista(c.sup); n := pg_temp.cuenta(c.sup); j := puerta.aplica(c.sup, k);
  r := puerta.t(r, 'C40 el supervisor no la ve, no la cuenta y no la aplica (' || e || ', ' || n || ', ' || coalesce(j ->> 'code', j ->> 'answer') || ')', e = 'por_revisar por_revisar' and not f ?| array[k::text, k2::text] and f::text not like '%baño%' and n = 0 and j ->> 'code' = '42501'
    and puerta.aplica(c.sup, k2) ->> 'code' = '42501' and not puerta.lista(c.sup, c.sh) ?| array[k::text, k2::text]);
  f := puerta.lista(adm);
  r := puerta.t(r, 'C40 administración la lee, la cuenta y sabe qué hacer (' || coalesce(f -> k::text ->> 'why', '') || ' ' || coalesce(f -> k::text ->> 'fix', '') || ')', f -> k::text -> 'data' ->> 'text' = 'Fui al baño y avisé' and f -> k2::text -> 'data' ->> 'text' = 'No fue mi culpa'
    and pg_temp.cuenta(adm) = 2 and f -> k::text ->> 'why' = 'El sistema le contestó: «este caso no tiene una falta por decidir ni registrada».' and f -> k::text ->> 'fix' = 'Ya puede leerla aquí. Si no hay nada que corregir, déjela sin aplicar con lo que decida.'
    and f -> k::text ->> 'can_apply' = 'true' and puerta.deja(adm, k, 'Leída y contestada') ->> 'answer' = 'sin_aplicar' and not puerta.lista(c.sup, null, true) ? k::text);
  perform puerta.manda(c.g, null, k3, 'fault_reply', jsonb_build_object('p_id', k3, 'p_alert_id', gen_random_uuid(), 'p_site_id', c.s, 'p_body', 'De un caso que no existe'), '20 minutes', puerta.contador('20 minutes'));
  r := puerta.t(r, 'C40 de una falta que no existe la lee solo administración: no se pierde', puerta.lista(adm) ? k3::text and not puerta.lista(c.sup) ? k3::text);

  -- ── C41: lo que administración dejó sin aplicar ──
  c := latido.caso(); adm := puerta.persona(c.co, 'company_admin', 'Josselyn'); k := pg_temp.rechazada(c); perform puerta.deja(adm, k, 'Lo anotó en otro sitio');
  f := puerta.lista(c.sup, null, true) -> k::text; j := puerta.aplica(c.sup, k);
  r := puerta.t(r, 'C41 el supervisor lo ve con su motivo y no lo puede aplicar (' || coalesce(j ->> 'message', j ->> 'answer') || ')', f ->> 'can_apply' = 'false' and f ->> 'resolved_why' = 'Lo anotó en otro sitio' and f ->> 'resolved_by' = 'Josselyn'
    and j ->> 'answer' = 'por_revisar' and j ->> 'message' = 'La administración lo dejó sin aplicar: solo ella puede aplicarlo.' and not exists (select 1 from public.site_log where id = k));
  u := puerta.persona(c.co, 'company_admin', 'Aldo'); j := puerta.aplica(u, k); f := puerta.lista(c.sup, null, true) -> k::text;
  r := puerta.t(r, 'C41 administración sí, y se sigue viendo quién lo había dejado y por qué (' || coalesce(f ->> 'resolved_why', '') || ')', j ->> 'answer' = 'aplicada' and f ->> 'resolved_by' = 'Aldo'
    and f ->> 'resolved_why' like 'Josselyn lo había dejado sin aplicar a %. Motivo: Lo anotó en otro sitio');

  -- ── C42: el documento de la visita ──
  c := latido.caso(); perform puerta.modulos(c.co); adm := puerta.persona(c.co, 'company_admin', 'Josselyn'); update public.sites set visitor_control = true where id = c.s; delete from public.post_handovers where site_id = c.s; update public.guard_sites set active = false where guard_id = c.g; k := gen_random_uuid(); k2 := gen_random_uuid();
  for u in select unnest(array[k, k2]) loop
    perform puerta.manda(c.g, null, u, 'entry', jsonb_build_object('p_id', u, 'p_site_id', c.s, 'p_data', '{"kind":"vehicle","person_name":"Luis Mora","plate":"P123ABC","doc_kind":"dpi","doc_number":"2998877660101"}'::jsonb), '20 minutes', puerta.contador('20 minutes'));
  end loop;
  update public.guard_sites set active = true where guard_id = c.g; j := puerta.aplica(adm, k); f := puerta.lista(adm, null, true) -> k::text;
  r := puerta.t(r, 'C42 al aplicar una visita, el documento queda solo en su registro; la que falta lo conserva (' || concat_ws(': ', j ->> 'answer', j ->> 'message') || ')', j ->> 'answer' = 'aplicada' and exists (select 1 from public.access_entries a where a.id = k and to_jsonb(a)::text like '%2998877660101%')
    and puerta.dice(format('select body::text from private.note_inbox where id = %L', k)) not like '%2998877660101%' and puerta.dice(format('select body::text from private.note_inbox where id = %L', k2)) like '%2998877660101%' and f -> 'data' ->> 'name' = 'Luis Mora');

  -- ── C29: la marca, en el turno ──
  c := latido.caso(); adm := puerta.persona(c.co, 'company_admin', 'Josselyn'); delete from public.post_handovers where site_id = c.s; delete from public.shifts where id = c.sh; k := gen_random_uuid();
  perform puerta.manda(c.g, null, k, 'verification', puerta.inicio(c, k), '3 hours', puerta.contador('3 hours')); sh := gen_random_uuid();
  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at) values (sh, c.co, c.s, c.po, c.g, now() - interval '3 hours', now() + interval '5 hours');
  j := puerta.aplica(c.sup, k);
  r := puerta.t(r, 'C29 administración ve en el turno que fue un inicio sin asignación y quién lo aplicó; el supervisor no ve la marca', j ->> 'answer' = 'aplicada' and puerta.lista(adm, sh) -> k::text ->> 'unassigned' = 'true'
    and puerta.lista(adm, sh) -> k::text ->> 'resolved_by' = 'Sahir' and puerta.lista(c.sup, sh) -> k::text ->> 'unassigned' = 'false' and puerta.lista(c.sup, null, true) -> k::text ->> 'unassigned' = 'false');

  raise exception E'\nINFORME quién puede aplicar:%', r;
end $$;
