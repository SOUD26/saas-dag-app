-- Atender un pánico cuenta como primera respuesta (docs/disenos/la-primera-respuesta-de-un-panico.md, C1 a C11; regla base 24).
-- Se corre desde la raíz del repositorio, sobre una copia de la réplica. Se deshace sola (INFORME). Esperado: todo "ok".
-- C1, C2, C3, C6, C7 y C8 salen en FALLA con la base de antes; los demás son lo que no puede cambiar.
-- Beto pide auxilio; Ana y Olga son supervisoras, Carlos monitoreo, Julia la administración y Pedro un compañero del sitio.
\set ON_ERROR_STOP on
\o /dev/null
begin;
create function pg_temp.t(r text, n text, ok boolean, d text default '') returns text language sql as $f$
  select r || E'\n' || n || ': ' || case when coalesce(ok, false) then 'ok' else 'FALLA  [' || coalesce(d, 'nulo') || ']' end $f$;
create function pg_temp.u(p text) returns uuid language sql immutable as $f$ select md5('primera respuesta|' || p)::uuid $f$;
-- Hace algo como esa persona y vuelve. Devuelve lo que contestó la función, o su error.
create function pg_temp.como(p text, q text) returns text language plpgsql as $f$
declare v text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.u(p), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin execute q into v; exception when others then v := 'error: ' || sqlerrm; end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '{}', true);
  return v;
end $f$;
create function pg_temp.alerta(p text) returns uuid language sql stable as $f$ select a.id from public.alerts a where a.source_id = pg_temp.u(p) $f$;
-- Beto pide auxilio.
create function pg_temp.sos(p text) returns void language plpgsql as $f$
declare v text;
begin
  v := pg_temp.como('Beto', format('select public.trigger_panic(%L, %L, %L, 14.6, -90.5, now())::text', pg_temp.u(p), pg_temp.u('Casa'), pg_temp.u('Garita')));
  if pg_temp.alerta(p) is null then raise exception 'no nació el pánico: %', v; end if;
end $f$;
create function pg_temp.atiende(quien text, p text) returns text language sql as $f$ select pg_temp.como(quien, format('select public.attend_panic(%L)::text', pg_temp.u(p))) $f$;
create function pg_temp.escribe(quien text, p text) returns text language sql as $f$ select pg_temp.como(quien, format(case quien when 'Beto' then 'select public.alert_reply(%L, %L)::text' else 'select public.alert_respond(%L, ''text'', %L)::text' end, pg_temp.alerta(p), 'Recibido')) $f$;
create function pg_temp.llega(quien text, p text, lat float8) returns text language sql as $f$
  select pg_temp.como(quien, format('select public.alert_arrive(%L, %s, -90.5)::text', pg_temp.alerta(p), lat)) $f$;
-- Quién respondió primero, con qué papel y hace cuántos minutos.
create function pg_temp.primera(p text) returns text language sql stable as $f$
  select coalesce(a.first_response_name || ' ' || a.first_response_role || ' ' || round(extract(epoch from now() - a.first_response_at) / 60)
                  || case when a.first_response_by = pg_temp.u(a.first_response_name) then '' else ' (otra persona)' end, 'sin atender')
    from public.alerts a where a.source_id = pg_temp.u(p) $f$;
-- Pasan los minutos para todo lo guardado de ese pánico.
create function pg_temp.pasa(p text, m int) returns void language plpgsql as $f$
declare d interval := make_interval(mins => m);
begin
  perform set_config('session_replication_role', 'replica', true);
  update public.panic_events set created_at = created_at - d, attended_at = attended_at - d, help_eta = help_eta - d, escalated_at = escalated_at - d where id = pg_temp.u(p);
  update public.alerts set created_at = created_at - d, attend_since = attend_since - d, first_response_at = first_response_at - d where source_id = pg_temp.u(p);
  update public.alert_messages set created_at = created_at - d where alert_id = pg_temp.alerta(p);
  update public.audit_log set at = at - d where detail = pg_temp.u(p)::text;
  perform set_config('session_replication_role', 'origin', true);
  perform private.panic_help_tick();
end $f$;
create function pg_temp.ruido() returns text language sql stable as $f$
  select concat_ws(' ', (select count(*) from public.alert_messages), (select count(*) from public.alert_case_events), (select count(*) from public.push_outbox),
    (select string_agg(a.id || ':' || coalesce(a.case_no::text, '-'), ',' order by a.id) from public.alerts a)) $f$;

