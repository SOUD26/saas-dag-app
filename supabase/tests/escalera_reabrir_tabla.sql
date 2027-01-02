-- Reabrir un caso (docs/disenos/una-alerta-no-se-calla-gratis.md, "Reabrir un caso"): la alerta reabierta dice lo mismo, y les suena a los
-- mismos, que si nunca la hubieran cerrado y la tuviera administración (C124). Cada situación se hace dos veces, con la alerta cerrada y
-- reabierta y sin cerrarla nunca, y se comparan: qué dice, a quién le suena y si es en los primeros 7 minutos. Lo que sale distinto a propósito está en
-- prueba.a_proposito, con su razón; cualquier otra diferencia es una falla, y una de esas que deje de verse también.
-- Los textos y los recorridos largos (se atrasa, no puede, mandan a otro) están en escalera_reabrir.sql.
-- Se corre desde la raíz del repositorio, sobre una copia de la réplica (guarda lo que montó: no se corre dos veces en la misma). Esperado: todo "ok".
-- Aquí va una muestra de cada tipo de alerta y de cada lugar. Con -v todo=1 van todas (más de mil), y se reparten: -v p=0 -v ps=20 hace una de
-- veinte partes por tipo y lugar, y -v g=0 -v gs=4 una de cuatro por situación.
\set ON_ERROR_STOP on
\o /dev/null
\if :{?todo} \else \set todo 0 \endif
\if :{?p} \else \set p 0 \endif
\if :{?ps} \else \set ps 1 \endif
\if :{?g} \else \set g 0 \endif
\if :{?gs} \else \set gs 1 \endif
begin;
\ir dos_conexiones/comun/cupo_de_dos.sql
\set sitio `sed -n '/^-- >>> SITIO DE PRUEBA/,/^-- <<< SITIO DE PRUEBA/p' supabase/tests/hecho_antes_y_despues.sql`
:sitio
\ir dos_conexiones/comun/turnos.sql
\set ordenes `sed -n '/^-- >>> ÓRDENES DE ALERTAS/,/^-- <<< ÓRDENES DE ALERTAS/p' supabase/tests/escalera_de_alertas.sql`
:ordenes

-- Los lugares: "garita" tiene a un guarda; "garita vacía" se quedó sola; "porton" espera a su guarda; "sin puestos" es ese mismo sitio sin puestos.
create function pg_temp.sitio(lugar text) returns uuid language sql as $f$ select prueba.u(case when lugar = 'garita' then 'garita-sitio' else 'porton-sitio' end) $f$;
create function pg_temp.titular(lugar text) returns uuid language sql stable as $f$
  select h.id from public.shifts h where h.site_id = pg_temp.sitio(lugar) and h.guard_id = prueba.u('g3') and not h.cancelled order by h.created_at desc limit 1 $f$;
create function pg_temp.enviado(lugar text) returns uuid language sql stable as $f$
  select e.shift_id from public.shift_events e where e.event = 'covered' and e.site_id = pg_temp.sitio(lugar) order by e.created_at desc, e.id desc limit 1 $f$;
create function pg_temp.a_cubrir(lugar text) returns uuid language sql stable as $f$
  select coalesce(pg_temp.titular(lugar), (select h.id from public.shifts h where h.id = pg_temp.enviado(lugar) and not h.cancelled and h.ends_at > now())) $f$;
create function pg_temp.envia(lugar text, quien text, p_min int) returns text language sql as $f$
  select case when pg_temp.a_cubrir(lugar) is not null
    then pg_temp.haz(format('sup: select public.shift_cover(%L, prueba.u(%L), null, ''Va para allá'', now() + interval ''%s minutes'', true)', pg_temp.a_cubrir(lugar), quien, p_min))
    else pg_temp.haz(format('sup: select public.site_cover_open(p_site => %L, p_covered_by => prueba.u(%L), p_until => now() + interval ''10 hours'', p_note => ''Va para allá'', p_post => %L, p_eta => now() + interval ''%s minutes'')',
                pg_temp.sitio(lugar), quien, case lugar when 'garita' then prueba.u('garita') when 'porton' then prueba.u('porton') end, p_min)) end $f$;
create function pg_temp.arriba(lugar text, quien text) returns text language sql as $f$
  select pg_temp.haz(format('%s: select public.shift_cover_arrive(%L, 14.6, -90.5)', quien, pg_temp.enviado(lugar))) $f$;
