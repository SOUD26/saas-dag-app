-- Lo que un aviso dice: su color, desde cuándo, por qué subió y por qué no suena (docs/disenos/avisos-de-las-pruebas-6-y-7.md).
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

-- El último aviso de esa alerta a una persona, "título / texto"; y un dato suyo.
create function pg_temp.aviso(quien text, a uuid) returns text language sql stable as $f$
  select o.title || ' / ' || o.body from public.push_outbox o where o.user_id = prueba.u(quien) and o.data ->> 'alert_id' = a::text order by o.created_at desc, o.id limit 1 $f$;
-- El color de cada aviso que suena de esa alerta, sin repetir. '-' es sin color.
create function pg_temp.colores(a uuid, p_llave text) returns text language sql stable as $f$
  select string_agg(distinct coalesce(o.data ->> 'sev', '-'), ' ') from public.push_outbox o where o.data ->> 'alert_id' = a::text and o.dedupe_key like p_llave $f$;
-- Lo último que quedó en el historial y la nota con que pasó sola a administración.
create function pg_temp.dice(a uuid) returns text language sql stable as $f$
  select m.body from public.alert_messages m where m.alert_id = a and m.kind in ('timeline', 'escalated') order by m.created_at desc, m.id desc limit 1 $f$;
create function pg_temp.nota(a uuid) returns text language sql stable as $f$
  select e.note from public.alert_case_events e where e.alert_id = a and e.kind = 'auto_escalated' order by e.created_at desc limit 1 $f$;
-- A esta hora Garita no pide guarda, o sí.
create function pg_temp.pide(si boolean) returns text language sql as $f$
  -- Primero se cancelan los turnos: el horario no se cambia dejando turnos afuera. Al revés cuando vuelve a pedir.
  select case when si then '' else prueba.haz('datos: update public.shifts set cancelled = true')::text end
      || prueba.haz(format('datos: update public.site_posts set cover_from = ((now() + interval ''%s hours'') at time zone ''America/Guatemala'')::time, cover_to = ((now() + interval ''%s hours'') at time zone ''America/Guatemala'')::time where id = prueba.u(''garita'')',
                           case when si then 0 else 5 end, case when si then 0 else 6 end))::text
      || case when si then prueba.haz('datos: update public.shifts set cancelled = false')::text else '' end $f$;

do $$
declare
  r text := ''; a uuid; x public.alerts; q text; v text; w text; t timestamptz; c text;
  ninguno constant text := 'nadie de los pasos anteriores tiene dónde recibirla';
  sordo constant text := 'quien debía atenderla no tiene dónde recibirla';
  nadie constant text := 'nadie la atendió a tiempo';
