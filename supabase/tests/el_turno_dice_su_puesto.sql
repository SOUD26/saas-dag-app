-- El turno dice su puesto y dura lo que dure (docs/disenos/el-turno-dice-su-puesto.md, casos C1 a C3, C5 a C16 y C21 a C28; reglas base 1, 3, 4, 6, 16, 17,
-- 27 y 28). Carga los turnos como la web, con los permisos de cada persona, y usa un reloj de prueba. Se deshace sola (INFORME). Esperado: todo "ok".
begin;
\ir dos_conexiones/comun/reloj.sql
\ir dos_conexiones/comun/estancias.sql
\ir dos_conexiones/comun/puesto.sql

-- Cargar uno o varios turnos en una sola orden, como el formulario. Cada uno: {quién, sitio, puesto o nulo, entra, sale} en minutos desde el
-- mediodía. Contesta "Garita" (el puesto en que quedó cada uno) o el rechazo.
create function pg_temp.carga(p_turnos jsonb, p_por text default 'Josselyn', p_nota text default null) returns text language plpgsql as $f$
declare q text; x record; v text;
begin
  select 'insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at, notes) values ' || string_agg(format('(%L, %L, %L, %L, %L, %L, %L)',
      est.i('empresa'), est.i(t ->> 1), est.i(t ->> 2), est.i(t ->> 0), est.hora((t ->> 3)::numeric), est.hora((t ->> 4)::numeric), p_nota), ', ' order by o) into q
    from jsonb_array_elements(p_turnos) with ordinality z (t, o);
  -- La orden va dentro de una consulta para leer qué puesto le puso la base a cada uno.
  v := est.pide(p_por, 'with n as (' || q || ' returning post_id, starts_at) select string_agg(coalesce(sp.name, ''sin puesto''), '', '' order by n.starts_at) from n left join public.site_posts sp on sp.id = n.post_id');
  return v;
end $f$;
create function pg_temp.uno(p_quien text, p_sitio text, p_puesto text, p_de numeric, p_a numeric, p_por text default 'Josselyn', p_nota text default null) returns text language sql as $f$
  select pg_temp.carga(jsonb_build_array(jsonb_build_array(p_quien, p_sitio, p_puesto, p_de, p_a)), p_por, p_nota) $f$;
create function pg_temp.sale(p_caso text, p_dijo text, p_espera text) returns void language sql as $f$ select pg_temp.di(p_caso, p_dijo = p_espera, p_dijo) $f$;
-- El puesto de un turno: "Ana Garita, Beto Portón".
create function pg_temp.turnos() returns text language sql stable as $f$
  select coalesce(string_agg(p.full_name || ' ' || coalesce(sp.name, 'sin puesto') || case when sh.cancelled then ' cancelado' else '' end, ', ' order by sh.starts_at, p.full_name), 'ninguno')
    from public.shifts sh join public.profiles p on p.id = sh.guard_id left join public.site_posts sp on sp.id = private.shift_post(sh.id) where sh.company_id = est.i('empresa') $f$;
create function pg_temp.cambia(p_quien text, p_set text, p_por text default 'Josselyn') returns text language sql as $f$
  select est.pide(p_por, format('update public.shifts set %s where guard_id = %L and company_id = %L returning ''cambió''', p_set, est.i(p_quien), est.i('empresa'))) $f$;