create function pg_temp.empieza(lugar text, quien text) returns text language sql as $f$
  select pg_temp.dale_turno(prueba.u(quien), prueba.u(lugar));
  select pg_temp.haz(quien || ': ' || prueba.inicia(quien, case lugar when 'garita' then 'garita-sitio' else 'porton-sitio' end, 'inicio-' || quien || (select count(*) from prueba.nombres))) $f$;
create function pg_temp.recib(lugar text, quien text) returns text language sql as $f$
  select case when lugar = 'sin puestos' then '' else pg_temp.recibe(quien, lugar) end $f$;

-- El turno de Guarda Tres. En el sitio sin puestos es de los ya guardados: hoy la base no deja cargar un turno sin puesto.
create function pg_temp.turno_de_g3(p_id uuid, lugar text) returns void language plpgsql as $f$
begin
  if lugar = 'sin puestos' then set local session_replication_role = replica; end if;
  if lugar = 'porton' then update public.site_posts set guards_required = greatest(guards_required, 1) where id = prueba.u('porton'); end if;
  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at)
  select p_id, prueba.u('empresa'), pg_temp.sitio(lugar), q.post, prueba.u('g3'), now(), now() + interval '5 hours'
    from (select case lugar when 'garita' then prueba.u('garita') when 'porton' then prueba.u('porton') end as post) q
   -- Si el puesto o el guarda ya tienen turno a esa hora, se queda ese.
   where not exists (select 1 from public.shifts s where not s.cancelled and s.ends_at > now() and s.starts_at < now() + interval '5 hours' and (s.id = p_id or s.guard_id = prueba.u('g3') or not s.is_cover and s.post_id = q.post));
  set local session_replication_role = origin;
end $f$;

-- Nace como de verdad, con los relojes, siempre que se puede.
create function pg_temp.nacer(tipo text, lugar text) returns uuid language plpgsql as $f$
declare a uuid; v text; i int;
begin
  if lugar = 'sin puestos' then delete from public.site_posts where id = prueba.u('porton'); end if;
  if lugar = 'porton' and tipo ~ '_sin_guarda$' then update public.site_posts set guards_required = 1 where id = prueba.u('porton'); end if;
  if tipo = 'puesto_incompleto' then perform pg_temp.de_dos(); update public.alerts set severity = 'red' where kind = tipo; return (select z.id from public.alerts z where z.kind = tipo); end if;
  if tipo in ('incidente', 'ronda_no_hecha') then
    if lugar <> 'garita' then perform pg_temp.turno_de_g3(gen_random_uuid(), lugar); end if;
    a := pg_temp.nace(tipo, 'red', case lugar when 'garita' then 'garita-sitio' else 'porton-sitio' end, 'g1', case lugar when 'garita' then 'garita' when 'porton' then 'porton' end, 'other');
  elsif tipo in ('sin_senales', 'fuera_del_puesto', 'sin_ubicacion') then
    perform pg_temp.lleva(case tipo when 'sin_senales' then 9 else 7 end, case tipo when 'sin_senales' then 'callado' when 'sin_ubicacion' then 'sin gps' else 'lejos' end);
    a := (pg_temp.del(tipo)).id;
  elsif tipo = 'puesto_sin_guarda' and lugar = 'garita' then a := pg_temp.vacia();
  elsif tipo = 'quien_cubria_no_llego' then
    -- Las ya guardadas llevan el turno que alguien iba a cubrir.
    perform pg_temp.turno_de_g3(prueba.n('de-g3'), lugar);
    for i in 1..30 loop perform pg_temp.minutos(1); exit when exists (select 1 from public.alerts z where z.site_id = pg_temp.sitio(lugar)); end loop;
    v := pg_temp.envia(lugar, 'sup', 5); for i in 1..8 loop perform pg_temp.minutos(1); end loop;
    select z.id into a from public.alerts z where z.kind = tipo;
    if a is null then a := pg_temp.nace(tipo, 'red', case lugar when 'garita' then 'garita-sitio' else 'porton-sitio' end, 'sup', case lugar when 'garita' then 'garita' when 'porton' then 'porton' end, 'other', pg_temp.enviado(lugar)); end if;
  elsif not (tipo in ('relevo_no_llego','relevo_sigue_sin_llegar') or lugar = 'porton' and tipo in ('no_inicio_turno','puesto_sigue_sin_guarda')) then
    -- Empieza el turno de g3 y no llega; en Garita el de antes sigue en el puesto.
    if lugar = 'garita' then update public.shifts set ends_at = now() where id = prueba.u('turno1'); end if;
    if tipo <> 'relevo_no_llego' then
      perform pg_temp.turno_de_g3(prueba.n('de-g3'), lugar);
    end if;
    for i in 1..75 loop
      perform pg_temp.minutos(1);
      select z.id into a from public.alerts z where z.kind = tipo and z.case_state <> 'closed' limit 1;
      exit when a is not null;
    end loop;
  end if;
  -- Las que en este sitio no nacen solas se abren a mano, como las abre su reloj.
  if a is null then
    if tipo <> 'relevo_no_llego' then
      perform pg_temp.turno_de_g3(prueba.n('de-g3'), lugar);
    end if;
    a := pg_temp.nace(tipo, 'red', case lugar when 'garita' then 'garita-sitio' else 'porton-sitio' end, 'g3', case lugar when 'garita' then 'garita' when 'porton' then 'porton' end,
      case when tipo ~ '^relevo' then 'relief' else 'late_start' end, prueba.u('de-g3'));
  end if;
  update public.alerts set severity = 'red' where id = a and severity <> 'red';
  return a;
