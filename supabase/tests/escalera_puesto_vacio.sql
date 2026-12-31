-- El puesto vacío en la escalera de alertas: cuándo vuelve una cerrada, qué pasa si quien iba falla y qué hereda la siguiente (docs/disenos/una-alerta-no-se-calla-gratis.md).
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

  -- ══ Cerrada por una persona con el puesto vacío (la tabla de nueve renglones del diseño) ══
  -- La Garita vacía ya le sonó al supervisor y él la cierra. "vez" es la única vez que se puede correr la hora.

  begin
    a := pg_temp.vacia(); v := pg_temp.cierra('sup', a); w := pg_temp.minutos(29); q := pg_temp.minutos(1); x := pg_temp.ultima();
    r := pg_temp.t(r, 'C89 cerrada y sin nadie en camino: vuelve a los 30 minutos, ni antes ni después, en el paso siguiente', w = 'nadie' and q = '1 mon sup sup2' and x.id <> a and x.step = 2 and x.related_alert_id = a, v || w || ' / ' || q || ' ' || x.step);
    r := pg_temp.t(r, 'C89 ... y dice qué pasa, quién la cerró y qué toca', x.detail = 'Garita sigue sin guarda y nadie va en camino. Supervisor Uno cerró esta alerta a las ' || private.hora(x.company_id, (select o.closed_at from public.alerts o where o.id = a)) || '. Mande a alguien.'
      -- Si la cerraron antes de la medianoche de Guatemala, la hora va con su fecha.
      and x.detail ~ ' a las ([0-9]{2}/[0-9]{2} )?[0-9]{2}:[0-9]{2}\. ', x.detail);
    v := pg_temp.cierra('sup', x.id); w := pg_temp.minutos(30); x := pg_temp.ultima();
    r := pg_temp.t(r, 'C44 la segunda vez que la cierran, le suena a administración', w = '30 adm mon sup sup2' and x.step = 3, v || w || ' ' || x.step);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 20); perform pg_temp.atrasa('g2', 25); perform prueba.pasa(1);
    v := pg_temp.atrasa('g2', 40); perform pg_temp.suena(); v := v || pg_temp.cierra('sup', a); w := pg_temp.minutos(29); q := pg_temp.minutos(1);
    r := pg_temp.t(r, 'C89 cerrada después de la segunda hora y antes de que alguien decida: igual, a los 30', w = 'nadie' and q = '1 adm mon sup sup2', v || w || ' / ' || q);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.vacia(); perform pg_temp.cierra('sup', a); perform pg_temp.minutos(29); v := pg_temp.manda('sup', 'g2', 45); w := pg_temp.minutos(44); q := pg_temp.minutos(2);
    r := pg_temp.t(r, 'C90 en el minuto 29 mandan a alguien que llega 45 después: no suena en el 30, y si no llega vuelve a su hora', w = 'nadie' and q ~ '^[12] mon sup sup2' and pg_temp.abiertas() = 1 and (pg_temp.ultima()).step = 2, v || w || ' / ' || q);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.vacia(); perform pg_temp.cierra('sup', a); v := pg_temp.manda('sup', 'g2', 5); w := pg_temp.minutos(4); q := pg_temp.minutos(2);
    r := pg_temp.t(r, 'C90 ... con alguien que llega en 5: vuelve a los 5, no a los 30', w = 'nadie' and q ~ '^[12] mon sup sup2', v || w || ' / ' || q);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 20); perform pg_temp.atrasa('g2', 25); perform pg_temp.cierra('sup', a); perform pg_temp.minutos(5);
    v := pg_temp.recibe('g2'); w := pg_temp.minutos(40);
    r := pg_temp.t(r, 'C91 cerrada con alguien en camino, que llega y recibe: no vuelve', w = 'nadie' and pg_temp.abiertas() = 0, v || w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  foreach n in array array[10, 300] loop
    begin
      a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 20); perform pg_temp.atrasa('g2', 25); perform pg_temp.cierra('sup', a); perform pg_temp.minutos(5);
      perform pg_temp.recibe('g2'); if n > 10 then perform prueba.pasa(n - 10); end if; perform pg_temp.minutos(10); v := pg_temp.entrega('g2'); w := pg_temp.minutos(6); x := pg_temp.ultima();
      if n = 10 then
        r := pg_temp.t(r, 'C91 ... se va a los 10 minutos: sigue en el paso y con la vez como estaba', w = '6 mon sup sup2' and x.step = 2 and x.attend_moved, v || w || ' ' || x.step || case when x.attend_moved then ' gastada' else ' sin gastar' end);
      else
        r := pg_temp.t(r, 'C91 ... se va a las 5 horas: empieza de cero', w = '6 sup sup2' and x.step = 1 and not x.attend_moved, v || w || ' ' || x.step);
      end if;
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  begin
    a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 20); perform pg_temp.minutos(19); v := pg_temp.cierra('sup', a); w := pg_temp.minutos(2); x := pg_temp.ultima();
    r := pg_temp.t(r, 'C92 la cierran un minuto antes de la hora prometida y no llega: vuelve a esa hora, una sola, y sube un paso', w ~ '^[12] mon sup sup2' and pg_temp.abiertas() = 1 and x.id <> a and x.step = 2, v || w || ' ' || x.step);
    r := pg_temp.t(r, 'C92 ... dice quién la había cerrado y que no llegó, y no nace "Dijo que cubría y no ha llegado"', x.detail like '%Supervisor Uno había cerrado esta alerta%' and x.detail like '%Guarda Dos%'
                   and not exists (select 1 from public.alerts z where z.kind = 'cobertura_no_llego'), x.detail);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  foreach q in array array['avisa', 'desactivan', 'quitan'] loop
    begin
      a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 30); perform pg_temp.cierra('sup', a); perform pg_temp.minutos(5);
      v := case q when 'avisa' then pg_temp.no_puede('g2')
                  when 'desactivan' then pg_temp.haz('datos: update public.profiles set active = false where id = prueba.u(''g2'')')
                  else pg_temp.haz('datos: update public.guard_sites set active = false where guard_id = prueba.u(''g2'') and site_id = prueba.u(''garita-sitio'')') end;
      w := pg_temp.minutos(1); x := pg_temp.ultima();
      if q <> 'avisa' then r := pg_temp.t(r, 'C93 ... y dice por qué ya no puede ir', x.detail like 'Guarda Dos ya no puede ir a Garita: ' || case q when 'desactivan' then 'su cuenta está desactivada. ' else '%' end || 'Supervisor Uno había cerrado%', x.detail); end if;
      r := pg_temp.t(r, 'C93 cerrada, y a quien va lo ' || q || ': vuelve en ese momento y sube un paso', w ~ '^[01] mon sup sup2' and x.id <> a and x.step = 2 and pg_temp.abiertas() = 1, coalesce(v, '') || w || ' ' || x.step);
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  foreach q in array array['g2', 'sup'] loop
    begin
      a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 20); perform pg_temp.cierra('sup', a); perform pg_temp.minutos(10); v := pg_temp.otra_hora(q, 35); w := pg_temp.minutos(34);
      r := pg_temp.t(r, 'C94 cerrada y ' || q || ' corre la hora por primera vez: sigue callada hasta la hora nueva, aunque ya pasaron 30 del cierre', w = 'nadie' and pg_temp.abiertas() = 0, v || w);
      w := pg_temp.minutos(2); r := pg_temp.t(r, 'C94 ... no llega: vuelve', w ~ '^[12] mon sup sup2', w);
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  foreach q in array array['g2', 'sup', 'mon', 'adm'] loop
    begin
      a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 20);
      if q in ('g2', 'mon') then perform pg_temp.atrasa('g2', 25); perform pg_temp.cierra('sup', a); else perform pg_temp.cierra('sup', a); perform pg_temp.atrasa('g2', 25); end if;
      perform pg_temp.minutos(24); v := pg_temp.otra_hora(q, 40); w := pg_temp.minutos(0); x := pg_temp.ultima();
      r := pg_temp.t(r, 'C95 cerrada, con la vez usada ' || case when q in ('g2', 'mon') then 'antes' else 'después' end || ' de cerrarla, y ' || q || ' pide otra hora: vuelve en ese momento y sube un paso',
                     w = '0 mon sup sup2' and x.id <> a and x.step = 2 and pg_temp.abiertas() = 1, v || w || ' ' || x.step);
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  begin
    insert into public.guard_sites (guard_id, site_id, company_id) values (prueba.u('g3'), prueba.u('garita-sitio'), prueba.u('empresa'));
    a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 30); perform pg_temp.cierra('sup', a); perform pg_temp.minutos(5);
    v := pg_temp.manda('sup', 'g3', 10); w := pg_temp.minutos(9);
    r := pg_temp.t(r, 'C96 cerrada y lo cambian por alguien que llega antes: callada hasta esa hora, y al primero le llega "Ya no vaya"', w = 'nadie' and pg_temp.ya_no('g2') = 1 and (pg_temp.al(a)).attend_moved is false, v || w || pg_temp.ya_no('g2'));
    v := pg_temp.manda('sup', 'g2', 40); w := pg_temp.minutos(20);
    r := pg_temp.t(r, 'C96 ... por alguien que llega más tarde, con la vez sin usar: callada hasta su hora y la vez gastada', w = 'nadie' and (pg_temp.al(a)).attend_moved, v || w);
    v := pg_temp.manda('sup', 'g3', 45); w := pg_temp.minutos(0); x := pg_temp.ultima();
    r := pg_temp.t(r, 'C97 ... con la vez usada, por alguien que llega todavía más tarde: va el nuevo, al otro "Ya no vaya", y vuelve en ese momento y sube un paso', w = '0 mon sup sup2' and pg_temp.ya_no('g2') = 2 and x.id <> a and x.step = 2, v || w || pg_temp.ya_no('g2'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    -- El peor caso: siempre un minuto antes, y otra vez cerrada. Cuenta los minutos desde que el puesto quedó vacío hasta que suena en administración.
    insert into public.guard_sites (guard_id, site_id, company_id) values (prueba.u('g3'), prueba.u('garita-sitio'), prueba.u('empresa'));
    a := pg_temp.vacia(); n := 0; w := ''; q := 'g2';
    for i in 1..12 loop
      x := pg_temp.ultima(); if private.relief_case_open(x) then perform pg_temp.cierra('sup', x.id); end if;
      q := case when q = 'g2' then 'g3' else 'g2' end; perform pg_temp.manda('sup', q, 45); v := pg_temp.minutos(0);
      if v like '%adm%' then exit; end if;
      v := pg_temp.minutos(44); n := n + 44; if v like '%adm%' then exit; end if;
    end loop;
    r := pg_temp.t(r, 'C97 ... alternando a dos personas un minuto antes de cada hora y cerrándola cada vez: a administración le suena dentro del máximo (3 h 28 min)', v like '%adm%' and n <= 208, n || ' ' || v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 45); n := 0;
    for i in 1..12 loop
      x := pg_temp.ultima(); if private.relief_case_open(x) then perform pg_temp.cierra('sup', x.id); end if;
      v := pg_temp.minutos(44); n := n + 44; if v like '%adm%' then exit; end if;
      perform pg_temp.otra_hora('sup', 45); v := pg_temp.minutos(0); if v like '%adm%' then exit; end if;
    end loop;
    r := pg_temp.t(r, 'C95 ... repetirlo un minuto antes de cada hora: a administración le suena dentro del máximo', v like '%adm%' and n <= 208, n || ' ' || v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.vacia(); perform pg_temp.manda('sup', 'g2', 20); perform pg_temp.cierra('sup', a); perform pg_temp.minutos(2);
    b := pg_temp.nace('relevo_no_llego', 'orange', 'garita-sitio', 'g1', 'garita', 'relief'); w := pg_temp.minutos(17); x := pg_temp.al(b);
    r := pg_temp.t(r, 'C98 con una cerrada y alguien en camino a tiempo nace otra del mismo puesto: callada hasta la misma hora y en el mismo paso', w = 'nadie' and x.step = 1 and private.alert_hold(x) is not null and not x.attend_moved, w || ' ' || coalesce(x.step::text, 'no nació'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.vacia(); perform pg_temp.minutos(8); perform pg_temp.cierra('sup', a);
    b := pg_temp.nace('relevo_no_llego', 'orange', 'garita-sitio', 'g1', 'garita', 'relief'); w := pg_temp.minutos(0); x := pg_temp.al(b);
    r := pg_temp.t(r, 'C98 ... sin nadie en camino: suena en el paso heredado', w = '0 mon sup sup2' and x.step = 2, w || ' ' || coalesce(x.step::text, 'no nació'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    v := pg_temp.haz('adm: select public.set_site_alert_timing(prueba.u(''garita-sitio''), ''reopen'', 3600, 3600)');
    a := pg_temp.vacia(); perform pg_temp.cierra('sup', a); w := pg_temp.minutos(59); q := pg_temp.minutos(1); x := pg_temp.ultima();
    r := pg_temp.t(r, 'C67 el sitio tarda 60 minutos en volver a abrir una cerrada: vuelve a los 60 y sigue con los minutos que llevaba', w = 'nadie' and q = '1 mon sup sup2' and x.step = 2, v || w || ' / ' || q || ' ' || x.step);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ══ Dos puestos, el dueño del problema y lo que se hereda ══

  begin
    a := pg_temp.vacia(); v := pg_temp.manda('sup', 'g2', 30); perform pg_temp.suena(); w := pg_temp.minutos(29);
    r := pg_temp.t(r, 'C24 alguien va a cubrir a tiempo y los demás relojes repiten que el puesto sigue vacío: no suena ni abre otra', w = 'nadie' and pg_temp.abiertas() = 1 and (select count(*) from public.alerts) = 1, v || w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    perform prueba.haz('datos: insert into public.site_posts (id, company_id, site_id, name, cover_from, cover_to, guards_required) select prueba.n(''bodega''), company_id, site_id, ''Bodega'', cover_from, cover_to, 1 from public.site_posts where id = prueba.u(''garita'')');
    v := pg_temp.recibe('g2', 'bodega'); perform pg_temp.minutos(1);
    a := pg_temp.vacia(); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C40 dos puestos, uno vacío y otro con guarda: "Puesto sin guarda"', x.kind = 'puesto_sin_guarda' and (select count(*) from public.alerts) = 1, v || x.kind);
    perform pg_temp.minutos(8); perform pg_temp.entrega('g2', 'bodega'); w := pg_temp.minutos(6); x := pg_temp.al(a); y := pg_temp.ultima('bodega');
    r := pg_temp.t(r, 'C40 ... se va el segundo: las dos dicen que no queda ningún guarda; la primera sigue en su paso y la segunda empieza en el suyo',
                   x.kind = 'sitio_sin_guarda' and y.kind = 'sitio_sin_guarda' and x.step = 2 and y.step = 1 and x.detail like '%No queda ningún guarda en el sitio.' and y.detail like '%No queda ningún guarda en el sitio.', x.kind || x.step || y.kind || y.step);
    w := pg_temp.minutos(4); r := pg_temp.t(r, 'C40 ... y la primera llega a administración con sus minutos: a los 18 de haber nacido', w like '%4 adm%' and (pg_temp.al(a)).step = 3, w);
    perform pg_temp.recibe('g1', 'garita'); perform pg_temp.minutos(1); x := pg_temp.al(a); y := pg_temp.al(y.id);
    r := pg_temp.t(r, 'C40 ... llega alguien a uno: esa termina y la otra vuelve a "Puesto sin guarda" sin perder su paso', private.alert_unattended(x) is not true and x.attend_state = 'cumplido' and y.kind = 'puesto_sin_guarda' and y.step = 1, coalesce(x.attend_state, x.case_state) || ' ' || y.kind || y.step);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.vacia();
    r := pg_temp.t(r, 'C41 sitio de un solo puesto y vacío: "Sitio sin ningún guarda"', (pg_temp.al(a)).kind = 'sitio_sin_guarda');
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    perform pg_temp.entrega(); perform prueba.haz('datos: update public.shifts set cancelled = true');
    perform prueba.haz('datos: update public.site_posts set cover_from = ((now() + interval ''5 hours'') at time zone ''America/Guatemala'')::time, cover_to = ((now() + interval ''6 hours'') at time zone ''America/Guatemala'')::time where id = prueba.u(''garita'')');
    w := pg_temp.minutos(12);
    r := pg_temp.t(r, 'C41 ... un puesto que a esa hora no pide guarda no abre alerta', w = 'nadie' and pg_temp.abiertas() = 0, w || pg_temp.abiertas());
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    perform prueba.haz('calla: g1 20'); perform prueba.haz('reloj: select private.presence_tick()'); perform prueba.haz('reloj: select private.relief_tick()');
    r := pg_temp.t(r, 'C41 ... y un guarda sin señales sigue contando como presente mientras tenga el puesto',
                   (select string_agg(distinct z.kind, ',') from public.alerts z) = 'sin_senales' and not private.site_unguarded(prueba.u('garita-sitio')), (select string_agg(distinct z.kind, ',') from public.alerts z));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.nace('fuera_del_puesto', 'orange', 'garita-sitio', 'g1', 'garita', 'presence'); perform pg_temp.suena(); perform prueba.pasa(1); perform pg_temp.voy('sup', a, 30);
    v := pg_temp.entrega(); w := pg_temp.minutos(6); x := pg_temp.ultima();
    r := pg_temp.t(r, 'C54 "Fuera del puesto" con alguien en camino, y el puesto queda vacío: "Puesto sin guarda" suena de una vez en el primer paso', w = '6 sup sup2' and x.kind = 'sitio_sin_guarda' and x.step = 1 and x.attend_state is null, w || ' ' || x.kind || x.step);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.nace('relevo_no_llego', 'red', 'garita-sitio', 'g1', 'garita', 'relief'); perform pg_temp.suena(); perform pg_temp.corre(a, 9); perform pg_temp.suena();
    perform pg_temp.entrega(); w := pg_temp.minutos(6); x := pg_temp.ultima();
    r := pg_temp.t(r, 'C58 "El relevo no llegó" va con monitoreo y el puesto queda vacío: sigue con monitoreo, no vuelve al supervisor', x.step >= 2 and x.kind = 'sitio_sin_guarda' and pg_temp.abiertas() = 1, w || ' ' || x.kind || x.step);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.vacia(); perform pg_temp.minutos(18); v := pg_temp.recibe('g2'); w := pg_temp.minutos(2); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C61 la alerta ya está con administración y otro recibe el puesto: deja de sonar y queda por decidir', w = 'nadie' and x.step = 3 and x.attend_state = 'cumplido' and x.case_state = 'escalated' and not private.alert_unattended(x), v || w || x.case_state || coalesce(x.attend_state, '-'));
    perform prueba.pasa(470); perform pg_temp.minutos(1); perform pg_temp.entrega('g2'); w := pg_temp.minutos(25); y := pg_temp.ultima();
    r := pg_temp.t(r, 'C61 ... y horas después se va: alerta nueva, supervisor en el minuto 0, monitoreo a los 8, administración a los 18', y.id <> a and w = '6 sup sup2 · 14 mon · 24 adm', w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.nace('relevo_no_llego', 'red', 'garita-sitio', 'g1', 'garita', 'relief'); perform pg_temp.suena(); perform pg_temp.corre(a, 9); perform pg_temp.suena();
    v := pg_temp.haz(format('sup: select public.case_close(%L, ''justified'', null, ''Sigue el mismo guarda'')', a)); perform prueba.pasa(200); perform pg_temp.minutos(1);
    perform pg_temp.entrega(); w := pg_temp.minutos(6); x := pg_temp.ultima();
    r := pg_temp.t(r, 'C62 el supervisor decide que sigue el mismo guarda, y horas después ese guarda se va: alerta nueva, desde el primer paso', w = '6 sup sup2' and x.id <> a and x.step = 1, v || w || x.step);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.nace('puesto_no_entregado', 'yellow', 'garita-sitio', 'g1', 'garita', 'relief'); perform pg_temp.suena(); perform prueba.pasa(50);
    perform pg_temp.entrega(); w := pg_temp.minutos(25);
    r := pg_temp.t(r, 'C63 "No entregó el puesto", amarilla, y a los 55 minutos queda vacío: la roja suena 0, 8 y 18 desde ahí', w = '6 sup sup2 · 14 mon · 24 adm', w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  foreach n in array array[10, 31] loop
    begin
      a := pg_temp.vacia(); perform pg_temp.minutos(9); perform pg_temp.recibe('g2'); perform pg_temp.minutos(1); if n > 10 then perform prueba.pasa(n - 7); end if;
      perform pg_temp.entrega('g2'); w := pg_temp.minutos(6); x := pg_temp.ultima();
      r := pg_temp.t(r, case n when 10 then 'C64 cubre con la alerta en monitoreo y se va enseguida: la nueva sigue con monitoreo' else 'C64 ... se va pasados los 30: empieza en el primer paso' end,
                     x.id <> a and case n when 10 then w = '6 mon sup sup2' and x.step = 2 else w = '6 sup sup2' and x.step = 1 end, w || ' ' || x.step);
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  begin
    -- Sin puestos y con turnos viejos, que hoy la base ya no deja cargar así: cada guarda que falta es su propio problema.
    perform pg_temp.entrega();
    perform prueba.haz('datos: set local session_replication_role = replica; update public.site_posts set active = false where id = prueba.u(''garita''); set local session_replication_role = origin');
    a := pg_temp.nace('no_inicio_turno', 'red', 'garita-sitio', 'g1', null, 'late_start', prueba.u('turno1')); w := pg_temp.corre(a, 5);
    perform prueba.haz('datos: set local session_replication_role = replica; insert into public.shifts (id, company_id, site_id, guard_id, starts_at, ends_at) values (prueba.n(''turno-b''), prueba.u(''empresa''), prueba.u(''garita-sitio''), prueba.u(''g2''), now(), now() + interval ''5 hours''); set local session_replication_role = origin');
    b := pg_temp.nace('no_inicio_turno', 'red', 'garita-sitio', 'g2', null, 'late_start', prueba.u('turno-b')); v := pg_temp.corre(b, 4);
    r := pg_temp.t(r, 'C66 sitio sin puestos y faltan dos: dos alertas, cada una desde su minuto 0', b is not null and w = '0 sup sup2' and v = '0 sup sup2' and (pg_temp.al(a)).step = 2 and (pg_temp.al(b)).step = 1, coalesce(b::text, 'no nació') || w || v || (pg_temp.al(a)).step);
    perform pg_temp.haz(format('sup: select public.case_close(%L, ''justified'', null, ''Ya llegó'')', a)); v := pg_temp.corre(b, 15, 4);
    r := pg_temp.t(r, 'C66 ... termina una y la otra sigue sonando y sube a su hora', v like '%8 mon%' and v like '%18 adm%', v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  raise exception E'\nINFORME:%', r;
end $$;
