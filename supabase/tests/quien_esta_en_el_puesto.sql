-- Prueba de la única respuesta a "¿quién está en el puesto?" (docs/disenos/quien-esta-en-el-puesto.md, casos C1 a C20 y C29 a C36).
-- Usa las puertas de verdad, con los permisos de cada persona, y le pregunta lo mismo a la alarma, la tarjeta, el SOS, las fotos y las
-- rondas: tienen que contestar igual. Corre con un reloj de prueba. Se deshace sola (INFORME). Esperado: todo "ok".
begin;
\ir dos_conexiones/comun/reloj.sql
\ir dos_conexiones/comun/estancias.sql
\ir dos_conexiones/comun/recargar_estancias.sql
create temp table informe (n serial, renglon text);
create function pg_temp.di(p_caso text, p_bien boolean, p_salio text default '') returns void language sql as $$
  insert into informe (renglon) values (p_caso || case when coalesce(p_bien, false) then ': ok' else ' [' || coalesce(p_salio, 'nulo') || ']: FALLA' end) $$;
create function pg_temp.nombre(p uuid) returns text language sql stable as $$ select full_name from public.profiles where id = p $$;
create function pg_temp.lista(p uuid[]) returns text language sql stable as $$
  select coalesce(string_agg(distinct pg_temp.nombre(x), ', '), 'nadie') from unnest(p) x $$;
-- Lo que contesta cada pantalla sobre un puesto. "alarma" es quien cuenta como presente; las demás, quien lo tiene a cargo.
create function pg_temp.contestan(p_puesto text) returns text language sql stable as $$
  with p as (select sp.id, sp.site_id, sp.name from public.site_posts sp where sp.id = est.i(p_puesto))
  select 'alarma ' || pg_temp.lista(array(select g.guard_id from private.post_guards(p.id) g where g.counts))
      || '; tarjeta ' || pg_temp.lista(array(select (x ->> 'guard_id')::uuid from jsonb_array_elements(private.site_on_duty(p.site_id)) x where x ->> 'post_id' = p.id::text))
      || '; SOS ' || pg_temp.lista(array(select x.user_id from private.panic_peers(p.site_id, est.i('Josselyn')) x where x.post_name = p.name))
      || '; foto ' || pg_temp.lista(array(select x.guard_id from private.photo_on_duty(p.site_id) x where x.post_name = p.name))
      || '; ronda ' || pg_temp.lista(array(select x.person_id from private.patrol_people(p.site_id, p.id) x))
    from p $$;
create function pg_temp.todas(p_quien text) returns text language sql immutable as $$
  select format('alarma %1$s; tarjeta %1$s; SOS %1$s; foto %1$s; ronda %1$s', p_quien) $$;
create function pg_temp.dicen(p_caso text, p_puesto text, p_espera text) returns void language plpgsql as $$
declare v text := pg_temp.contestan(p_puesto);
begin perform pg_temp.di(p_caso, v = p_espera, v); end $$;
-- A quién se le pide la foto si nadie eligió.
create function pg_temp.foto(p_sitio text) returns text language sql stable as $$ select pg_temp.lista(array(select d.guard_id from private.photo_duty(est.i(p_sitio)) d)) $$;
-- El teléfono de quien cubre reporta ahora, dentro del sitio o afuera desde el minuto p_fuera.
create function pg_temp.reporta(p_quien text, p_sitio text, p_fuera numeric default null) returns void language sql as $$
  insert into private.cover_presence (user_id, site_id, happened_at, last_fix_at, inside_site, outside_since, by_phone)
  values (est.i(p_quien), est.i(p_sitio), reloj.now(), reloj.now(), p_fuera is null, est.hora(p_fuera), true)
  on conflict (user_id) do update set site_id = excluded.site_id, happened_at = excluded.happened_at, last_fix_at = excluded.last_fix_at,
    inside_site = excluded.inside_site, outside_since = excluded.outside_since, by_phone = true $$;

-- Lo que su propio teléfono cree: si no tiene puesto, el servicio de turno se apaga.
create function pg_temp.telefono(p_quien text) returns text language sql stable as $$
  select coalesce((select z.name from public.site_posts z where z.id = (private.guard_duty_now(est.i(p_quien)) ->> 'post_id')::uuid), 'sin puesto') $$;
