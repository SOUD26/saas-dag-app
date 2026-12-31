-- Lo que cada persona lee de una alerta y de quien va a cubrirla: lo dice el servidor y es lo que pasa (docs/disenos/una-alerta-no-se-calla-gratis.md).
-- Se corre desde la raíz del repositorio, sobre una copia de la réplica. Se deshace sola (INFORME). Esperado: todo "ok".
-- El sitio de prueba y las órdenes se leen de sus archivos, no se copian.
\set ON_ERROR_STOP on
\o /dev/null
begin;
\set sitio `sed -n '/^-- >>> SITIO DE PRUEBA/,/^-- <<< SITIO DE PRUEBA/p' supabase/tests/hecho_antes_y_despues.sql`
:sitio
\ir dos_conexiones/comun/turnos.sql
\set ordenes `sed -n '/^-- >>> ÓRDENES DE ALERTAS/,/^-- <<< ÓRDENES DE ALERTAS/p' supabase/tests/escalera_de_alertas.sql`
:ordenes

do $$
declare
  r text := ''; a uuid; b uuid; x public.alerts; y public.alerts; q text; v text; w text; n int; i int; j jsonb;
begin
  perform prueba.mundo();

  -- ---- Lo que la pantalla lee del servidor
  foreach q in array array['sup', 'mon', 'adm'] loop
    begin
      a := pg_temp.vacia(); v := pg_temp.tarjeta(q, a, 'close_warning');
      r := pg_temp.t(r, 'C101 ' || q || ' lee, antes de cerrar con el puesto vacío y sin nadie en camino, a los cuántos minutos vuelve y a quién le toca',
                     v = 'El puesto sigue sin guarda. Si la cierra, vuelve a sonar a los 30 minutos y le toca a monitoreo.', v);
      perform pg_temp.manda('sup', 'g2', 20); v := pg_temp.tarjeta(q, a, 'close_warning');
      r := pg_temp.t(r, 'C101 ... y con alguien en camino, que se le sigue esperando y hasta qué hora',
                     v = 'Garita sigue sin guarda y Guarda Dos llega a las ' || private.hora(prueba.u('empresa'), now() + interval '20 minutes') || '. Si la cierra, se le sigue esperando: si a esa hora no llegó, le suena a monitoreo.', v);
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;
  begin
    -- Lo que dice es lo que pasa.
    a := pg_temp.vacia(); v := pg_temp.cierra('sup', a); w := pg_temp.minutos(31); y := pg_temp.ultima();
    r := pg_temp.t(r, 'C101 ... y es lo que pasa: vuelve a los 30 minutos y le suena a monitoreo', v !~ 'ERROR' and w ~ '^30 .*mon' and y.step = 2, v || w || y.step);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.vacia(); v := pg_temp.recibe('g2'); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C101 con el puesto ya cubierto no hay advertencia', x.case_state = 'closed' or pg_temp.tarjeta('sup', a, 'close_warning') is null, v);
    b := pg_temp.nace('sin_senales', 'orange', 'garita-sitio', 'g1');
    r := pg_temp.t(r, 'C101 ... ni en una alerta que no es de puesto vacío', pg_temp.tarjeta('sup', b, 'close_warning') is null and pg_temp.tarjeta('sup', b, 'admin_only') is null and pg_temp.tarjeta('sup', b, 'unattended') = 'true', null);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 10); perform pg_temp.minutos(11); v := pg_temp.tarjeta('sup', a, 'admin_only'); w := pg_temp.cierra('sup', a);
    r := pg_temp.t(r, 'C101 quien no la puede cerrar lee por qué antes de tocar, con las mismas palabras del rechazo',
                   v = 'Quien iba a cubrir no llegó, así que esta alerta la cierra el administrador. Usted puede mandar a otra persona.' and w = 'ERROR 42501 ' || v, v || ' / ' || w);
    insert into public.guard_sites (guard_id, site_id, company_id) values (prueba.u('g3'), prueba.u('garita-sitio'), prueba.u('empresa'));
    w := pg_temp.recibe('g3'); v := pg_temp.tarjeta('sup', a, 'admin_only'); q := pg_temp.cierra('sup', a);
    r := pg_temp.t(r, 'C101 ... y si el puesto ya está cubierto no le ofrece mandar a nadie', v = 'Quien iba a cubrir no llegó, así que esta alerta la cierra el administrador.' and q = 'ERROR 42501 ' || v, w || v || ' / ' || q);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 20); j := pg_temp.tarjeta('mon', a, 'who')::jsonb;
    r := pg_temp.t(r, 'C102 la tarjeta dice quién va, hasta qué hora y que la vez sigue sin usar; nadie está "sin atender"',
                   j ->> 'name' = 'Guarda Dos' and (j ->> 'until')::timestamptz = now() + interval '20 minutes' and (j ->> 'valid')::boolean and not (j ->> 'moved')::boolean and pg_temp.tarjeta('mon', a, 'unattended') = 'false', j::text);
    v := pg_temp.otra_hora('g2', 30) || pg_temp.otra_hora('g2', 40); j := pg_temp.tarjeta('mon', a, 'who')::jsonb;
    r := pg_temp.t(r, 'C102 pide correrla otra vez: la tarjeta dice qué hora pide y por qué, y monitoreo puede decidir esperarlo',
                   v !~ 'ERROR' and not (j ->> 'valid')::boolean and (j ->> 'asked')::timestamptz = now() + interval '40 minutes' and j ->> 'asked_note' = 'Hay tráfico' and pg_temp.tarjeta('mon', a, 'wait') = 'true' and pg_temp.tarjeta('mon', a, 'unattended') = 'true', v || j::text);
    r := pg_temp.t(r, 'C102 ... el supervisor no, y lee quién decide y qué puede hacer', pg_temp.tarjeta('sup', a, 'wait') = 'false'
                   and pg_temp.tarjeta('sup', a, 'decides') = 'La hora ya se cambió una vez. Ahora decide monitoreo si la esperan. Usted puede mandar a otra persona.', pg_temp.tarjeta('sup', a, 'decides'));
    v := pg_temp.manda('mon', 'g2', 40, 'Lo espero'); w := (select o.body from public.push_outbox o where o.user_id = prueba.u('g2') and o.title like '%Lo esperan%' order by o.created_at desc limit 1);
    r := pg_temp.t(r, 'C102 monitoreo decide esperarlo: a quien va le llega hasta qué hora', v !~ 'ERROR' and w = 'Lo esperan hasta las ' || private.hora(prueba.u('empresa'), now() + interval '40 minutes') || '.', v || w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  -- Quien cubre monitoreo decide como monitoreo en el sitio que no lleva, y como supervisor en el suyo (private.acting_role).
  foreach q in array array['ajeno', 'suyo'] loop
    begin
      if q = 'ajeno' then delete from public.supervisor_sites where supervisor_id = prueba.u('sup2') and site_id = prueba.u('garita-sitio'); end if;
      insert into public.monitor_covers (company_id, user_id, granted_by, expires_at) values (prueba.u('empresa'), prueba.u('sup2'), prueba.u('adm'), now() + interval '12 hours');
      a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 20); perform pg_temp.otra_hora('g2', 30); perform pg_temp.otra_hora('g2', 40);
      x := pg_temp.al(a); v := pg_temp.tarjeta('sup2', a, 'wait'); w := pg_temp.manda('sup2', 'g2', 40, 'Lo espero'); y := pg_temp.al(a);
      r := pg_temp.t(r, 'C128 quien cubre monitoreo, en un sitio ' || q || case q when 'ajeno' then ': en el paso de monitoreo decide esperarlo y la alerta calla' else ': decide como supervisor, no le alcanza en el paso de monitoreo' end,
                     x.step = 2 and w !~ 'ERROR' and v = case q when 'ajeno' then 'true' else 'false' end and (private.alert_hold(y) is not null) = (q = 'ajeno'), x.step || v || w);
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;
  begin
    a := pg_temp.vacia(); perform pg_temp.manda('sup', 'sup', 20); perform pg_temp.otra_hora('sup', 30, 'sup');
    r := pg_temp.t(r, 'C102 quien cambia su propia hora no recibe un aviso de lo que él mismo hizo', not exists (select 1 from public.push_outbox o where o.title like '%Lo esperan%'), null);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 20); j := pg_temp.va('sup');
    r := pg_temp.t(r, 'C103 al mandar a alguien, la ventana sabe hasta qué hora se espera a quien ya va y a quién le sonaría', (j ->> 'until')::timestamptz = now() + interval '20 minutes' and not (j ->> 'moved')::boolean and j ->> 'next' = 'monitoreo', j::text);
    perform pg_temp.otra_hora('sup', 30); j := pg_temp.va('sup');
    r := pg_temp.t(r, 'C103 ... y que la hora ya se cambió una vez', (j ->> 'moved')::boolean and (j ->> 'until')::timestamptz = now() + interval '30 minutes', j::text);
    v := pg_temp.cierra('sup', a); j := pg_temp.va('sup');
    r := pg_temp.t(r, 'C103 ... también con la alerta cerrada', v !~ 'ERROR' and (j ->> 'moved')::boolean and j ->> 'next' = 'monitoreo', v || j::text);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  raise exception E'\nINFORME:%', r;
end $$;
