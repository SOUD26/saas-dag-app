-- Ningún reloj saca a nadie del puesto (docs/disenos/ningun-reloj-saca-del-puesto.md, casos C1 a C16, C21 a C25, C27 y C28; reglas base 1, 7, 8, 16, 17, 20, 24,
-- 27, 28, 33 y 36). Usa las puertas de verdad, con los permisos de cada persona, y un reloj de prueba. Se deshace sola (INFORME). Esperado: todo "ok".
begin;
\ir dos_conexiones/comun/reloj.sql
\ir dos_conexiones/comun/estancias.sql
\ir dos_conexiones/comun/puesto.sql
-- El turno de 7 días todavía no se puede cargar (es del paso siguiente): aquí se quita ese tope, dentro de esta prueba.
alter table public.shifts drop constraint shifts_check1;

-- Quién está en un puesto: "Leo sale 120", y si ya no: "Leo sale 120 ido 200 afuera ausente, no cuenta".
create function pg_temp.gente(p text) returns text language sql stable as $f$
  select coalesce(string_agg(pr.full_name || case when g.reception_id is null then ' cubre' else '' end || ' sale ' || pg_temp.m(g.ends_at)
      || case when g.gone_since is null then '' else ' ido ' || pg_temp.m(g.gone_since) end || case when g.outside then ' afuera' else '' end || case when g.stale then ' ausente' else '' end
      || case when g.counts then '' else ', no cuenta' end, ' / ' order by pr.full_name), 'nadie')
    from private.post_people(est.i(p)) g join public.profiles pr on pr.id = g.guard_id $f$;
create function pg_temp.dice(p_caso text, p_puesto text, p_espera text) returns void language plpgsql as $f$
declare v text := pg_temp.gente(p_puesto); begin perform pg_temp.di(p_caso, v = p_espera, v); end $f$;
-- Un latido por la puerta de verdad: a qué hora fue, si estaba en el sitio y de qué teléfono. Contesta lo que lee el teléfono.
create function pg_temp.bate(p_quien text, p_min numeric default null, p_afuera boolean default false, p_tel uuid default null) returns text language sql as $f$
  select est.pide(p_quien, format('select public.guard_beat(gen_random_uuid(), %L, %s, -90.5, 10, 80, false, ''{}''::jsonb, false, %L)::text',
    est.hora(coalesce(p_min, est.min())), case when p_afuera then 14.7 else 14.6 end, p_tel)) $f$;
-- "Iniciar turno", con GPS, y recibir.
create function pg_temp.inicia(p_quien text, p_afuera boolean default false) returns text language sql as $f$
  select est.pide(p_quien, format('select r_id::text from public.record_verification(%L, %L, null, ''shift_start'', ''password_fallback'', null, null, %s, -90.5, ''x'', null, now(), null)',
    gen_random_uuid(), est.i('Casa'), case when p_afuera then 15.6 else 14.6 end)) $f$;
create function pg_temp.toma(p_quien text) returns text language sql as $f$
  select est.pide(p_quien, format('select r_id::text from public.record_handover(%L, %L, ''reception'', ''[]'')', gen_random_uuid(), est.i('Garita'))) $f$;
create function pg_temp.alertas(p text default 'Garita') returns text language sql stable as $f$
  select coalesce(string_agg(a.title || '/' || a.severity || '/' || a.case_state, ', ' order by a.created_at, a.title), 'ninguna') from public.alerts a where a.post_id = est.i(p) and a.detail is distinct from 'prueba' $f$;
create function pg_temp.notas() returns text language sql stable as $f$
  select coalesce(string_agg(l.body, ' ## ' order by l.happened_at), 'ninguna') from public.site_log l where l.site_id = est.i('Casa') and l.body like '%su turno sigue abierto%' $f$;
-- ¿Le dice el servidor a su teléfono que sigue cubriendo ahí?
create function pg_temp.cubre_ahi(p_quien text) returns text language sql as $f$ select est.pide(p_quien, 'select public.guard_context() -> ''covering'' ->> ''here''') $f$;
create function pg_temp.manda_al_telefono(p_quien text) returns text language sql as $f$ select coalesce(est.pide(p_quien, 'select public.guard_context() -> ''duty'' ->> ''stale'''), 'sin turno') $f$;

create function pg_temp.apaga() returns text language plpgsql as $f$
begin update public.site_posts set active = false where id = est.i('Garita'); return 'apagado'; exception when sqlstate '22023' then return sqlerrm; end $f$;