-- El teléfono de un guarda: último reporte en el minuto p_ultimo, y fuera del sitio desde p_fuera.
create function pg_temp.late(p_quien text, p_sitio text, p_ultimo numeric, p_fuera numeric default null) returns void language sql as $$
  insert into public.guard_presence (guard_id, site_id, company_id, last_beat_at, happened_at, inside_site, outside_since)
  values (est.i(p_quien), est.i(p_sitio), est.i('empresa'), est.hora(p_ultimo), est.hora(p_ultimo), p_fuera is null, est.hora(p_fuera))
  on conflict (guard_id) do update set site_id = excluded.site_id, last_beat_at = excluded.last_beat_at, happened_at = excluded.happened_at,
    inside_site = excluded.inside_site, outside_since = excluded.outside_since $$;
-- Lo que firmó sin señal en el minuto p_toque y entra ahora, por la misma puerta que usa el teléfono.
create function pg_temp.tarde(p_quien text, p_puesto text, p_tipo text, p_toque numeric) returns text language sql as $$
  select est.pide(p_quien, format('select ''entró'' from public.record_handover(gen_random_uuid(), %L, %L, ''[]'', p_happened_at => %L, p_clock => %L)', est.i(p_puesto), p_tipo, est.hora(p_toque),
    jsonb_build_object('age_s', round((est.min() - p_toque) * 60), 'sent', reloj.now()))) $$;
create function pg_temp.ronda() returns uuid language sql as $$
  insert into public.company_modules (company_id, module, enabled) values (est.i('empresa'), 'rondas', true) on conflict (company_id, module) do update set enabled = true;
  insert into public.patrol_settings (site_id, company_id, enabled, by_zone, every_minutes) values (est.i('Casa'), est.i('empresa'), true, false, 720) on conflict (site_id) do nothing;
  insert into public.patrol_points (id, company_id, site_id, name, code) values (gen_random_uuid(), est.i('empresa'), est.i('Casa'), 'Portón', gen_random_uuid()::text);
  insert into public.patrol_rounds (company_id, site_id, guard_id, due_at, expires_at, zoned, points_total)
  values (est.i('empresa'), est.i('Casa'), est.i('Ana'), reloj.now(), reloj.now() + interval '30 minutes', false, 1) returning id $$;
create function pg_temp.visita(p_clase text) returns uuid language sql as $$
  insert into public.access_entries (id, company_id, site_id, kind, person_name, entered_at, exit_due_at)
  values (gen_random_uuid(), est.i('empresa'), est.i('Casa'), p_clase, 'Rosa', reloj.now() - interval '1 hour', reloj.now() - interval '1 minute') returning id $$;

