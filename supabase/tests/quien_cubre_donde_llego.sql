-- Prueba de "¿dónde está quien ya llegó a cubrir?": donde llegó, sitio y puesto, aunque después le cambien el turno
-- (docs/disenos/quien-esta-en-el-puesto.md, casos C40 a C52). Cada caso se corre cambiándole al turno el PUESTO y cambiándole el SITIO, con
-- los reportes del teléfono por su puerta de verdad. Norte queda a más de 100 km de Casa. Se deshace sola (INFORME). Esperado: todo "ok".
begin;
\ir dos_conexiones/comun/reloj.sql
\ir dos_conexiones/comun/estancias.sql
create temp table informe (n serial, renglon text);
create function pg_temp.di(p_caso text, p_bien boolean, p_salio text default '') returns void language sql as $$
  insert into informe (renglon) values (p_caso || case when coalesce(p_bien, false) then ': ok' else ' [' || coalesce(p_salio, 'nulo') || ']: FALLA' end) $$;
create function pg_temp.cuentan(p_puesto text) returns text language sql stable as $$
  select coalesce(string_agg(p.full_name, ', ' order by p.full_name), 'nadie') from private.post_guards(est.i(p_puesto)) g join public.profiles p on p.id = g.guard_id where g.counts $$;
-- El teléfono de esa persona reporta desde Casa, desde Norte o de camino a ningún lado.
create function pg_temp.late(p_quien text, p_donde text) returns void language plpgsql as $$
declare v_lat double precision := case p_donde when 'Casa' then 14.6 when 'Norte' then 15.6 else 13.6 end;
begin
  if (select role::text from public.profiles where id = est.i(p_quien)) = 'guard' then
    perform private.guard_beat_store(est.i(p_quien), gen_random_uuid(), reloj.now(), v_lat, -90.5, 5, 80, false, '{}', false, null, null, null, null, null, null);
  else
    perform private.cover_beat_store(est.i(p_quien), reloj.now(), v_lat, -90.5, 5, false, true);
  end if;
end $$;
-- De un minuto a otro: reporta cada minuto y corren los relojes que abren y cierran "Puesto sin guarda".
create function pg_temp.pasan(p_quien text, p_donde text, p_de int, p_a int) returns void language plpgsql as $$
begin
  for i in p_de..p_a loop
    perform est.va(i); perform pg_temp.late(p_quien, p_donde);
    perform private.relief_tick(); perform private.post_empty_check(sp.id) from public.site_posts sp where sp.company_id = est.i('empresa');
  end loop;
end $$;
create function pg_temp.cambia(p_que text) returns void language plpgsql as $$
begin
  if p_que = 'SITIO' then update public.shifts set site_id = est.i('Norte'), post_id = est.i('Bodega') where id = est.i('turno');
  elsif p_que = 'PUESTO' then update public.shifts set post_id = est.i('Portón') where id = est.i('turno'); end if;
end $$;
create function pg_temp.rojas(p_puesto text) returns text language sql stable as $$
  select coalesce(string_agg(a.detail, ' ; ' order by a.created_at), 'ninguna') from public.alerts a
   where a.post_id = est.i(p_puesto) and a.kind in ('puesto_sin_guarda', 'sitio_sin_guarda') and a.detail <> 'prueba' and a.resolved_at is null $$;
-- Un mundo con los dos sitios lejos, y p_quien llegado a cubrir Garita, en Casa, a las 12:30.
create function pg_temp.cubriendo(p_quien text) returns void language plpgsql as $$
begin
  perform est.mundo(); update public.sites set lat = 15.6 where id = est.i('Norte');
  perform est.va(25); perform est.manda(p_quien); perform est.va(30); perform est.llega(p_quien); perform pg_temp.late(p_quien, 'Casa'); perform est.va(31);
