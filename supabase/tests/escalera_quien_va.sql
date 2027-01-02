-- Quien dijo que iba: qué pasa si no llega, si cambia su hora o si mandan a otra persona (docs/disenos/una-alerta-no-se-calla-gratis.md).
-- Se corre desde la raíz del repositorio, sobre una copia de la réplica. Se deshace sola (INFORME). Esperado: todo "ok".
-- El sitio de prueba y las órdenes se leen de sus archivos, no se copian.
\set ON_ERROR_STOP on
\o /dev/null
begin;
\ir dos_conexiones/comun/cupo_de_dos.sql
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

  begin
    a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 20); q := pg_temp.minutos(5); v := pg_temp.no_puede('g2'); w := pg_temp.minutos(0); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C17 "No puedo llegar" hace lo mismo que no cumplir: suena y sube un paso, sin esperar la hora', q = 'nadie' and w = '0 mon sup sup2' and x.step = 2 and private.alert_unattended(x), v || q || w || x.step);
    select o.title || ' / ' || o.body into v from public.push_outbox o where o.user_id = prueba.u('mon') and o.data ? 'ring' order by o.created_at desc, o.id limit 1;
    r := pg_temp.t(r, 'C17 ... y el aviso dice quién y por qué', v ~ 'Guarda Dos no puede llegar a Garita' and v ~* 'motivo: ', v);
    v := pg_temp.tarjeta('sup', a, 'who')::jsonb ->> 'note';
    r := pg_temp.t(r, 'C17 ... y la alerta muestra el motivo de quien no llega, no lo que escribió quien lo mandó', v = 'Accidente o avería', v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    insert into public.guard_sites (guard_id, site_id, company_id) values (prueba.u('g3'), prueba.u('garita-sitio'), prueba.u('empresa'));
    a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 20); perform pg_temp.minutos(2); v := pg_temp.manda('sup', 'g3', 10); w := pg_temp.minutos(5); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C19 lo cambian por alguien que llega antes: calla, la vez sigue sin gastar y al primero le llega "Ya no vaya"',
                   w = 'nadie' and x.attend_by = prueba.u('g3') and not x.attend_moved and pg_temp.ya_no('g2') = 1 and pg_temp.ya_no('g3') = 0, v || w || pg_temp.ya_no('g2'));
    v := pg_temp.manda('sup', 'g2', 30); w := pg_temp.minutos(29); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C19 ... y por alguien que llega después, la primera vez: calla hasta su hora y gasta la vez', w = 'nadie' and x.attend_by = prueba.u('g2') and x.attend_moved and x.step = 1 and pg_temp.ya_no('g3') = 1, v || w || x.step);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  foreach q in array array['lo desactivan', 'le quitan el sitio', 'le cancelan el turno'] loop
    begin
      a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 30); perform pg_temp.minutos(5);
      v := case q when 'lo desactivan' then pg_temp.haz('datos: update public.profiles set active = false where id = prueba.u(''g2'')')
                  when 'le quitan el sitio' then pg_temp.haz('datos: update public.guard_sites set active = false where guard_id = prueba.u(''g2'') and site_id = prueba.u(''garita-sitio'')')
                  else pg_temp.haz(format('datos: update public.shifts set cancelled = true where id = %L', pg_temp.ida())) end;
      w := pg_temp.minutos(1); x := pg_temp.al(a);
      r := pg_temp.t(r, 'C20 a quien iba ' || q || ': en un minuto vuelve a sonar y sube', w ~ '^[01] mon sup sup2$' and x.step = 2 and private.alert_unattended(x), coalesce(v, '') || w || x.step);
      select string_agg(o.title || ' / ' || o.body, ' | ') into v from public.push_outbox o where o.user_id = prueba.u('g2') and o.title ~ 'Ya no vaya';
      r := pg_temp.t(r, 'C20 ... y a él le llega el porqué', case q when 'lo desactivan' then v is null when 'le quitan el sitio' then v ~ 'ya no tiene asignado el sitio Sitio Uno' else v ~ 'terminó o fue cancelado' end, v);
      n := private.cover_arrival_tick(); n := private.cover_arrival_tick();
      r := pg_temp.t(r, 'C20 ... y se le avisa una sola vez: el reloj no lo vuelve a mirar (' || q || ')', n = 0, n::text);
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  begin
    a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 20); perform pg_temp.minutos(15); v := pg_temp.llega('g2') || pg_temp.recibe('g2'); w := pg_temp.minutos(2); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C49 quien iba ya está en el puesto: sale "Cubierto" y no "volvió sola"', w = 'nadie' and x.attend_state = 'cumplido' and not private.alert_unattended(x) and pg_temp.historia(a, '%Guarda Dos%') and not pg_temp.historia(a, '%volvió%'),
                   v || w || (select string_agg(m.body, ' | ' order by m.created_at) from public.alert_messages m where m.alert_id = a));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    -- Ese puesto tiene un guarda y le falta otro: "Falta un guarda en el puesto" no es una alerta de puesto vacío, pero sí del mismo puesto.
    perform pg_temp.de_dos(); v := pg_temp.manda('sup', 'g2', 5); w := pg_temp.corre(null, 6); x := pg_temp.ultima();
    r := pg_temp.t(r, 'C50 dijo que cubría y no llegó, sin otra alerta que suba por eso: nace roja en el primer paso', w ~ '^[56] sup sup2$' and x.kind = 'quien_cubria_no_llego' and x.severity = 'red' and x.step = 1, v || w || coalesce(x.kind || x.step, 'sin alerta'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    perform pg_temp.de_dos(); v := pg_temp.manda('sup', 'g2', 10); w := pg_temp.corre(null, 11); x := pg_temp.ultima();
    r := pg_temp.t(r, 'C50 ... si a ese puesto ya le faltaba un guarda desde hace más de 8 minutos, sigue con esos minutos', w ~ '^1[01] mon sup sup2$' and x.kind = 'quien_cubria_no_llego' and x.step = 2, v || w || coalesce(x.kind || x.step, 'sin alerta'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 10); w := pg_temp.minutos(11); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C50 ... con otra abierta: sube esa y no nace una segunda', w ~ '^1[01] mon sup sup2$' and x.step = 2 and pg_temp.abiertas() = 1 and (select count(*) = 1 from public.alerts), w || x.step || pg_temp.abiertas());
    foreach q in array array['sup', 'mon'] loop
      v := pg_temp.cierra(q, a);
      r := pg_temp.t(r, 'C65 quien iba no llegó: ' || q || ' no la puede cerrar y lee por qué', v ~ '^ERROR' and v like '%Quien iba a cubrir no llegó, así que esta alerta la cierra el administrador. Usted puede mandar a otra persona.', v);
    end loop;
    begin
      v := pg_temp.cierra('adm', a); r := pg_temp.t(r, 'C65 ... el administrador sí', v !~ 'ERROR' and (pg_temp.al(a)).case_state = 'closed', v);
      q := r; raise exception using errcode = 'P0F03';
    exception when sqlstate 'P0F03' then r := q; end;
    insert into public.guard_sites (guard_id, site_id, company_id) values (prueba.u('g3'), prueba.u('garita-sitio'), prueba.u('empresa'));
    v := pg_temp.recibe('g3'); w := pg_temp.minutos(1); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C65 ... y si otro recibe el puesto, queda por decidir', w = 'nadie' and x.review_pending and x.case_state <> 'closed' and x.case_no is not null, v || w || x.case_state || x.review_pending);
    perform pg_temp.minutos(1); perform pg_temp.entrega('g3'); w := pg_temp.minutos(6); y := pg_temp.ultima();
    r := pg_temp.t(r, 'C73 el puesto se vacía antes de 30 minutos: nace otra y hereda el paso', w ~ '^[56] mon sup sup2$' and y.id <> a and y.step = 2, w || y.step);
    v := pg_temp.cierra('sup', a); w := pg_temp.cierra('sup', y.id);
    r := pg_temp.t(r, 'C73 ... la nueva la cierran los de siempre y la anterior solo el administrador', v ~ '^ERROR' and w !~ 'ERROR' and (pg_temp.al(y.id)).case_state = 'closed', v || w);
    v := pg_temp.cierra('adm', a); r := pg_temp.t(r, 'C73 ... y él sí puede', v !~ 'ERROR', v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.nace('sin_senales', 'red', 'garita-sitio', 'g1', 'garita', 'presence'); perform pg_temp.suena(); v := pg_temp.voy('sup', a, 20); perform pg_temp.corre(a, 3); perform pg_temp.suena();
    b := pg_temp.nace('sin_ubicacion', 'orange', 'garita-sitio', 'g1', 'garita', 'presence'); w := pg_temp.suena(b); x := pg_temp.al(a); y := pg_temp.al(b);
    r := pg_temp.t(r, 'C72 alguien va por un guarda sin señales y nace otra del mismo guarda: hereda quién va y su hora', w = 'nadie' and y.attend_by = prueba.u('sup') and y.attend_eta = x.attend_eta and private.alert_hold(y) is not null, v || w || coalesce(y.attend_state, '-'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 20); perform pg_temp.suena();
    update public.site_posts set guards_required = 1 where id = prueba.u('porton'); b := pg_temp.nace('puesto_sin_guarda', 'red', 'porton-sitio', null, 'porton', 'relief'); w := pg_temp.suena(b); y := pg_temp.al(b);
    r := pg_temp.t(r, 'C72 ... alguien va a un puesto y nace la de otro puesto: suena', w = 'sup sup2' and y.attend_state is null, w || coalesce(y.attend_state, '-'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  foreach q in array array['g2', 'sup', 'mon', 'adm'] loop
    begin
      a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 20); perform pg_temp.atrasa('g2', 25); perform pg_temp.minutos(15);
      v := pg_temp.otra_hora(q, 40); w := pg_temp.minutos(0); x := pg_temp.al(a);
      r := pg_temp.t(r, 'C76 la segunda hora la pide ' || q || ': suena de una vez, no a la hora prometida, vuelve a su color y sube un paso', w = '0 mon sup sup2' and x.step = 2 and x.severity = 'red' and private.alert_unattended(x), v || w || x.step);
      select o.body into v from public.push_outbox o where o.user_id = prueba.u('mon') and o.data ? 'ring' order by o.created_at desc, o.id limit 1;
      r := pg_temp.t(r, 'C76 ... y el aviso le pide decidir', v ~ 'Guarda Dos iba a llegar a las (\d\d/\d\d )?\d\d:\d\d y ahora dice que a las (\d\d/\d\d )?\d\d:\d\d\. Motivo: .*\. Decida: esperar a Guarda Dos o mandar a otra persona\.', v);
      v := pg_temp.otra_hora('g2', 42) || pg_temp.otra_hora('sup', 43); w := pg_temp.minutos(0); x := pg_temp.al(a);
      r := pg_temp.t(r, 'C76 ... quien va y el supervisor no pueden decidir esperarlo, y pedirlo otra vez no sube otro paso', w = 'nadie' and x.step = 2 and private.alert_unattended(x) and v ~ 'Le van a decir si lo esperan o si va otra persona', v || w || x.step);
      v := pg_temp.otra_hora(case when q in ('g2', 'mon') then 'mon' else 'adm' end, 40); w := pg_temp.minutos(39); x := pg_temp.al(a);
      r := pg_temp.t(r, 'C78 ... quien decide lo espera: calla hasta esa hora', v !~ 'ERROR' and w = 'nadie' and x.step = 2 and private.alert_hold(x) is not null, v || w || x.step);
      if q in ('g2', 'sup') then
        w := pg_temp.minutos(2); x := pg_temp.al(a); r := pg_temp.t(r, 'C78 ... no llega: suena y sube', w ~ '^[12] adm mon sup sup2' and x.step = 3, w || x.step);
      else
        v := pg_temp.atrasa('g2', 20); w := pg_temp.minutos(0); x := pg_temp.al(a); r := pg_temp.t(r, 'C78 ... pide otra: suena y sube', w = '0 adm mon sup sup2' and x.step = 3, v || w || x.step);
        v := pg_temp.llega('g2') || pg_temp.recibe('g2'); w := pg_temp.minutos(1); x := pg_temp.al(a);
        r := pg_temp.t(r, 'C78 ... y llega mientras nadie había decidido: vale su llegada', w = 'nadie' and x.attend_state = 'cumplido' and v !~ 'ERROR', v || w || coalesce(x.attend_state, '-'));
      end if;
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  foreach q in array array['sup', 'adm'] loop
    begin
      insert into public.guard_sites (guard_id, site_id, company_id) values (prueba.u('g3'), prueba.u('garita-sitio'), prueba.u('empresa'));
      a := pg_temp.vacia(); perform pg_temp.manda(q, 'g2', 20); v := pg_temp.manda('mon', 'g3', 15); perform pg_temp.atrasa('g2', 25); w := pg_temp.manda('mon', 'g3', 15);
      r := pg_temp.t(r, 'C77 lo mandó ' || q || ': monitoreo no lo cambia antes de correr la hora ni con la primera hora corrida', v ~ '^ERROR' and w ~ '^ERROR' and pg_temp.ya_no('g2') = 0, v || w);
      perform pg_temp.atrasa('g2', 40); perform pg_temp.minutos(0);
      begin
        v := pg_temp.haz(format('mon: select public.shift_cover(%L, prueba.u(''g3''), null, ''Lo mando yo'', now() + interval ''15 minutes'')', pg_temp.ida())); w := pg_temp.minutos(1);
        r := pg_temp.t(r, 'C77 ... desde que suena por la segunda, sí, sin confirmar, y al primero le llega "Ya no vaya"', v !~ 'ERROR' and w = 'nadie' and (pg_temp.al(a)).attend_by = prueba.u('g3') and pg_temp.ya_no('g2') = 1, v || w || pg_temp.ya_no('g2'));
        w := r; raise exception using errcode = 'P0F03';
      exception when sqlstate 'P0F03' then r := w; end;
      v := pg_temp.otra_hora('adm', 30); w := pg_temp.manda('mon', 'g3', 15);
      r := pg_temp.t(r, 'C77 ... y si ya decidieron esperarlo, se rechaza otra vez', v !~ 'ERROR' and w ~ '^ERROR', v || w);
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  foreach q in array array['antes', 'ya sonó', 'ya va otro', 'dos veces', 'y después no puede'] loop
    begin
      insert into public.guard_sites (guard_id, site_id, company_id) values (prueba.u('g3'), prueba.u('garita-sitio'), prueba.u('empresa'));
      a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 10);
      if q = 'antes' then
        perform pg_temp.minutos(8); v := pg_temp.tarde('g2', 'aviso1', 20, 6); w := pg_temp.minutos(19); x := pg_temp.al(a);
        r := pg_temp.t(r, 'C80 "Me atraso" guardado sin señal entra antes de la hora: cuenta', v like '%"answer": "callada"%' and w = 'nadie' and x.attend_moved, v || w);
      elsif q = 'ya sonó' then
        perform pg_temp.minutos(12); v := pg_temp.tarde('g2', 'aviso1', 20, 6); w := pg_temp.minutos(0); x := pg_temp.al(a);
        r := pg_temp.t(r, 'C80 ... entra cuando ya sonó: no calla, queda como pedido y se le dice', v like '%"answer": "pedida"%' and v like '%Su aviso llegó cuando la alerta ya había sonado. Le van a decir si lo esperan o si va otra persona.%'
                       and private.alert_unattended(x) and x.step = 2 and exists (select 1 from public.shift_cover_eta t where t.event_id = x.cover_event and t.asked_eta is not null), v || w || x.step);
      elsif q = 'ya va otro' then
        perform pg_temp.minutos(3); perform pg_temp.manda('sup', 'g3', 5); perform pg_temp.minutos(1); v := pg_temp.tarde('g2', 'aviso1', 20, 2); x := pg_temp.al(a);
        r := pg_temp.t(r, 'C80 ... entra cuando ya mandaron a otro: no cuenta y se le dice', v like '%"answer": "ya_no_va"%' and v like '%Ya no vaya a Garita: va otra persona.%' and x.attend_by = prueba.u('g3') and not x.attend_moved, v);
      elsif q = 'dos veces' then
        perform pg_temp.minutos(3); perform pg_temp.tarde('g2', 'aviso1', 20, 2); v := pg_temp.tarde('g2', 'aviso1', 20, 2); w := pg_temp.minutos(1); x := pg_temp.al(a);
        r := pg_temp.t(r, 'C80 ... entra dos veces: vale una', v like '%"already": true%' and w = 'nadie' and x.step = 1, v || w || x.step);
      else
        perform pg_temp.minutos(8); perform pg_temp.tarde('g2', 'aviso1', 20, 6);
        v := pg_temp.haz(format('g2: select public.cover_cant_arrive(%L, ''averia'', null, now() - interval ''4 minutes'')', pg_temp.ida())); w := pg_temp.minutos(0); x := pg_temp.al(a);
        r := pg_temp.t(r, 'C80 ... "Me atraso" y después "No puedo llegar", los dos sin señal: vale el último', v !~ 'ERROR' and w = '0 mon sup sup2' and x.step = 2, v || w || x.step);
      end if;
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  begin
    perform pg_temp.de_dos(); perform pg_temp.manda('sup', 'g2', 10); v := pg_temp.atrasa('g2', 20); w := pg_temp.corre(null, 1);
    r := pg_temp.t(r, 'C81 corre la hora sin alerta abierta: callada', v like '%"answer": "callada"%' and w = 'nadie', v || w);
    begin
      perform pg_temp.entrega(); w := pg_temp.minutos(6); x := pg_temp.ultima();
      v := pg_temp.t(r, 'C81 ... y la alerta del puesto, que nace después, nace con la vez gastada', x.kind in ('puesto_sin_guarda', 'sitio_sin_guarda') and x.attend_moved, w || x.kind || x.attend_moved);
      raise exception using errcode = 'P0F03';
    exception when sqlstate 'P0F03' then r := v; end;
    v := pg_temp.atrasa('g2', 40); w := pg_temp.corre(null, 0); x := pg_temp.ultima();
    r := pg_temp.t(r, 'C81 ... y la segunda, sin ninguna alerta: nace "Dijo que cubría y no ha llegado" en su primer paso', w = '0 sup sup2' and x.kind = 'quien_cubria_no_llego' and x.step = 1, v || w || x.kind || x.step);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 20); perform pg_temp.minutos(1);
    v := pg_temp.haz(format('sup: select public.shift_cover(%L, prueba.u(''g2''), null, ''Llega más tarde'', now() + interval ''30 minutes'')', pg_temp.ida())); w := pg_temp.minutos(25); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C82 la app anterior vuelve a elegir a la misma persona: corre la hora una vez, callada', v !~ 'ERROR' and w = 'nadie' and x.attend_moved and x.step = 1, v || w || x.step);
    v := pg_temp.haz(format('sup: select public.shift_cover(%L, prueba.u(''g2''), null, ''Llega más tarde'', now() + interval ''30 minutes'')', pg_temp.ida())); w := pg_temp.minutos(0); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C82 ... la segunda, sin error en esa pantalla, le suena al paso siguiente', v !~ 'ERROR' and w = '0 mon sup sup2' and x.step = 2, v || w || x.step);
    v := pg_temp.llega('g2'); w := pg_temp.no_puede('g2');
    r := pg_temp.t(r, 'C82 ... y "Llegué" y "No puedo llegar" le contestan lo de siempre', v like '%"ok": true%' and w ~ 'ERROR|"ok"', v || w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  foreach q in array array['va otro', 'ya tiene guarda', 'se quedó sin sitio'] loop
    begin
      update public.profiles set phone = '+50255550100' where id = prueba.u('sup');
      insert into public.guard_sites (guard_id, site_id, company_id) values (prueba.u('g3'), prueba.u('garita-sitio'), prueba.u('empresa')), (prueba.u('g3'), prueba.u('porton-sitio'), prueba.u('empresa'));
      a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 20); perform pg_temp.minutos(2);
      v := case q when 'va otro' then pg_temp.manda('sup', 'g3', 10) when 'ya tiene guarda' then coalesce(pg_temp.pasa_turno(prueba.u('turno1'), prueba.u('g3'))::text, '') || pg_temp.recibe('g3')
                  else pg_temp.haz('datos: update public.guard_sites set active = false where guard_id = prueba.u(''g2'') and site_id = prueba.u(''garita-sitio'')') end;
      j := pg_temp.haz('g2: select public.my_cover_off()')::jsonb -> 0 -> 'my_cover_off';
      select o.title || '|' || o.body into v from public.push_outbox o where o.user_id = prueba.u('g2') and o.title like '%Ya no vaya%' order by o.created_at desc limit 1;
      r := pg_temp.t(r, 'C83 "Ya no vaya" porque ' || q || ': la notificación y la tarjeta dicen lo mismo, con a quién llamar', v = (j ->> 'title') || '|' || (j ->> 'body') and j ->> 'call' = 'su supervisor' and v like '%Llame a su supervisor para nuevas instrucciones.%', coalesce(v, '-') || ' ≠ ' || coalesce(j::text, '-'));
      r := pg_temp.t(r, 'C83 ... y dice la causa', v ~ case q when 'va otro' then 'va otra persona' when 'ya tiene guarda' then 'Guarda Tres recibió el puesto a las' else 'ya no tiene asignado el sitio' end, v);
      if q = 'va otro' then
        w := pg_temp.haz(format('g3: select public.my_cover_off_close(%L)', j ->> 'event_id')); v := pg_temp.haz(format('g2: select public.my_cover_off_close(%L)', j ->> 'event_id'));
        r := pg_temp.t(r, 'C84 la cierra él y no otro, y no vuelve a salir', w ~ 'Ese aviso no es suyo' and v !~ 'ERROR' and pg_temp.haz('g2: select public.my_cover_off()') !~ 'Ya no vaya', w || v);
      elsif q = 'ya tiene guarda' then
        perform pg_temp.recibe('g2', 'porton'); r := pg_temp.t(r, 'C84 ... si recibe otro puesto, desaparece', pg_temp.haz('g2: select public.my_cover_off()') !~ 'Ya no vaya');
      else
        update public.site_posts set guards_required = 1 where id = prueba.u('porton'); perform pg_temp.nace('puesto_sin_guarda', 'red', 'porton-sitio', null, 'porton', 'relief');
        v := pg_temp.manda('sup', 'g2', 20, 'Vaya allá', 'porton'); r := pg_temp.t(r, 'C84 ... si lo mandan a otro puesto, desaparece', v !~ 'ERROR' and pg_temp.haz('g2: select public.my_cover_off()') !~ 'Ya no vaya', v);
      end if;
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;
  begin
    update public.profiles set phone = null where role = 'supervisor';
    a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 20); perform pg_temp.minutos(1); v := pg_temp.manda('adm', 'adm', 15);
    j := pg_temp.haz('g2: select public.my_cover_off()')::jsonb -> 0 -> 'my_cover_off';
    r := pg_temp.t(r, 'C84 sin supervisor con teléfono, le dice que llame a la administración', j ->> 'call' = 'la administración' and j ->> 'body' like '%va otra persona. Llame a la administración para nuevas instrucciones.', v || coalesce(j::text, '-'));
    perform pg_temp.minutos(1); v := pg_temp.manda('sup', 'g2', 10); j := pg_temp.haz('adm: select public.my_cover_off()')::jsonb -> 0 -> 'my_cover_off';
    r := pg_temp.t(r, 'C84 ... y a un administrador no le dice que llame, le dice quién lo cambió', j -> 'call' is null and j ->> 'body' = 'Ya no vaya a Garita: va otra persona. Lo cambió Supervisor Uno.', v || coalesce(j::text, '-'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  foreach q in array array['esperan', 'llega', 'no llega'] loop
    begin
      insert into public.guard_sites (guard_id, site_id, company_id) values (prueba.u('g3'), prueba.u('garita-sitio'), prueba.u('empresa'));
      a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 20); perform pg_temp.atrasa('g2', 25); perform pg_temp.minutos(5); v := pg_temp.manda('sup', 'g3', 35); w := pg_temp.minutos(0); x := pg_temp.al(a);
      r := pg_temp.t(r, 'C85 con la vez usada lo cambian por alguien que llega más tarde: va el nuevo, al otro "Ya no vaya", sube un paso y suena', w = '0 mon sup sup2' and x.step = 2 and pg_temp.ya_no('g2') = 1 and x.attend_by = prueba.u('g3'), v || w || x.step || pg_temp.ya_no('g2'));
      select o.body into v from public.push_outbox o where o.user_id = prueba.u('mon') and o.data ? 'ring' order by o.created_at desc, o.id limit 1;
      r := pg_temp.t(r, 'C85 ... y el aviso nombra a los dos', v ~ 'Guarda Tres va a Garita en lugar de Guarda Dos y llega a las (\d\d/\d\d )?\d\d:\d\d, más tarde que lo prometido \((\d\d/\d\d )?\d\d:\d\d\)\. La mandó Supervisor Uno\. Motivo: .*\. Decida: esperar a Guarda Tres o mandar a otra persona\.', v);
      if q = 'esperan' then
        v := pg_temp.otra_hora('mon', 35, 'g3'); w := pg_temp.minutos(34); r := pg_temp.t(r, 'C85 ... deciden esperarlo: calla hasta su hora', v !~ 'ERROR' and w = 'nadie', v || w);
      elsif q = 'llega' then
        perform pg_temp.minutos(4); v := pg_temp.llega('g3') || pg_temp.recibe('g3'); w := pg_temp.minutos(1); r := pg_temp.t(r, 'C85 ... nadie decide y llega: vale', v !~ 'ERROR' and w = 'nadie' and (pg_temp.al(a)).attend_state = 'cumplido', v || w);
      else
        perform pg_temp.minutos(36); x := pg_temp.al(a); r := pg_temp.t(r, 'C85 ... nadie decide y no llega: queda como que no llegó', x.cover_failed and pg_temp.historia(a, 'Guarda Tres iba a llegar%no llegó%'), x.cover_failed::text);
      end if;
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  foreach q in array array['no llega', 'no llega, con la vez usada', 'avisa', 'avisa, con la vez usada'] loop
    begin
      insert into public.guard_sites (guard_id, site_id, company_id) values (prueba.u('g3'), prueba.u('garita-sitio'), prueba.u('empresa'));
      a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 8); if q like '%usada' then perform pg_temp.atrasa('g2', 10); end if;
      if q like 'avisa%' then perform pg_temp.no_puede('g2'); else perform pg_temp.minutos(11); end if;
      y := pg_temp.al(a); perform pg_temp.minutos(0); v := pg_temp.manda('sup', 'g3', 40); w := pg_temp.minutos(39); x := pg_temp.al(a);
      r := pg_temp.t(r, 'C86 quien iba ' || q || ', y mandan a otro que llega más tarde: calla hasta la hora del nuevo, en el paso al que subió y con la vez como estaba',
                     v !~ 'ERROR' and w = 'nadie' and y.step = 2 and x.step = 2 and x.attend_by = prueba.u('g3') and x.attend_moved = (q like '%usada'), v || w || y.step || x.step || x.attend_moved);
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  begin
    a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 20); perform pg_temp.atrasa('g2', 25);
    begin
      perform pg_temp.sin_oido('mon'); v := pg_temp.atrasa('g2', 40);
      w := pg_temp.t(r, 'C88 en un sitio donde monitoreo no puede oír, dice que decide la administración', v like '%Se avisó a la administración, que decide%', v);
      raise exception using errcode = 'P0F03';
    exception when sqlstate 'P0F03' then r := w; end;
    v := pg_temp.atrasa('g2', 40); r := pg_temp.t(r, 'C88 con la alerta en el supervisor, dice que decide monitoreo', v like '%Se avisó a monitoreo, que decide%', v);
    v := pg_temp.otra_hora('mon', 40); v := pg_temp.atrasa('g2', 42); r := pg_temp.t(r, 'C88 ... y con monitoreo, que decide la administración', v like '%Se avisó a la administración, que decide%', v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.vacia(); v := pg_temp.manda('sup', 'g2', 20) || pg_temp.otra_hora('sup', 30); x := pg_temp.al(a); v := v || pg_temp.cierra('sup', a); w := pg_temp.minutos(31); y := pg_temp.ultima();
    r := pg_temp.t(r, 'C79 la alerta se cierra y vuelve: la vez sigue usada', v !~ 'ERROR' and x.attend_moved and y.id <> a and y.attend_moved and y.step = 2, v || w || y.step);
    v := pg_temp.manda('mon', 'g2', 20, 'Lo espero') || pg_temp.otra_hora('sup', 30); w := pg_temp.minutos(0); y := pg_temp.ultima();
    r := pg_temp.t(r, 'C79 ... y correrla otra vez suena y sube', v !~ 'ERROR' and y.step = 3 and w ~ 'adm', v || w || y.step);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    insert into public.guard_sites (guard_id, site_id, company_id) values (prueba.u('g3'), prueba.u('garita-sitio'), prueba.u('empresa'));
    a := pg_temp.vacia(); v := pg_temp.manda('sup', 'g2', 20) || pg_temp.otra_hora('sup', 30) || pg_temp.recibe('g3'); perform pg_temp.minutos(3); v := v || pg_temp.entrega('g3'); w := pg_temp.minutos(8); y := pg_temp.ultima();
    r := pg_temp.t(r, 'C79 ... nace otra del mismo puesto antes de 30 minutos: nace con la vez usada', v !~ 'ERROR' and y.id <> a and y.case_state = 'open' and y.attend_moved, v || w || y.case_state);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    update public.site_posts set guards_required = 1 where id = prueba.u('porton'); insert into public.guard_sites (guard_id, site_id, company_id) values (prueba.u('g3'), prueba.u('porton-sitio'), prueba.u('empresa'));
    v := coalesce(pg_temp.haz(prueba.turno_porton('porton-tarde', 'g3')), ''); q := pg_temp.minutos(18); n := pg_temp.abiertas('porton');
    v := v || pg_temp.manda('mon', 'g2', 15, 'Va para allá', 'porton'); perform pg_temp.suena(); w := pg_temp.minutos(14);
    r := pg_temp.t(r, 'C99 el del turno no llega, a los 18 minutos mandan a otro para 15 después: callada hasta esa hora aunque se cumplan los 30 sin guarda', v !~ 'ERROR' and n = 1 and w = 'nadie', v || q || ' / ' || w || n);
    v := pg_temp.haz(format('g2: select public.shift_cover_arrive(%L, 14.6, -90.5)', pg_temp.ida('porton'))) || pg_temp.recibe('g2', 'porton'); w := pg_temp.minutos(15);
    r := pg_temp.t(r, 'C99 ... llega a su hora: no vuelve a sonar', v !~ 'ERROR' and w = 'nadie', v || w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.nace('relevo_no_llego', 'orange', 'garita-sitio', 'g2', 'garita', 'relief'); w := pg_temp.corre(a, 10); b := pg_temp.nace('puesto_sin_guarda', 'red', 'garita-sitio', null, 'garita', 'relief');
    v := pg_temp.corre(a, 1, 1); x := pg_temp.al(a); select count(*) into n from public.alerts z where z.post_id = prueba.u('garita') and z.case_state <> 'closed';
    r := pg_temp.t(r, 'C100 una roja del puesto con una naranja de 10 minutos ya abierta: no retrasa nada, a monitoreo le suena de una vez', v ~ 'mon' and exists (select 1 from public.alerts z where z.post_id = prueba.u('garita') and z.severity = 'red' and z.step = 2 and z.case_state <> 'closed'), w || ' / ' || v || n || coalesce(b::text, 'junta'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- La administración le cierra el turno a quien se fue (naranja por decidir, sin pasar a administración), mandan a Guarda Dos y otro recibe.
  foreach q in array array['g1', 'g3'] loop
    begin
      insert into public.guard_sites (guard_id, site_id, company_id) values (prueba.u('g3'), prueba.u('garita-sitio'), prueba.u('empresa')) on conflict do nothing;
      v := pg_temp.haz(format('adm: select public.duty_close_by_admin(%L, ''Se fue sin entregar'')', (select h.id from public.post_handovers h
             where h.post_id = prueba.u('garita') and h.actor_id = prueba.u('g1') and h.kind = 'reception' order by h.created_at desc limit 1)));
      perform pg_temp.minutos(1); v := v || pg_temp.manda('mon', 'g2', 15); perform pg_temp.minutos(1);
      select count(*) into n from public.alerts z where z.post_id = prueba.u('garita') and z.attend_state = 'en_camino' and z.case_state = 'open';
      r := pg_temp.t(r, 'C130 mandan a uno a cubrir un puesto cuya alerta no ha pasado a administración: va en camino', v !~ 'ERROR' and n > 0, v || n);
      perform pg_temp.dale_turno(prueba.u(q), prueba.u('garita'));
      v := pg_temp.haz(q || ': ' || prueba.inicia(q, 'garita-sitio', 'inicia-c130')) || pg_temp.recibe(q); perform pg_temp.minutos(1);
      select string_agg(concat_ws(' ', z.kind, z.case_state, z.attend_state, z.cover_state, z.attend_name), ' / ') into w from public.alerts z where z.post_id = prueba.u('garita');
      r := pg_temp.t(r, 'C130 ... otro recibe (' || q || '): resuelta o cerrada, nadie va en camino, ni en la tarjeta ni en los contactos',
        v !~ 'ERROR' and not exists (select 1 from public.alerts z where z.post_id = prueba.u('garita') and not private.relief_case_open(z)
          and (pg_temp.tarjeta('adm', z.id, 'who') is not null or (pg_temp.haz(format('adm: select public.alert_contacts(%L) -> ''cover'' ->> ''state'' as v', z.id))::jsonb -> 0 ->> 'v') is not distinct from 'en_camino')), v || w);
      r := pg_temp.t(r, 'C130 ... y la que queda por decidir dice que lo cubre quien recibió, con su teléfono y no el de quien iba',
        exists (select 1 from public.alerts z where z.post_id = prueba.u('garita') and z.review_pending and z.attend_state = 'cumplido')
        and not exists (select 1 from public.alerts z where z.post_id = prueba.u('garita') and z.review_pending and z.case_state <> 'closed'
          and (z.attend_state = 'en_camino' or z.cover_state = 'en_camino' or z.attend_state = 'cumplido' and (z.attend_by is distinct from prueba.u(q) or z.attend_name is distinct from (select f.full_name from public.profiles f where f.id = prueba.u(q))))), w);
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  -- Por qué la tiene la administración, cuando la pasó el sistema.
  begin
    a := pg_temp.vacia(); perform pg_temp.minutos(30); v := pg_temp.tarjeta('adm', a, 'passed'); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C131 nadie la atiende y sube: dice que nadie la atendió a tiempo', x.step = 3 and v = 'Pasó sola a administración: nadie la atendió a tiempo.', x.step || coalesce(v, '-'));
    v := pg_temp.manda('sup', 'g2', 20); v := v || pg_temp.llega('g2'); v := v || pg_temp.recibe('g2'); perform pg_temp.minutos(1); v := v || pg_temp.entrega('g2'); w := pg_temp.minutos(8); y := pg_temp.ultima();
    r := pg_temp.t(r, 'C131 ... la cubren, el puesto vuelve a quedar vacío y nace otra ya con administración: dice que sigue la anterior, no que nadie la atendió',
      v !~ 'ERROR' and y.id <> a and y.case_state = 'escalated' and pg_temp.tarjeta('adm', y.id, 'passed') = 'Viene de otra alerta del mismo problema, que ya tenía la administración.', v || w || y.case_state || coalesce(pg_temp.tarjeta('adm', y.id, 'passed'), '-'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.vacia(); v := pg_temp.manda('sup', 'sup', 20); v := v || pg_temp.llega('sup'); w := pg_temp.minutos(1); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C131 el supervisor va y llega: pasó a administración para decidir, porque el puesto ya está cubierto',
      v !~ 'ERROR' and x.case_state = 'escalated' and pg_temp.tarjeta('adm', a, 'passed') = 'Puesto cubierto: falta decidir si fue falta.', v || w || x.case_state || coalesce(pg_temp.tarjeta('adm', a, 'passed'), '-'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.vacia(); v := pg_temp.manda('mon', 'g2', 10); perform pg_temp.minutos(13); q := pg_temp.tarjeta('adm', a, 'passed'); w := (pg_temp.al(a)).case_state;
    if w = 'open' then v := v || pg_temp.manda('mon', 'g2', 5); perform pg_temp.minutos(7); q := pg_temp.tarjeta('adm', a, 'passed'); w := (pg_temp.al(a)).case_state; end if;
    r := pg_temp.t(r, 'C131 subió porque quien iba no llegó: dice quién y a qué hora', w = 'escalated' and q ~ 'iba a llegar a Garita a las .* y no llegó\.$', v || w || coalesce(q, '-'));
    insert into public.guard_sites (guard_id, site_id, company_id) values (prueba.u('g3'), prueba.u('garita-sitio'), prueba.u('empresa')) on conflict do nothing;
    v := pg_temp.recibe('g3'); perform pg_temp.minutos(1); q := pg_temp.tarjeta('adm', a, 'passed');
    r := pg_temp.t(r, 'C131 ... y cuando otro recibe el puesto deja de decir que sigue sin guarda', v !~ 'ERROR' and q = 'Puesto cubierto: falta decidir si fue falta.', v || coalesce(q, '-'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  -- Sube a administración porque piden la segunda hora, o porque cambian a quien va por alguien que llega más tarde.
  foreach q in array array['g2', 'g3'] loop
    begin
      insert into public.guard_sites (guard_id, site_id, company_id) values (prueba.u('g3'), prueba.u('garita-sitio'), prueba.u('empresa')) on conflict do nothing;
      a := pg_temp.vacia(); perform pg_temp.minutos(9); v := pg_temp.manda('mon', 'g2', 10); v := v || pg_temp.atrasa('g2', 20); perform pg_temp.suena();
      v := v || case q when 'g2' then pg_temp.atrasa('g2', 40) else pg_temp.manda('mon', 'g3', 40) end; x := pg_temp.al(a); w := pg_temp.tarjeta('adm', a, 'passed');
      r := pg_temp.t(r, 'C131 subió por la hora (' || q || '): el motivo dice qué pasó y no manda decidir', v !~ 'ERROR' and x.case_state = 'escalated' and w ~ 'a las .*Motivo: ' and w !~ 'Decida|mande', v || x.step || coalesce(w, '-'));
      select count(*) into n from public.alert_messages m where m.alert_id = a and m.body ~ 'Decida: esperar a ';
      r := pg_temp.t(r, 'C131 ... el "Decida" sale una vez en la conversación y en el aviso', n = 1 and exists (select 1 from public.push_outbox o where o.data ->> 'alert_id' = a::text and o.body ~ 'Decida: esperar a '), n::text);
      v := pg_temp.manda('adm', q, 40); y := pg_temp.al(a);
      r := pg_temp.t(r, 'C131 ... la administración decide esperar: el motivo sigue siendo verdad', v !~ 'ERROR' and y.attend_state = 'en_camino' and pg_temp.tarjeta('adm', a, 'passed') = w, v || coalesce(y.attend_state, '-'));
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;
  begin
    a := pg_temp.vacia(); perform pg_temp.minutos(30); v := pg_temp.manda('adm', 'g2', 10); perform pg_temp.minutos(13); x := pg_temp.al(a); q := pg_temp.tarjeta('adm', a, 'passed');
    r := pg_temp.t(r, 'C131 pasó sola y después falló quien mandó la administración: el motivo sigue siendo verdad', v !~ 'ERROR' and x.attend_state = 'tarde' and q = 'Pasó sola a administración: nadie la atendió a tiempo.', v || x.attend_state || coalesce(q, '-'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.vacia(); perform pg_temp.minutos(1); insert into public.guard_sites (guard_id, site_id, company_id) values (prueba.u('g3'), prueba.u('garita-sitio'), prueba.u('empresa')) on conflict do nothing;
    v := pg_temp.recibe('g3'); perform pg_temp.minutos(1); v := v || pg_temp.entrega('g3'); perform pg_temp.minutos(6); y := pg_temp.ultima(); n := y.step; perform pg_temp.minutos(25); x := pg_temp.al(y.id); q := pg_temp.tarjeta('adm', y.id, 'passed');
    r := pg_temp.t(r, 'C131 nació siguiendo a otra antes de administración y subió por tiempo: dice que nadie la atendió', v !~ 'ERROR' and y.id <> a and y.step_from is not null and n < 3 and x.case_state = 'escalated' and q = 'Pasó sola a administración: nadie la atendió a tiempo.', v || n || x.case_state || coalesce(q, '-'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  -- Se cierra sola porque alguien recibió, sin falta por decidir, con otro en camino. Y reabierta después.
  begin
    insert into public.guard_sites (guard_id, site_id, company_id) values (prueba.u('g3'), prueba.u('garita-sitio'), prueba.u('empresa')) on conflict do nothing;
    a := pg_temp.vacia(); v := pg_temp.manda('mon', 'g2', 15); perform pg_temp.minutos(1); v := v || pg_temp.recibe('g3'); perform pg_temp.minutos(1); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C130 se cierra sola porque otro recibió: nadie va en camino', v !~ 'ERROR' and x.case_state = 'closed' and pg_temp.tarjeta('adm', a, 'who') is null, v || x.case_state);
    v := pg_temp.reabre(a); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C130 ... y reabierta tampoco: la tiene quien recibió', v !~ 'ERROR' and x.case_state = 'escalated' and pg_temp.tarjeta('adm', a, 'who') is null and x.attend_state = 'cumplido' and x.attend_by = prueba.u('g3'), v || x.case_state || coalesce(x.attend_state, '-'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.vacia(); v := pg_temp.haz(format('mon: select public.case_escalate(%L, ''Decida usted'')', a));
    r := pg_temp.t(r, 'C131 la pasó una persona: el servidor no da motivo, la pantalla dice quién', v !~ 'ERROR' and (pg_temp.al(a)).case_state = 'escalated' and pg_temp.tarjeta('adm', a, 'passed') is null, v || (pg_temp.al(a)).case_state);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  raise exception E'\nINFORME:%', r;
end $$;