end $f$;

-- Lo que pasa en el puesto.
create function pg_temp.pasa_que(caso text, lugar text, a uuid, fase int) returns text language plpgsql as $f$
declare v text := '';
begin
  if fase = 1 and caso ~ '^(camino|llego|vencio|no_puede|cambio|recibio)' then
    v := pg_temp.envia(lugar, case when caso ~ '_sup' then 'sup' else 'g2' end, case when caso ~ 'vencio' then 3 else 20 end);
  end if;
  -- Dos personas, una detrás de otra: lo resolvió la primera, salvo que solo llegara a cubrir y la segunda recibiera el puesto.
  if fase = 1 and caso = 'dos_reciben' then v := pg_temp.empieza(lugar, 'g2') || pg_temp.recib(lugar, 'g2'); perform pg_temp.minutos(1); end if;
  if fase = 1 then return coalesce(v, ''); end if;
  if caso ~ '^(llego|recibio)' then v := v || pg_temp.arriba(lugar, case when caso ~ '_sup' then 'sup' else 'g2' end); end if;
  if caso ~ '^recibio' then v := v || pg_temp.recib(lugar, 'g2'); end if;
  if caso ~ '(llego.*_titular_recibe|dos_reciben)$' then perform pg_temp.minutos(2); end if;
  if caso ~ 'vencio' then perform pg_temp.minutos(5); end if;
  if caso = 'no_puede' then v := v || pg_temp.haz(format('g2: select public.cover_cant_arrive(%L, ''averia'')', pg_temp.enviado(lugar))); end if;
  if caso = 'cambio' then v := v || pg_temp.envia(lugar, 'sup', 15); end if;
  if caso ~ 'inicia' then v := v || pg_temp.empieza(lugar, 'g3'); end if;
  if caso ~ 'titular_recibe|dos_reciben' then v := v || pg_temp.empieza(lugar, 'g3') || pg_temp.recib(lugar, 'g3'); end if;
  if caso ~ 'otro_recibe' then v := v || pg_temp.empieza(lugar, 'g2') || pg_temp.recib(lugar, 'g2'); end if;
  if caso ~ 'se_fue' then update public.guard_presence set outside_since = now() where guard_id = prueba.u('g2'); v := v || pg_temp.lleva(12, 'lejos', 'g2'); end if;
  if caso = 'vuelve_g1' then perform pg_temp.lleva(6, 'dentro', 'g1'); end if;
  if caso = 'entrega_g1' then v := v || pg_temp.entrega(); end if;
  if caso = 'voy' then v := v || pg_temp.voy('sup', a, 20); end if;
  if caso = 'cancelado' then update public.shifts set cancelled = true where id = pg_temp.titular(lugar); end if;
  if caso = 'apagado' and lugar = 'garita' and exists (select 1 from private.post_guards(prueba.u('garita')) g where g.counts) then v := v || 'ERROR 22023 tiene un guarda en turno'; elsif caso = 'apagado' then -- un puesto con turnos por venir no se apaga: primero se cancelan
    update public.shifts set cancelled = true where site_id = pg_temp.sitio(lugar) and ends_at > now() and not cancelled;
    update public.site_posts set active = false where site_id = pg_temp.sitio(lugar);
  end if;
  return coalesce(v, '');