create function pg_temp.choque(p_por text, p_quien text, p_puesto text, p_de numeric, p_a numeric) returns text language sql as $f$
  select coalesce(est.pide(p_por, format('select case when same_post then ''puesto '' else ''guarda '' end || guard_name || '' '' || post_name || '' '' || extract(epoch from starts_at - %L::timestamptz) / 60 || '' a '' || extract(epoch from ends_at - %1$L::timestamptz) / 60
    from public.shift_clash(%L, %L, %L, %L)', est.hora(0), est.i(p_quien), est.i(p_puesto), est.hora(p_de), est.hora(p_a))), 'nada') $f$;
-- Cambiar un puesto como lo hace la ficha del sitio.
create function pg_temp.ficha(p_puesto text, p_set text) returns text language plpgsql as $f$
declare e text; begin execute format('update public.site_posts set %s where id = %L', p_set, est.i(p_puesto)); return 'cambió';
exception when others then get stacked diagnostics e = message_text; return sqlstate || ' ' || e; end $f$;
create function pg_temp.horario(p_puesto text, p_de time, p_a time, p_dias smallint[] default '{1,2,3,4,5,6,7}') returns void language sql as $f$
  update public.site_posts set cover_from = p_de, cover_to = p_a, days = p_dias where id = est.i(p_puesto) $f$;
create function pg_temp.alertas(p text default 'Garita') returns text language sql stable as $f$
  select coalesce(string_agg(case when a.reviewed_at is null then 'abierta' else 'cerrada' end, ', ' order by a.created_at), 'ninguna') from public.alerts a where a.post_id = est.i(p) and a.title = 'Puesto sin guarda' $f$;
-- Un renglón de cómo está Garita: si pide guarda, si suena por el hueco, quién cubre y qué hace cada alerta.
create function pg_temp.garita() returns text language sql as $f$
  select case when n.needs then 'pide' else 'no pide' end || case when coalesce(n.tells, false) then ', hueco' else '' end
      || coalesce((select ', cubre ' || string_agg(p.full_name || case when g.counts then '' else ' (no cuenta)' end, ',') from private.post_people(est.i('Garita')) g join public.profiles p on p.id = g.guard_id), '')
      || coalesce((select ' | ' || string_agg(case when private.alert_hold(a) is null then 'SUENA' else 'callada' end, ', ' order by a.created_at) from public.alerts a where a.post_id = est.i('Garita') and a.title = 'Puesto sin guarda'), ' | nada')
    from private.post_need(est.i('Garita'), 'screen') n $f$;
create temp table paso (n serial, x text);
create function pg_temp.mira(p_min numeric, p_afuera numeric default null) returns void language plpgsql as $f$
begin
  perform est.va(p_min);
  if p_afuera is not null then perform pg_temp.reporta('Eva', 'Casa', nullif(p_afuera, -1)); end if;
  perform pg_temp.relojes(); insert into paso (x) values (p_min || ' ' || pg_temp.garita());
end $f$;

do $$
declare v text; w text; s uuid; k int; q text; semana constant int := 10080; caso text;
begin
  -- C1, C2 y C3: el turno de 7 días y el que sigue. El 5 de junio de 2027 es sábado.
  perform est.mundo(false); update public.site_posts set cover_from = '00:00', cover_to = '00:00' where company_id = est.i('empresa');
  perform pg_temp.sale('C1 (regla base 1) Beto en Garita 7 días seguidos', pg_temp.uno('Beto', 'Casa', 'Garita', 0, semana), 'Garita');
  perform pg_temp.sale('C2 (reglas base 1 y 27) Ana entra a la hora en que sale Beto', pg_temp.uno('Ana', 'Casa', 'Garita', semana, 2 * semana), 'Garita');
  perform pg_temp.sale('C2 (R16) y si el segundo también es de la misma persona, entra', pg_temp.uno('Ana', 'Casa', 'Garita', 2 * semana, 2 * semana + 720), 'Garita');
  v := pg_temp.uno('Leo', 'Casa', 'Garita', semana - 60, semana);
  perform pg_temp.di('C3 (regla base 1) Leo empieza una hora antes de que salga Beto: se rechaza', v like 'ERROR 23P01%shifts_post_no_overlap%', v);
  perform pg_temp.sale('C3 y la explicación trae a Beto y sus horas', regexp_replace(pg_temp.choque('Josselyn', 'Leo', 'Garita', semana - 60, semana), '\.0+', '', 'g'), 'puesto Beto Garita 0 a ' || semana);
  perform pg_temp.sale('C3 en otro puesto del mismo sitio sí entra', pg_temp.uno('Leo', 'Casa', 'Portón', semana - 60, semana), 'Portón');

  -- C11 y C12.
  v := pg_temp.uno('Beto', 'Norte', 'Bodega', 1440, 2160);
  perform pg_temp.di('C11 (regla base 1) Beto recibe otro turno dentro de sus 7 días: se rechaza', v like 'ERROR 23P01%shifts_no_overlap%', v);
  perform pg_temp.sale('C11 y dice con cuál choca', regexp_replace(pg_temp.choque('Josselyn', 'Beto', 'Bodega', 1440, 2160), '\.0+', '', 'g'), 'guarda Beto Garita 0 a ' || semana);
  delete from public.supervisor_sites where supervisor_id = est.i('Sahir') and site_id = est.i('Casa');
  perform pg_temp.sale('C11 un supervisor que no ve ese sitio no lee cuál es', pg_temp.choque('Sahir', 'Beto', 'Bodega', 1440, 2160), 'nada');
  v := pg_temp.carga(jsonb_build_array(jsonb_build_array('Juan', 'Casa', 'Garita', 40000, 40720), jsonb_build_array('Juan', 'Casa', 'Garita', 41440, 42160), jsonb_build_array('Juan', 'Casa', 'Garita', 1440, 2160), jsonb_build_array('Juan', 'Casa', 'Garita', 44320, 45040)));
  perform pg_temp.di('C12 cuatro turnos y el tercero choca: no se guarda ninguno', v like 'ERROR 23P01%' and pg_temp.turnos() !~ 'Juan', v || ' ' || pg_temp.turnos());

  -- C5, C7 y C26: sin decir puesto.
  perform est.mundo(false); update public.site_posts set cover_from = '00:00', cover_to = '00:00' where company_id = est.i('empresa');
  perform pg_temp.sale('C5 y C26 (regla base 4) sin decir puesto, en un sitio de uno solo: lo pone la base', pg_temp.uno('Leo', 'Norte', null, 0, 720), 'Bodega');
  perform pg_temp.sale('C5 y C26 con dos puestos y sin fijo: se rechaza y dice qué hacer', pg_temp.uno('Ana', 'Casa', null, 0, 720), 'ERROR 22023 Escoja el puesto: Casa tiene 2 y el turno tiene que decir cuál.');
  update public.guard_sites set post_id = est.i('Portón') where guard_id = est.i('Ana') and site_id = est.i('Casa');
  perform pg_temp.sale('C5 (regla base 3) con puesto fijo pone ese', pg_temp.uno('Ana', 'Casa', null, 0, 720), 'Portón');
  v := pg_temp.uno('Beto', 'Casa', 'Garita', 0, 720);
  w := pg_temp.cambia('Beto', format('site_id = %L, starts_at = %L, ends_at = %L', est.i('Norte'), est.hora(1440), est.hora(2160)));
  perform pg_temp.sale('C7 mover el turno de Beto a Norte: queda en el único puesto de allá, a otra hora', w || ' ' || pg_temp.turnos(), 'cambió Ana Portón, Leo Bodega, Beto Bodega');
  perform pg_temp.sale('C7 devolverlo a Casa, que tiene dos: se pregunta', pg_temp.cambia('Beto', format('site_id = %L', est.i('Casa'))), 'ERROR 22023 Escoja el puesto: Casa tiene 2 y el turno tiene que decir cuál.');
  perform pg_temp.sale('C7 un puesto de otro sitio', pg_temp.uno('Juan', 'Norte', 'Garita', 5000, 5720), 'ERROR 22023 Ese puesto no es de ese sitio. Escoja uno de la lista.');
  update public.site_posts set active = false where id = est.i('Garita');
  perform pg_temp.sale('C7 un puesto apagado', pg_temp.uno('Juan', 'Casa', 'Garita', 5000, 5720), 'ERROR 22023 Ese puesto está apagado. Enciéndalo en la ficha del sitio o escoja otro.');
  update public.shifts set cancelled = true where company_id = est.i('empresa');
  update public.site_posts set active = false where company_id = est.i('empresa');
  perform pg_temp.sale('C5 un sitio sin puestos', pg_temp.uno('Juan', 'Casa', null, 5000, 5720), 'ERROR 22023 Casa todavía no tiene puestos. Cree el puesto en la ficha del sitio y vuelva a guardar el turno.');

  -- C6: el turno manda.
  perform est.mundo(false); update public.site_posts set cover_from = '00:00', cover_to = '00:00' where company_id = est.i('empresa');
  update public.guard_sites set post_id = est.i('Garita') where guard_id = est.i('Beto') and site_id = est.i('Casa');
  perform pg_temp.uno('Beto', 'Casa', null, 0, semana), pg_temp.uno('Juan', 'Norte', null, 0, 720);
  update public.guard_sites set post_id = est.i('Portón') where guard_id = est.i('Beto') and site_id = est.i('Casa');
  insert into public.site_posts (company_id, site_id, name) values (est.i('empresa'), est.i('Norte'), 'Bodega 2');
  perform pg_temp.sale('C6 (regla base 3) cambian el puesto fijo de Beto y abren otro puesto en Norte: los turnos siguen donde se cargaron', pg_temp.turnos(), 'Beto Garita, Juan Bodega');

  -- C13: cuánto dura.
  perform pg_temp.sale('C13 (regla base 1) 45 minutos', pg_temp.uno('Leo', 'Casa', 'Portón', 0, 45), 'ERROR 22023 Un turno dura de 1 hora a 31 días. Este dura 45 minutos. Revise el día y la hora de salida.');
  perform pg_temp.sale('C13 40 días', pg_temp.uno('Leo', 'Casa', 'Portón', 0, 40 * 1440), 'ERROR 22023 Un turno dura de 1 hora a 31 días. Este dura 40 días. Revise el día y la hora de salida.');
  perform pg_temp.sale('C13 sale antes de entrar', pg_temp.uno('Leo', 'Casa', 'Portón', 60, 0), 'ERROR 22023 La salida tiene que ser después de la entrada. Revise el día y la hora de salida.');
  perform pg_temp.sale('C13 1 hora exacta', pg_temp.uno('Leo', 'Casa', 'Portón', 0, 60), 'Portón');
  perform pg_temp.sale('C13 31 días exactos', pg_temp.uno('Leo', 'Casa', 'Portón', 60, 60 + 31 * 1440), 'Portón');

  -- C14: cancelar libera el puesto, y un turno viejo sin puesto se puede cancelar.
  perform est.va(4000);
  perform pg_temp.sale('C14 (regla base 1) se cancela a mitad y otro ocupa lo que falta', pg_temp.cambia('Beto', 'cancelled = true') || ' ' || pg_temp.uno('Ana', 'Casa', 'Garita', 4000, semana), 'cambió Garita');
  set local session_replication_role = replica;
  insert into public.shifts (company_id, site_id, guard_id, starts_at, ends_at) values (est.i('empresa'), est.i('Casa'), est.i('Eva'), est.hora(0), est.hora(720));
  set local session_replication_role = origin;
  perform pg_temp.sale('C14 un turno viejo sin puesto se cancela', pg_temp.cambia('Eva', 'cancelled = true'), 'cambió');

  -- C16 y C25: quién puede.
  v := pg_temp.uno('Eva', 'Norte', 'Bodega', 9000, 9720, 'Sahir'); w := pg_temp.uno('Eva', 'Norte', 'Bodega', 9000, 9720, 'Leo');
  perform pg_temp.di('C16 un supervisor sin ese permiso y un guarda siguen sin cargar turnos', v like 'ERROR 42501%' and w like 'ERROR 42501%', v || ' / ' || w);
  perform pg_temp.sale('C16 la explicación del choque no le dice nada a otro guarda', pg_temp.choque('Leo', 'Juan', 'Garita', 4000, 5000), 'nada');
  insert into public.companies (id, name) values ('00000000-0000-0000-0000-0000000000aa', 'Otra');
  insert into est.quien values ('esta', est.i('empresa')); update est.quien set id = '00000000-0000-0000-0000-0000000000aa' where quien.k = 'empresa';
  perform est.persona('Otra', 'company_admin'); update est.quien set id = est.i('esta') where quien.k = 'empresa';
  perform pg_temp.sale('C16 ni a la administración de otra empresa', pg_temp.choque('Otra', 'Juan', 'Garita', 4000, 5000), 'nada');
  v := pg_temp.uno('Juan', 'Casa', 'Garita', 4100, 4800, 'Josselyn', 'Cobertura: escrita a mano');
  perform pg_temp.di('C25 (regla base 1) la nota "Cobertura:" no deja encimar', v like 'ERROR 23P01%', v);
  v := pg_temp.cambia('Ana', 'is_cover = true');
  perform pg_temp.di('C25 marcarlo como cobertura: la base no da permiso', v like 'ERROR 42501%', v);
  select string_agg(p, ', ') into v from unnest(array['is_cover', 'created_by', 'created_at']) p where has_column_privilege('authenticated', 'public.shifts', p, 'insert') or has_column_privilege('authenticated', 'public.shifts', p, 'update');
  perform pg_temp.di('C25 ni la dejan escribir quién lo creó', v is null and not has_column_privilege('authenticated', 'public.shifts', 'company_id', 'update'), v);

  -- C15, C23 y C27: el puesto no deja turnos afuera.
  perform est.mundo(false); perform pg_temp.horario('Garita', '06:00', '18:00');
  perform pg_temp.carga(jsonb_build_array(jsonb_build_array('Ana', 'Casa', 'Garita', 1080, 1800), jsonb_build_array('Leo', 'Casa', 'Garita', 2520, 3240), jsonb_build_array('Ana', 'Casa', 'Garita', 3960, 4680)));
  perform pg_temp.sale('C15 apagar un puesto con turnos por venir', pg_temp.ficha('Garita', 'active = false'), '22023 El puesto «Garita» tiene 3 turnos por venir; el primero es de Ana, ' || private.hora(est.i('empresa'), est.hora(1080)) || '. Muévalos o cancélelos antes de apagarlo.');
  perform pg_temp.sale('C23 (regla base 6) acortar el horario', pg_temp.ficha('Garita', 'cover_from = ''07:00'''), '22023 El puesto «Garita» tiene 3 turnos fuera de ese horario; el primero es de Ana, ' || private.hora(est.i('empresa'), est.hora(1080)) || '. Cámbielos o cancélelos antes de cambiar el horario.');
  perform pg_temp.sale('C23 alargarlo entra', pg_temp.ficha('Garita', 'cover_from = ''05:00'''), 'cambió');
  perform pg_temp.sale('C27 (regla base 6) con turnos por venir no baja a 0 guardas', pg_temp.ficha('Garita', 'guards_required = 0'), '22023 El puesto «Garita» tiene 3 turnos por venir; el primero es de Ana, ' || private.hora(est.i('empresa'), est.hora(1080)) || '. Muévalos o cancélelos antes de dejarlo en 0 guardas.');
  perform pg_temp.cambia('Ana', 'cancelled = true'), pg_temp.cambia('Leo', 'cancelled = true');
  perform pg_temp.sale('C27 sin ellos, sí', pg_temp.ficha('Garita', 'guards_required = 0'), 'cambió');
  perform pg_temp.sale('C27 y ya no se le cargan turnos', pg_temp.uno('Ana', 'Casa', 'Garita', 1080, 1800), 'ERROR 22023 Ese puesto dice que necesita 0 guardas. Suba el número en la ficha del sitio y vuelva a guardar el turno.');
  perform pg_temp.sale('C15 sin turnos, se apaga', pg_temp.ficha('Garita', 'active = false'), 'cambió');

  -- C29: reactivar un turno cancelado cuando ya hay otro a esa hora.
  perform est.mundo(false);
  perform pg_temp.uno('Beto', 'Casa', 'Garita', 1080, 1800), pg_temp.cambia('Beto', 'cancelled = true'), pg_temp.uno('Ana', 'Casa', 'Garita', 1080, 1800);
  v := pg_temp.cambia('Beto', 'cancelled = false');
  perform pg_temp.di('C29 (regla base 1) reactivar el de Beto con Ana en Garita: se rechaza', v like 'ERROR 23P01%shifts_post_no_overlap%', v);
  perform pg_temp.sale('C29 y la explicación trae a Ana y sus horas', regexp_replace(pg_temp.choque('Josselyn', 'Beto', 'Garita', 1080, 1800), '\.0+', '', 'g'), 'puesto Ana Garita 1080 a 1800');
  perform pg_temp.cambia('Ana', 'cancelled = true'), pg_temp.uno('Beto', 'Casa', 'Portón', 1080, 1800);
  v := pg_temp.cambia('Beto', 'cancelled = false');
  perform pg_temp.di('C29 con Beto ya en otro puesto, tampoco', v like 'ERROR 23P01%shifts_no_overlap%', v);
  perform pg_temp.sale('C29 y dice que es Beto en Portón', regexp_replace(pg_temp.choque('Josselyn', 'Beto', 'Garita', 1080, 1800), '\.0+', '', 'g'), 'guarda Beto Portón 1080 a 1800');

  -- C21: el horario del puesto. Mediodía = 0; las 6:00 de mañana = 1080; las 18:00 de hoy = 360.
  perform est.mundo(false); perform pg_temp.horario('Garita', '06:00', '18:00');
  q := 'ERROR 22023 Garita trabaja de 6:00 AM a 6:00 PM. Este turno se sale de ese horario. Cargue un turno por día, o amplíe el horario en la ficha del sitio.';
  perform pg_temp.sale('C21 (regla base 6) un turno de 7 días en un puesto de día', pg_temp.uno('Ana', 'Casa', 'Garita', 1080, 1080 + semana), q);
  select pg_temp.carga(jsonb_agg(jsonb_build_array('Ana', 'Casa', 'Garita', 1080 + 1440 * i, 1800 + 1440 * i))) into v from generate_series(0, 6) i;
  perform pg_temp.di('C21 siete de 6 a 18 entran', v = 'Garita, Garita, Garita, Garita, Garita, Garita, Garita', v);
  perform est.mundo(false); perform pg_temp.horario('Garita', '18:00', '06:00');
  perform pg_temp.sale('C21 en un puesto de noche, de 18 a 6 entra', pg_temp.uno('Ana', 'Casa', 'Garita', 360, 1080), 'Garita');
  perform pg_temp.sale('C21 y de 6 a 7 no', pg_temp.uno('Leo', 'Casa', 'Garita', 1080, 1140), replace(q, '6:00 AM a 6:00 PM', '6:00 PM a 6:00 AM'));
  perform est.mundo(false); perform pg_temp.horario('Garita', '06:00', '18:00', '{2,6}');
  perform pg_temp.sale('C21 solo martes y sábado: el lunes no, y dice los días', pg_temp.uno('Ana', 'Casa', 'Garita', 1080 + 1440, 1800 + 1440), replace(q, 'PM.', 'PM, solo martes y sábado.'));
  perform pg_temp.sale('C21 el martes sí', pg_temp.uno('Ana', 'Casa', 'Garita', 1080 + 2880, 1800 + 2880), 'Garita');
  perform pg_temp.horario('Portón', '00:00', '00:00', '{6}');
  perform pg_temp.sale('C21 las 24 horas, solo sábado: el domingo no', pg_temp.uno('Leo', 'Casa', 'Portón', 1080, 1800), 'ERROR 22023 Portón trabaja las 24 horas, solo sábado. Este turno se sale de ese horario. Cargue un turno por día, o amplíe el horario en la ficha del sitio.');

  -- C22: un turno viejo que se sale del horario no pone la roja de madrugada.
  perform est.mundo(false); perform pg_temp.horario('Garita', '06:00', '18:00');
  set local session_replication_role = replica;
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values (est.i('empresa'), est.i('Casa'), est.i('Garita'), est.i('Leo'), est.hora(480), est.hora(1800));
  set local session_replication_role = origin;
  perform est.va(840); perform pg_temp.relojes(); perform est.va(850); perform pg_temp.relojes();
  perform pg_temp.sale('C22 (regla base 6) a las 2:00 AM no pide guarda ni suena', pg_temp.garita(), 'no pide | nada');
  perform est.va(1080); perform pg_temp.relojes(); perform est.va(1090); perform pg_temp.relojes();
  perform pg_temp.sale('C22 a las 6:10 AM, si no está, sí', pg_temp.garita(), 'pide, hueco | SUENA');

  -- C8: 7 días y nadie llega; y cargado tarde, al tercer día.
  foreach caso in array array['cargado a tiempo', 'cargado el tercer día'] loop
    perform est.mundo(false); update public.site_posts set cover_from = '00:00', cover_to = '00:00' where company_id = est.i('empresa');
    if caso = 'cargado a tiempo' then
      perform pg_temp.uno('Ana', 'Casa', 'Garita', 0, semana); perform est.va(12); perform pg_temp.relojes(); perform est.va(40); perform pg_temp.relojes();
      perform pg_temp.sale('C8 (regla base 17) nadie llega: roja abierta el primer día', pg_temp.alertas(), 'abierta');
    end if;
    perform est.va(4320); if caso <> 'cargado a tiempo' then perform pg_temp.uno('Ana', 'Casa', 'Garita', 0, semana); end if; perform pg_temp.relojes();
    perform pg_temp.sale('C8 ' || caso || ': al tercer día la roja está abierta y el turno sale sin llegada', pg_temp.alertas() || ' ' || (private.site_punctuality(est.i('Casa')) ->> 'state'), 'abierta sin_llegada');
    perform est.ya('Ana', format('select r_id::text from public.record_verification(%L, %L, null, ''shift_start'', ''password_fallback'', null, null, 14.6, -90.5, ''x'', null, now(), null)', gen_random_uuid(), est.i('Casa')));
    perform est.recibe('Ana', 'Garita'); perform est.va(4325); perform pg_temp.late('Ana'); perform pg_temp.relojes();
    perform pg_temp.sale('C8 ' || caso || ': Ana llega y recibe ese día, y la roja se cierra', pg_temp.alertas() || ' ' || pg_temp.ve('Garita'), 'cerrada occupied ok desde -; está Ana desde 4320');
  end loop;

  -- C9: el quinto día, cada rol lee lo mismo.
  perform est.mundo(false); update public.site_posts set cover_from = '00:00', cover_to = '00:00' where company_id = est.i('empresa');
  perform pg_temp.uno('Beto', 'Casa', 'Garita', 0, semana); perform est.recibe('Beto', 'Garita'); perform est.va(5 * 1440); perform pg_temp.late('Beto');
  insert into public.company_modules (company_id, module, enabled) values (est.i('empresa'), 'monitoreo', true) on conflict (company_id, module) do update set enabled = true;
  perform est.persona('Mónica', 'monitoreo');
  q := 'select string_agg((x ->> ''name'') || '' en '' || coalesce(x ->> ''post'', x ->> ''post_name'', ''?''), '', '') from jsonb_array_elements(public.supervisor_overview()) s, jsonb_array_elements(s -> ''on_duty'') x where s ->> ''name'' = ''Casa''';
  perform pg_temp.sale('C9 (regla base 1) el día 5, supervisor, monitoreo y administración leen que Beto está en Garita', concat_ws(' / ', est.pide('Sahir', q), est.pide('Mónica', q), est.pide('Josselyn', q)), 'Beto en Garita / Beto en Garita / Beto en Garita');
  perform pg_temp.sale('C9 y su turno sale en la lista con su puesto, sus dos horas y sin ser cobertura', est.pide('Josselyn', format('select post_name || '' '' || (starts_at = %L) || '' '' || (ends_at = %L) || '' '' || is_cover from public.shift_log where company_id = %L', est.hora(0), est.hora(semana), est.i('empresa'))), 'Garita true true false');

  -- C10: el tercer día Beto se va y mandan a cubrir lo que falta.
  perform est.mundo(false); update public.site_posts set cover_from = '00:00', cover_to = '00:00' where company_id = est.i('empresa');
  perform pg_temp.uno('Beto', 'Casa', 'Garita', 0, semana); perform est.recibe('Beto', 'Garita'); perform est.va(4320); perform pg_temp.late('Beto', 'Casa', null, 4310); perform pg_temp.relojes();
  select id into s from public.shifts where guard_id = est.i('Beto'); update est.quien set id = s where quien.k = 'turno';
  perform est.manda('Eva'); perform est.va(4330); perform pg_temp.reporta('Eva', 'Casa'); perform est.llega('Eva'); perform est.va(4331); perform pg_temp.reporta('Eva', 'Casa');
  -- Su teléfono reporta cada 20 minutos, por la puerta de verdad, hasta 25 horas después de que la mandaron.
  for k in 0..76 loop
    perform est.va(4331 + k * 20); perform est.pide('Eva', format('select public.guard_beat(gen_random_uuid(), %L, 14.6, -90.5, 10, 80, false, ''{}''::jsonb, false, null)::text', reloj.now()));
    if k % 12 = 0 then perform pg_temp.relojes(); perform private.post_absent_tick(); end if;
  end loop;
  perform pg_temp.sale('C10 (regla base 28) Eva cubre lo que falta: 25 horas después sigue ahí, en el turno de Beto',
    (select string_agg(p.full_name, ', ') from private.post_people(est.i('Garita')) g join public.profiles p on p.id = g.guard_id where g.counts) || ' ' || (select count(*) from public.shifts where company_id = est.i('empresa')), 'Eva 1');

  -- C25 y C10: mandar a cubrir sin turno sí queda marcado, y no choca con el turno que se carga después.
  perform est.mundo(false); update public.site_posts set cover_from = '00:00', cover_to = '00:00' where company_id = est.i('empresa');
  update est.quien set id = gen_random_uuid() where quien.k = 'turno'; perform est.manda('Eva');
  perform pg_temp.sale('C25 (regla base 28) mandar a cubrir sin turno queda marcado como cobertura', (select string_agg(is_cover::text, ',') from public.shifts where company_id = est.i('empresa')), 'true');
  perform pg_temp.sale('C10 y el turno de Beto entra encima de esa cobertura', pg_temp.uno('Beto', 'Casa', 'Garita', 0, semana), 'Garita');

  -- C28: mandar a cubrir fuera del horario. Lo que sigue es, renglón por renglón, lo que hacía la base antes de este cambio.
  for k in 1..4 loop
    perform est.mundo(false); perform pg_temp.horario('Garita', '06:00', '18:00'); truncate paso;
    if k <= 2 then
      perform pg_temp.uno('Leo', 'Casa', 'Garita', 0, 360); perform pg_temp.mira(20); perform est.va(355);
    else perform est.va(840); end if;
    update est.quien set id = gen_random_uuid() where quien.k = 'turno'; perform est.manda('Eva'); perform pg_temp.mira(case when k <= 2 then 355 else 840 end);
    if k = 2 then perform est.va(365); perform pg_temp.reporta('Eva', 'Casa'); perform est.llega('Eva'); perform pg_temp.mira(365, -1); perform pg_temp.mira(395, 390); end if;
    if k = 4 then perform est.va(850); perform pg_temp.reporta('Eva', 'Casa'); perform est.llega('Eva'); perform pg_temp.mira(850, -1); end if;
    if k <= 2 then perform pg_temp.mira(400, case when k = 2 then 390 end); perform pg_temp.mira(480, case when k = 2 then 390 end); perform pg_temp.mira(840);
    else perform pg_temp.mira(865, case when k = 4 then 855 end); perform pg_temp.mira(900, case when k = 4 then 855 end); end if;
    perform pg_temp.mira(1087);
    select string_agg(x, ' ; ' order by n) into v from paso;
    perform pg_temp.sale('C28 (regla base 16) ' || (array['mandan a las 5:55 PM y no llega', 'mandan a las 5:55 PM, llega y se va', 'mandan a las 2:00 AM y no llega', 'mandan a las 2:00 AM, llega y se va'])[k], v, (array[
      '20 pide, hueco | SUENA ; 355 pide, hueco | callada ; 400 pide, hueco | SUENA ; 480 no pide | callada ; 840 no pide | callada ; 1087 pide | SUENA',
      '20 pide, hueco | SUENA ; 355 pide, hueco | callada ; 365 pide, cubre Eva | callada ; 395 pide, hueco, cubre Eva (no cuenta) | callada, SUENA ; 400 pide, hueco, cubre Eva (no cuenta) | callada, SUENA ; 480 no pide | callada, callada ; 840 no pide | callada, callada ; 1087 pide, hueco | callada, SUENA',
      '840 pide | callada ; 865 pide, hueco | SUENA ; 900 pide, hueco | SUENA ; 1087 pide | SUENA',
      '840 pide | callada ; 850 pide, cubre Eva | callada ; 865 pide, cubre Eva | callada ; 900 pide, hueco, cubre Eva (no cuenta) | callada, SUENA ; 1087 pide, hueco | callada, SUENA'])[k]);
  end loop;
end $$;

-- C24: el horario nuevo contesta lo mismo que el cálculo de antes, minuto a minuto durante 8 días, con 100 horarios.
do $$
declare v_mal int; v_total int; v_otros int;
begin
  perform est.mundo(false);
  insert into public.site_posts (company_id, site_id, name, cover_from, cover_to, days)
  select est.i('empresa'), est.i('Casa'), 'p' || a || b || d::text, a::time, b::time, d
    from unnest(array['00:00', '06:00', '18:00', '19:00', '23:30']) a, unnest(array['00:00', '06:00', '18:00', '23:00', '05:15']) b, (values ('{1,2,3,4,5,6,7}'::smallint[]), ('{2,6}'), ('{7}'), ('{1,2,3,4,5}')) x (d);
  with p as materialized (select sp.id, sp.cover_from f, sp.cover_to t, sp.days, private.post_hours(sp.id, est.hora(0), est.hora(11520)) h from public.site_posts sp where sp.company_id = est.i('empresa') and sp.name ~ '^p\d'),
  x as (select p.*, m.at, m.at at time zone 'America/Guatemala' l from p, lateral (select est.hora(0) + make_interval(mins => i) as at from generate_series(0, 11519) i) m)
  select count(*), count(*) filter (where h @> at is distinct from case when f = t then extract(isodow from l)::smallint = any (days)
      when f < t then l::time >= f and l::time < t and extract(isodow from l)::smallint = any (days)
      else (l::time >= f and extract(isodow from l)::smallint = any (days)) or (l::time < t and extract(isodow from (l - interval '1 day'))::smallint = any (days)) end) into v_total, v_mal from x;
  perform pg_temp.di('C24 (regla base 6) 100 horarios, minuto a minuto durante 8 días', v_total = 1152000 and v_mal = 0, v_mal || ' de ' || v_total);
  select count(*) into v_otros from public.site_posts sp, generate_series(0, 11519, 97) i
   where sp.company_id = est.i('empresa') and sp.name ~ '^p\d' and private.post_needs_guard(sp.id, est.hora(i)) is distinct from private.post_hours(sp.id, est.hora(0), est.hora(11520)) @> est.hora(i);
  perform pg_temp.di('C24 y preguntar por una hora suelta da lo mismo que preguntar por los 8 días', v_otros = 0, v_otros::text);
end $$;
do $$ begin raise exception E'\nINFORME:\n%', (select string_agg(renglon, E'\n' order by n) from informe); end $$;
rollback;