insert into public.companies (id, name) values (pg_temp.u('empresa'), 'Empresa Primera');
insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
select pg_temp.u(x), '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', pg_temp.u(x) || '@prueba.invalid', '', now(), now(), now(), '{}', '{}'
  from unnest(array['Ana', 'Olga', 'Carlos', 'Julia', 'Beto', 'Pedro']) x;
insert into public.profiles (id, company_id, role, full_name, email, username)
select pg_temp.u(x), pg_temp.u('empresa'), p::public.app_role, x, case when p <> 'guard' then pg_temp.u(x) || '@prueba.invalid' end, case when p = 'guard' then 'pr' || left(pg_temp.u(x)::text, 8) end
  from (values ('Ana', 'supervisor'), ('Olga', 'supervisor'), ('Carlos', 'monitoreo'), ('Julia', 'company_admin'), ('Beto', 'guard'), ('Pedro', 'guard')) z (x, p);
insert into public.sites (id, company_id, name, lat, lng, radius_m) values (pg_temp.u('Casa'), pg_temp.u('empresa'), 'Casa', 14.6, -90.5, 100);
insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (pg_temp.u('Ana'), pg_temp.u('Casa'), pg_temp.u('empresa')), (pg_temp.u('Olga'), pg_temp.u('Casa'), pg_temp.u('empresa'));
insert into public.guard_sites (guard_id, site_id, company_id) values (pg_temp.u('Beto'), pg_temp.u('Casa'), pg_temp.u('empresa')), (pg_temp.u('Pedro'), pg_temp.u('Casa'), pg_temp.u('empresa'));
insert into public.site_posts (id, company_id, site_id, name) values (pg_temp.u('Garita'), pg_temp.u('empresa'), pg_temp.u('Casa'), 'Garita'), (pg_temp.u('Portón'), pg_temp.u('empresa'), pg_temp.u('Casa'), 'Portón');
insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values
  (pg_temp.u('empresa'), pg_temp.u('Casa'), pg_temp.u('Garita'), 'reception', pg_temp.u('Beto'), now() - interval '1 hour'),
  (pg_temp.u('empresa'), pg_temp.u('Casa'), pg_temp.u('Portón'), 'reception', pg_temp.u('Pedro'), now() - interval '1 hour');