end $f$;
create function pg_temp.dice(x public.alerts) returns text language sql stable as $f$
  select case when x.case_state = 'closed' or x.resolved_at is not null or x.reviewed_at is not null or x.attend_state = 'cumplido' then 'terminó'
              when private.alert_cause_over(x) then 'terminó' when x.attend_state is null then 'nadie' else x.attend_state || ' ' || x.attend_name end $f$;
-- Un minuto con todos los relojes, y quien está adentro sigue reportando.
create function pg_temp.un_minuto() returns void language plpgsql as $f$
begin
  perform prueba.pasa(1); update public.supervisor_activity set last_seen_at = now();
  update public.guard_presence set last_beat_at = now(), happened_at = now() where inside_site;
  perform private.presence_tick(); perform private.start_tick(); perform private.relief_tick(); perform private.shift_rules_tick(); perform private.cover_arrival_tick(); perform private.alert_ladder_tick();
  set constraints all immediate; set constraints all deferred;
end $f$;

create unlogged table prueba.filas (tipo text, lugar text, caso text, momento text, mundo text, dice text, quien text, suena text, error text);
create unlogged table prueba.cero as select now() as t;
-- Las que salen distintas a propósito.
create unlogged table prueba.a_proposito (tipo text, lugar text, caso text, momento text, por text);
insert into prueba.a_proposito values
  ('%', '%', 'voy', '%', 'El "voy en camino" fue para la alerta que se cerró: se borra y suena. Abierta, espera hasta su hora.'),
  ('puesto_incompleto', 'garita', 'entrega_g1', '%', 'Le faltaba un guarda y ahora no hay ninguno: abierta, la cierra la alerta nueva del puesto vacío. Reabierta suenan las dos.'),
  ('no_inicio_turno', 'porton', 'vencio_inicia', 'entre', 'Su guarda ya inició turno: termina. Abierta, ya se había convertido en la del puesto vacío; con ella cerrada, esa nació aparte y es la que suena.'),
  ('relevo_sin_decision', 'garita', 'llego_se_fue', 'antes', 'El guarda anterior sigue en el puesto: no está vacío y no suena. Abierta, sigue diciendo que está vacío, como hoy.');
do $$ begin perform prueba.mundo();
  insert into public.guard_sites (guard_id, site_id, company_id) values (prueba.u('g3'), prueba.u('porton-sitio'), prueba.u('empresa')), (prueba.u('g3'), prueba.u('garita-sitio'), prueba.u('empresa')) on conflict do nothing; end $$;
commit;
select set_config('p.p', :'p', false), set_config('p.ps', :'ps', false), set_config('p.g', :'g', false), set_config('p.gs', :'gs', false), set_config('p.todo', :'todo', false);

-- Cada tipo y lugar se guarda por separado: todo en una sola transacción acaba con la memoria de la máquina.
do $$
declare
  t record; e record; m text; a uuid; x public.alerts; v text; s text; d text; q text; l text; w text; i int; j jsonb;
