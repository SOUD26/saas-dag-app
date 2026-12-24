-- LA REGLA DEL PUESTO, caso por caso (planes/regla-del-puesto-una-pagina.md; contrato de turnos R6, R7, R9, R12, R14, R17).
--   Un guarda recibe un puesto solo si le toca a esa hora: por su turno, porque lo mandaron a cubrir o porque lo cambiaron.
--   Quien lo recibe responde por él hasta que otro lo reciba. A nadie con horario por delante se le quita. Un lugar, una persona.
-- Todo entra por las puertas de verdad (record_verification, record_handover, site_cover_open, cover_cant_arrive, rotate_post,
-- duty_close_by_admin) y se mira lo mismo en cada fila: quién queda en el puesto y qué lee el guarda. Así la tabla no depende
-- de cómo esté hecho por dentro. Se deshace sola (INFORME). Esperado: todo "ok".
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.como(u uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.persona(u uuid, co uuid, p_rol text, p_nombre text) returns void language plpgsql as $f$
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, username, email)
  values (u, co, p_rol::app_role, p_nombre, 'u' || left(replace(u::text, '-', ''), 12), u || '@prueba.invalid');
  -- Tiene dónde oír: si no, toda roja sube al administrador al nacer.
  insert into auth.sessions (id, user_id) values (u, u);
  insert into public.device_tokens (user_id, company_id, token, session_id) values (u, co, 'ficha-' || u, u);
end $f$;
create function pg_temp.manda(quien uuid, s uuid, p uuid, p_guarda uuid, p_reemplaza boolean default false) returns text language plpgsql as $f$
declare v_code text; v_hint text; v_msg text;
begin
  perform pg_temp.como(quien);
  begin
    perform public.site_cover_open(p_site => s, p_covered_by => p_guarda, p_until => now() + interval '4 hours', p_note => 'Lo mando yo',
                                   p_eta => now() + interval '10 minutes', p_post => p, p_replace => p_reemplaza);
    execute 'reset role';
    return null;
  exception when others then
    get stacked diagnostics v_code = returned_sqlstate, v_hint = pg_exception_hint, v_msg = message_text;
    execute 'reset role';
    return v_code || '|' || coalesce(v_hint, '') || '|' || v_msg;
  end;
end $f$;
create function pg_temp.no_llego(quien uuid, p_shift uuid, p_motivo text, p_nota text default null) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.como(quien);
  begin
    j := public.cover_cant_arrive(p_shift, p_motivo, p_nota);
  exception when others then
    j := jsonb_build_object('error', sqlerrm);
  end;
  execute 'reset role';
  return j;
end $f$;
create function pg_temp.inicia(g uuid, s uuid, p_hace int default 0) returns text language plpgsql as $f$
begin
  perform pg_temp.como(g);
  perform public.record_verification(gen_random_uuid(), s, null, 'shift_start', 'password_fallback', null, null, 14.6, -90.5, 'x', null,
            now() - make_interval(mins => p_hace), null, p_clock => jsonb_build_object('age_s', p_hace * 60));
  execute 'reset role';
  return null;
exception when others then execute 'reset role'; return sqlstate || ' ' || sqlerrm;
end $f$;
create function pg_temp.acta(g uuid, p uuid, k text, p_hace int default 0) returns text language plpgsql as $f$
begin
  perform pg_temp.como(g);
  perform public.record_handover(gen_random_uuid(), p, k, '[]'::jsonb, p_happened_at => now() - make_interval(mins => p_hace),
            p_clock => jsonb_build_object('age_s', p_hace * 60));
  execute 'reset role';
  return null;
exception when others then execute 'reset role'; return sqlstate || ' ' || sqlerrm;
end $f$;
create function pg_temp.cierra(adm uuid, s uuid, g uuid) returns void language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.como(adm);
  j := public.duty_close_preview(s, g);
  perform public.duty_close_by_admin((j ->> 'reception_id')::uuid, 'Prueba: lo mueven a otro puesto');
  execute 'reset role';
end $f$;
create function pg_temp.puesto(co uuid, s uuid, p_nombre text) returns uuid language sql as $f$
  insert into public.site_posts (id, company_id, site_id, name) values (gen_random_uuid(), co, s, p_nombre) returning id $f$;