do $$
declare a text; b text; x record; v uuid; n int;
begin
  perform est.mundo();
  perform pg_temp.dicen('C1 (regla base 1) nadie ha recibido Garita: todas dicen que no hay nadie', 'Garita', pg_temp.todas('nadie'));
  perform est.recibe('Ana', 'Garita');
  perform pg_temp.dicen('C1 (regla base 1) Ana recibe Garita: todas dicen Ana', 'Garita', pg_temp.todas('Ana'));
  perform est.va(10); perform est.recibe('Beto', 'Garita');
  perform pg_temp.dicen('C2 (regla base 1) Beto recibe con Ana ahí: todas dicen Beto', 'Garita', pg_temp.todas('Beto'));
  perform pg_temp.di('C2 (regla base 1) y la foto sin elegir a quién se le pide a Beto', pg_temp.foto('Casa') = 'Beto', pg_temp.foto('Casa'));
  perform est.va(20); perform est.rota('Beto', 'Garita', 'Portón');
  perform pg_temp.dicen('C3 (reglas base 1 y 25) Beto cambia a Portón: en Garita no queda nadie', 'Garita', pg_temp.todas('nadie'));
  perform pg_temp.dicen('C3 (reglas base 1 y 25) y en Portón está Beto', 'Portón', pg_temp.todas('Beto'));
  perform est.va(30); perform est.entrega('Beto', 'Portón');
  perform pg_temp.dicen('C4 (regla base 1) Beto entrega: no queda nadie', 'Portón', pg_temp.todas('nadie'));
  perform pg_temp.di('C4 (regla base 1) y no se le pide foto a nadie', pg_temp.foto('Casa') = 'nadie', pg_temp.foto('Casa'));

  perform est.mundo(); perform est.recibe('Ana', 'Garita'); perform est.va(10); perform est.recibe('Ana', 'Bodega');
  perform pg_temp.dicen('C5 (regla base 1, contrato R19) Ana recibe en otro sitio sin entregar: en Garita ya no está para nadie', 'Garita', pg_temp.todas('nadie'));
  perform pg_temp.dicen('C5 (regla base 1, contrato R19) y está en Bodega para todas', 'Bodega', pg_temp.todas('Ana'));
  perform pg_temp.di('C5 (regla base 1, contrato R19) a Ana no se le pide la foto de Casa', pg_temp.foto('Casa') = 'nadie' and pg_temp.foto('Norte') = 'Ana', pg_temp.foto('Casa') || '/' || pg_temp.foto('Norte'));
  select string_agg(h.post_name, ', ' order by h.post_name) into a from public.sites s cross join lateral private.guard_post_held(est.i('Ana'), s.id) h where s.company_id = est.i('empresa');
  perform pg_temp.di('C5 (regla base 1, contrato R19) y si se pregunta por ella, tiene un solo puesto', a = 'Bodega', a);

  perform est.mundo(); perform est.recibe('Ana', 'Garita'); perform est.va(10); perform est.cierra('Ana', 'Casa');
  perform pg_temp.dicen('C6 (contrato R15) la administración le cierra el turno a Ana: no queda nadie', 'Garita', pg_temp.todas('nadie'));
  perform pg_temp.di('C6 (contrato R15) y no se le pide foto', pg_temp.foto('Casa') = 'nadie', pg_temp.foto('Casa'));
  perform est.mundo(); perform est.recibe('Ana', 'Garita'); perform est.va(5); perform est.recibe('Beto', 'Portón'); perform est.va(10); perform est.cierra('Beto', 'Casa');
  perform pg_temp.di('C6 (contrato R15) se fue el último que recibió: la foto se le pide a Ana, que sigue', pg_temp.foto('Casa') = 'Ana', pg_temp.foto('Casa'));
  perform est.mundo(); perform est.recibe('Ana', 'Garita'); perform est.va(10); perform est.desactiva('Ana');
  perform pg_temp.dicen('C7 (contrato R15) desactivan la cuenta de Ana: no queda nadie', 'Garita', pg_temp.todas('nadie'));

  -- Cubrir.
  perform est.mundo(); perform est.va(25); perform est.manda('Sahir'); perform est.va(30);
  perform pg_temp.dicen('C8 (contrato R17) Sahir va en camino: todavía no está', 'Garita', pg_temp.todas('nadie'));
  perform est.llega('Sahir');
  perform pg_temp.dicen('C8 (contrato R17) Sahir llega a cubrir: cuenta para la alarma y para la ronda; sin acta, no lo tiene a su cargo', 'Garita', 'alarma Sahir; tarjeta nadie; SOS nadie; foto nadie; ronda Sahir');
  update public.shifts set post_id = est.i('Portón') where id = est.i('turno');
  a := (select pg_temp.lista(array(select g.guard_id from private.post_guards(est.i('Garita')) g where g.counts)));
  b := (select pg_temp.lista(array(select g.guard_id from private.post_guards(est.i('Portón')) g where g.counts)));
  perform pg_temp.di('C9 (reglas base 5 y 35) le cambian el puesto al turno que Sahir ya cubre: sigue contando donde está', a = 'Sahir' and b = 'nadie', a || '/' || b);
  update public.shifts set post_id = est.i('Garita') where id = est.i('turno');
  perform est.va(40); perform est.recibe('Leo', 'Garita');
  perform pg_temp.dicen('C10 (regla base 28) Leo recibe: Sahir deja de cubrir y todas dicen Leo', 'Garita', pg_temp.todas('Leo'));
  perform est.mundo(); perform est.recibe('Eva', 'Portón'); perform est.va(25); perform est.manda('Eva'); perform est.va(30); perform est.llega('Eva');
  a := pg_temp.contestan('Portón');
  perform pg_temp.di('C11 Eva tiene Portón y cubre Garita: cuenta en los dos, como hoy (lo cambia "quién va a cubrir")',
    a like 'alarma Eva;%' and exists (select 1 from private.post_guards(est.i('Garita')) g where g.guard_id = est.i('Eva') and g.counts and g.reception_id is null), a);
  perform est.mundo(); perform est.recibe('Juan', 'Garita'); perform est.va(25); perform est.manda('Juan'); perform est.va(26);
  -- Tocó "Llegué" a las 12:26 sin señal; entrega a las 12:30 y el aviso entra a las 12:35.
  perform est.va(30); perform est.entrega('Juan', 'Garita'); perform est.va(35); perform est.pide('Juan', 'select 1');
  begin perform est.llega('Juan', 26); exception when others then null; end;
  perform pg_temp.dicen('C12 (regla base 1) Juan tocó "Llegué" sin señal, entregó y después entra el aviso: ya no está', 'Garita', pg_temp.todas('nadie'));

  -- Seguir ahí o no: los tiempos de hoy.
  perform est.mundo(); perform est.va(25); perform est.manda('Sahir'); perform est.va(30); perform est.llega('Sahir');
  perform est.va(40); perform pg_temp.reporta('Sahir', 'Casa', 40); perform est.va(44);
  perform pg_temp.di('C13 (regla base 17, contrato R17) Sahir salió hace 4 min: todavía cuenta', (select g.counts from private.post_guards(est.i('Garita')) g));
  perform est.va(46); perform pg_temp.reporta('Sahir', 'Casa', 40);
  perform pg_temp.di('C13 (regla base 17, contrato R17) a los 6 min ya no', (select not g.counts and g.gone_since = est.hora(40) from private.post_guards(est.i('Garita')) g));
  perform est.va(50); perform pg_temp.reporta('Sahir', 'Casa');
  perform pg_temp.di('C13 (regla base 17, contrato R17) vuelve a entrar: cuenta otra vez', (select g.counts from private.post_guards(est.i('Garita')) g));
  perform est.mundo(); perform est.recibe('Ana', 'Garita'); perform est.va(40 * 60); perform pg_temp.late('Ana', 'Casa', 40 * 60);
  perform pg_temp.dicen('C14 (regla base 27) sin turno, a las 40 horas Ana sigue ahí y reporta: es su puesto para todas', 'Garita', pg_temp.todas('Ana'));
  perform est.va(40 * 60 + 29);
  perform pg_temp.di('C14 (regla base 27) ya cumplió y calla hace 29 min: no cuenta, y todavía no figura ausente', (select not g.counts and not g.stale from private.post_guards(est.i('Garita')) g));
  perform est.va(40 * 60 + 31);
  perform pg_temp.di('C14 (regla base 27) a los 31 min, ausente', (select not g.counts and g.stale from private.post_guards(est.i('Garita')) g));
  perform est.mundo(); perform est.recibe('Ana', 'Garita'); perform est.va(60); perform est.recibe('Ana', 'Garita'); perform est.va(120); perform est.recibe('Ana', 'Garita');
  perform pg_temp.di('C15 Ana lo volvió a recibir dos veces: lo tiene desde la primera, y la última acta es la de las 2:00',
    (select date_trunc('minute', g.held_since) = est.hora(0) and date_trunc('minute', g.since) = est.hora(120) from private.post_people(est.i('Garita')) g),
    (select concat_ws(' ', g.held_since, g.since) || ' ' || est.hay() from private.post_people(est.i('Garita')) g));

  -- La estancia guarda la hora del toque (docs/disenos/la-estancia-guarda-la-hora-del-toque.md, C10): turno de 7 días con un día sin señal en medio.
  perform est.mundo(); update public.shifts set ends_at = est.hora(7 * 1440) where id = est.i('turno');
  perform est.recibe('Leo', 'Garita'); perform est.va(3 * 1440); perform pg_temp.late('Leo', 'Casa', 3 * 1440);
  perform est.va(4 * 1440 - 1);
  perform pg_temp.di('C10 (reglas base 3 y 27) un día entero sin señal: la estancia sigue abierta', est.hay() like 'Leo tiene Garita%' and est.hay() not like '%|%', est.hay());
  perform est.va(4 * 1440); perform pg_temp.late('Leo', 'Casa', 4 * 1440);
  perform pg_temp.di('C10 vuelve la señal: es la misma y única estancia, desde el primer día, y cuenta', (select count(*) from public.post_stays t where t.guard_id = est.i('Leo')) = 1
      and (select date_trunc('minute', g.held_since) = est.hora(0) from private.post_people(est.i('Garita')) g) and (select g.counts from private.post_guards(est.i('Garita')) g), est.hay());
  a := pg_temp.tarde('Leo', 'Garita', 'reception', 3.5 * 1440);
  perform pg_temp.di('C10 si en medio volvió a recibir sin señal, se renueva sin hueco y lo tiene desde el primer día',
    a = 'entró' and not exists (select 1 from private.post_empty(est.i('Garita')))
      and (select date_trunc('minute', g.held_since) = est.hora(0) from private.post_people(est.i('Garita')) g)
      and (select g.counts from private.post_guards(est.i('Garita')) g), a || '; ' || est.hay());

  -- La roja de un puesto que nadie ha recibido, por los dos relojes y en los dos órdenes.
  foreach a in array array['puesto primero', 'turno primero'] loop
    perform est.mundo(); update public.shifts set grace_minutes = 5 where id = est.i('turno'); perform est.va(6);
    if a = 'puesto primero' then perform private.post_empty_check(est.i('Garita')); perform private.start_tick();
    else perform private.start_tick(); perform private.post_empty_check(est.i('Garita')); end if;
    select string_agg(concat_ws(' ', al.source, coalesce(pg_temp.nombre(al.guard_id), 'SIN GUARDA'), coalesce((select z.name from public.site_posts z where z.id = al.post_id), 'SIN PUESTO')), ' | ' order by al.created_at, al.source)
      into b from public.alerts al where al.company_id = est.i('empresa') and al.resolved_at is null and al.closed_at is null;
    perform pg_temp.di('C16 (regla base 17) ' || a || ': la alerta trae a Leo, el guarda del turno, y a Garita', b not like '%SIN %' and b like '%Leo Garita%', b);
  end loop;
  select count(distinct (e.guard_id)) into n from private.post_empty(est.i('Garita')) e;
  perform pg_temp.di('C16 (regla base 17) "Puesto sin guarda" de un puesto que nadie ha recibido nombra al guarda del turno',
    (select e.reason = 'never' and e.guard_id = est.i('Leo') from private.post_empty(est.i('Garita')) e));
  perform est.mundo(false); perform est.va(60);
  perform pg_temp.di('C17 (regla base 6) un puesto nuevo sin turno no inventa a nadie', not exists (select 1 from private.post_empty(est.i('Garita')) e where e.guard_id is not null));

  -- Mucho tiempo sin volver a recibir: lo dicen su turno y si aparece, no la fecha del acta.
  perform est.mundo(false); perform est.recibe('Ana', 'Garita'); perform est.va(16 * 1440);
  perform pg_temp.di('C20 Ana recibió hace 16 días, sin turno y sin reportar: no cuenta', not exists (select 1 from private.post_guards(est.i('Garita')) g where g.counts));
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (est.i('empresa'), est.i('Casa'), est.i('Garita'), est.i('Ana'), est.hora(16 * 1440 - 60), est.hora(16 * 1440 + 60));
  perform pg_temp.dicen('C20 con turno en curso, sigue siendo su puesto para todas', 'Garita', pg_temp.todas('Ana'));

  -- Tener el puesto no es lo mismo que estar ahí: la alarma y la ronda de quien cubre miran si sigue; lo demás, quién lo tiene a cargo.
  perform est.mundo(); perform est.recibe('Ana', 'Garita'); perform est.va(60); perform pg_temp.late('Ana', 'Casa', 60, 49);
  perform pg_temp.dicen('C29 (regla base 17, contrato R19) Ana salió del sitio hace 11 min sin entregar: no cuenta para la alarma y sigue siendo su puesto para las demás', 'Garita',
    'alarma nadie; tarjeta Ana; SOS Ana; foto Ana; ronda Ana');
  perform pg_temp.di('C29 (regla base 17, contrato R19) su teléfono sigue sabiendo que tiene Garita', pg_temp.telefono('Ana') = 'Garita', pg_temp.telefono('Ana'));
  perform est.mundo(false);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values (est.i('empresa'), est.i('Casa'), est.i('Garita'), est.i('Ana'), est.hora(0), est.hora(60));
  perform est.recibe('Ana', 'Garita'); perform est.va(70); perform pg_temp.late('Ana', 'Casa', 64);
  perform pg_temp.dicen('C30 (regla base 27) terminó su turno, no entregó y su teléfono calló hace 6 min: lo mismo', 'Garita', 'alarma nadie; tarjeta Ana; SOS Ana; foto Ana; ronda Ana');
  perform pg_temp.di('C30 (regla base 27) y su teléfono', pg_temp.telefono('Ana') = 'Garita', pg_temp.telefono('Ana'));
  perform est.mundo(false); perform est.recibe('Ana', 'Garita'); perform est.va(13 * 60); perform est.recibe('Ana', 'Garita'); perform est.va(15 * 60); perform pg_temp.late('Ana', 'Casa', 15 * 60);
  perform pg_temp.di('C31 (regla base 27) sin turno, volvió a recibir a las 13 h y reporta: cuenta, y su hora de salida es la de la primera vez',
    (select not g.stale and g.counts and date_trunc('minute', g.ends_at) = est.hora(12 * 60) from private.post_guards(est.i('Garita')) g));
  perform est.mundo(); perform est.recibe('Ana', 'Garita'); a := pg_temp.telefono('Ana'); perform est.va(10); perform est.recibe('Ana', 'Bodega');
  b := pg_temp.telefono('Ana'); perform est.cierra('Ana', 'Norte');
  perform pg_temp.di('C32 (regla base 1) el teléfono de Ana: Garita, después Bodega y, con el turno cerrado, ningún puesto',
    a = 'Garita' and b = 'Bodega' and pg_temp.telefono('Ana') = 'sin puesto', concat_ws('/', a, b, pg_temp.telefono('Ana')));

  -- La ronda de todo el sitio que ya empezó (regla base 9): sacar al guarda no la calla.
  foreach a in array array['le cierran el turno', 'desactivan su cuenta', 'recibe en otro sitio'] loop
    perform est.mundo(); perform est.recibe('Ana', 'Garita'); perform est.va(10); v := pg_temp.ronda(); perform est.va(15);
    if a = 'le cierran el turno' then perform est.cierra('Ana', 'Casa'); elsif a = 'desactivan su cuenta' then perform est.desactiva('Ana'); else perform est.recibe('Ana', 'Bodega'); end if;
    perform est.va(16); perform private.patrol_tick(); select r.status into b from public.patrol_rounds r where r.id = v;
    perform est.va(50); perform private.patrol_tick();
    perform pg_temp.di('C33 (regla base 9) ronda de todo el sitio a medias y a Ana ' || a || ': sigue, y al vencer avisa',
      b = 'pending' and (select r.status from public.patrol_rounds r where r.id = v) = 'missed'
      and exists (select 1 from public.alerts al where al.site_id = est.i('Casa') and al.source = 'round'), b || '/' || (select r.status from public.patrol_rounds r where r.id = v));
  end loop;
  perform est.mundo(); perform est.recibe('Ana', 'Garita'); perform est.va(10); v := pg_temp.ronda(); perform est.va(15); perform est.entrega('Ana', 'Garita');
  perform est.va(16); perform private.patrol_tick();
  perform pg_temp.di('C33 (regla base 9) si Ana entrega, se cancela como hoy (lo cambia el PR 277)', (select r.status from public.patrol_rounds r where r.id = v) = 'cancelled');

  -- Visitas: el aviso va a quien tiene un puesto del sitio, no a quien ya sacaron. La alerta sale igual.
  perform est.mundo(); perform est.recibe('Beto', 'Portón'); perform est.va(5); perform est.recibe('Ana', 'Garita'); perform est.va(10); perform est.cierra('Ana', 'Casa');
  v := pg_temp.visita('pedestrian'); perform private.overstay_tick();
  select pg_temp.lista(array_agg(o.user_id)) into a from public.push_outbox o where o.data ->> 'entry_id' = v::text;
  perform pg_temp.di('C34 (contrato P1) "No ha salido" con el turno de Ana cerrado: le llega a Beto, que sigue en Portón', a = 'Beto', a);
  perform est.entrega('Beto', 'Portón'); v := pg_temp.visita('pedestrian'); perform private.overstay_tick();
  perform pg_temp.di('C34 (contrato P1) sin nadie en el sitio no se le avisa a ningún guarda, y la alerta sale igual',
    not exists (select 1 from public.push_outbox o where o.data ->> 'entry_id' = v::text)
    and exists (select 1 from public.alerts al where al.source = 'overstay' and al.source_id = v));

  -- Quien cubre está donde llegó, también para su propia pantalla y para cerrar el caso.
  perform est.mundo(); perform est.va(25); perform est.manda('Sahir'); perform est.va(30); perform est.llega('Sahir');
  update public.shifts set post_id = est.i('Portón') where id = est.i('turno');
  a := est.pide('Sahir', 'select string_agg(x ->> ''post_name'', '','') from jsonb_array_elements(public.my_cover_active()) x');
  perform pg_temp.di('C35 (regla base 5) le cambian el puesto al turno que cubre: la franja de Sahir sigue diciendo Garita', a = 'Garita', a);
  perform private.post_empty_check(est.i('Portón')); n := (select count(*) from public.alerts al where al.post_id = est.i('Portón'));
  perform est.va(33); perform pg_temp.reporta('Sahir', 'Casa'); perform private.cover_fills_post(e.id) from public.shift_events e where e.shift_id = est.i('turno') and e.event = 'covered';
  perform est.va(36); perform private.post_empty_check(est.i('Portón'));
  perform pg_temp.di('C35 (regla base 5) la roja de Portón no se cierra diciendo que Sahir lo cubre, ni nace otra',
    n = 1 and (select count(*) from public.alerts al where al.post_id = est.i('Portón')) = 1
    and not exists (select 1 from public.alerts al where al.post_id = est.i('Portón') and al.reviewed_at is not null), n::text);
  perform est.ya('Sahir', format('select public.shift_cover_leave(%L)', est.i('turno')));
  a := pg_temp.lista(array(select g.guard_id from private.post_guards(est.i('Garita')) g));
  perform pg_temp.di('C35 (regla base 5) y "Me voy" termina su cobertura de Garita', a = 'nadie', a);

  -- Lo que pasó antes de que se guardaran las estancias: se borra lo guardado y se carga como lo carga la migración.
  perform est.mundo(); perform est.va(5); perform est.recibe('Ana', 'Portón'); perform est.va(25); perform est.manda('Sahir'); perform est.va(30); perform est.llega('Sahir');
  delete from public.post_stays; a := pg_temp.contestan('Garita') || pg_temp.contestan('Portón');
  perform hechos.recarga();
  select string_agg(pg_temp.nombre(s.guard_id) || ' ' || to_char(extract(epoch from s.since - est.hora(0)) / 60, 'FM990'), ', ' order by s.since) into b from public.post_stays s where s.ended_at is null;
  perform pg_temp.di('C22 (regla base 1) una recepción y una llegada sin estancia: al cargarlas, cada una queda con su hora y la dueña las cuenta',
    a not like '%Ana%' and a not like '%Sahir%' and b = 'Ana 5, Sahir 30' and pg_temp.lista(array(select g.guard_id from private.post_people(est.i('Portón')) g where g.counts)) = 'Ana'
      and pg_temp.lista(array(select g.guard_id from private.post_people(est.i('Garita')) g where g.counts)) = 'Sahir', a || ' / ' || b);

  -- Nadie de afuera pregunta directo.
  select string_agg(p.proname || ' ' || r.rol, ', ') into a from pg_proc p join pg_namespace s on s.oid = p.pronamespace
    cross join unnest(array['anon', 'authenticated', 'service_role']) r (rol)
   where s.nspname = 'private' and p.proname in ('post_people', 'post_guards', 'post_holders', 'photo_duty', 'guard_post_held', 'cover_place', 'cover_at_post', 'post_last_out') and has_function_privilege(r.rol, p.oid, 'execute');
  perform pg_temp.di('C18 ningún rol puede llamar a la dueña ni a sus recortes', a is null, a);
  select string_agg(p.proname, ', ') into a from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname in ('public', 'private') and p.prosrc ~ '\m(post_occupants|post_cover|post_held_since|reception_stale|guard_duty_posts)\M';
  perform pg_temp.di('C19 ninguna función nombra a las que se borraron', a is null, a);
end $$;
do $$ begin raise exception E'\nINFORME:\n%', (select string_agg(renglon, E'\n' order by n) from informe); end $$;
rollback;