begin
  for t in select * from (
      select q.tipo, z.lugar, row_number() over (order by q.tipo collate "C", z.lugar collate "C") n
        from (values ('incidente', array['garita', 'garita vacía', 'sin puestos']), ('ronda_no_hecha', array['garita vacía']), ('sin_senales', array['garita']),
                     ('fuera_del_puesto', array['garita']), ('sin_ubicacion', array['garita']), ('relevo_no_llego', array['garita']), ('relevo_sigue_sin_llegar', array['garita']), ('puesto_no_entregado', array['garita']),
                     ('puesto_incompleto', array['garita']), ('puesto_sin_guarda', array['garita']), ('puesto_sigue_sin_guarda', array['porton', 'sin puestos']),
                     ('sitio_sin_guarda', array['porton']), ('no_inicio_turno', array['garita', 'porton', 'sin puestos']), ('relevo_sin_decision', array['garita']),
                     ('quien_cubria_no_llego', array['garita vacía', 'porton', 'sin puestos'])) q(tipo, lugares), unnest(q.lugares) z(lugar)) z
     where z.n % current_setting('p.ps')::int = current_setting('p.p')::int order by z.n
  loop
    j := '[]'; l := split_part(t.lugar, ' v', 1);
    begin
      -- Lo guardado del tipo anterior corrió la hora de la prueba: se vuelve a poner donde empezó.
      perform prueba.como(null); perform prueba.corre((select c.t from prueba.cero c) - now());
      if t.lugar = 'garita vacía' then perform pg_temp.vacia(); end if;
      a := pg_temp.nacer(t.tipo, l);
      if a is null then raise exception 'no nació % en %', t.tipo, t.lugar; end if;
      for e in
        select c.caso, k.momento
          from unnest(array['nadie', 'camino', 'camino_sup', 'llego', 'llego_sup', 'llego_se_fue', 'recibio', 'vencio', 'vencio_inicia', 'no_puede', 'cambio', 'inicia',
                            'titular_recibe', 'otro_recibe', 'camino_sup_inicia', 'camino_sup_otro_recibe', 'camino_sup_titular_recibe', 'llego_sup_titular_recibe', 'llego_titular_recibe', 'dos_reciben',
                            'vuelve_g1', 'voy', 'cancelado', 'apagado', 'entrega_g1']) with ordinality c(caso, o),
               -- Antes de cerrarla, después, o "entre": alguien salió antes y llegó después.
               unnest(array['antes', 'entre', 'despues']) k(momento)
         -- En un sitio sin puestos no hay turno que cargar, así que nadie inicia ni recibe: ahí solo va quien cubre.
         where not (t.lugar = 'sin puestos' and c.caso ~ 'inicia|recib') and not (c.caso = 'nadie' and k.momento <> 'despues') and (k.momento <> 'entre' or c.caso ~ '^(llego|recibio|vencio|no_puede|cambio|camino_sup_|dos_reciben)')
           and c.o % current_setting('p.gs')::int = current_setting('p.g')::int
           and (current_setting('p.todo') = '1' or concat_ws(' ', t.tipo, t.lugar, c.caso, k.momento) ~ (
                '^(puesto_sin|puesto_sigue|sitio|no_inicio|quien).* (inicia|titular_recibe) despues$|^(puesto_sin|puesto_sigue_sin_guarda porton|sitio|quien).* llego despues$'
             || '|^(no_inicio|puesto_sigue_sin_guarda sin).* llego entre$'
             || '|^(puesto_sin|puesto_sigue|sitio|no_inicio|relevo_sin).* (recibio|vencio) entre$|^(puesto_sigue|sitio|no_inicio_turno sin).* (llego_sup|llego_se_fue) antes$'
             || '|^(relevo_no|relevo_sigue|puesto_no|puesto_incompleto).* (nadie|entrega_g1|otro_recibe) despues$|^(incidente garita vacía|ronda|relevo_sin).* (nadie|camino|llego) despues$|^incidente (garita|sin puestos) nadie despues$|^(puesto_sin_guarda|no_inicio_turno sin puestos).* camino_sup entre$'
             || '|^(puesto_sin|sitio).* (dos_reciben|llego_titular_recibe) (entre|despues)$|^(puesto_no|puesto_incompleto).* dos_reciben despues$|^(sin_|fuera).* (nadie|vuelve_g1) despues$|^incidente garita voy antes$|^no_inicio_turno porton vencio_inicia entre$|^relevo_sin_decision garita llego_se_fue antes$'))
         order by c.o, k.momento
      loop
        foreach m in array array['abierta', 'reabierta'] loop
          v := ''; s := null; d := null; q := null;
          begin
            -- Si la primera persona recibe con la alerta fuera de administración, se cierra sola y no hay nada que cerrar a mano.
            if e.caso = 'dos_reciben' and e.momento <> 'despues' then v := v || pg_temp.haz(format('sup: select public.case_escalate(%L, ''Para la administración'')', a)); end if;
            if e.momento <> 'despues' then v := v || pg_temp.pasa_que(e.caso, l, a, 1); end if;
            if e.momento = 'antes' then v := v || pg_temp.pasa_que(e.caso, l, a, 2); end if;
            if m = 'reabierta' then v := v || pg_temp.cierra('adm', a);
            elsif (pg_temp.al(a)).case_state = 'open' then v := v || pg_temp.haz(format('sup: select public.case_escalate(%L, ''Para la administración'')', a)); end if;
            if e.momento = 'despues' then v := v || pg_temp.pasa_que(e.caso, l, a, 1); end if;
            if e.momento <> 'antes' then v := v || pg_temp.pasa_que(e.caso, l, a, 2); end if;
            perform pg_temp.minutos(1);
            if m = 'reabierta' then v := v || pg_temp.reabre(a); end if;
            set constraints all immediate; set constraints all deferred;
            perform pg_temp.suena(); d := pg_temp.dice(pg_temp.al(a)); s := 'nadie';
            -- Una roja repite cada 5 minutos: en 7 suena si nadie la lleva. Si dice que alguien va, se espera su hora.
            for i in 1..(case when d ~ 'camino' then 22 else 7 end) loop
              perform pg_temp.un_minuto(); w := pg_temp.suena(a);
              if i = 1 then x := pg_temp.al(a); d := pg_temp.dice(x); q := case when x.attend_state = 'cumplido' then x.attend_name end; end if;
              if w <> 'nadie' then s := w || case when i > 7 then ' a su hora' else '' end; exit; end if;
            end loop;
            raise exception using errcode = 'P0F02';
          exception when sqlstate 'P0F02' then null; end;
          j := j || jsonb_build_array(jsonb_build_object('caso', e.caso, 'momento', e.momento, 'mundo', m, 'dice', d, 'quien', q, 'suena', s, 'error', substring(v from '(ERROR.{0,110}|"ok": false.{0,60})')));
        end loop;
      end loop;
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
    insert into prueba.filas select t.tipo, t.lugar, q.caso, q.momento, q.mundo, q.dice, q.quien, q.suena, q.error from jsonb_populate_recordset(null::prueba.filas, j) q;
    commit;
  end loop;