end $$;
create function pg_temp.franja(p_quien text) returns text language sql as $$
  select coalesce(est.pide(p_quien, 'select string_agg((x ->> ''post_name'') || '', '' || (x ->> ''site_name'') || case when x ->> ''left_at'' is null then '''' else '' (no aparece)'' end, '' + '')
    from jsonb_array_elements(public.my_cover_active()) x'), 'nada') $$;

-- Leo no tiene puesto en Casa, que tiene dos: su turno no dice cuál es.
create function pg_temp.sin_puesto() returns void language sql as $$
  select est.mundo(); update public.shifts set post_id = null where id = est.i('turno');
  update public.guard_sites set post_id = null where guard_id = est.i('Leo') and site_id = est.i('Casa') $$;
-- Sahir llegó por el turno de Leo y después Juan por el de Eva, los dos sin puesto. Luego los dos turnos quedan con el suyo: Portón, y Garita o Bodega.
create function pg_temp.dos_esperan(p_otro text, p_se_va boolean default false) returns void language plpgsql as $$
declare v uuid := gen_random_uuid();
begin
  perform pg_temp.sin_puesto();
  insert into public.site_posts (company_id, site_id, name) values (est.i('empresa'), est.i('Norte'), 'Rampa');
  insert into public.shifts (id, company_id, site_id, guard_id, starts_at, ends_at) values (v, est.i('empresa'), est.i(p_otro), est.i('Eva'), est.hora(0), est.hora(120));
  perform est.va(25); perform est.manda('Sahir'); perform est.va(26); perform est.llega('Sahir'); perform est.va(27);
  insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail, kind)
  values (est.i('empresa'), est.i(p_otro), est.i(case p_otro when 'Casa' then 'Garita' else 'Bodega' end), est.i('Eva'), 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'prueba', 'puesto_sin_guarda');
  perform est.ya('Josselyn', format('select public.shift_cover(%L, %L, null, ''prueba'', %L, false)', v, est.i('Juan'), reloj.now() + interval '15 minutes'));
  perform est.va(28); perform est.llega('Juan', null, v); perform est.va(29);
  if p_se_va then perform est.ya('Sahir', format('select public.shift_cover_leave(%L)', est.i('turno'))); end if;
  perform est.va(30);
  update public.shifts set post_id = est.i('Portón') where id = est.i('turno');
  update public.shifts set post_id = est.i(case p_otro when 'Casa' then 'Garita' else 'Bodega' end) where id = v;
end $$;
-- La base rechaza la estancia de una persona, como si algo estuviera mal con ella.
create function pg_temp.rechaza() returns trigger language plpgsql as $$ begin
  if new.guard_id::text = current_setting('prueba.no', true) then raise exception 'rechazada en la prueba'; end if; return new; end $$;
create trigger prueba_rechaza before insert on public.post_stays for each row execute function pg_temp.rechaza();

do $$
declare c text; q text; a text; b text; otro text; v uuid; n int;
begin
  foreach c in array array['PUESTO', 'SITIO'] loop
    otro := case c when 'PUESTO' then 'Portón' else 'Bodega' end;
    foreach q in array array['Sahir', 'Juan'] loop
      perform pg_temp.cubriendo(q); perform pg_temp.cambia(c); perform pg_temp.pasan(q, 'Casa', 32, 45);
      a := pg_temp.cuentan('Garita') || '/' || pg_temp.cuentan(otro); b := pg_temp.rojas('Garita');
      perform pg_temp.di(format('C40 (reglas base 5 y 35) a %s, que cubre Garita, le cambian el %s del turno y sigue reportando desde Casa: a los 14 min cuenta en Garita, sin roja, y no en %s', q, c, otro),
        a = q || '/nadie' and b = 'ninguna', a || ' ' || b);
      perform pg_temp.pasan(q, 'lejos', 46, 58);
      a := pg_temp.cuentan('Garita'); b := pg_temp.rojas('Garita');
      perform pg_temp.di(format('C41 (regla base 17) cambiado el %s, %s se va de verdad: deja de contar y nace la roja de Garita con su nombre', c, q), a = 'nadie' and b like '%' || q || '%', a || ' ' || b);
      -- El que se va a Norte, adonde dice ahora el turno, tampoco está en Garita.
      perform pg_temp.cubriendo(q); perform pg_temp.cambia(c); perform pg_temp.pasan(q, 'Norte', 32, 45);
      a := pg_temp.cuentan('Garita');
      perform pg_temp.di(format('C41 (regla base 17) cambiado el %s, %s se va a Norte: tampoco cuenta en Garita', c, q), a = 'nadie', a);
    end loop;

    -- El SOS de un guarda enviado sale en el sitio donde está. El del supervisor va por la persona, sin sitio, como hoy.
    foreach q in array array['Sahir', 'Juan'] loop
      perform pg_temp.cubriendo(q); perform pg_temp.cambia(c); perform pg_temp.pasan(q, 'Casa', 32, 35); v := gen_random_uuid();
      a := est.ya(q, format('select public.trigger_panic(%L, null, null, 14.6, -90.5, %L)', v, reloj.now()));
      b := (select coalesce(z.name, 'sin sitio') from public.panic_events x left join public.sites z on z.id = x.site_id where x.id = v and x.sender_id = est.i(q));
      perform pg_temp.di(format('C50 (regla base 24, contrato R20) cambiado el %s, el SOS de %s sale %s', c, q, case q when 'Juan' then 'en Casa, donde está' else 'por la persona, sin sitio' end),
        b = case q when 'Juan' then 'Casa' else 'sin sitio' end, coalesce(b, 'sin SOS') || ' ' || coalesce(a, ''));
    end loop;

    -- Lo que lee Sahir.
    perform pg_temp.cubriendo('Sahir'); perform pg_temp.cambia(c); perform est.va(35); a := pg_temp.franja('Sahir');
    perform pg_temp.di(format('C42 (regla base 5) cambiado el %s, la franja de Sahir dice Garita, Casa', c), a = 'Garita, Casa', a);
    perform est.va(40); perform est.recibe('Leo', 'Garita'); a := est.pide('Sahir', 'select public.my_cover_off()::text');
    perform pg_temp.di(format('C43 (regla base 28) cambiado el %s, Leo recibe Garita: Sahir queda libre y lee que ya no cubre Garita porque Leo recibió Garita', c),
      pg_temp.cuentan('Garita') = 'Leo' and a like '%Usted ya no cubre Garita"%' and a like '%Leo recibió Garita a las 12:40 PM%' and a not like '%' || otro || '%', a);
    perform pg_temp.cubriendo('Sahir'); perform pg_temp.cambia(c); perform est.va(40);
    a := est.ya('Sahir', format('select public.shift_cover_leave(%L)', est.i('turno'))); b := pg_temp.cuentan('Garita');
    perform pg_temp.di(format('C44 (regla base 5) cambiado el %s, "Me voy" termina su cobertura de Garita, y la bitácora lo dice de Garita', c),
      a::jsonb = '{"ok": true, "alone": true}' and b = 'nadie' and pg_temp.franja('Sahir') = 'nada'
      and (select l.post_id = est.i('Garita') and l.site_id = est.i('Casa') and l.body like '%Garita%' from public.site_log l where l.company_id = est.i('empresa') and l.body like '%dejó de cubrir%' order by l.happened_at desc limit 1), a || b);
    a := est.pide('Sahir', format('select public.shift_cover_arrive(%L, 14.6, -90.5)', est.i('turno')));
    perform pg_temp.di(format('C44 (regla base 5) cambiado el %s, si vuelve a tocar "Llegué" lee que dejó de cubrir Garita, Casa', c), a like '%dejó de cubrir Garita, Casa a las%', a);

    -- La alerta de otro puesto no se da por cubierta con quien está en Garita.
    perform pg_temp.cubriendo('Sahir'); perform pg_temp.cambia(c);
    insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail, kind, created_at)
    values (est.i('empresa'), (select sp.site_id from public.site_posts sp where sp.id = est.i(otro)), est.i(otro), est.i('Leo'), 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'otra', 'puesto_sin_guarda', est.hora(20))
    returning id into v;
    select w.cover_name || '/' || w.cover_state into a from public.alerts x cross join lateral private.alert_who_goes(x, x, true) w where x.id = v;
    select w.cover_name || '/' || w.cover_state into b from public.alerts x cross join lateral private.alert_who_goes(x, x, true) w where x.post_id = est.i('Garita') and x.detail = 'prueba';
    perform pg_temp.di(format('C45 (regla base 5) cambiado el %s, la roja de %s no dice que Sahir la cubre', c, otro), a is null, a);

    -- Quitarle un sitio: el que vale es donde está cubriendo.
    perform pg_temp.cubriendo('Sahir'); perform pg_temp.cambia(c); perform est.va(35);
    begin delete from public.supervisor_sites where supervisor_id = est.i('Sahir') and site_id = est.i('Norte'); a := pg_temp.cuentan('Garita'); exception when others then a := sqlerrm; end;
    begin delete from public.supervisor_sites where supervisor_id = est.i('Sahir') and site_id = est.i('Casa'); b := 'se dejó'; exception when others then b := sqlerrm; end;
    perform pg_temp.di(format('C46 (contrato R20) cambiado el %s, le quitan Norte: se puede y sigue en Garita. Casa no se le puede quitar: está cubriendo Garita', c),
      a = 'Sahir' and b like 'Sahir está cubriendo Garita.%', a || '/' || b);
    perform pg_temp.cubriendo('Sahir'); perform pg_temp.cambia(c); perform pg_temp.pasan('Sahir', 'lejos', 32, 45);
    begin delete from public.supervisor_sites where supervisor_id = est.i('Sahir') and site_id = est.i('Casa'); b := pg_temp.franja('Sahir'); exception when others then b := sqlerrm; end;
    perform pg_temp.di(format('C46 (contrato R20) cambiado el %s y con Sahir ya lejos, quitarle Casa termina su cobertura', c), b = 'nada', b);
  end loop;

  -- Le cambian el turno ANTES de llegar: va adonde dice el turno, y ahí llega.
  perform est.mundo(); update public.sites set lat = 15.6 where id = est.i('Norte');
  perform est.va(25); perform est.manda('Sahir'); perform pg_temp.cambia('SITIO'); perform est.va(30); perform est.llega('Sahir'); perform pg_temp.pasan('Sahir', 'Norte', 31, 38);
  a := pg_temp.cuentan('Bodega') || '/' || pg_temp.cuentan('Garita') || '/' || pg_temp.franja('Sahir');
  perform pg_temp.di('C47 (reglas base 28 y 35) le cambian el sitio en camino: llega y cuenta en Bodega, no en Garita', a = 'Sahir/nadie/Bodega, Norte', a);
  perform est.va(40); perform est.recibe('Leo', 'Bodega'); a := pg_temp.cuentan('Bodega'); b := est.pide('Sahir', 'select public.my_cover_off()::text');
  perform pg_temp.di('C47 (reglas base 28 y 35) y cuando Leo recibe Bodega, Sahir queda libre y lee Bodega', a = 'Leo' and b like '%Usted ya no cubre Bodega"%' and b like '%Leo recibió Bodega%', a || ' ' || b);

  a := (select string_agg(z.name, ',') from public.push_outbox o join public.sites z on z.id = (o.data ->> 'site_id')::uuid where o.user_id = est.i('Sahir') and o.dedupe_key like 'cover_off:%');
  perform pg_temp.di('C47 (reglas base 28 y 35) y el aviso de su teléfono lleva el sitio donde estaba, Norte', a = 'Norte', a);
  a := est.ya('Sahir', format('select public.my_cover_off_close(%L)', (select e.id from public.shift_events e where e.event = 'covered' and e.covered_by = est.i('Sahir') and e.shift_id = est.i('turno'))));
  perform pg_temp.di('C47 (reglas base 28 y 35) y al tocar "Entendido" el aviso se cierra', coalesce(est.pide('Sahir', 'select public.my_cover_off()::text'), '[]') not like '%Usted ya no cubre%', a);

  -- El turno no decía cuál puesto (Leo sin puesto, sitio de dos). No se inventa ninguno; cuando private.shift_post ya lo dice, cuenta ahí como hoy.
  foreach q in array array['Sahir', 'Juan'] loop
    foreach c in array array['en el turno', 'en la ficha de Leo', 'queda uno solo'] loop
      perform pg_temp.sin_puesto();
      perform est.va(25); perform est.manda(q); perform est.va(30); perform est.llega(q); perform pg_temp.pasan(q, 'Casa', 31, 34); perform private.cover_arrival_tick();
      a := pg_temp.cuentan('Portón') || '/' || pg_temp.cuentan('Garita');
      perform pg_temp.di(format('C48 (regla base 3) %s llegó sin que se supiera el puesto: no cuenta en ninguno y no se le inventa uno (%s)', q, c), a = 'nadie/nadie', a);
      if c = 'en el turno' then update public.shifts set post_id = est.i('Portón') where id = est.i('turno');
      elsif c = 'en la ficha de Leo' then update public.guard_sites set post_id = est.i('Portón') where guard_id = est.i('Leo') and site_id = est.i('Casa');
      else update public.site_posts set active = false where site_id = est.i('Casa') and id <> est.i('Portón'); end if;
      perform private.cover_arrival_tick(); a := pg_temp.cuentan('Portón') || '/' || pg_temp.cuentan('Garita');
      select extract(epoch from s.since - est.hora(0)) / 60 into b from public.post_stays s where s.cover_event is not null;
      perform pg_temp.di(format('C48 (regla base 1) le ponen Portón %s: en la siguiente pasada %s cuenta ahí, desde que llegó', c, q), a = q || '/nadie' and b::numeric = 30, a || ' ' || b);
      perform pg_temp.pasan(q, 'Casa', 35, 42); a := pg_temp.cuentan('Portón') || '/' || pg_temp.rojas('Portón');
      perform pg_temp.di(format('C48 (regla base 17) y con %s ahí Portón no pide guarda (%s)', q, c), a = q || '/ninguna', a);
      if q = 'Sahir' then
        a := est.ya('Sahir', format('select public.shift_cover_leave(%L)', est.i('turno'))); perform private.cover_arrival_tick();
        perform pg_temp.di(format('C48 y "Me voy" termina Portón (%s)', c), pg_temp.franja('Sahir') = 'nada' and pg_temp.cuentan('Portón') = 'nadie', a || pg_temp.franja('Sahir'));
      end if;
    end loop;
  end loop;

  -- Dos esperando a la vez, en el mismo sitio y en sitios distintos. La primera es Sahir.
  foreach c in array array['Casa', 'Norte'] loop
    perform pg_temp.dos_esperan(c); n := private.cover_arrival_tick();
    a := pg_temp.cuentan('Portón') || '/' || pg_temp.cuentan(case c when 'Casa' then 'Garita' else 'Bodega' end); perform private.cover_arrival_tick();
    b := pg_temp.cuentan('Portón') || '/' || pg_temp.cuentan(case c when 'Casa' then 'Garita' else 'Bodega' end);
    perform pg_temp.di(format('C52 (regla base 1) Sahir y Juan esperan a la vez, el otro en %s: uno entra en esta pasada y el otro en la siguiente', c),
      a = 'Sahir/nadie' and b = 'Sahir/Juan', a || ' ' || b);
  end loop;
  -- La primera no se puede anotar: se fue antes, o la base la rechaza en cada pasada. La otra no espera por ella más que una pasada.
  perform pg_temp.dos_esperan('Casa', true); perform private.cover_arrival_tick(); perform private.cover_arrival_tick();
  a := pg_temp.cuentan('Portón') || '/' || pg_temp.cuentan('Garita');
  perform pg_temp.di('C52 (regla base 5) Sahir se fue antes de que hubiera puesto: no cuenta, sale de la fila y Juan entra', a = 'nadie/Juan', a);
  perform pg_temp.dos_esperan('Casa'); perform set_config('prueba.no', est.i('Sahir')::text, true);
  perform private.cover_arrival_tick(); a := pg_temp.cuentan('Portón') || '/' || pg_temp.cuentan('Garita');
  select count(*)::text into b from public.app_errors x where x.message like '%rechazada en la prueba%';
  perform set_config('prueba.no', '', true); perform private.cover_arrival_tick();
  perform pg_temp.di('C52 (regla base 1) la base rechaza a Sahir: Juan entra en esa misma pasada, la falla queda escrita, y Sahir entra en cuanto se puede',
    a = 'nadie/Juan' and b::int > 0 and pg_temp.cuentan('Portón') = 'Sahir', a || ' ' || b || ' ' || pg_temp.cuentan('Portón'));

  -- Mover no es cubrir: Ana tiene Garita con acta y le ponen Portón al turno.
  perform est.mundo(); perform est.va(5); perform est.recibe('Ana', 'Garita'); perform est.va(10);
  insert into public.guard_sites (company_id, guard_id, site_id, post_id) values (est.i('empresa'), est.i('Ana'), est.i('Casa'), est.i('Portón'))
    on conflict (guard_id, site_id) do update set post_id = excluded.post_id, active = true;
  update public.shifts set post_id = est.i('Portón') where guard_id = est.i('Ana'); perform est.va(12);
  a := pg_temp.cuentan('Garita') || '/' || pg_temp.cuentan('Portón');
  perform pg_temp.di('C51 (regla base 25) a Ana, que tiene Garita, la mueven a Portón: Portón sigue sin guarda hasta que ella recibe', a = 'Ana/nadie', a);
  perform est.recibe('Ana', 'Portón'); a := pg_temp.cuentan('Garita') || '/' || pg_temp.cuentan('Portón');
  perform pg_temp.di('C51 (regla base 25) y cuando recibe Portón cuenta ahí y Garita queda sola', a = 'nadie/Ana', a);

  -- El teléfono de un guarda enviado: a dónde cree que va.
  perform pg_temp.cubriendo('Juan'); perform pg_temp.cambia('SITIO');
  a := est.pide('Juan', 'select (public.guard_context() -> ''covering'' ->> ''site_name'')'); b := (select s.name from public.sites s where s.id = private.guard_turn_site(est.i('Juan'), reloj.now()));
  perform pg_temp.di('C49 (regla base 5) el teléfono de Juan, que cubre Garita, sigue diciendo Casa y se mide contra Casa', a = 'Casa' and b = 'Casa', a || '/' || b);
  insert into public.company_modules (company_id, module, enabled) values (est.i('empresa'), 'ubicacion', true) on conflict (company_id, module) do update set enabled = true;
  a := est.pide('Josselyn', format('select public.guard_place(%1$L, %2$L) ->> ''estado'' || ''/'' || (public.guard_place(%1$L, %3$L) ->> ''estado'')', est.i('Juan'), est.i('Casa'), est.i('Norte')));
  perform pg_temp.di('C49 (regla base 5) y quien mira su ubicación lee que cubre en Casa, no en Norte', a = 'cubre/fuera_de_turno', a);
end $$;
do $$ begin raise exception E'\nINFORME:\n%', (select string_agg(renglon, E'\n' order by n) from informe); end $$;
rollback;
