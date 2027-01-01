-- De quién es una llave del cuaderno y para qué hora vale: private.note_key_owner (docs/disenos/la-puerta-del-cuaderno.md): casos C11 a C13, C16 a C18,
-- C26 y C27. Todo pasa en una transacción: el reloj no avanza y las horas se comparan exactas. Se deshace al final. Esperado: todo "ok".
\ir replica/con_telefono.sql
\ir dos_conexiones/comun/latido.sql
\ir dos_conexiones/comun/puerta.sql
do $$
declare
  c latido.caso; o latido.caso; r text := ''; e text; j jsonb; beto text; juan uuid; kj text; tel uuid; tel2 uuid; k uuid; k2 uuid; n int; m int; q text; adm uuid; f record; tk text;
begin
  c := latido.caso(); juan := puerta.otro_guarda(c); tel := gen_random_uuid(); perform puerta.modulos(c.co);
  beto := puerta.llave(c.g, tel, '10 hours');
  r := puerta.t(r, 'C11 la llave son 64 letras y en la base queda solo su huella', beto ~ '^[0-9a-f]{64}$'
    and puerta.dice(format('select count(*) from private.note_keys where person_id = %L and key_hash <> %L and entered_at = now() - interval ''10 hours''', c.g, beto)) = '1');

  -- ── Nadie más ha entrado (filas 3, 6 y 7) ──
  k := gen_random_uuid(); j := puerta.manda(null, beto, k, 'log', puerta.novedad(c, k), '5 hours', puerta.contador('5 hours'));
  r := puerta.t(r, 'C11 fila 6: de su entrada y comprobada, entra a su nombre y con su hora (' || (j ->> 'answer') || ')', j ->> 'answer' = 'aplicada'
    and (select author_id = c.g and happened_at = now() - interval '5 hours' and offline from public.site_log where id = k));
  k := gen_random_uuid(); j := puerta.manda(null, beto, k, 'log', puerta.novedad(c, k), '10 hours', puerta.contador('10 hours'));
  r := puerta.t(r, 'C11 fila 6, borde: en el instante en que entró, vale', j ->> 'answer' = 'aplicada');
  k := gen_random_uuid(); j := puerta.manda(null, beto, k, 'log', puerta.novedad(c, k), '10 hours 1 second', puerta.contador('10 hours 1 second'));
  r := puerta.t(r, 'C11 fila 7: de antes de su entrada, espera a su dueño', j ->> 'answer' = 'espera' and not exists (select 1 from public.site_log where id = k)
    and puerta.dice(format('select (body is null)::text || answer from private.note_inbox where id = %L', k)) = 'trueespera');
  k := gen_random_uuid(); j := puerta.manda(null, beto, k, 'log', puerta.novedad(c, k), '5 hours', puerta.contacto('4 hours'));
  r := puerta.t(r, 'C11 fila 7: sin comprobar (el último contacto es posterior), espera a su dueño', j ->> 'answer' = 'espera');
  k := gen_random_uuid(); j := puerta.manda(null, beto, k, 'log', puerta.novedad(c, k), '5 hours', puerta.contacto('6 hours'));
  r := puerta.t(r, 'C12 reiniciado, con último contacto: vale', j ->> 'answer' = 'aplicada' and (select happened_at = now() - interval '5 hours' from public.site_log where id = k));
  k := gen_random_uuid(); j := puerta.manda(null, beto, k, 'log', puerta.novedad(c, k), '1 hour', jsonb_build_object('sent', now()));
  k2 := gen_random_uuid();
  r := puerta.t(r, 'C12 fila 3, sin contador ni contacto y nadie más entró: espera, sin escribir nada', j ->> 'answer' = 'espera' and puerta.manda(null, beto, k2, 'log', puerta.novedad(c, k2), '1 hour') ->> 'answer' = 'espera'
    and puerta.dice(format('select count(*) from private.note_inbox where id in (%L, %L)', k, k2)) = '0');

  -- ── Entró Juan hace 3 horas (filas 3, 4 y 5) ──
  kj := puerta.llave(juan, tel, '3 hours');
  k := gen_random_uuid(); j := puerta.manda(null, beto, k, 'log', puerta.novedad(c, k), '4 hours', puerta.contador('4 hours'));
  r := puerta.t(r, 'C11 fila 4: de antes de que entrara Juan, entra a nombre de Beto', j ->> 'answer' = 'aplicada' and (select author_id = c.g and happened_at = now() - interval '4 hours' from public.site_log where id = k));
  k := gen_random_uuid(); j := puerta.manda(null, beto, k, 'log', puerta.novedad(c, k), '3 hours 1 second', puerta.contador('3 hours 1 second'));
  r := puerta.t(r, 'C11 fila 4, borde: un segundo antes de Juan, vale', j ->> 'answer' = 'aplicada');
  k := gen_random_uuid(); j := puerta.manda(null, beto, k, 'log', puerta.novedad(c, k), '3 hours', puerta.contador('3 hours'));
  r := puerta.t(r, 'C11 fila 5, borde: en el instante en que entró Juan, por revisar', j ->> 'answer' = 'por_revisar' and not exists (select 1 from public.site_log where id = k));
  k := gen_random_uuid(); j := puerta.manda(null, beto, k, 'log', puerta.novedad(c, k), '4 hours', puerta.contacto('3 hours 30 minutes'));
  r := puerta.t(r, 'C11 fila 5: sin comprobar, por revisar, con lo que decía', j ->> 'answer' = 'por_revisar'
    and puerta.dice(format('select body ->> ''p_body'' from private.note_inbox where id = %L', k)) = 'La puerta quedó abierta');
  k := gen_random_uuid(); j := puerta.manda(null, beto, k, 'log', puerta.novedad(c, k), '4 hours', puerta.contador('2 hours'));
  r := puerta.t(r, 'C12 dice las de antes de Juan y el contador lo desmiente: no vale', j ->> 'answer' = 'por_revisar' and not exists (select 1 from public.site_log where id = k));
  k := gen_random_uuid(); j := puerta.manda(null, beto, k, 'log', puerta.novedad(c, k), '4 hours');
  r := puerta.t(r, 'C12 fila 3, sin contador ni contacto y ya entró Juan: espera, sin escribir nada', j ->> 'answer' = 'espera' and puerta.dice(format('select count(*) from private.note_inbox where id = %L', k)) = '0');
  k := gen_random_uuid(); j := puerta.manda(null, kj, k, 'log', puerta.novedad(c, k), '1 hour', puerta.contador('1 hour'));
  r := puerta.t(r, 'C11 lo de Juan entra a nombre de Juan', j ->> 'answer' = 'aplicada' and (select author_id = juan from public.site_log where id = k));

  -- ── C13: por revisar no mueve nada ──
  select count(*) into n from public.shift_events; select count(*) into m from public.alerts;
  e := '';
  foreach q in array array['verification', 'handover', 'rotate'] loop
    k := gen_random_uuid();
    j := puerta.manda(null, beto, k, q, jsonb_build_object('p_client_id', k, 'p_site_id', c.s, 'p_post_id', c.po, 'p_from_post', c.po, 'p_to_post', c.po, 'p_kind', case q when 'verification' then 'shift_start' else 'delivery' end,
      'p_method', 'password_fallback', 'p_items', '[]'::jsonb, 'p_lat', 14.6, 'p_lng', -90.5), '1 hour', puerta.contador('1 hour'));
    e := e || (j ->> 'answer') || ' ';
  end loop;
  r := puerta.t(r, 'C13 inicio, relevo y cambio de puesto por revisar (' || e || '): nada se mueve', e = 'por_revisar por_revisar por_revisar ' and (select count(*) = n from public.shift_events) and (select count(*) = m from public.alerts)
    and not exists (select 1 from public.shift_verifications where guard_id = c.g) and (select count(*) = 1 from public.post_handovers where actor_id = c.g));

  -- ── Las 48 horas desde que entró Juan ──
  c := latido.caso(); juan := puerta.otro_guarda(c); tel := gen_random_uuid();
  beto := puerta.llave(c.g, tel, '60 hours'); kj := puerta.llave(juan, tel, '48 hours');
  k := gen_random_uuid(); j := puerta.manda(null, beto, k, 'log', puerta.novedad(c, k), '50 hours', puerta.contador('50 hours'));
  r := puerta.t(r, 'C11 fila 4, borde: a las 48 horas justas de la entrada de Juan, vale', j ->> 'answer' = 'aplicada');
  if beto is not null then execute 'update private.note_keys set entered_at = entered_at - interval ''1 second'' where person_id = $1' using juan; end if;
  k := gen_random_uuid(); j := puerta.manda(null, beto, k, 'log', puerta.novedad(c, k), '50 hours', puerta.contador('50 hours'));
  r := puerta.t(r, 'C11 fila 5: un segundo después de las 48 horas, por revisar', j ->> 'answer' = 'por_revisar');

  -- ── C16: cerrada, vencida o inventada: no entra nada y no queda escrito nada ──
  foreach q in array array['clave', 'baja', 'telefono', 'vencida', 'empresa', 'inventada', 'tope'] loop
    c := latido.caso(); tel := gen_random_uuid(); adm := puerta.persona(c.co, 'company_admin', 'Josselyn');
    beto := puerta.llave(c.g, tel, '10 hours');
    if beto is not null then
      case q when 'clave' then perform public.password_reset_effects(adm, c.g);
        when 'baja' then update public.profiles set active = false where id = c.g;
        when 'telefono' then
          k := gen_random_uuid();
          insert into public.company_phones (id, company_id, phone_key, label, status) values (k, c.co, tel, 'Portería', 'approved');
          perform puerta.como(adm); perform public.phone_decide(k, false); execute 'reset role';
        when 'vencida' then execute 'update private.note_keys set issued_at = now() - interval ''30 days'' where person_id = $1' using c.g;
        when 'empresa' then update public.companies set active = false where id = c.co;
        when 'inventada' then beto := encode(extensions.gen_random_bytes(32), 'hex');
        else execute $x$ insert into private.note_inbox (id, person_id, company_id, kind, said_at, key_hash) select gen_random_uuid(), $1, $2, 'log', now(), k.key_hash from private.note_keys k, generate_series(1, 1000) where k.person_id = $1 $x$ using c.g, c.co;
      end case;
    end if;
    select count(*) into n from public.alerts; k := gen_random_uuid(); e := coalesce(puerta.dice('select count(*) from pg_locks where locktype = ''advisory'' and pid = pg_backend_pid()'), '');
    j := puerta.manda(null, beto, k, 'log', puerta.novedad(c, k), '1 hour', puerta.contador('1 hour'));
    r := puerta.t(r, 'C16 llave: ' || q || ': espera, sin renglón, sin alerta y sin gastar lugar', j ->> 'answer' = 'espera' and puerta.dice(format('select count(*) from private.note_inbox where id = %L', k)) = '0'
      and (select count(*) = n from public.alerts) and e = puerta.dice('select count(*) from pg_locks where locktype = ''advisory'' and pid = pg_backend_pid()') and not exists (select 1 from public.site_log where id = k));
    if q = 'clave' then
      k := gen_random_uuid(); perform puerta.como(null);
      begin execute 'select public.trigger_panic_ticket($1, $2, $3, null, $4, $5)' using c.tk, k, c.s, 14.6::float8, -90.5::float8; e := 'entra'; exception when others then e := sqlerrm; end;
      execute 'reset role';
      r := puerta.t(r, 'C16 ... y con la clave cambiada, el pánico entra (' || e || ')', exists (select 1 from public.panic_events where id = k and sender_id = c.g));
    end if;
  end loop;

  -- ── C17 y C18: lo entrega otro con su sesión ──
  c := latido.caso(); juan := puerta.otro_guarda(c); o := latido.caso();
  k := gen_random_uuid(); j := puerta.manda(juan, null, k, 'log', puerta.novedad(c, k), '48 hours', puerta.contador('48 hours'), c.g);
  r := puerta.t(r, 'C17 a las 48 horas: por revisar, con los dos nombres, sin aplicarse', j ->> 'answer' = 'por_revisar' and not exists (select 1 from public.site_log where id = k)
    and puerta.dice(format('select (person_id = %L and delivered_by = %L and body is not null)::text from private.note_inbox where id = %L', c.g, juan, k)) = 'true');
  k := gen_random_uuid(); j := puerta.manda(juan, null, k, 'log', puerta.novedad(c, k), '47 hours 59 minutes', puerta.contador('47 hours 59 minutes'), c.g);
  r := puerta.t(r, 'C17 antes de las 48: espera a su dueño, sin escribir nada', j ->> 'answer' = 'espera' and puerta.dice(format('select count(*) from private.note_inbox where id = %L', k)) = '0');
  k := gen_random_uuid(); j := puerta.manda(juan, null, k, 'log', puerta.novedad(c, k), '100 hours', puerta.contador('10 hours'), c.g);
  r := puerta.t(r, 'C17 decir una hora más vieja que la del contador no adelanta las 48', j ->> 'answer' = 'espera');
  k := gen_random_uuid(); j := puerta.manda(o.g, null, k, 'log', puerta.novedad(c, k), '50 hours', puerta.contador('50 hours'), c.g);
  r := puerta.t(r, 'C18 otra empresa no entrega lo de esta', j ->> 'answer' = 'espera' and puerta.dice(format('select count(*) from private.note_inbox where id = %L', k)) = '0');
  -- El tope cuenta todo lo que deja un renglón, también lo que no se acepta: así se llena de verdad, por la puerta, con rechazos.
  if to_regclass('private.note_inbox') is not null then
    foreach e in array array['con la llave', 'con la sesión de otro'] loop
      c := latido.caso(); juan := puerta.otro_guarda(c); beto := case when e = 'con la llave' then puerta.llave(c.g, gen_random_uuid(), '60 hours') end; n := 0;
      for i in 1..1003 loop
        k := gen_random_uuid();
        j := case when i % 4 = 3 and e = 'con la llave'
          then puerta.pide_foto(null, beto, k, 'photo', jsonb_build_object('path', o.co || '/' || o.s || '/' || k || '.jpg'), '50 hours', puerta.contador('50 hours'))
          else puerta.manda(case when beto is null then juan end, beto, k, case when i % 4 = 0 then 'no existe' else 'log' end,
            case when i % 4 = 1 then jsonb_build_object('p_body', repeat('x', 33000)) else puerta.novedad(c, k) end, '50 hours',
            puerta.contador('50 hours') || case when i % 4 = 2 then jsonb_build_object('basura', repeat('x', 33000)) else '{}' end, c.g) end;
        if j ->> 'answer' = 'no_aplicada' then n := n + 1; end if;
      end loop;
      execute 'select count(*) || '' '' || count(clock ->> ''basura'') || '' '' || count(coalesce(key_hash, delivered_by::text)) from private.note_inbox where person_id = $1' into q using c.g;
      r := puerta.t(r, 'C17 1,003 rechazadas ' || e || ': las tres últimas ya no dejan renglón, y el reloj demasiado largo no se guarda (rechazadas ' || n || '; renglones, relojes largos y contados: ' || q || ')',
        j ->> 'answer' = 'espera' and j ->> 'reason' = 'ya entraron demasiadas hoy' and q = '1000 0 1000');
    end loop;
    c := latido.caso(); juan := puerta.otro_guarda(c);
    foreach e in array array['client', 'resident'] loop
      k := gen_random_uuid(); j := puerta.manda(puerta.persona(c.co, e::public.app_role, 'Eva ' || e), null, k, 'log', puerta.novedad(c, k), '1 minute');
      r := puerta.t(r, 'C17 ' || e || ', a su propio nombre: no, y no queda nada escrito', j ->> 'answer' = 'espera' and puerta.dice(format('select count(*) from private.note_inbox where id = %L', k)) = '0');
    end loop;
  end if;
  -- Quien entrega lo de otra persona: solo quien usa la app para trabajar, y hasta 1,000 en un día.
  foreach e in array array['client', 'resident', 'supervisor', 'company_admin'] loop
    k := gen_random_uuid(); j := puerta.manda(puerta.persona(c.co, e::public.app_role, 'Ana ' || e), null, k, 'log', puerta.novedad(c, k), '50 hours', puerta.contador('50 hours'), c.g);
    r := puerta.t(r, 'C17 lo entrega ' || e || ': ' || case when e in ('client', 'resident') then 'no, y no queda nada escrito' else 'por revisar' end || ' (' || (j ->> 'answer') || ')',
      j ->> 'answer' = case when e in ('client', 'resident') then 'espera' else 'por_revisar' end and puerta.dice(format('select count(*) from private.note_inbox where id = %L', k)) = case when e in ('client', 'resident') then '0' else '1' end);
  end loop;
  if to_regclass('private.note_inbox') is not null then
    execute $x$ insert into private.note_inbox (id, person_id, company_id, kind, said_at, delivered_by) select gen_random_uuid(), $1, $2, 'log', now(), $3 from generate_series(1, 1000) $x$ using c.g, c.co, juan;
  end if;
  k := gen_random_uuid(); j := puerta.manda(juan, null, k, 'log', puerta.novedad(c, k), '50 hours', puerta.contador('50 hours'), c.g);
  r := puerta.t(r, 'C17 después de 1,000 de otros en un día, espera sin escribir nada', j ->> 'answer' = 'espera' and puerta.dice(format('select count(*) from private.note_inbox where id = %L', k)) = '0');
  k := gen_random_uuid(); j := puerta.manda(juan, null, k, 'log', puerta.novedad(c, k), '1 minute');
  r := puerta.t(r, 'C17 ... y lo suyo sigue entrando', j ->> 'answer' = 'aplicada');
  tel := gen_random_uuid(); beto := puerta.llave(c.g, tel, '10 hours'); kj := puerta.llave(o.g, tel, '1 hour');
  k := gen_random_uuid(); j := puerta.manda(null, beto, k, 'log', puerta.novedad(c, k), '30 minutes', puerta.contador('30 minutes'));
  r := puerta.t(r, 'C18 alguien de otra empresa con ese mismo teléfono no cierra la llave', j ->> 'answer' = 'aplicada');
  k := gen_random_uuid(); j := puerta.manda(null, kj, k, 'log', puerta.novedad(c, k), '30 minutes', puerta.contador('30 minutes'));
  r := puerta.t(r, 'C18 ... ni escribe en este sitio con la suya', j ->> 'answer' = 'por_revisar' and puerta.dice(format('select (site_id is null)::text from private.note_inbox where id = %L', k)) = 'true' and not exists (select 1 from public.site_log where id = k));
  perform puerta.como(o.g); e := '';
  foreach q in array array['private.note_keys', 'private.note_inbox'] loop
    begin execute 'select 1 from ' || q; e := e || 'entra '; exception when insufficient_privilege then e := e || 'no '; when undefined_table then e := e || 'no existe '; end;
  end loop;
  execute 'reset role';
  r := puerta.t(r, 'C18 nadie lee las tablas directo (' || e || ')', e = 'no no ');

  -- ── C26: el teléfono pasa a su identidad estable ──
  c := latido.caso(); juan := puerta.otro_guarda(c); tel := gen_random_uuid(); tel2 := gen_random_uuid();
  beto := puerta.llave(c.g, tel, '10 hours'); kj := puerta.llave(juan, tel, '3 hours');
  perform puerta.como(juan); perform public.phone_key_link(tel2, tel); execute 'reset role';
  k := gen_random_uuid(); k2 := gen_random_uuid();
  j := puerta.manda(null, beto, k, 'log', puerta.novedad(c, k), '4 hours', puerta.contador('4 hours'));
  r := puerta.t(r, 'C26 se mueven las dos llaves, y la de Beto sigue cerrada desde que entró Juan', puerta.dice(format('select count(*) from private.note_keys where phone_key = %L', tel2)) = '2' and j ->> 'answer' = 'aplicada'
    and puerta.manda(null, beto, k2, 'log', puerta.novedad(c, k2), '1 hour', puerta.contador('1 hour')) ->> 'answer' = 'por_revisar');

  -- ── C27: administración cerró el turno (R15) ──
  c := latido.caso(); tel := gen_random_uuid(); beto := puerta.llave(c.g, tel, '50 minutes'); adm := puerta.persona(c.co, 'company_admin', 'Josselyn');
  perform puerta.como(adm); perform public.duty_close_by_admin((select id from public.post_handovers where actor_id = c.g and kind = 'reception'), 'Se quedó sin batería'); execute 'reset role';
  k := gen_random_uuid(); j := puerta.manda(null, beto, k, 'log', puerta.novedad(c, k), '20 minutes', puerta.contador('20 minutes'));
  r := puerta.t(r, 'C27 cerraron su turno: lo anotado antes entra', j ->> 'answer' = 'aplicada');
  -- La puerta no tiene regla propia: lo de después contesta lo mismo que con la sesión de Beto.
  e := '';
  for f in select x.con, gen_random_uuid() as id from (values (beto), (null)) x(con) loop
    begin
      j := puerta.manda(c.g, f.con, f.id, 'handover', jsonb_build_object('p_client_id', f.id, 'p_post_id', c.po, 'p_kind', 'delivery', 'p_items', '[]'::jsonb), '0 minutes', puerta.contador('0 minutes'));
      e := e || concat_ws(' ', j ->> 'answer', j ->> 'reason', (select count(*) from public.post_handovers where actor_id = c.g), '|');
      raise exception 'deshacer' using errcode = 'ZZ001';
    exception when sqlstate 'ZZ001' then null; end;
  end loop;
  r := puerta.t(r, 'C27 ... y una entrega de después, lo mismo que con su sesión (' || e || ')', split_part(e, '|', 1) = split_part(e, '|', 2) and e not like 'no existe%');

  -- ── Quién puede pedir llave ──
  perform puerta.como(null);
  begin execute 'select public.note_key_issue($1, now(), null)' using tel; e := 'entra'; exception when insufficient_privilege then e := 'no'; when undefined_function then e := 'no existe'; end;
  execute 'reset role';
  r := puerta.t(r, 'C11 un visitante no puede pedir llave (' || e || ')', e = 'no');

  c := latido.caso(); e := '';
  begin for i in 1..51 loop beto := puerta.llave(c.g, c.k, '1 hour'); e := i::text; end loop; exception when raise_exception then e := e || ' y no'; end;
  execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
  r := puerta.t(r, 'C11 hasta 50 llaves en un día (' || e || ')', beto is not null and e in ('49 y no', '50 y no'));

  raise exception E'\nINFORME la llave del cuaderno:%', r;
end $$;