end $$;

do $$
declare r text := ''; f record; n int := 0; no int := 0; igual boolean;
begin
  for f in
    select a.tipo, a.lugar, a.caso, a.momento, a.dice as dice_a, a.suena as suena_a, b.dice as dice_b, b.suena as suena_b, a.quien as quien_a, b.quien as quien_b, a.error as error_a, b.error as error_b,
           (select p.por from prueba.a_proposito p where a.tipo like p.tipo and a.lugar like p.lugar and a.caso = p.caso and a.momento like p.momento limit 1) as por
      from prueba.filas a join prueba.filas b using (tipo, lugar, caso, momento) where a.mundo = 'abierta' and b.mundo = 'reabierta'
     order by a.tipo collate "C", a.lugar collate "C", a.caso collate "C", a.momento collate "C"
  loop
    -- Lo que la app no deja hacer (cubrir donde no falta nadie, entregar un puesto que no tiene) no se compara; la muestra no trae ninguno.
    if f.error_a is not null or f.error_b is not null then
      no := no + 1;
      if current_setting('p.todo') <> '1' then r := pg_temp.t(r, format('C124 %s · %s · %s · %s: se pudo hacer', f.tipo, f.lugar, f.caso, f.momento), false, coalesce(f.error_a, f.error_b)); end if;
      continue;
    end if;
    -- El nombre se compara si la abierta lo tiene: la que se cerró sola no lleva ninguno.
    n := n + 1; igual := f.dice_a = f.dice_b and f.suena_a = f.suena_b and (f.quien_a is null or f.quien_a is not distinct from f.quien_b);
    if f.por is null then
      r := pg_temp.t(r, format('C124 %s · %s · %s · %s: reabierta, igual que sin cerrar: %s, %s', f.tipo, f.lugar, f.caso, f.momento, concat_ws(' ', f.dice_a, f.quien_a), f.suena_a), igual, concat_ws(' ', f.dice_b, f.quien_b) || ', ' || f.suena_b);
    else
      r := pg_temp.t(r, format('C124 %s · %s · %s · %s: distinta a propósito. %s', f.tipo, f.lugar, f.caso, f.momento, f.por), not igual, 'ya sale igual: se quita de la lista');
    end if;
  end loop;
  r := pg_temp.t(r, format('C124 se compararon %s; en %s la app no deja hacer ese paso', n, no), case when current_setting('p.todo') = '1' then true else n = 88 and no = 0 end, n || ' ' || no);
  raise exception E'\nINFORME:%', r;
end $$;