create function pg_temp.estricto(co uuid, p_on boolean) returns void language sql as $f$
  insert into public.company_shift_rules (company_id, strict_start) values (co, p_on) on conflict (company_id) do update set strict_start = p_on $f$;
-- Un sitio nuevo con Garita (p_cupo guardas) y Portón, y un guarda por nombre, todos asignados al sitio.
create function pg_temp.sitio(co uuid, sup uuid, p_cupo int, out s uuid, out garita uuid, out porton uuid) language plpgsql as $f$
begin
  s := gen_random_uuid();
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Sitio ' || left(s::text, 4), 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  garita := pg_temp.puesto(co, s, 'Garita'); porton := pg_temp.puesto(co, s, 'Portón');
  update public.site_posts set guards_on_duty = p_cupo where id = garita;
end $f$;
create function pg_temp.guarda(co uuid, s uuid, p_nombre text) returns uuid language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  perform pg_temp.persona(u, co, 'guard', p_nombre);
  insert into public.guard_sites (guard_id, site_id, company_id) values (u, s, co);
  return u;
end $f$;
-- Turno cargado: empieza y termina a tantos minutos de ahora.
create function pg_temp.turno(p uuid, g uuid, p_desde int, p_hasta int) returns uuid language sql as $f$
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  select sp.company_id, sp.site_id, sp.id, g, now() + make_interval(mins => p_desde), now() + make_interval(mins => p_hasta)
    from public.site_posts sp where sp.id = p returning id $f$;
-- Llega y recibe el puesto; lo tocó hace p_hace minutos. Devuelve lo que lee si no se acepta.
create function pg_temp.recibe(g uuid, p uuid, p_hace int default 0) returns text language plpgsql as $f$
begin
  return coalesce(pg_temp.inicia(g, (select site_id from public.site_posts where id = p), p_hace), pg_temp.acta(g, p, 'reception', p_hace));
end $f$;
-- Ya lo tenía desde hace p_hace minutos y su teléfono reporta desde el sitio.
create function pg_temp.ya_tiene(g uuid, p uuid, p_hace int) returns void language plpgsql as $f$
declare e text;
begin
  e := pg_temp.recibe(g, p, p_hace);
  if e is not null then raise exception 'preparación: %', e; end if;
  insert into public.guard_presence (guard_id, site_id, company_id, last_beat_at, happened_at, inside_site)
  select g, sp.site_id, sp.company_id, now(), now(), true from public.site_posts sp where sp.id = p
  on conflict (guard_id) do update set site_id = excluded.site_id, last_beat_at = now(), happened_at = now(), inside_site = true;
end $f$;
create function pg_temp.cambia(g uuid, p_de uuid, p_a uuid) returns text language plpgsql as $f$
begin
  perform pg_temp.como(g);
  perform public.rotate_post(gen_random_uuid(), p_de, '[]'::jsonb, p_a, '[]'::jsonb, p_happened_at => now(), p_clock => '{"age_s":0}');
  execute 'reset role';
  return null;
exception when others then execute 'reset role'; return sqlstate || ' ' || sqlerrm;
end $f$;
-- Quiénes están en el puesto, por nombre.
create function pg_temp.en(p uuid) returns text language sql as $f$
  select coalesce(string_agg(pr.full_name, ' y ' order by pr.full_name), 'nadie')
    from private.post_guards(p) x join public.profiles pr on pr.id = x.guard_id where x.counts $f$;
create function pg_temp.alertas(p uuid, p_titulo text) returns int language sql as $f$
  select count(*)::int from public.alerts a where a.post_id = p and a.title like p_titulo || '%' $f$;
-- Corre un caso: si algo se rompe, la fila lo dice y las demás siguen.
create function pg_temp.fila(r text, p_caso text, p_espera text, p_obtiene text) returns text language sql as $f$
  select pg_temp.t(r, p_caso || case when p_obtiene is distinct from p_espera then ' [espera: ' || p_espera || ' | sale: ' || coalesce(p_obtiene, 'nada') || ']' else '' end,
                   p_obtiene is not distinct from p_espera) $f$;

do $$
declare
  r text := ''; co uuid := gen_random_uuid(); adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid();
  s uuid; g uuid; p uuid; ana uuid; beto uuid; juan uuid; pedro uuid; sh uuid; e text; caso text; estricto boolean;
