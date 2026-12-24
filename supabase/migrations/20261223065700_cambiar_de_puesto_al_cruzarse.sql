-- "Cambiar de puesto" cuando dos guardas se cruzan.
-- El segundo ya no tiene su puesto viejo (se lo recibió el primero), así que no hay entrega que hacer. La respuesta final leía
-- igual los datos de esa entrega y PostgreSQL contestaba 55000, `record "d" is not assigned yet`: todo el cambio se deshacía.
-- Salía según la conexión: si por ella ya había pasado un cambio con entrega, el plan guardado lo tapaba.
-- Ahora la entrega se arma solo cuando existe.
-- Y si los dos tocan a la vez, cada uno bloqueaba primero su puesto y luego el del otro: PostgreSQL rechazaba a uno (40P01). Ahora los
-- dos puestos se toman juntos y siempre en el mismo orden: el segundo espera al primero. Prueba: supabase/tests/replica/cruce_a_la_vez.sh.
CREATE OR REPLACE FUNCTION public.rotate_post(p_client_id uuid, p_from_post uuid, p_from_items jsonb, p_to_post uuid, p_to_items jsonb, p_orders_seen boolean DEFAULT false, p_shift_id uuid DEFAULT NULL::uuid, p_lat double precision DEFAULT NULL::double precision, p_lng double precision DEFAULT NULL::double precision, p_happened_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_clock jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_to_client uuid;
  v_from_site uuid;
  v_to_site uuid;
  d record;
  v_delivery jsonb;  -- solo si entregó; `d` sin asignar no se puede leer, ni dentro de un `case` que no se cumple
  r record;
  v_delivered boolean := false;
begin
  if p_client_id is null or p_to_post is null then
    raise exception 'datos incompletos' using errcode = '22023';
  end if;
  if p_from_post is not distinct from p_to_post then
    raise exception 'elija un puesto distinto al suyo' using errcode = '22023';
  end if;
  v_to_client := md5(p_client_id::text || '|to')::uuid;
  perform 1 from public.site_posts sp where sp.id in (p_from_post, p_to_post) order by sp.id for update;
  -- Ya se registró (reintento de la cola): devolver lo mismo.
  select h.id, h.result, h.severity into r from public.post_handovers h where h.client_id = v_to_client;
  if found then
    if (select actor_id from public.post_handovers where id = r.id) is distinct from v_uid then
      raise exception 'no autorizado' using errcode = '42501';
    end if;
    return jsonb_build_object('reception', jsonb_build_object('id', r.id, 'result', r.result, 'severity', r.severity),
                              'delivered', exists (select 1 from public.post_handovers where client_id = p_client_id));
  end if;
  select sp.site_id into v_to_site from public.site_posts sp where sp.id = p_to_post and sp.active;
  if v_to_site is null then raise exception 'puesto no encontrado' using errcode = '42501'; end if;
  if p_from_post is not null then
    select sp.site_id into v_from_site from public.site_posts sp where sp.id = p_from_post;
    if v_from_site is distinct from v_to_site then
      raise exception 'solo se cambia de puesto dentro del mismo sitio' using errcode = '22023';
    end if;
  end if;

  perform set_config('app.rotation', 'on', true);
  -- Entrega del puesto viejo, solo si todavía lo tiene.
  if p_from_post is not null and exists (select 1 from private.post_occupants(p_from_post) oc where oc.guard_id = v_uid) then
    select * into d from public.record_handover(p_client_id, p_from_post, 'delivery', coalesce(p_from_items, '[]'::jsonb),
                                                null, null, p_shift_id, false, p_lat, p_lng, p_happened_at, null, p_clock);
    v_delivered := true;
    v_delivery := jsonb_build_object('id', d.r_id, 'result', d.r_result, 'severity', d.r_severity, 'detail', d.r_detail);
  end if;
  select * into r from public.record_handover(v_to_client, p_to_post, 'reception', coalesce(p_to_items, '[]'::jsonb),
                                              null, null, p_shift_id, p_orders_seen, p_lat, p_lng, p_happened_at, null, p_clock);
  perform set_config('app.rotation', 'off', true);

  insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
  select gen_random_uuid(), sp.company_id, sp.site_id, p_to_post, v_uid, pr.full_name, 'Guarda', 'relevo',
         coalesce(pr.full_name, 'El guarda') || ' cambió de puesto: '
         || coalesce((select name from public.site_posts where id = p_from_post), 'sin puesto') || ' → ' || sp.name
         || case when p_from_post is not null and not v_delivered then ' (el puesto anterior ya lo tenía otro guarda)' else '' end,
         (select t.at from private.entry_at(p_happened_at, p_clock) t)
    from public.site_posts sp left join public.profiles pr on pr.id = v_uid
   where sp.id = p_to_post;

  return jsonb_build_object(
    'delivery', v_delivery,
    'reception', jsonb_build_object('id', r.r_id, 'result', r.r_result, 'severity', r.r_severity, 'detail', r.r_detail),
    'delivered', v_delivered);
end $function$;

-- Un registro que el servidor no logra guardar durante 10 minutos se avisa, y el teléfono lo sigue intentando. Ese aviso no es un rechazo:
-- si el registro por fin entra, se cierra solo con la hora; si al final no se acepta, el mismo aviso pasa a ser el rechazo de siempre.
-- Se distinguen por la llave del aviso (source_id): un rechazo lleva el id del registro; uno que se sigue intentando, private.op_retry_key(id).
create function private.op_retry_key(p_id uuid) returns uuid language sql immutable set search_path to '' as $$ select md5(p_id::text || '|retry')::uuid $$;
revoke all on function private.op_retry_key(uuid) from public, anon, authenticated;

drop function public.report_rejected_op(uuid, uuid, text, text, text, timestamptz);
create function public.report_rejected_op(p_id uuid, p_site_id uuid, p_kind text, p_label text, p_error text,
                                          p_happened_at timestamptz default null, p_retrying boolean default false) returns uuid
language plpgsql security definer set search_path to '' as $function$
declare
  v_uid uuid := (select auth.uid());
  v_retry boolean := coalesce(p_retrying, false);
  v_site public.sites%rowtype;
  v_alert uuid;
  v_title text;
  v_detail text;
begin
  if p_id is null then
    raise exception 'falta el identificador' using errcode = '22023';
  end if;
  if private.user_role() is distinct from 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select a.id into v_alert from public.alerts a
   where a.source = 'other' and (a.source_id = p_id or v_retry and a.source_id = private.op_retry_key(p_id));
  if v_alert is not null then
    return v_alert;
  end if;
  select s.* into v_site from public.sites s
    join public.guard_sites gs on gs.site_id = s.id
   where s.active and gs.guard_id = v_uid and gs.active and (p_site_id is null or s.id = p_site_id)
   order by (s.id = p_site_id) desc nulls last
   limit 1;
  if not found then
    raise exception 'guarda no asignado a este sitio' using errcode = '42501';
  end if;
  v_title := left(case when v_retry then 'Todavía no se guarda: ' when coalesce(p_error, '') like '%teléfono no registrado%' then 'Teléfono no registrado: '
                       else 'No se guardó: ' end
                  || coalesce(nullif(btrim(p_label), ''), coalesce(p_kind, 'registro'))
                  || ' de ' || coalesce((select p.full_name from public.profiles p where p.id = v_uid), 'un guarda'), 120);
  v_detail := left(case when v_retry then 'El sistema falla al guardarlo desde hace más de 10 minutos. El teléfono lo sigue intentando; si entra, este aviso se cierra solo'
                        else 'El teléfono del guarda lo envió pero no quedó guardado. Motivo: ' || coalesce(nullif(btrim(p_error), ''), 'sin motivo') end
                   || coalesce('. Hora del teléfono: ' || private.hora(v_site.company_id, p_happened_at), '')
                   || '. Llame al guarda para confirmar qué pasó.', 500);
  if not v_retry then
    -- Se había avisado que se seguía intentando y nadie lo ha cerrado: el mismo aviso pasa a ser el rechazo.
    update public.alerts a set source_id = p_id, title = v_title, detail = v_detail
     where a.source = 'other' and a.source_id = private.op_retry_key(p_id) and a.guard_id = v_uid and private.relief_case_open(a)
    returning a.id into v_alert;
    if v_alert is not null then
      return v_alert;
    end if;
  end if;
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
  values (v_site.company_id, v_site.id, v_uid, 'other', case when v_retry then private.op_retry_key(p_id) else p_id end, 'orange', v_title, v_detail)
  on conflict (source, source_id) do nothing
  returning id into v_alert;
  return v_alert;
end $function$;
revoke all on function public.report_rejected_op(uuid, uuid, text, text, text, timestamptz, boolean) from public, anon;
grant execute on function public.report_rejected_op(uuid, uuid, text, text, text, timestamptz, boolean) to authenticated;

-- El registro entró: se cierra SOLO el aviso de "todavía no se guarda" de ese guarda, esté donde esté en la escalera (no hay falta que
-- decidir). Un rechazo definitivo o un teléfono no registrado lleva otra llave: por aquí no se puede cerrar.
create function public.report_op_saved(p_id uuid, p_saved_at timestamptz default null) returns boolean
language plpgsql security definer set search_path to '' as $function$
begin
  update public.alerts a
     set reviewed_at = now(), review_outcome = 'justified',
         review_note = 'Se guardó a las ' || private.hora(a.company_id, private.device_time(p_saved_at)) || '. No se perdió.'
   where a.source = 'other' and a.source_id = private.op_retry_key(p_id) and a.guard_id = (select auth.uid()) and private.relief_case_open(a);
  return found;
end $function$;
revoke all on function public.report_op_saved(uuid, timestamptz) from public, anon;
grant execute on function public.report_op_saved(uuid, timestamptz) to authenticated;
