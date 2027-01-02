-- Los avisos de lo que no entra, por la puerta (docs/disenos/la-puerta-del-cuaderno.md), caso C10: los mismos de hoy, a los mismos y una vez.
-- Todo pasa en una transacción y se deshace al final. Esperado: todo "ok".
\ir replica/con_telefono.sql
\ir dos_conexiones/comun/latido.sql
\ir dos_conexiones/comun/puerta.sql
-- La base falla con una anotación mientras su texto lo pida: "falla <código>".
create function pg_temp.falla() returns trigger language plpgsql as $f$
begin
  if new.body like 'falla %' then raise exception 'la base falló' using errcode = split_part(new.body, ' ', 2); end if;
  return new;
end $f$;
create trigger falla_de_prueba before insert on public.site_log for each row execute function pg_temp.falla();
-- Las alertas de esa empresa y a quién le avisan, en palabras.
create function pg_temp.avisos(p_co uuid) returns text language sql as $f$
  select coalesce(string_agg(a.kind || ' ' || a.severity || ' ' || a.title || ' ' || case when a.reviewed_at is null then 'abierta' else 'cerrada: ' || a.review_note end
    || ' [' || coalesce((select string_agg(p.full_name, ',' order by p.full_name) from public.push_outbox o join public.profiles p on p.id = o.user_id where o.data ->> 'alert_id' = a.id::text), '') || ']', ' | ' order by a.kind), 'ninguna')
    from public.alerts a where a.company_id = p_co $f$;
do $$
declare c latido.caso; o latido.caso; r text := ''; hoy text; j jsonb; k uuid; k2 uuid; con text; llave text; v text; ses text;
begin
  foreach ses in array array['sesión', 'llave'] loop
    -- ── "No se guardó" ──
    c := latido.caso(); k := gen_random_uuid(); llave := case when ses = 'llave' then puerta.llave(c.g, c.k) end;
    begin
      perform puerta.como(c.g); perform public.report_rejected_op(k, c.s, 'log', 'Novedad', 'la base falló', now() - interval '5 minutes', false); execute 'reset role';
      hoy := pg_temp.avisos(c.co); raise exception 'deshacer' using errcode = 'ZZ001';
    exception when sqlstate 'ZZ001' then null; end;
    j := puerta.manda(c.g, llave, k, 'log', puerta.novedad(c, k, 'falla 22023'), '5 minutes', puerta.contador('5 minutes')); v := pg_temp.avisos(c.co);
    perform puerta.manda(c.g, llave, k, 'log', puerta.novedad(c, k, 'falla 22023'), '5 minutes', puerta.contador('5 minutes'));
    r := puerta.t(r, 'C10 ' || ses || ': "No se guardó", la misma alerta de hoy y una sola vez (' || v || ')', v = hoy and hoy <> 'ninguna' and pg_temp.avisos(c.co) = hoy);

    -- ── "Todavía no se guarda" a los 10 minutos del primer fallo ──
    c := latido.caso(); k := gen_random_uuid(); llave := case when ses = 'llave' then puerta.llave(c.g, c.k) end;
    begin
      perform puerta.como(c.g); perform public.report_rejected_op(k, c.s, 'log', 'Novedad', 'x', now() - interval '5 minutes', true); execute 'reset role';
      hoy := pg_temp.avisos(c.co); raise exception 'deshacer' using errcode = 'ZZ001';
    exception when sqlstate 'ZZ001' then null; end;
    perform puerta.manda(c.g, llave, k, 'log', puerta.novedad(c, k, 'falla XX000'), '5 minutes', puerta.contador('5 minutes'));
    v := pg_temp.avisos(c.co);
    if to_regclass('private.note_inbox') is not null then execute 'update private.note_inbox set first_failed_at = now() - interval ''9 minutes 59 seconds'', arrived_at = now() - interval ''10 minutes'' where id = $1' using k; end if;
    perform puerta.manda(c.g, llave, k, 'log', puerta.novedad(c, k, 'falla XX000'), '5 minutes', puerta.contador('5 minutes'));
    r := puerta.t(r, 'C10 ' || ses || ': al fallar y casi a los 10 minutos, ninguna alerta', v = 'ninguna' and pg_temp.avisos(c.co) = 'ninguna');
    if to_regclass('private.note_inbox') is not null then execute 'update private.note_inbox set first_failed_at = now() - interval ''10 minutes'' where id = $1' using k; end if;
    for i in 1..2 loop perform puerta.manda(c.g, llave, k, 'log', puerta.novedad(c, k, 'falla XX000'), '5 minutes', puerta.contador('5 minutes')); end loop;
    v := pg_temp.avisos(c.co);
    r := puerta.t(r, 'C10 ' || ses || ': a los 10 minutos, "Todavía no se guarda", la de hoy y una sola vez (' || v || ')', v = hoy and hoy like '%Todavía no se guarda%');
    begin
      j := puerta.manda(c.g, llave, k, 'log', puerta.novedad(c, k), '5 minutes', puerta.contador('5 minutes')); v := pg_temp.avisos(c.co);
      r := puerta.t(r, 'C10 ' || ses || ': cuando entra, se cierra sola con "Se guardó a las…" (' || v || ')', j ->> 'answer' = 'aplicada' and v like '%cerrada: Se guardó a las ' || private.hora(c.co, now()) || '. No se perdió.%');
      raise exception 'deshacer' using errcode = 'ZZ001', detail = r;
    exception when sqlstate 'ZZ001' then null; end;
    perform puerta.manda(c.g, llave, k, 'log', puerta.novedad(c, k, 'falla 22023'), '5 minutes', puerta.contador('5 minutes')); v := pg_temp.avisos(c.co);
    r := puerta.t(r, 'C10 ' || ses || ': si al final no se acepta, la misma alerta pasa a "No se guardó" (' || v || ')', v like '%No se guardó: Novedad de Beto abierta%' and v not like '%|%');
  end loop;

  -- ── Lo que hoy no avisa, tampoco por la puerta ──
  c := latido.caso(); k := gen_random_uuid();
  j := puerta.manda(c.g, null, k, 'evidence', jsonb_build_object('p_id', k, 'p_kind', 'log', 'p_ref_id', 'no es un registro', 'p_site_id', c.s, 'p_lat', 14.6, 'p_lng', -90.5), '5 minutes');
  r := puerta.t(r, 'C10 la ubicación de un registro que no entra no avisa (' || coalesce(j ->> 'answer', '') || ')', j ->> 'answer' = 'por_revisar' and pg_temp.avisos(c.co) = 'ninguna');
  -- Ya no está en ese sitio: no hay a quién avisar, y la respuesta queda igual.
  delete from public.post_handovers where actor_id = c.g; update public.guard_sites set active = false where guard_id = c.g; k := gen_random_uuid();
  j := puerta.manda(c.g, null, k, 'log', jsonb_build_object('p_id', k, 'p_site_id', 'no es un sitio', 'p_category', 'novedad', 'p_body', 'x'), '5 minutes');
  r := puerta.t(r, 'C10 si ya no tiene sitio, no hay aviso y la respuesta queda', j ->> 'answer' = 'por_revisar' and pg_temp.avisos(c.co) = 'ninguna' and puerta.dice(format('select answer from private.note_inbox where id = %L', k)) = 'por_revisar');

  raise exception E'\nINFORME los avisos de la puerta:%', r;
end $$;
