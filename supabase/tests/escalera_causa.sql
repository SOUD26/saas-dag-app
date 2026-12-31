-- La causa de la alerta termina o cambia: qué se cierra solo, qué sigue abierto y qué hereda la siguiente (docs/disenos/una-alerta-no-se-calla-gratis.md).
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

  begin
    w := pg_temp.lleva(25, 'callado'); a := (pg_temp.del('sin_senales')).id; v := pg_temp.lleva(8, 'dentro'); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C27 el teléfono vuelve antes de llegar a administración: se cierra sola', w ~ '^[67] sup sup2 · 2[23] mon$' and x.case_state = 'closed' and x.closed_by is null and v = 'nadie', w || ' / ' || v || x.case_state);
    begin
      w := pg_temp.lleva(8, 'callado'); y := pg_temp.del('sin_senales');
      v := pg_temp.t(r, 'C27 ... se calla otra vez antes de 30 minutos: sigue en su paso', y.id <> a and y.step = 2 and w ~ 'mon', w || y.step);
      raise exception using errcode = 'P0F03';
    exception when sqlstate 'P0F03' then r := v; end;
    perform pg_temp.lleva(30, 'dentro'); w := pg_temp.lleva(8, 'callado'); y := pg_temp.del('sin_senales');
    r := pg_temp.t(r, 'C27 ... y después, empieza en el primero', y.id <> a and y.step = 1 and w ~ '^[67] sup sup2$', w || y.step);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    perform prueba.haz('llave: g1'); perform pg_temp.lleva(20, 'callado'); a := (pg_temp.del('sin_senales')).id;
    v := pg_temp.haz('reloj: ' || prueba.late_llave('g1', 'vuelve1', 20, 'sin_bateria')); perform private.presence_tick(); perform pg_temp.suena(); w := pg_temp.lleva(5, 'dentro'); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C27 si se espera la respuesta del guarda, sigue abierta y callada', v !~ 'ERROR' and x.case_state = 'open' and w = 'nadie' and exists (select 1 from public.alert_returns t where t.alert_id = a and t.asked_at is not null), v || w || x.case_state);
    v := pg_temp.haz(format('g1: select public.guard_return_answer(%L, ''sin_bateria'', null, now())', a)); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C27 ... y se cierra al tenerla', v !~ 'ERROR' and x.case_state = 'closed', v || x.case_state);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  foreach q in array array['30', '6'] loop
    begin
      if q = '6' then insert into public.site_presence_timing (site_id, kind, company_id, orange_s, red_s) select s.id, 'reopen', s.company_id, 360, 360 from public.sites s; end if;
      w := ''; for i in 1..4 loop w := w || pg_temp.lleva(14, 'callado') || pg_temp.lleva(1, 'dentro'); end loop;
      r := pg_temp.t(r, 'C45 un teléfono que reporta un momento cada 15 minutos llega a monitoreo y a administración (el sitio reabre a los ' || q || ')', w ~ 'mon' and w ~ 'adm', w);
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
    begin
      if q = '6' then insert into public.site_presence_timing (site_id, kind, company_id, orange_s, red_s) select s.id, 'reopen', s.company_id, 360, 360 from public.sites s; end if;
      w := ''; for i in 1..6 loop w := w || pg_temp.lleva(9, 'lejos') || pg_temp.lleva(1, 'dentro'); end loop;
      r := pg_temp.t(r, 'C45 ... y un guarda que sale 9 minutos y entra 1, también (' || q || ')', w ~ 'mon' and w ~ 'adm', w);
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  begin
    w := pg_temp.lleva(44, 'callado'); a := (pg_temp.del('sin_senales')).id; perform pg_temp.lleva(6, 'dentro'); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C48 el teléfono vuelve con la alerta ya en administración: sigue abierta hasta que una persona la cierre', w ~ 'adm' and x.step = 3 and x.cause_ended_at is not null and x.case_state = 'escalated', w || x.case_state);
    begin
      w := pg_temp.lleva(10, 'callado'); y := pg_temp.del('sin_senales');
      v := pg_temp.t(r, 'C68 ... se calla otra vez a los pocos minutos: suena esa misma', y.id = a and w ~ 'adm', w);
      raise exception using errcode = 'P0F03';
    exception when sqlstate 'P0F03' then r := v; end;
    perform prueba.pasa(290); update public.guard_presence set last_beat_at = now(), happened_at = now(); perform pg_temp.lleva(4, 'dentro'); perform pg_temp.lleva(8, 'callado'); y := pg_temp.del('sin_senales');
    -- La vieja sigue sonando hasta que alguien la cierre: aquí se mira solo la nueva.
    select coalesce(string_agg(distinct n.nombre, ' ' order by n.nombre), 'nadie') into w from public.push_outbox o join prueba.nombres n on n.id = o.user_id where o.data ->> 'alert_id' = y.id::text and o.data ? 'ring';
    r := pg_temp.t(r, 'C68 ... se calla cinco horas después: alerta nueva, desde el primer paso', y.id <> a and y.step = 1 and w = 'sup sup2' and (pg_temp.al(a)).case_state = 'escalated', w || y.step);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    perform pg_temp.lleva(10, 'callado'); a := (pg_temp.del('sin_senales')).id; v := pg_temp.haz(format('sup: select public.alert_case_open(%L)', a)); x := pg_temp.al(a); perform pg_temp.lleva(8, 'dentro'); y := pg_temp.al(a);
    r := pg_temp.t(r, 'C48 ... con número y sin haber llegado a administración, se cierra sola', x.case_no is not null and y.case_state = 'closed' and y.closed_by is null, v || x.case_state || y.case_state);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.vacia(); perform pg_temp.minutos(20); x := pg_temp.al(a); insert into public.guard_sites (guard_id, site_id, company_id) select prueba.u('g3'), x.site_id, x.company_id on conflict do nothing; v := pg_temp.recibe('g3'); w := pg_temp.minutos(12); y := pg_temp.al(a);
    r := pg_temp.t(r, 'C48 alguien recibe el puesto con la alerta ya en administración: deja de contarse como vacío y de sonar, y sigue abierta', x.step = 3 and y.case_state = 'escalated' and not private.alert_unattended(y) and w = 'nadie', v || w || x.step || y.case_state);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  for q, v in select * from (values ('sin gps', 'callado'), ('sin gps', 'lejos'), ('lejos', 'callado'), ('lejos', 'sin gps'), ('callado', 'sin gps'), ('callado', 'lejos')) p(antes, luego) loop
    begin
      perform pg_temp.lleva(7, q); x := pg_temp.del(null); perform pg_temp.voy('sup', x.id, 30, 'Voy a verlo'); x := pg_temp.al(x.id); perform pg_temp.suena();
      w := pg_temp.lleva(7, v); y := pg_temp.del(case v when 'callado' then 'sin_senales' when 'lejos' then 'fuera_del_puesto' else 'sin_ubicacion' end);
      -- Al rato de estar afuera también nace la del puesto vacío, que es otro problema y sí suena.
      w := coalesce((select string_agg(o.title, ' ') from public.push_outbox o where o.data ->> 'alert_id' = y.id::text and o.data ? 'ring'), 'nadie');
      r := pg_temp.t(r, 'C52 al guarda le pasa "' || q || '", el supervisor dice "voy", y después "' || v || '": la nueva nace en el mismo paso, con la misma promesa y callada',
        w = 'nadie' and y.id <> x.id and y.step = x.step and y.attend_by = prueba.u('sup') and y.attend_eta between now() + interval '22 minutes' and now() + interval '24 minutes', x.kind || ' → ' || y.kind || ' ' || w || coalesce(y.attend_eta::text, 'sin hora'));
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  begin
    perform prueba.haz('llave: g1'); perform pg_temp.lleva(20, 'callado'); a := (pg_temp.del('sin_senales')).id; perform pg_temp.suena();
    v := pg_temp.haz('reloj: ' || prueba.late_llave('g1', 'vuelve1', 20, 'apagado_a_mano')); perform private.presence_tick(); perform pg_temp.lleva(1, 'dentro'); x := pg_temp.al(a);
    begin
      w := pg_temp.lleva(11, 'dentro'); y := pg_temp.al(a);
      q := pg_temp.t(r, 'C56 lo cortaron a mano y el guarda no contesta: pasa directo a administración', x.step = 1 and w ~ '^[0-9]+ adm mon sup sup2$' and y.step = 3 and y.case_state = 'escalated', v || w || y.step);
      v := pg_temp.cierra('sup', a); q := pg_temp.t(q, 'C56 ... y solo lo cierra el administrador', v ~ 'Este caso solo lo cierra el administrador', v);
      raise exception using errcode = 'P0F03';
    exception when sqlstate 'P0F03' then r := q; end;
    foreach q in array array['a_mano', 'revisar'] loop
      begin
        v := pg_temp.haz(format('g1: select public.guard_return_answer(%L, %L, null, now())', a, case q when 'a_mano' then 'apagado' else 'sin_cobertura' end)); w := pg_temp.suena(); y := pg_temp.al(a);
        v := pg_temp.t(r, 'C56 el guarda contesta y sale "' || q || '": pasa directo desde el primer paso', v ~ q and w = 'adm mon sup sup2' and y.step = 3, v || w || y.step);
        raise exception using errcode = 'P0F03';
      exception when sqlstate 'P0F03' then r := v; end;
    end loop;
    update public.alert_rules set straight_to_admin = array_remove(straight_to_admin, 'a_mano') where kind = 'sin_senales';
    v := pg_temp.haz(format('g1: select public.guard_return_answer(%L, ''apagado'', null, now())', a)); w := pg_temp.suena(); y := pg_temp.al(a);
    r := pg_temp.t(r, 'C56 se quita "a_mano" de la fila: ese deja de pasar directo, sin cambiar ninguna función', v ~ 'a_mano' and w !~ 'adm' and y.step = 1 and y.case_state <> 'closed', v || w || y.step);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  r := pg_temp.t(r, 'C56 los cuatro resultados que pasan directo están en la fila', (select straight_to_admin @> '{revisar,sin_comprobar,repetido,a_mano}' and cardinality(straight_to_admin) = 4 from public.alert_rules where kind = 'sin_senales'));

  foreach q in array array['sin gps', 'callado'] loop
    begin
      perform pg_temp.lleva(8, 'lejos'); x := pg_temp.del('fuera_del_puesto'); perform pg_temp.lleva(5, q); w := pg_temp.lleva(20, 'lejos'); y := pg_temp.al(x.id);
      r := pg_temp.t(r, 'C69 sale del sitio, "' || q || '" un rato y vuelve estando afuera: sigue sonando la de fuera o la del puesto vacío', w ~ 'mon' and exists (select 1 from public.alerts z where z.kind in ('fuera_del_puesto', 'puesto_sin_guarda', 'sitio_sin_guarda') and private.alert_unattended(z)),
        w || (select string_agg(kind || '/' || case_state, ' ') from public.alerts));
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  begin
    a := pg_temp.nace('fuera_del_puesto', 'orange', 'garita-sitio', 'g1', null, 'presence'); perform pg_temp.corre(a, 20); perform pg_temp.suena(); x := pg_temp.al(a);
    b := pg_temp.nace('sin_ubicacion', 'orange', 'garita-sitio', 'g1', null, 'presence'); w := pg_temp.suena(b); y := pg_temp.al(b);
    r := pg_temp.t(r, 'C70 "Fuera del puesto" va con monitoreo y se le va la ubicación: la segunda nace con monitoreo y con los minutos de la primera', w = 'mon sup sup2' and x.step = 2 and y.step = 2 and y.step_since = x.step_since, w || y.step);
    v := pg_temp.cierra('sup', a); x := pg_temp.al(a); y := pg_temp.al(b); r := pg_temp.t(r, 'C70 ... siguen siendo dos y cerrar una no toca la otra', x.case_state = 'closed' and y.case_state = 'open' and private.alert_unattended(y), v || y.case_state);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    perform pg_temp.lleva(20, 'sin gps'); x := pg_temp.del('sin_ubicacion'); v := pg_temp.cierra('sup', x.id); x := pg_temp.al(x.id); perform pg_temp.lleva(14, 'dentro'); w := pg_temp.lleva(8, 'callado'); y := pg_temp.del('sin_senales');
    r := pg_temp.t(r, 'C75 justifican la de ubicación, vuelve, y a los 20 minutos se calla: "Sin señales" hereda el paso', y.step >= x.step and y.step_from = x.id, v || x.step || y.step || w);
    r := pg_temp.t(r, 'C75 ... su detalle no dice que la justificación venció, y en Justificaciones no sale como reaparecida', y.detail !~* 'justific|venci' and y.related_alert_id is null, y.detail);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  raise exception E'\nINFORME:%', r;
end $$;