-- Cada pánico se deshace al terminar su caso: Beto solo puede tener uno abierto.
create function pg_temp.caso(pasos text) returns text language plpgsql as $f$
declare r text := '';
begin
  begin
    execute 'create function pg_temp.pasos() returns text language plpgsql as $p$ declare r text := ''''; v text; w text; begin perform pg_temp.sos(''sos''); ' || pasos || ' return r; end $p$';
    r := pg_temp.pasos();
    raise exception using errcode = 'P0F01', message = r;
  exception when sqlstate 'P0F01' then r := sqlerrm; end;
  return r;
end $f$;

select pg_temp.caso($p$
  v := pg_temp.atiende('Ana', 'sos'); perform pg_temp.pasa('sos', 3); w := pg_temp.primera('sos');
  r := pg_temp.t(r, 'C1 Ana toca "VOY EN CAMINO": la primera respuesta es suya, como supervisora y a esa hora', v = 'true' and w = 'Ana supervisor 3', v || ' ' || w);
  v := pg_temp.como('Beto', format('select coalesce(sum(unread), 0)::text from public.alert_unread() where alert_id = %L', pg_temp.alerta('sos')));
  r := pg_temp.t(r, 'C9 Beto no tiene mensajes sin leer porque Ana atendió', v = '0', v);
  v := pg_temp.como('Julia', format('select concat_ws('' '', c ->> ''first_response_name'', c ->> ''first_response_role'', (c ->> ''first_response_at'')::timestamptz = now() - interval ''3 minutes'') from jsonb_array_elements(public.case_files()) c where c ->> ''id'' = %L', pg_temp.alerta('sos')));
  r := pg_temp.t(r, 'C7 Expedientes lo trae con persona, papel y hora', v = 'Ana supervisor t', v);
  v := pg_temp.como('Julia', format('select concat_ws('' '', f ->> ''total'', f ->> ''answered_by_him'') from public.supervisor_file(%L) f', pg_temp.u('Ana')));
  r := pg_temp.t(r, 'C7 la ficha de Ana sigue sin contar pánicos', v = '0 0', v);
$p$) as c1 \gset
select pg_temp.caso($p$
  v := pg_temp.atiende('Carlos', 'sos'); w := pg_temp.primera('sos');
  r := pg_temp.t(r, 'C2 Carlos lo atiende a distancia: es suya, como monitoreo', w = 'Carlos monitor 0', v || ' ' || w);
  perform pg_temp.pasa('sos', 2); v := pg_temp.escribe('Ana', 'sos'); w := pg_temp.primera('sos');
  r := pg_temp.t(r, 'C6 Carlos atiende y Ana escribe después: sigue siendo de Carlos', w = 'Carlos monitor 2', v || ' ' || w);
$p$) as c2 \gset
select pg_temp.caso($p$
  v := pg_temp.llega('Ana', 'sos', 14.7); w := pg_temp.primera('sos');
  r := pg_temp.t(r, 'C3 Ana marca "Llegué" lejos, sin "VOY": no se acepta y sigue sin atender', v like '%"ok": false%' and w = 'sin atender', v || ' ' || w);
  v := pg_temp.llega('Ana', 'sos', 14.6); w := pg_temp.primera('sos');
  r := pg_temp.t(r, 'C3 Ana marca "Llegué" ahí mismo, sin "VOY": es suya', v like '%"ok": true%' and w = 'Ana supervisor 0', v || ' ' || w);
$p$) as c3 \gset
select pg_temp.caso($p$
  perform pg_temp.atiende('Ana', 'sos'); perform pg_temp.pasa('sos', 11); v := pg_temp.atiende('Carlos', 'sos'); w := pg_temp.primera('sos');
  r := pg_temp.t(r, 'C4 vuelve a sonar y lo toma Carlos: la primera sigue siendo de Ana', v = 'true' and w = 'Ana supervisor 11'
    and (select e.attended_name from public.panic_events e where e.id = pg_temp.u('sos')) = 'Carlos', v || ' ' || w);
$p$) as c4 \gset
select pg_temp.caso($p$
  v := pg_temp.escribe('Beto', 'sos'); w := pg_temp.primera('sos');
  r := pg_temp.t(r, 'C5 Beto escribe en su propio caso: no cuenta', w = 'sin atender' and v not like 'error%', v || ' ' || w);
  v := pg_temp.como('Pedro', format('select public.panic_coming(%L) ->> ''ok''', pg_temp.u('sos'))); w := pg_temp.primera('sos');
  r := pg_temp.t(r, 'C11 Pedro toca "VOY" y nadie más atiende: sigue sin atender', v = 'true' and w = 'sin atender', v || ' ' || w);
  v := pg_temp.escribe('Ana', 'sos'); perform pg_temp.pasa('sos', 4); v := pg_temp.atiende('Carlos', 'sos'); w := pg_temp.primera('sos');
  r := pg_temp.t(r, 'C6 Ana escribe y Carlos atiende después: es de Ana, a la hora de su mensaje', v = 'true' and w = 'Ana supervisor 4', v || ' ' || w);
$p$) as c5 \gset

-- C8: la dueña, directo, y después los pánicos de antes con el paso de verdad, leído de su archivo.
create function pg_temp.avisa(quien text, papel text, m int) returns text language plpgsql as $f$
begin
  perform private.alert_answered(pg_temp.alerta('sos'), pg_temp.u(quien), quien, papel, now() - make_interval(mins => m));
  return pg_temp.primera('sos');