begin
  insert into public.companies (id, name) values (co, 'Prueba regla del puesto');
  perform pg_temp.persona(adm, co, 'company_admin', 'Josselyn');
  perform pg_temp.persona(sup, co, 'supervisor', 'Sahir');

  foreach estricto in array array[true, false] loop
  perform pg_temp.estricto(co, estricto);
  foreach caso in array array['1','2a','2b','2c','3a','3b','3c','4a','4b','6a','6b','7','8','9a','9b','9c','10','11','12','13','14','16a','16b','17'] loop
    begin
      update public.shifts set cancelled = true where company_id = co and not cancelled;
      select * into s, g, p from pg_temp.sitio(co, sup, case when caso like '9%' then 2 else 1 end);
      ana := pg_temp.guarda(co, s, 'Ana'); beto := pg_temp.guarda(co, s, 'Beto');
      juan := pg_temp.guarda(co, s, 'Juan'); pedro := pg_temp.guarda(co, s, 'Pedro');
      delete from public.guard_sites where guard_id = juan;   -- a Juan lo mandan desde otro sitio
      e := null;
      case caso
      when '1' then
        perform pg_temp.turno(g, ana, -470, 10); perform pg_temp.turno(g, beto, 10, 490);
        perform pg_temp.ya_tiene(ana, g, 470);
        e := pg_temp.recibe(beto, g);
        r := pg_temp.fila(r, '1 turno normal: Beto recibe y Ana queda libre, sin naranja', 'Beto, 0',
               pg_temp.en(g) || ', ' || pg_temp.alertas(g, 'Relevo sin entrega') || coalesce(' ' || e, ''));
      when '2a' then
        perform pg_temp.turno(g, ana, -420, 60); perform pg_temp.turno(g, beto, 60, 540);
        perform pg_temp.ya_tiene(ana, g, 420);
        e := pg_temp.recibe(beto, g);
        r := pg_temp.fila(r, '2a llega 60 min antes con Ana en su horario: no la saca y le dice desde qué hora', 'Ana, avisado',
               pg_temp.en(g) || ', ' || case when e ~* 'desde las' then 'avisado' else coalesce(e, 'aceptado') end);
      when '2b' then
        perform pg_temp.turno(g, beto, 60, 540);
        e := pg_temp.recibe(beto, g);
        r := pg_temp.fila(r, '2b llega 60 min antes y Garita está vacía: entra', 'Beto', pg_temp.en(g) || coalesce(' ' || e, ''));
      when '2c' then
        perform pg_temp.turno(g, ana, -455, 25); perform pg_temp.turno(g, beto, 25, 505);
        perform pg_temp.ya_tiene(ana, g, 455);
        e := pg_temp.recibe(beto, g);
        r := pg_temp.fila(r, '2c llega 25 min antes: releva a Ana', 'Beto', pg_temp.en(g) || coalesce(' ' || e, ''));
      when '3a' then
        perform pg_temp.turno(g, ana, -500, -20); perform pg_temp.turno(g, beto, -20, 460);
        perform pg_temp.ya_tiene(ana, g, 500);
        e := pg_temp.recibe(beto, g);
        r := pg_temp.fila(r, '3a llega 20 min tarde: releva a Ana', 'Beto', pg_temp.en(g) || coalesce(' ' || e, ''));
      when '3b', '3c' then
        perform pg_temp.turno(g, beto, -40, 440);
        perform private.relief_tick(); perform private.start_tick();
        e := pg_temp.manda(sup, s, g, juan);
        if e is not null then raise exception 'preparación: %', e; end if;
        if caso = '3c' then e := pg_temp.recibe(juan, g); if e is not null then raise exception 'preparación: %', e; end if; end if;
        e := pg_temp.recibe(beto, g);
        if caso = '3b' then
          r := pg_temp.fila(r, '3b Juan viene en camino y Beto llega antes: recibe Beto y Juan ya no va', 'Beto, 0',
                 pg_temp.en(g) || ', ' || (select count(*) from private.post_on_way(s, g)) || coalesce(' ' || e, ''));
        else
          r := pg_temp.fila(r, '3c Juan ya cuida Garita y llega Beto: se queda Juan', 'Juan, avisado',
                 pg_temp.en(g) || ', ' || case when e ~* 'Juan.*supervisor' then 'avisado' else coalesce(e, 'aceptado') end);
        end if;
      when '4a' then
        e := pg_temp.recibe(beto, g);
        r := pg_temp.fila(r, '4a sin turno: no recibe y le dice a quién llamar', 'nadie, avisado',
               pg_temp.en(g) || ', ' || case when e ~* 'no tiene turno.*supervisor' then 'avisado' else coalesce(e, 'aceptado') end);
      when '4b' then
        perform pg_temp.turno(p, beto, -5, 475);
        e := pg_temp.recibe(beto, g);
        r := pg_temp.fila(r, '4b su turno es en Portón y toca Garita: no recibe y le dice cuál le toca', 'nadie, avisado',
               pg_temp.en(g) || ', ' || case when e ~* 'Portón' then 'avisado' else coalesce(e, 'aceptado') end);
      when '6a', '6b', '7', '8' then
        perform pg_temp.turno(g, beto, -40, 440);
        perform private.relief_tick(); perform private.start_tick();
        e := pg_temp.manda(sup, s, g, juan);
        if e is not null then raise exception 'preparación: %', e; end if;
        if caso = '7' then
          e := pg_temp.manda(sup, s, g, pedro, true);
          if e is not null then raise exception 'preparación: %', e; end if;
        elsif caso = '8' then
          perform pg_temp.no_llego(juan, (select id from public.shifts where site_id = s and guard_id = juan and not cancelled limit 1), 'averia');
          e := pg_temp.manda(sup, s, g, pedro);
          if e is not null then raise exception 'preparación: %', e; end if;
        end if;
        e := pg_temp.recibe(juan, case when caso = '6b' then p else g end);
        r := pg_temp.fila(r,
               case caso when '6a' then '6a lo mandan a Garita: la recibe' when '6b' then '6b lo mandan a Garita y toca Portón: no recibe'
                         when '7' then '7 mandan a Pedro en su lugar: Juan ya no recibe' else '8 dijo que no podía llegar y va Pedro: Juan ya no recibe' end,
               case caso when '6a' then 'Juan, aceptado' when '6b' then 'nadie, no' else 'nadie, no' end,
               pg_temp.en(case when caso = '6b' then p else g end) || ', ' || case when e is null then 'aceptado' else 'no' end);
      when '9a' then
        -- Luis (aquí Pedro) recibió antes, pero su horario sigue; a Ana se le acaba ahora.
        perform pg_temp.turno(g, pedro, -480, 240); perform pg_temp.turno(g, ana, -360, 5); perform pg_temp.turno(g, beto, 5, 485);
        perform pg_temp.ya_tiene(pedro, g, 480); perform pg_temp.ya_tiene(ana, g, 360);
        e := pg_temp.recibe(beto, g);
        r := pg_temp.fila(r, '9a puesto de dos: sale quien terminó su horario, no quien lleva más tiempo', 'Beto y Pedro', pg_temp.en(g) || coalesce(' ' || e, ''));
      when '9b' then
        perform pg_temp.turno(g, pedro, -120, 360); perform pg_temp.turno(g, ana, -120, 360);
        perform pg_temp.ya_tiene(pedro, g, 120); perform pg_temp.ya_tiene(ana, g, 120);
        e := pg_temp.recibe(beto, g);
        r := pg_temp.fila(r, '9b puesto de dos lleno y en su horario: un tercero no saca a nadie', 'Ana y Pedro', pg_temp.en(g));
      when '9c' then
        perform pg_temp.turno(g, pedro, -10, 470); perform pg_temp.turno(g, beto, -10, 470);
        perform pg_temp.ya_tiene(pedro, g, 10);
        e := pg_temp.recibe(beto, g);
        r := pg_temp.fila(r, '9c puesto de dos: reciben los dos', 'Beto y Pedro', pg_temp.en(g) || coalesce(' ' || e, ''));
      when '10' then
        sh := pg_temp.turno(g, beto, -40, 440);
        perform private.relief_tick(); perform private.start_tick();
        e := pg_temp.manda(sup, s, g, sup);
        if e is not null then raise exception 'preparación: %', e; end if;
        select sc.shift_id into sh from private.post_on_way(s, g) w join public.shift_events sc on sc.id = w.event_id limit 1;
        perform pg_temp.como(sup);
        perform public.shift_cover_arrive(sh, 14.6, -90.5, 5, false);
        execute 'reset role';
        if pg_temp.en(g) <> 'Sahir' then raise exception 'preparación: en Garita está %', pg_temp.en(g); end if;
        e := pg_temp.recibe(beto, g);
        r := pg_temp.fila(r, '10 cubre Sahir y llega Beto: recibe Beto y Sahir queda libre', 'Beto', pg_temp.en(g) || coalesce(' ' || e, ''));
      when '11' then
        perform pg_temp.turno(g, ana, -120, 360);
        perform pg_temp.ya_tiene(ana, g, 120);
        e := pg_temp.cambia(ana, g, p);
        r := pg_temp.fila(r, '11 Ana se cambia de puesto sin que nadie lo ordene: sigue en Garita', 'Ana, no',
               pg_temp.en(g) || ', ' || case when e is null then 'aceptado' else 'no' end);
      when '12' then
        perform pg_temp.turno(g, ana, -485, -5); perform pg_temp.turno(g, ana, -5, 475);
        perform pg_temp.ya_tiene(ana, g, 485);
        e := pg_temp.recibe(beto, g);
        r := pg_temp.fila(r, '12 turno doble: Ana sigue y nadie sin turno la saca', 'Ana', pg_temp.en(g));
      when '13' then
        perform pg_temp.turno(g, ana, -120, 360);
        perform pg_temp.ya_tiene(ana, g, 120);
        perform pg_temp.cierra(adm, s, ana);
        e := pg_temp.acta(ana, g, 'reception', 30);        -- la había tocado antes del cierre, sin señal
        r := pg_temp.fila(r, '13 la administración cerró el turno y entra algo anterior: manda el cierre', 'nadie', pg_temp.en(g));
      when '14' then
        perform pg_temp.turno(g, beto, -60, 420);
        e := pg_temp.recibe(beto, g, 60);
        r := pg_temp.fila(r, '14 recibió sin señal y nadie más entró: queda Beto desde la hora del toque', 'Beto, a su hora',
               pg_temp.en(g) || ', ' || case when exists (select 1 from private.post_guards(g) x
                 where x.guard_id = beto and abs(extract(epoch from x.since - (now() - interval '60 minutes'))) < 90) then 'a su hora' else 'a otra hora' end || coalesce(' ' || e, ''));
      -- Falta el caso 15 (el registro sin señal del titular entra con otro ya en el puesto): espera la respuesta de Isaac.
      when '16a', '16b', '17' then
        -- Visto en pantalla (24 dic): Juan va en camino, Beto recibe antes y la lista de la administración sigue diciendo que va Juan.
        perform pg_temp.turno(g, beto, -40, 440);
        perform private.relief_tick(); perform private.start_tick();
        e := pg_temp.manda(sup, s, g, juan);
        if e is not null then raise exception 'preparación: %', e; end if;
        if caso = '16b' then update public.alerts set case_state = 'escalated', escalated_at = now() where site_id = s and cover_by = juan; end if;
        if not exists (select 1 from public.alerts where site_id = s and cover_by = juan and cover_state = 'en_camino') then raise exception 'preparación: ninguna alerta dice que va Juan'; end if;
        e := pg_temp.recibe(beto, g);
        if e is not null then raise exception 'preparación: %', e; end if;
        if caso <> '17' then
          r := pg_temp.fila(r, caso || case caso when '16a' then ' caso que se cierra solo' else ' caso que ya tiene la administración' end
                   || ': a Juan se le dijo "Ya no vaya" y ninguna alerta sigue diciendo que va en camino', '0',
                 (select count(*)::text from public.alerts a where a.site_id = s and a.cover_by = juan and a.cover_state = 'en_camino'));
        else
          perform pg_temp.como(juan); e := public.guard_context()::text; execute 'reset role';
          r := pg_temp.fila(r, '17 Juan abre la app sin haber visto la notificación: lee por qué ya no va', 'lo lee',
                 case when e ~* 'ya no vaya' then 'lo lee' else 'no dice nada' end);
        end if;
      end case;
    exception when others then
      begin execute 'reset role'; exception when others then null; end;
      r := pg_temp.t(r, caso || ' SE ROMPE: ' || sqlerrm, false);
    end;
  end loop;
  r := r || E'\n--- fin con strict_start = ' || estricto;
  end loop;
  raise exception 'INFORME%', r;
end $$;