do $$
declare v text; w text; h int; caso text; t0 numeric; a uuid; b uuid; s uuid; n int;
begin
  -- C1: se queda y reporta. Ningún reloj lo saca, a ninguna hora.
  foreach caso in array array['con turno', 'sin turno', 'puesto de 24 horas'] loop
    perform est.mundo(caso = 'con turno');
    if caso = 'puesto de 24 horas' then update public.site_posts set shift_hours = 24 where id = est.i('Garita'); end if;
    perform est.recibe('Leo', 'Garita'); v := null;
    foreach h in array array[13, 15, 30, 80] loop
      perform est.va(h * 60); w := pg_temp.bate('Leo'); perform pg_temp.relojes(); perform est.va(h * 60 + 3); perform pg_temp.bate('Leo'); perform pg_temp.relojes();
      if pg_temp.ve('Garita') not like 'occupied % está Leo desde 0' or pg_temp.gente('Garita') ~ 'ausente|no cuenta' or w !~ '"stored": true' or pg_temp.rojas('Garita') > 0
         or pg_temp.manda_al_telefono('Leo') <> 'false' then
        v := concat_ws(' | ', v, h || ' h: ' || pg_temp.ve('Garita') || ', ' || pg_temp.gente('Garita') || ', ' || w || ', ' || pg_temp.alertas()); end if;
    end loop;
    perform pg_temp.di('C1 (regla base 27) ' || caso || ': a las 13, 15, 30 y 80 horas sigue en el puesto, sus reportes se guardan y no hay roja', v is null, v);
  end loop;

  -- C2: el relevo llega a las 16 horas.
  perform est.mundo(); perform est.recibe('Leo', 'Garita'); perform est.va(960); perform pg_temp.bate('Leo'); perform est.recibe('Juan', 'Garita'); perform pg_temp.bate('Juan');
  perform pg_temp.di('C2 (regla base 27) Juan recibe a las 16 horas: el turno de Leo termina a esa hora, porque otro recibió', est.hay() = 'Leo tuvo Garita 12:00 a 04:00 displaced | Juan tiene Garita 04:00', est.hay());
  v := est.ya('Leo', 'select public.guard_duty_ended()::text');
  perform pg_temp.di('C2 y el teléfono de Leo lee que lo recibió Juan', v ~ '"by": "Juan"' and v ~ 'displaced', v);

  -- C3: turno de 7 días, y el relevo no llega.
  perform est.mundo(false); perform pg_temp.turno('Leo', 'Garita', 0, 7 * 1440); perform pg_temp.turno('Juan', 'Garita', 7 * 1440, 14 * 1440); perform est.recibe('Leo', 'Garita'); v := null;
  for n in 1..11 loop
    perform est.va(n * 1440 - 60); perform pg_temp.bate('Leo'); perform pg_temp.relojes(); perform est.va(n * 1440 - 57); perform pg_temp.bate('Leo'); perform pg_temp.relojes();
    if pg_temp.ve('Garita') not like 'occupied %' or pg_temp.gente('Garita') ~ 'ausente|no cuenta' then v := concat_ws(' | ', v, 'día ' || n || ': ' || pg_temp.gente('Garita')); end if;
  end loop;
  perform pg_temp.di('C3 (reglas base 1 y 27) turno de 7 días: con guarda del día 1 al 7 y, como Juan no llega, también 4 días después', v is null, v);
  perform pg_temp.di('C3 sale la naranja de que el relevo no llegó y ninguna roja', pg_temp.alertas() ~ 'El relevo no llegó' and pg_temp.rojas('Garita') = 0, pg_temp.alertas());

  -- C4: cumplió, se quedó y calla.
  perform est.mundo(); perform est.recibe('Leo', 'Garita'); perform est.va(200); perform pg_temp.bate('Leo');
  perform est.va(204); perform pg_temp.relojes(); perform pg_temp.dice('C4 cumplió su hora, se quedó y calla 4 minutos: cuenta', 'Garita', 'Leo sale 120');
  perform est.va(206); perform pg_temp.relojes(); perform pg_temp.dice('C4 (regla base 17) a los 5 minutos ya no cuenta', 'Garita', 'Leo sale 120 ido 200, no cuenta');
  perform est.va(207); perform pg_temp.relojes(); perform pg_temp.di('C4 (regla base 17) y suena la roja', pg_temp.alertas() ~ 'Puesto sin guarda/red/open', pg_temp.alertas());
  perform pg_temp.di('C4 antes de los 30 minutos no se escribe nada', pg_temp.notas() = 'ninguna', pg_temp.notas());
  perform est.va(231); perform pg_temp.relojes(); perform est.va(232); perform pg_temp.relojes(); perform est.va(900); perform pg_temp.relojes(); perform est.va(1200); perform pg_temp.relojes();
  perform pg_temp.dice('C4 (regla base 27) a las 20 horas está ausente y su turno sigue abierto', 'Garita', 'Leo sale 120 ido 200 ausente, no cuenta');
  perform pg_temp.di('C4 queda escrito una sola vez, con sus horas', pg_temp.notas() = 'Garita: Leo debía salir a las 2:00 PM, no entregó y no reporta desde las 3:20 PM. El puesto queda sin guarda y su turno sigue abierto.', pg_temp.notas());
  perform pg_temp.di('C4 también en el caso, una vez', (select count(*) from public.alert_messages m where m.site_id = est.i('Casa') and m.body like '%su turno sigue abierto%') = 1, pg_temp.alertas());
  perform pg_temp.di('C4 (regla base 17) la roja sigue', pg_temp.alertas() ~ 'Puesto sin guarda/red', pg_temp.alertas());
  perform pg_temp.di('C4 callado no basta: a su teléfono no se le pide soltar', pg_temp.manda_al_telefono('Leo') = 'false', pg_temp.manda_al_telefono('Leo'));

  -- C5: rondas y fotos.
  perform est.mundo(); perform est.recibe('Leo', 'Garita'); perform est.va(960); perform pg_temp.bate('Leo');
  perform pg_temp.di('C5 (reglas base 7 y 8) con 16 horas le tocan la ronda y la foto', exists (select 1 from private.patrol_people(est.i('Casa'), est.i('Garita')) p where p.person_id = est.i('Leo'))
    and (select guard_id from private.photo_duty(est.i('Casa'))) = est.i('Leo') and (select guard_id from private.photo_on_duty(est.i('Casa'))) = est.i('Leo'));
  perform est.va(1000);
  perform pg_temp.di('C5 ausente, no', not exists (select 1 from private.patrol_people(est.i('Casa'), est.i('Garita'))) and not exists (select 1 from private.photo_duty(est.i('Casa')))
    and not exists (select 1 from private.photo_on_duty(est.i('Casa'))), pg_temp.gente('Garita'));

  -- C6 y C7: se va sin entregar, vuelve, y se va otra vez.
  foreach t0 in array array[130, 5880]::numeric[] loop
    perform est.mundo(); update public.site_presence_timing set enabled = true where site_id = est.i('Casa'); perform est.recibe('Leo', 'Garita');
    perform est.va(t0); perform pg_temp.bate('Leo'); perform est.va(t0 + 1); perform pg_temp.bate('Leo', null, true);
    perform est.va(t0 + 7); perform pg_temp.bate('Leo', null, true); perform pg_temp.relojes(); perform est.va(t0 + 8); perform pg_temp.relojes();
    perform pg_temp.di('C6 (regla base 17) se fue sin entregar en el minuto ' || t0 || ': roja', pg_temp.alertas() ~ 'Puesto sin guarda/red/open' and pg_temp.ve('Garita') like 'empty red%', pg_temp.alertas() || ' ' || pg_temp.ve('Garita'));
    perform est.va(t0 + 32); perform pg_temp.bate('Leo', null, true); perform pg_temp.relojes();
    perform pg_temp.di('C6 a los 30 minutos queda ausente y escrito', pg_temp.gente('Garita') like '%afuera ausente, no cuenta' and pg_temp.notas() like '%Leo debía salir a las ' || case when t0 > 1440 then '05/06 ' else '' end || '2:00 PM, no entregó y está fuera del sitio desde las%', pg_temp.gente('Garita') || ' ' || pg_temp.notas());
    perform pg_temp.di('C6 y "Guarda fuera del puesto" ya cerró su cuenta', not exists (select 1 from public.alerts x where x.site_id = est.i('Casa') and x.guard_id = est.i('Leo') and x.kind like '%fuera%' and x.case_state = 'open'),
      (select string_agg(x.kind || '/' || x.case_state, ', ') from public.alerts x where x.site_id = est.i('Casa')));
    perform pg_temp.di('C6 su teléfono recibe la orden de soltar', pg_temp.manda_al_telefono('Leo') = 'true');
    perform est.va(t0 + 40); perform pg_temp.bate('Leo'); perform pg_temp.relojes();
    perform pg_temp.di('C7 (regla base 27) vuelve al sitio: cuenta otra vez y el caso pasa a "El relevo no llegó"', pg_temp.gente('Garita') = 'Leo sale 120' and pg_temp.alertas() ~ 'El relevo no llegó', pg_temp.gente('Garita') || ' ' || pg_temp.alertas());
    perform est.va(t0 + 50); perform pg_temp.bate('Leo', null, true); perform est.va(t0 + 81); perform pg_temp.bate('Leo', null, true); perform pg_temp.relojes(); perform pg_temp.relojes();
    perform pg_temp.di('C7 se va otra vez: se anota otra vez', (length(pg_temp.notas()) - length(replace(pg_temp.notas(), 'sigue abierto', ''))) / length('sigue abierto') = 2, pg_temp.notas());
  end loop;

  -- C8: sin señal 3 horas, pasadas las 14.
  perform est.mundo(); perform est.recibe('Leo', 'Garita'); perform est.va(900); perform pg_temp.bate('Leo'); perform est.va(1080); perform pg_temp.relojes();
  perform pg_temp.di('C8 (regla base 33) el teléfono que pregunta antes de mandar lo guardado no recibe la orden de soltar', pg_temp.manda_al_telefono('Leo') = 'false' and pg_temp.gente('Garita') like '%ausente%', pg_temp.gente('Garita'));
  v := null; for n in 1..12 loop w := pg_temp.bate('Leo', 900 + n * 15); if w !~ '"stored": true' then v := concat_ws(' | ', v, n || ': ' || w); end if; end loop;
  perform pg_temp.di('C8 (regla base 33) sus reportes de 3 horas entran juntos y todos quedan en su sitio', v is null
    and (select count(*) from public.guard_beats g where g.guard_id = est.i('Leo') and g.site_id = est.i('Casa') and g.received_at = reloj.now()) = 12, v);
  -- La puerta del latido (public.guard_beat) no cree una hora de más de 2 h atrás: eso es de antes y no lo decide el puesto.
  perform pg_temp.di('C8 y los de las últimas 2 horas, con su hora exacta', (select count(*) from generate_series(960, 1080, 15) k(x)
    where exists (select 1 from public.guard_beats g where g.guard_id = est.i('Leo') and g.happened_at = est.hora(k.x))) = 9);
  perform pg_temp.relojes(); perform pg_temp.di('C8 y la roja se apaga', pg_temp.gente('Garita') = 'Leo sale 120' and pg_temp.alertas() !~ 'Puesto sin guarda/red/open', pg_temp.alertas());

  -- C9: SOS a las 16 horas.
  perform est.mundo(); perform est.recibe('Leo', 'Garita'); perform est.recibe('Ana', 'Portón'); perform est.va(960); perform pg_temp.bate('Leo'); perform pg_temp.bate('Ana');
  s := gen_random_uuid(); perform est.ya('Leo', format('select public.trigger_panic(%L, %L, null, 14.6, -90.5)', s, est.i('Casa')));
  perform pg_temp.di('C9 (reglas base 20 y 24) SOS a las 16 horas: sale con su sitio y le llega a su compañera', (select site_id from public.panic_events where id = s) = est.i('Casa')
    and exists (select 1 from private.panic_peers(est.i('Casa'), est.i('Leo')) p where p.user_id = est.i('Ana')) and exists (select 1 from private.panic_audience(s, 'first') p where p.user_id = est.i('Ana') and p.peer));
  perform est.va(1000); perform pg_temp.bate('Leo');
  perform pg_temp.di('C9 a la ausente no se le pide apoyo', not exists (select 1 from private.panic_peers(est.i('Casa'), est.i('Leo')) p where p.user_id = est.i('Ana')), pg_temp.gente('Portón'));

  -- C10: administración cierra el turno del ausente; antes, el puesto no se apaga.
  perform est.mundo(); perform est.recibe('Leo', 'Garita'); perform est.va(1000); perform pg_temp.relojes();
  v := pg_temp.apaga();
  perform pg_temp.di('C10 (R20) un puesto con un turno abierto no se apaga y dice qué hacer', v like '%El puesto «Garita» tiene un turno abierto: primero muévalo, relévelo o cierre su turno%', v);
  begin perform est.cierra('Leo', 'Casa'); exception when others then perform pg_temp.di('C10 hay un turno que cerrar', false, sqlerrm); end;
  perform pg_temp.di('C10 (regla base 36) administración lo cierra: queda con su motivo', est.hay() ~ 'admin_closed' and pg_temp.gente('Garita') = 'nadie', est.hay());
  v := pg_temp.apaga(); perform pg_temp.di('C10 y ya se puede apagar', v = 'apagado', v);

  -- C11 y C12: quien cubre.
  perform est.mundo(); perform est.manda('Sahir'); perform est.va(5); perform pg_temp.reporta('Sahir', 'Casa'); perform est.llega('Sahir'); v := null;
  foreach h in array array[10, 300, 700, 900, 903] loop perform est.va(h); perform pg_temp.reporta('Sahir', 'Casa'); perform pg_temp.relojes(); if pg_temp.gente('Garita') !~ '^Sahir cubre' or pg_temp.gente('Garita') ~ 'no cuenta' then v := concat_ws(' | ', v, h || ': ' || pg_temp.gente('Garita')); end if; end loop;
  perform pg_temp.di('C11 (regla base 28) Sahir cubre y 13 horas después del turno sigue ahí: cubre', v is null, v);
  perform est.va(910); perform pg_temp.reporta('Sahir', 'Casa', 905); perform pg_temp.relojes(); perform est.va(972); perform pg_temp.reporta('Sahir', 'Casa', 905); perform pg_temp.relojes(); perform pg_temp.relojes();
  perform pg_temp.di('C11 (R17) se va: termina', pg_temp.gente('Garita') = 'nadie' and est.hay() ~ 'Sahir cubrió Garita .* cover_left', pg_temp.gente('Garita') || ' ' || est.hay());
  perform est.mundo(); perform est.manda('Eva'); perform est.va(5); perform pg_temp.late('Eva'); perform est.llega('Eva'); perform est.va(30); perform pg_temp.late('Eva'); perform pg_temp.relojes();
  perform pg_temp.di('C12 Eva, enviada, llegó sin recibir: cubre', pg_temp.gente('Garita') ~ '^Eva cubre' and pg_temp.gente('Garita') !~ 'no cuenta', pg_temp.gente('Garita'));
  perform est.va(40); perform pg_temp.late('Eva', 'Casa', null, 31); perform pg_temp.relojes(); perform est.va(75); perform pg_temp.late('Eva', 'Casa', null, 31); perform pg_temp.relojes(); perform pg_temp.relojes();
  perform pg_temp.di('C12 (regla base 28) se fue y no volvió en 30 minutos: termina, y queda escrito', pg_temp.gente('Garita') = 'nadie'
    and exists (select 1 from public.site_log m where m.site_id = est.i('Casa') and m.body = 'Eva dejó de cubrir Garita a las 12:31 PM. No volvió al sitio.'), pg_temp.gente('Garita') || ' ' || est.hay() || ' '
      || coalesce((select string_agg(m.body, ' ## ') from public.site_log m where m.site_id = est.i('Casa')), ''));

  -- C27: la enviada llega, no recibe y se queda. Todo por la puerta de su teléfono: con el turno de Leo y con un puesto sin turno cargado.
  foreach caso in array array['por el turno de Leo', 'por un puesto sin turno'] loop
    perform est.mundo(caso like '%Leo'); perform est.manda('Eva'); perform est.va(10); w := pg_temp.bate('Eva', null, true);
    perform pg_temp.di('C27 ' || caso || ', en camino: su teléfono reporta', w ~ '"on_post": true', w);
    perform est.llega('Eva'); v := null;
    foreach h in array array[12, 60, 118, 149, 152, 160, 200, 300, 600, 900, 1440, 3000] loop
      perform est.va(h); w := pg_temp.bate('Eva'); perform pg_temp.relojes(); perform est.va(h + 3); perform pg_temp.bate('Eva'); perform pg_temp.relojes();
      if w !~ '"stored": true' or w !~ '"on_post": true' or pg_temp.gente('Garita') !~ '^Eva cubre' or pg_temp.gente('Garita') ~ 'no cuenta|ido' or pg_temp.alertas() <> 'ninguna'
         or pg_temp.cubre_ahi('Eva') is distinct from 'true' then
        v := concat_ws(' | ', v, h || ': ' || w || ' ' || pg_temp.gente('Garita') || ' ' || pg_temp.alertas() || ' ' || coalesce(pg_temp.cubre_ahi('Eva'), '-')); end if;
    end loop;
    perform pg_temp.di('C27 (reglas base 27 y 28) ' || caso || ': 2 días después sigue ahí, sus reportes se guardan, su teléfono no se calla y no hay roja', v is null, v);
    perform pg_temp.di('C27 ' || caso || ': y no queda escrito que se fue', est.hay() ~ 'Eva cubre Garita' and not exists (select 1 from public.site_log m where m.site_id = est.i('Casa') and m.body ~ 'dejó de cubrir'), est.hay());
    perform est.va(3010); perform pg_temp.bate('Eva', null, true); perform est.va(3042); w := pg_temp.bate('Eva', null, true); perform pg_temp.relojes(); perform pg_temp.relojes(); v := pg_temp.bate('Eva', null, true);
    perform pg_temp.di('C27 ' || caso || ': se va, a los 30 minutos termina y su teléfono deja de mandar su ubicación', est.hay() ~ 'Eva cubrió Garita .* cover_left' and v ~ '"off_turn": true' and pg_temp.cubre_ahi('Eva') is null,
      est.hay() || ' ' || v || ' ' || coalesce(pg_temp.cubre_ahi('Eva'), '-'));
    v := pg_temp.bate('Eva', 3009); perform pg_temp.di('C27 ' || caso || ': lo que juntó sin señal mientras cubría entra después', v ~ '"stored": true', v);
  end loop;
  perform est.mundo(); perform est.manda('Eva'); perform est.va(10); perform est.llega('Eva'); perform pg_temp.bate('Eva'); perform est.va(300); perform pg_temp.bate('Eva'); perform est.recibe('Juan', 'Garita'); perform est.va(301); w := pg_temp.bate('Eva');
  perform pg_temp.di('C27 (regla base 28) Juan recibe: Eva queda libre y su teléfono también', est.hay() ~ 'Eva cubrió Garita .* cover_relieved' and w ~ '"off_turn": true' and pg_temp.cubre_ahi('Eva') is null, est.hay() || ' ' || w);

  -- C28: la enviada tiene recibido un puesto en otro sitio y sus reportes son de ese.
  perform est.mundo(); update public.sites set lat = 15.6 where id = est.i('Norte'); perform est.recibe('Eva', 'Bodega'); perform est.manda('Eva'); perform est.va(20); perform est.llega('Eva');
  foreach h in array array[25, 55, 90, 200, 900] loop perform est.va(h); perform pg_temp.bate('Eva'); perform pg_temp.relojes(); end loop;
  perform pg_temp.di('C28 con otro puesto recibido no se afirma que dejó de cubrir', est.hay() ~ 'Eva cubre Garita' and not exists (select 1 from public.site_log m where m.site_id = est.i('Casa') and m.body ~ 'dejó de cubrir'), est.hay());

  -- C13: turno doble.
  perform est.mundo(); perform est.recibe('Leo', 'Garita'); perform pg_temp.turno('Leo', 'Garita', 180, 300); perform est.va(150); perform pg_temp.bate('Leo');
  v := pg_temp.gente('Garita'); perform est.va(200); perform pg_temp.bate('Leo'); w := pg_temp.gente('Garita');
  perform pg_temp.di('C13 (R16) turno doble: cuenta en el hueco y con el segundo empezado', v !~ 'no cuenta|nadie' and w = 'Leo sale -', v || ' | ' || w);

  -- C14: otro teléfono.
  perform est.mundo(); a := gen_random_uuid(); b := gen_random_uuid(); perform est.recibe('Leo', 'Garita'); perform est.va(955); perform pg_temp.bate('Leo', null, false, a); perform est.va(957); perform pg_temp.bate('Leo', null, false, a);
  perform est.va(960); v := pg_temp.bate('Leo', null, false, b);
  perform pg_temp.di('C14 a las 16 horas, con su teléfono vivo, otro no se queda con el turno', v ~ '"other_phone": true' and v ~ '"stored": false', v);
  perform est.va(1000); v := est.pide('Leo', format('select public.guard_phone_claim(%L)::text', b));
  perform pg_temp.di('C14 ausente, puede entrar desde otro', v ~ '"ok"', v);

  -- C15: espera a su relevo en Casa y tiene turno en Norte.
  perform est.mundo(); perform est.recibe('Leo', 'Garita'); perform pg_temp.turno('Leo', 'Bodega', 200, 400); perform est.va(180); perform pg_temp.bate('Leo');
  perform pg_temp.di('C15 (R16) sus reportes son de Casa aunque su otro turno empiece en 20 minutos', private.guard_turn_site(est.i('Leo'), reloj.now()) = est.i('Casa') and (select site_id from public.guard_presence where guard_id = est.i('Leo')) = est.i('Casa'));
  perform est.va(205); perform est.recibe('Leo', 'Bodega');
  perform pg_temp.di('C15 y de Norte cuando recibe allá', private.guard_turn_site(est.i('Leo'), reloj.now() + interval '1 minute') = est.i('Norte'));

  -- C16: ni un reporte.
  perform est.mundo(); perform est.recibe('Leo', 'Garita'); perform est.va(115); v := pg_temp.gente('Garita'); perform est.va(126); w := pg_temp.gente('Garita');
  perform pg_temp.di('C16 sin un solo reporte: cuenta hasta su hora de salida y después no', v !~ 'no cuenta' and w ~ 'no cuenta', v || ' | ' || w);