begin
  perform prueba.mundo();

  -- ═══ El color que lleva el aviso
  foreach c in array array['red', 'orange'] loop
    begin
      a := pg_temp.nace('incidente', c); w := pg_temp.corre(a, 40);
      r := pg_temp.t(r, 'C10 el aviso de la ' || c || ' lleva su color al nacer, al subir y al repetirse', pg_temp.colores(a, 'alert%') = c and w ~ 'mon' and w ~ 'adm', w || coalesce(pg_temp.colores(a, 'alert%'), '-'));
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
    begin
      a := pg_temp.nace('incidente', c); perform pg_temp.suena(); v := pg_temp.haz(format('mon: select public.case_escalate(%L, ''Decida usted'')', a));
      r := pg_temp.t(r, 'C35 monitoreo pasa la ' || c || ' sin atender: a la administración le suena con ese color, y solo a ella', v !~ 'ERROR' and pg_temp.colores(a, 'case_escalated:%') = c
        and (select string_agg(n.nombre, ' ' order by n.nombre) from public.push_outbox o join prueba.nombres n on n.id = o.user_id where o.dedupe_key like 'case_escalated:' || a || '%')
          = (select string_agg(n.nombre, ' ' order by n.nombre) from public.profiles p join prueba.nombres n on n.id = p.id where p.company_id = prueba.u('empresa') and p.active and p.role = 'company_admin'),
        v || coalesce(pg_temp.colores(a, 'case_escalated:%'), 'sin aviso'));
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;
  begin
    a := pg_temp.vacia(); v := pg_temp.manda('mon', 'g2', 20) || pg_temp.haz(format('mon: select public.case_escalate(%L, ''Decida usted'')', a));
    r := pg_temp.t(r, 'C35 ... con alguien en camino: aviso corto, sin color', v !~ 'ERROR' and pg_temp.colores(a, 'case_escalated:%') = '-', v || coalesce(pg_temp.colores(a, 'case_escalated:%'), 'sin aviso'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.nace('panic', 'red', 'garita-sitio', 'g1', null, 'panic'); v := pg_temp.haz(format('mon: select public.case_escalate(%L, ''Decida usted'')', a));
    r := pg_temp.t(r, 'C35 ... un pánico: aviso corto, sin color; su sirena va por su cuenta', v !~ 'ERROR' and pg_temp.colores(a, 'case_escalated:%') = '-', v || coalesce(pg_temp.colores(a, 'case_escalated:%'), 'sin aviso'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ═══ Por qué subió: historial, nota y aviso dicen lo mismo
  begin
    perform pg_temp.sin_oido('sup', 'sup2', 'mon'); a := pg_temp.nace('incidente', 'red'); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C20 nace y solo la administración puede oír: el historial, la nota y el aviso dicen por qué empieza ahí',
      x.step = 3 and pg_temp.dice(a) ilike ninguno || '. Le toca a la administración.' and pg_temp.nota(a) = 'Pasó sola a administración: ' || ninguno || '.'
      and pg_temp.aviso('adm', a) ~* ninguno and pg_temp.aviso('adm', a) ~ 'Detalle de la prueba' and pg_temp.tarjeta('adm', a, 'passed') = pg_temp.nota(a),
      x.step || coalesce(pg_temp.dice(a), '-') || coalesce(pg_temp.nota(a), '-') || coalesce(pg_temp.aviso('adm', a), '-'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    perform pg_temp.sin_oido('sup', 'sup2', 'mon'); a := pg_temp.nace('incidente', 'yellow'); perform private.alert_fact(a, 'incidente', 'Ahora es roja', 'Empeoró', 'red'); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C20 cambia a roja sin haber sonado antes: el mismo motivo, con el título de la alerta', x.step = 3 and pg_temp.nota(a) ~ ninguno and pg_temp.dice(a) ~* ninguno
      and pg_temp.aviso('adm', a) ~ '^🔴 Ahora es roja / .*Nadie de los pasos anteriores tiene dónde recibirla\. Empeoró', x.step || coalesce(pg_temp.nota(a), '-') || coalesce(pg_temp.aviso('adm', a), '-'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.nace('incidente', 'red'); perform pg_temp.sin_oido('sup', 'sup2', 'mon'); perform pg_temp.corre(a, 1); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C20 pasan los minutos y ya nadie en sus pasos puede oír: lo dicen los tres', x.step = 3 and pg_temp.nota(a) = 'Pasó sola a administración: ' || sordo || '.'
      and pg_temp.dice(a) ilike sordo || '. Le toca a la administración.' and pg_temp.aviso('adm', a) ~ '^⏱ Nadie podía recibirla: .* / .*Quien debía atenderla no tiene dónde recibirla\. Le toca a la administración\.$',
      x.step || coalesce(pg_temp.nota(a), '-') || coalesce(pg_temp.dice(a), '-') || coalesce(pg_temp.aviso('adm', a), '-'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.nace('incidente', 'orange'); perform pg_temp.sin_oido('sup', 'sup2', 'mon'); perform private.alert_fact(a, 'incidente', 'Ahora es roja', 'Empeoró', 'red'); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C20 cambia con su paso ya sin nadie que oiga: también', x.step = 3 and pg_temp.nota(a) ~ sordo and pg_temp.dice(a) ~* sordo
      and pg_temp.aviso('adm', a) ~ '^⏱ Nadie podía recibirla: Ahora es roja / .*Quien debía atenderla no tiene dónde recibirla\. Empeoró', x.step || coalesce(pg_temp.nota(a), '-') || coalesce(pg_temp.aviso('adm', a), '-'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    perform pg_temp.sin_oido('sup', 'sup2', 'mon'); a := pg_temp.nace('incidente', 'yellow');
    select t.name into v from public.sites t where t.id = prueba.u('garita-sitio'); perform private.alert_fact(a, 'incidente', 'Ahora es roja', v || ': empeoró', 'red');
    r := pg_temp.t(r, 'C20 ... y el aviso nombra el sitio una sola vez', (length(pg_temp.aviso('adm', a)) - length(replace(pg_temp.aviso('adm', a), v, ''))) = length(v), pg_temp.aviso('adm', a));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.nace('incidente', 'red'); r := pg_temp.t(r, 'C20 nace en su primer paso y ese puede oír: no hay motivo que decir', pg_temp.dice(a) is null and pg_temp.aviso('sup', a) !~* 'dónde recibirla|atendió', coalesce(pg_temp.dice(a), '-') || pg_temp.aviso('sup', a));
    perform pg_temp.corre(a, 20); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C21 podían oír y nadie la atendió: lo dicen los tres, como hoy', x.step = 3 and pg_temp.nota(a) = 'Pasó sola a administración: ' || nadie || '.'
      and pg_temp.historia(a, 'Nadie la atendió en % minutos. Le toca a la administración.')
      and exists (select 1 from public.push_outbox o where o.user_id = prueba.u('adm') and o.data ->> 'alert_id' = a::text and o.title ~ '^⏱ Nadie la atendió: ' and o.body ~ 'Nadie la atendió a tiempo\. Le toca a la administración\.$'),
      x.step || coalesce(pg_temp.nota(a), '-') || coalesce(pg_temp.dice(a), '-') || coalesce(pg_temp.aviso('adm', a), '-'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.nace('sin_senales', 'orange', 'garita-sitio', 'g1', null, 'presence'); perform pg_temp.corre(a, 60);
    update public.alerts set reviewed_at = now(), reviewed_by = prueba.u('adm'), review_outcome = 'justified', case_state = 'closed', closed_at = now() where id = a;
    a := pg_temp.nace('sin_senales', 'orange', 'garita-sitio', 'g1', null, 'presence'); x := pg_temp.al(a); v := (select string_agg(m.body, ' ') from public.alert_messages m where m.alert_id = a);
    r := pg_temp.t(r, 'C20 la que sigue a otra dice de dónde viene, y nadie dice que no la atendieron: acaba de nacer', x.step_from is not null and x.step > 1 and v ~ 'mismo problema de una alerta anterior'
      and v || coalesce(pg_temp.nota(a), '') || pg_temp.aviso('mon', a) !~* 'atendió|dónde recibirla', x.step || coalesce(v, '-') || coalesce(pg_temp.nota(a), '-') || coalesce(pg_temp.aviso('mon', a), '-'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.nace('incidente', 'red'); perform private.alert_climb(a, 'directo', 'Lo cortaron a mano.', 'Va directo', 'Revísela.');
    r := pg_temp.t(r, 'C32 lo que va directo conserva su nota, su título y su texto', pg_temp.nota(a) = 'Lo cortaron a mano.' and pg_temp.dice(a) ~ '^Lo cortaron a mano\.' and pg_temp.aviso('adm', a) ~ '^Va directo / .*Revísela\.$', coalesce(pg_temp.nota(a), '-') || coalesce(pg_temp.dice(a), '-') || coalesce(pg_temp.aviso('adm', a), '-'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.nace('incidente', 'red'); perform private.alert_climb(a, 'falla', 'Ana no llegó.', '🔴 No llegó: Ana', 'Ana no llegó. Mande a alguien.');
    r := pg_temp.t(r, 'C32 lo que sube porque alguien falló, también', pg_temp.dice(a) ~ '^Ana no llegó\.' and pg_temp.aviso('mon', a) ~ '^🔴 No llegó: Ana / .*Mande a alguien\.$', coalesce(pg_temp.dice(a), '-') || coalesce(pg_temp.aviso('mon', a), '-'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  foreach q in array array['decidir', 'persona', 'reabre'] loop
    begin
      a := pg_temp.nace('incidente', 'red'); perform pg_temp.suena(); perform private.alert_climb(a, q, case q when 'decidir' then 'Puesto cubierto: pasó al administrador para decidir.' end, p_by => case when q <> 'decidir' then prueba.u('mon') end); w := pg_temp.suena();
      r := pg_temp.t(r, 'C32 "' || q || '": ' || case q when 'decidir' then 'su nota de hoy' else 'sin motivo' end || ' y no avisa por aquí', w = 'nadie' and pg_temp.nota(a) is not distinct from case q when 'decidir' then 'Puesto cubierto: pasó al administrador para decidir.' end and pg_temp.dice(a) is null, w || coalesce(pg_temp.nota(a), '-') || coalesce(pg_temp.dice(a), '-'));
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;
  begin
    perform pg_temp.sin_oido('sup', 'sup2', 'mon', 'adm'); a := pg_temp.nace('incidente', 'red');
    r := pg_temp.t(r, 'C26 nadie puede oír: la nota nombra también la página sin el sonido activado', pg_temp.historia(a, 'Nadie tiene dónde recibir esta alerta (ni teléfono con la app ni una página abierta con el sonido activado). Suena en cuanto alguien se conecte o active el sonido.'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ═══ Desde cuándo
  begin
    a := pg_temp.nace('puesto_no_entregado', 'yellow', 'garita-sitio', 'g1', 'garita', 'relief'); perform prueba.pasa(207); perform private.alert_fact(a, 'puesto_sin_guarda', 'Puesto sin guarda', 'Garita quedó sola.', 'red'); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C22 la amarilla se vuelve roja 207 minutos después: la tarjeta dice desde esa hora, no desde que nació', x.fact_at = now() and x.created_at < now() - interval '200 minutes' and pg_temp.tarjeta('sup', a, 'since')::timestamptz = now(), coalesce(x.fact_at::text, '-') || coalesce(pg_temp.tarjeta('sup', a, 'since'), '-'));
    t := x.fact_at; perform private.alert_fact(a, 'sitio_sin_guarda', 'Sitio sin ningún guarda', 'Otro detalle.'); perform private.alert_fact(a, 'puesto_sin_guarda', 'Puesto sin guarda', 'Baja.', 'orange');
    r := pg_temp.t(r, 'C23 cambia el título, o baja de color, sin empeorar: la hora no se mueve', (pg_temp.al(a)).fact_at = t, (pg_temp.al(a)).fact_at::text);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.nace('incidente', 'yellow'); perform prueba.pasa(200); perform private.alert_fact(a, 'incidente', 'Ahora es roja', 'Empeoró', 'red'); perform pg_temp.corre(a, 6);
    r := pg_temp.t(r, 'C22 ... y "Sin atender hace" cuenta desde ahí', exists (select 1 from public.push_outbox o where o.data ->> 'alert_id' = a::text and o.title ~ 'Sin atender hace [4-7] min: Ahora es roja'),
      (select string_agg(distinct o.title, ' | ') from public.push_outbox o where o.data ->> 'alert_id' = a::text));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.nace('incidente', 'red'); perform prueba.pasa(30); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C23 la que no cambió dice cuándo nació', x.fact_at is null and pg_temp.tarjeta('sup', a, 'since')::timestamptz = x.created_at, coalesce(pg_temp.tarjeta('sup', a, 'since'), '-'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ═══ El puesto ya no pide guarda a esta hora
  begin
    a := pg_temp.vacia(); v := pg_temp.tarjeta('sup', a, 'off_hours'); perform pg_temp.pide(false); w := pg_temp.corre(a, 12); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C24 a esta hora el puesto no pide guarda: calla, y la tarjeta lo dice', v = 'false' and w = 'nadie' and private.alert_hold(x) = 'infinity' and pg_temp.tarjeta('sup', a, 'off_hours') = 'true' and pg_temp.tarjeta('adm', a, 'off_hours') = 'true', v || w || coalesce(pg_temp.tarjeta('sup', a, 'off_hours'), '-'));
    perform pg_temp.pide(true); w := pg_temp.corre(a, 2);
    r := pg_temp.t(r, 'C24 ... lo vuelve a pedir y sigue vacío: suena, y ya no lo dice', w <> 'nadie' and pg_temp.tarjeta('sup', a, 'off_hours') = 'false', w || coalesce(pg_temp.tarjeta('sup', a, 'off_hours'), '-'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.nace('sin_senales', 'red', 'garita-sitio', 'g1', 'garita', 'presence'); perform pg_temp.pide(false);
    r := pg_temp.t(r, 'C24 ... una alerta que no es de puesto vacío suena aunque el puesto no pida guarda', private.alert_hold(pg_temp.al(a)) is null and pg_temp.tarjeta('sup', a, 'off_hours') = 'false', coalesce(pg_temp.tarjeta('sup', a, 'off_hours'), '-'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.vacia(); v := pg_temp.manda('sup', 'g2', 10); perform pg_temp.suena(); perform pg_temp.pide(false); perform prueba.pasa(11);
    perform private.alert_commit('vence', p_event => (pg_temp.al(a)).cover_event); w := pg_temp.suena(a); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C34 quien iba no llegó y el puesto ya no pide guarda: se deja de esperar, sin sonar, y queda escrito', v !~ 'ERROR' and w = 'nadie' and x.attend_state is null and x.attend_by is null and pg_temp.historia(a, '%A esta hora el puesto ya no pide guarda%'), v || w || coalesce(x.attend_state, '-') || coalesce(pg_temp.dice(a), '-'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  raise exception E'\nINFORME:%', r;
end $$;