exception when undefined_function then return 'no existe la dueña'; end $f$;
select pg_temp.caso($p$
  perform pg_temp.pasa('sos', 20); w := pg_temp.ruido();
  v := concat_ws(' · ', pg_temp.avisa('Beto', 'supervisor', 9), pg_temp.avisa('Ana', 'supervisor', 5), pg_temp.avisa('Carlos', 'monitor', 8), pg_temp.avisa('Olga', 'supervisor', 2));
  r := pg_temp.t(r, 'C8 la de quien pidió auxilio no cuenta, gana la más temprana aunque se sepa después, y una posterior no cambia nada',
    v = 'sin atender · Ana supervisor 5 · Carlos monitor 8 · Carlos monitor 8', v);
  r := pg_temp.t(r, 'C8 y ninguna crea renglones, avisos ni números de caso', pg_temp.ruido() = w and v like '%Carlos%', pg_temp.ruido());
  v := (select string_agg(q, ' ') from unnest(array['anon', 'authenticated']) q where has_function_privilege(q, to_regprocedure('private.alert_answered(uuid,uuid,text,text,timestamptz)'), 'execute'));
  r := pg_temp.t(r, 'C8 desde la app no se puede llamar a la dueña', v is null and to_regprocedure('private.alert_answered(uuid,uuid,text,text,timestamptz)') is not null, v);
$p$) as c8 \gset

-- C10: una alerta que no es pánico, respondida con un mensaje.
insert into public.alerts (id, company_id, site_id, guard_id, source, source_id, kind, severity, title)
values (pg_temp.u('ronda'), pg_temp.u('empresa'), pg_temp.u('Casa'), pg_temp.u('Beto'), 'round', pg_temp.u('ronda'), 'ronda_incompleta', 'orange', 'Ronda');
select pg_temp.escribe('Ana', 'ronda'), pg_temp.escribe('Carlos', 'ronda');
select pg_temp.primera('ronda') as ronda \gset

-- Los de antes: uno atendido por Olga, que ya no está activa; otro donde Ana escribió a los 2 minutos de que Carlos lo atendiera, y uno que nadie atendió.
create function pg_temp.viejo(p text, cerrar boolean default true) returns void language plpgsql as $f$
begin
  perform set_config('session_replication_role', 'replica', true);
  update public.alerts set first_response_at = null, first_response_by = null, first_response_name = null, first_response_role = null where source_id = pg_temp.u(p);
  update public.panic_events set closed_at = now() where id = pg_temp.u(p) and cerrar; -- solo para que Beto pueda pedir otro
  perform set_config('session_replication_role', 'origin', true);
end $f$;
select pg_temp.sos('viejo1'), pg_temp.atiende('Olga', 'viejo1'), pg_temp.pasa('viejo1', 30), pg_temp.viejo('viejo1');
select pg_temp.sos('viejo2'), pg_temp.atiende('Carlos', 'viejo2'), pg_temp.pasa('viejo2', 2), pg_temp.viejo('viejo2', false);
select pg_temp.escribe('Ana', 'viejo2');
update public.panic_events set closed_at = now() where id = pg_temp.u('viejo2');
select pg_temp.sos('viejo3'), pg_temp.viejo('viejo3');
update public.profiles set active = false where id = pg_temp.u('Olga');
set constraints all immediate; set constraints all deferred;
select concat_ws(' · ', pg_temp.primera('viejo1'), pg_temp.primera('viejo2'), pg_temp.primera('viejo3')) as antes, pg_temp.ruido() as ruido \gset
\set paso `sed -n '/^-- .* 3\. Los pánicos de antes/,$p' supabase/migrations/*_la_primera_respuesta_de_un_panico.sql`
select to_regprocedure('private.alert_answered(uuid,uuid,text,text,timestamptz)') is not null as hay \gset
\if :hay
:paso
\endif
set constraints all immediate;
select concat_ws(' · ', pg_temp.primera('viejo1'), pg_temp.primera('viejo2'), pg_temp.primera('viejo3')) as despues, pg_temp.ruido() = :'ruido' as callado \gset
select set_config('prueba.informe', concat(:'c1', :'c2', :'c3', :'c4', :'c5', :'c8',
  pg_temp.t('', 'C10 en una alerta que no es pánico sale igual que hoy', :'ronda' = 'Ana supervisor 0', :'ronda'),
  pg_temp.t('', 'C8 los de antes: con la persona, el papel y la hora de la bitácora, también si ya no está activa; el que nadie atendió, igual',
    :'antes' = 'sin atender · Ana supervisor 0 · sin atender' and :'despues' = 'Olga supervisor 30 · Carlos monitor 2 · sin atender', :'antes' || ' → ' || :'despues'),
  pg_temp.t('', 'C8 y completarlos no crea renglones, avisos ni números', :'callado'::boolean)), false);
do $$ begin raise exception E'INFORME:%', current_setting('prueba.informe'); end $$;