end $$;

-- C21 a C25: vuelve después de haberse ido.
do $$
declare v text; w text; t0 numeric; estricto boolean; siete boolean; caso text;
begin
  foreach caso in array array['estricto', 'sin inicio estricto', 'turno de 7 días'] loop
    perform est.mundo(); estricto := caso <> 'sin inicio estricto'; siete := caso = 'turno de 7 días'; t0 := case when siete then 7 * 1440 else 960 end;
    if siete then update public.shifts set ends_at = starts_at + interval '7 days' where id = est.i('turno'); end if;
    perform est.recibe('Leo', 'Garita'); update public.company_shift_rules set strict_start = estricto where company_id = est.i('empresa');
    perform est.va(t0 + 5); perform pg_temp.bate('Leo'); perform est.va(t0 + 10); perform pg_temp.bate('Leo', null, true);
    perform est.va(t0 + 60); perform pg_temp.bate('Leo', null, true); perform pg_temp.relojes(); perform pg_temp.relojes();
    perform pg_temp.di('C21 ' || caso || ': se fue y su teléfono suelta', pg_temp.manda_al_telefono('Leo') = 'true', pg_temp.gente('Garita'));
    perform est.va(t0 + 90); v := pg_temp.inicia('Leo'); w := pg_temp.toma('Leo'); perform pg_temp.bate('Leo'); perform pg_temp.relojes();
    perform pg_temp.di('C21 (R13) vuelve al sitio: "Iniciar turno" y recibir se aceptan', v !~ 'ERROR' and w !~ 'ERROR', v || ' | ' || w);
    perform pg_temp.dice('C21 (regla base 27) cuenta, con su hora de salida de antes', 'Garita', 'Leo sale ' || case when siete then 7 * 1440 else 120 end);
    perform pg_temp.di('C21 la roja se cierra diciendo que volvió, no que llegó el relevo', pg_temp.alertas() !~ 'Puesto sin guarda/red/open'
      and exists (select 1 from public.alerts x where x.post_id = est.i('Garita') and x.review_note = 'Resuelta: Leo volvió a su puesto.'
                  or x.id in (select m.alert_id from public.alert_messages m where m.site_id = est.i('Casa') and m.body ~ 'Leo volvió y recibió el puesto otra vez: ya tiene guarda.'))
      and not exists (select 1 from public.alert_messages m where m.site_id = est.i('Casa') and m.body ~ 'Llegó el relevo')
      and not exists (select 1 from public.alerts x where x.post_id = est.i('Garita') and x.review_note ~ 'llegó el relevo'), pg_temp.alertas());
    -- C23
    perform est.va(t0 + 100); perform pg_temp.bate('Leo'); perform est.va(t0 + 106); perform pg_temp.relojes(); perform est.va(t0 + 107); perform pg_temp.relojes();
    perform pg_temp.di('C23 (regla base 17) recibió otra vez y calla: roja a los 5 minutos', pg_temp.gente('Garita') ~ 'no cuenta' and pg_temp.alertas() ~ 'Puesto sin guarda/red/open', pg_temp.gente('Garita') || ' ' || pg_temp.alertas());
    perform est.va(t0 + 131); perform pg_temp.relojes();
    perform pg_temp.di('C23 ausente a los 30, y otra nota', pg_temp.gente('Garita') ~ 'ausente' and pg_temp.notas() ~ 'abierto.*abierto', pg_temp.notas());
  end loop;

  -- C22: desde su casa.
  perform est.mundo(); perform est.recibe('Leo', 'Garita'); update public.company_shift_rules set strict_start = true where company_id = est.i('empresa');
  perform est.va(965); perform pg_temp.bate('Leo'); perform est.va(970); perform pg_temp.bate('Leo', null, true); perform est.va(1020); perform pg_temp.bate('Leo', null, true); perform pg_temp.relojes(); perform est.va(1021); perform pg_temp.relojes();
  perform est.va(1050); v := pg_temp.inicia('Leo', true); w := pg_temp.toma('Leo'); perform pg_temp.relojes();
  perform pg_temp.di('C22 (R13) desde su casa se rechazan las dos cosas y la roja sigue', v ~ 'ERROR' and w ~ 'ERROR' and pg_temp.alertas() ~ 'Puesto sin guarda/red/open', v || ' | ' || w || ' | ' || pg_temp.alertas());

  -- C24: vuelve antes de su turno siguiente.
  perform est.mundo(); perform est.recibe('Leo', 'Garita'); perform pg_temp.turno('Leo', 'Garita', 1440, 1560); perform est.va(1380); perform est.recibe('Leo', 'Garita'); perform pg_temp.bate('Leo');
  perform pg_temp.dice('C24 recibe 1 hora antes de su turno siguiente: no le toca salir', 'Garita', 'Leo sale -');

  -- C25: al día siguiente, en un sitio sin turnos cargados.
  perform est.mundo(false); perform est.recibe('Leo', 'Garita'); perform est.va(730); perform pg_temp.bate('Leo', null, true); perform est.va(780); perform pg_temp.bate('Leo', null, true); perform pg_temp.relojes();
  perform est.va(1440); v := pg_temp.inicia('Leo'); w := pg_temp.toma('Leo'); perform pg_temp.bate('Leo'); perform pg_temp.relojes();
  perform pg_temp.di('C25 al otro día "Iniciar turno" y recibir se aceptan', v !~ 'ERROR' and w !~ 'ERROR', v || ' | ' || w);
  perform pg_temp.dice('C25 el puesto sale con guarda, con la hora de salida de ayer', 'Garita', 'Leo sale 720');
  perform est.va(1600); perform pg_temp.bate('Leo'); perform est.va(1606); perform pg_temp.relojes(); perform est.va(1607); perform pg_temp.relojes();
  perform pg_temp.di('C25 calla 6 minutos: sin guarda, en rojo', pg_temp.ve('Garita') like 'empty red%', pg_temp.ve('Garita'));
  perform est.va(1639); perform pg_temp.relojes();
  perform pg_temp.di('C25 calla 39: ausente y escrito otra vez', pg_temp.gente('Garita') ~ 'ausente' and pg_temp.notas() ~ 'no reporta desde las 2:40 PM', pg_temp.notas());
  perform est.va(1645); perform pg_temp.bate('Leo'); perform pg_temp.relojes(); perform pg_temp.dice('C25 vuelve la señal: con guarda', 'Garita', 'Leo sale 720');
  foreach caso in array array['con el turno de ayer cerrado', 'con turno cargado hoy'] loop
    perform est.mundo(false); perform est.recibe('Leo', 'Garita'); perform est.va(730); perform pg_temp.bate('Leo', null, true); perform est.va(780); perform pg_temp.bate('Leo', null, true); perform pg_temp.relojes();
    perform est.va(1435); if caso like '%cerrado' then perform est.cierra('Leo', 'Casa'); else perform pg_temp.turno('Leo', 'Garita', 1440, 2160); end if;
    perform est.va(1440); perform est.recibe('Leo', 'Garita'); perform est.va(1600); perform pg_temp.bate('Leo'); perform pg_temp.relojes(); perform est.va(1607); perform pg_temp.relojes();
    perform pg_temp.di('C25 ' || caso || ': empieza cuenta nueva y callar 6 minutos no pone roja', pg_temp.ve('Garita') like 'occupied%' and pg_temp.gente('Garita') !~ 'sale 720', pg_temp.ve('Garita') || ' ' || pg_temp.gente('Garita'));
  end loop;
end $$;
do $$ begin raise exception E'\nINFORME:\n%', (select string_agg(renglon, E'\n' order by n) from informe); end $$;
rollback;
