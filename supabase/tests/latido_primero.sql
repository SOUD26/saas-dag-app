-- El latido del guarda se guarda primero; lo demás corre después y no puede deshacerlo (docs/disenos/el-latido-se-guarda-primero.md):
-- casos C1, C5 a C13 y C15. Los que necesitan dos conexiones están en dos_conexiones/latido_con_la_base_frenada.sh.
-- "Base frenada" aquí = al pedir los candados se vence el plazo (query_canceled), que es lo que pasó el 25 de diciembre.
-- Se deshace al final. Esperado: todo "ok".
\ir replica/con_telefono.sql
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
\ir dos_conexiones/comun/latido.sql
create temp table texto (f text primary key, d text);
insert into texto select f, pg_get_functiondef(f::regproc) from unnest(array['private.cover_arrive_lock', 'private.location_flag', 'private.duty_phone_check']) f;
create function pg_temp.frena(p_si boolean) returns void language plpgsql as $f$
begin
  if p_si then
    create or replace function private.cover_arrive_lock(p_user uuid, p_shift uuid) returns void language plpgsql security definer set search_path = ''
      as $x$ begin raise exception 'se acabó el plazo' using errcode = 'query_canceled'; end $x$;
  else execute (select d from texto where f = 'private.cover_arrive_lock'); end if;
end $f$;
-- Pasan los segundos para lo que mandó ese guarda.
create function pg_temp.pasan(p_g uuid, p_s int) returns void language plpgsql as $f$
declare d interval := make_interval(secs => p_s);
begin
  update public.guard_beats set received_at = received_at - d, happened_at = happened_at - d where guard_id = p_g;
  update public.guard_presence set last_beat_at = last_beat_at - d, happened_at = happened_at - d, no_gps_since = no_gps_since - d, outside_since = outside_since - d where guard_id = p_g;
end $f$;
create function pg_temp.hay(p_g uuid, p_kind text) returns int language sql as $f$
  select count(*)::int from public.alerts where guard_id = p_g and kind = p_kind $f$;
create function pg_temp.pendientes(p_g uuid) returns int language sql as $f$
  select count(*)::int from public.guard_beats where guard_id = p_g and not settled $f$;
-- El reloj de verdad, con su mismo texto. Lo único que se le quita es guardar cada latido por su cuenta, porque aquí todo se deshace al final.
do $$ declare d text := pg_get_functiondef('private.beat_finish'::regproc); begin
  if d !~ '\mcommit;' then raise exception 'FALLA: private.beat_finish ya no guarda cada latido por separado'; end if;
  execute regexp_replace(d, '\mcommit;', '');
end $$;

do $$
declare
  c latido.caso; h latido.caso; r text := ''; j jsonb; b uuid; k2 uuid; tk2 text; ev uuid; p public.guard_presence%rowtype; n int; m int; e text; v text;
begin
  -- C1: con la base sana todo se hace en el mismo envío.
  c := latido.caso(); b := gen_random_uuid();
  j := latido.late(c, b, p_mock => true);
  r := pg_temp.t(r, 'C1 base sana: guardado, terminado y con la respuesta completa de siempre ' || j::text,
    j = '{"ok": true, "stored": true, "taken_over": false, "missing": [], "on_post": true}'::jsonb || jsonb_build_object('missing', j -> 'missing')
    and jsonb_typeof(j -> 'missing') = 'array' and (select settled from public.guard_beats where id = b));
  r := pg_temp.t(r, 'C1 ... y su alerta de ubicación falsa nació ahí mismo', pg_temp.hay(c.g, 'ubicacion_falsa') = 1);
  perform latido.late(c, p_gps => false); update public.guard_presence set no_gps_since = now() - interval '35 seconds' where guard_id = c.g;
  perform latido.late(c, p_gps => false);
  r := pg_temp.t(r, 'C1 ... y la de GPS apagado también, sin esperar al reloj', pg_temp.hay(c.g, 'sin_ubicacion') = 1);
  call private.beat_finish();
  r := pg_temp.t(r, 'C1 el reloj no encuentra nada que terminar', not exists (select 1 from public.app_errors where area = 'beat_settle'));

  -- C5: siete minutos con la base frenada y el guarda reportando.
  c := latido.caso(); perform latido.late(c); perform pg_temp.frena(true); v := '';
  for i in 1..4 loop perform pg_temp.pasan(c.g, 150); j := latido.late(c); v := v || (j ->> 'stored') || (j ->> 'kept') || ' '; perform private.presence_tick(); end loop;
  r := pg_temp.t(r, 'C5 frenada, el teléfono recibe que su latido quedó guardado: ' || v, v = repeat('truetrue ', 4) and pg_temp.pendientes(c.g) = 4);
  r := pg_temp.t(r, 'C5 ... y no nace "Sin señales" ni la pregunta', pg_temp.hay(c.g, 'sin_senales') = 0 and not exists (select 1 from public.alert_returns x join public.alerts a on a.id = x.alert_id where a.guard_id = c.g));

  -- C6: calla de verdad después de un latido pendiente.
  perform pg_temp.pasan(c.g, 350); perform private.presence_tick(); n := pg_temp.hay(c.g, 'sin_senales');
  perform pg_temp.pasan(c.g, 15); perform private.presence_tick();
  r := pg_temp.t(r, 'C6 calla de verdad: a los 5:50 nada y a los 6:05 "Sin señales", como hoy', n = 0 and pg_temp.hay(c.g, 'sin_senales') = 1);

  -- C7: esa alerta la cerró el supervisor; el teléfono vuelve diciendo que lo apagaron a mano, con ubicación falsa y dormido, y queda pendiente.
  call private.beat_finish();
  perform set_config('request.jwt.claims', json_build_object('sub', c.sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.case_close((select id from public.alerts where guard_id = c.g and kind = 'sin_senales'), 'justified', null, 'Lo llamé y contestó');
  reset role;
  j := latido.late(c, p_mock => true, p_dormido => now() - interval '6 minutes 5 seconds', p_corte => jsonb_build_object('reason', 'apagado_a_mano', 'from', now() - interval '6 minutes'));
  n := pg_temp.hay(c.g, 'sin_senales') + pg_temp.hay(c.g, 'ubicacion_falsa') + pg_temp.hay(c.g, 'app_dormida');
  call private.beat_finish(); call private.beat_finish();
  v := format('%s corte a mano, %s ubicación falsa, %s dormido', pg_temp.hay(c.g, 'sin_senales') - 1, pg_temp.hay(c.g, 'ubicacion_falsa'), pg_temp.hay(c.g, 'app_dormida'));
  r := pg_temp.t(r, 'C7 pendiente no avisa todavía; el reloj lo termina y cada aviso sale una sola vez: ' || v,
    (j ->> 'kept')::boolean and n = 1 and v = '1 corte a mano, 1 ubicación falsa, 1 dormido' and pg_temp.pendientes(c.g) = 0);
  r := pg_temp.t(r, 'C7 ... y la lista de fallos lo dice', exists (select 1 from public.app_errors where area = 'beat_settle' and message like '%latido terminado tarde%'));
  perform pg_temp.frena(false);

  -- C8 y C9: Eva va a cubrir el puesto de alguien que no llegó.
  c := latido.caso(); h := latido.va_en_camino(c); select id into ev from public.shift_events where shift_id = c.sh and event = 'covered';
  j := latido.late(h, p_lat => 14.7);
  r := pg_temp.t(r, 'C9 en camino y lejos: guardado, sin llegada ' || j::text, (j ->> 'stored')::boolean and not exists (select 1 from public.shift_events where ref_id = ev and event = 'cover_arrived'));
  b := gen_random_uuid(); perform latido.late(h, b, now() - interval '2 minutes'); select * into p from public.guard_presence where guard_id = h.g;
  r := pg_temp.t(r, 'C9 uno de antes, que entra tarde: queda en el historial, la última posición no retrocede y no marca llegada',
    (select settled from public.guard_beats where id = b) and p.lat = 14.7 and p.happened_at = now() and not exists (select 1 from public.shift_events where ref_id = ev and event = 'cover_arrived'));
  perform pg_temp.frena(true); perform pg_temp.pasan(h.g, 60); j := latido.late(h); perform pg_temp.frena(false);
  call private.beat_finish();
  r := pg_temp.t(r, 'C8 ya está en el sitio con el latido pendiente: el reloj lo termina y no marca la llegada',
    (j ->> 'kept')::boolean and pg_temp.pendientes(h.g) = 0 and not exists (select 1 from public.shift_events where ref_id = ev and event = 'cover_arrived'));
  perform pg_temp.pasan(h.g, 180); perform latido.late(h);
  r := pg_temp.t(r, 'C8 ... la marca el latido siguiente', (select count(*) from public.shift_events where ref_id = ev and event = 'cover_arrived') = 1);

  -- C10: el turno ya terminó.
  c := latido.caso(); perform latido.late(c);
  insert into public.post_handovers (company_id, site_id, post_id, actor_id, kind) values (c.co, c.s, c.po, c.g, 'delivery');
  update public.shifts set starts_at = now() - interval '8 hours', ends_at = now() - interval '31 minutes' where id = c.sh; b := gen_random_uuid(); j := latido.late(c, b);
  r := pg_temp.t(r, 'C10 turno cerrado: contesta off_turn y no se guarda ' || j::text, j = '{"ok": true, "stored": false, "off_turn": true}' and not exists (select 1 from public.guard_beats where id = b));

  -- C11: el turno se cierra con un latido pendiente.
  c := latido.caso(); perform pg_temp.frena(true); perform latido.late(c); perform pg_temp.frena(false);
  insert into public.post_handovers (company_id, site_id, post_id, actor_id, kind) values (c.co, c.s, c.po, c.g, 'delivery');
  update public.shifts set starts_at = now() - interval '8 hours', ends_at = now() - interval '31 minutes' where id = c.sh;
  select count(*) into n from public.alerts where company_id = c.co; select count(*) into m from public.shift_events where company_id = c.co;
  call private.beat_finish();
  r := pg_temp.t(r, 'C11 el reloj lo termina sin reabrir turno, puesto ni alerta', pg_temp.pendientes(c.g) = 0 and private.guard_duty_now(c.g) is null
    and n = (select count(*) from public.alerts where company_id = c.co) and m = (select count(*) from public.shift_events where company_id = c.co));

  -- C12: otro teléfono, con el del turno vivo.
  c := latido.caso(); perform latido.late(c); k2 := gen_random_uuid(); tk2 := latido.llave(c.g, k2); b := gen_random_uuid();
  select * into p from public.guard_presence where guard_id = c.g;
  j := latido.late(c, b, p_k => k2, p_tk => tk2, p_lat => 14.7); perform latido.late(c, p_k => k2, p_tk => tk2, p_lat => 14.7);
  r := pg_temp.t(r, 'C12 el teléfono que no es el del turno: other_phone, no se guarda, la posición queda igual y un solo aviso',
    (j ->> 'other_phone')::boolean and not (j ->> 'stored')::boolean and j ? 'since' and not exists (select 1 from public.guard_beats where phone_key = k2)
    and p = (select x from public.guard_presence x where x.guard_id = c.g) and pg_temp.hay(c.g, 'otro_telefono') = 1);
  create or replace function private.duty_phone_check(p_guard uuid, p_phone_key uuid, p_inside boolean) returns text language plpgsql security definer set search_path = ''
    as $x$ begin raise exception 'aviso roto'; end $x$;
  e := ''; begin perform latido.late(c, p_k => k2, p_tk => tk2); exception when others then e := sqlerrm; end; reset role;
  execute (select d from texto where f = 'private.duty_phone_check');
  r := pg_temp.t(r, 'C12 ... si el aviso falla, el envío da error y el teléfono reintenta', e = 'aviso roto');

  -- C13: el del turno calló y el otro reporta dentro del sitio.
  perform pg_temp.pasan(c.g, 600); update private.guard_duty_phone set since = now() - interval '10 minutes' where guard_id = c.g;
  perform pg_temp.frena(true); j := latido.late(c, p_k => k2, p_tk => tk2); perform pg_temp.frena(false);
  call private.beat_finish();
  r := pg_temp.t(r, 'C13 frenada: su latido queda y cuenta como visto; el turno todavía no se pasa', (j ->> 'kept')::boolean
    and (select last_beat_at = now() from public.guard_presence where guard_id = c.g) and (select phone_key = c.k from private.guard_duty_phone where guard_id = c.g));
  perform pg_temp.pasan(c.g, 180); j := latido.late(c, p_k => k2, p_tk => tk2);
  r := pg_temp.t(r, 'C13 ... y con el latido siguiente el turno sigue en ese teléfono, con un aviso', (j ->> 'taken_over')::boolean
    and (select phone_key = k2 from private.guard_duty_phone where guard_id = c.g) and pg_temp.hay(c.g, 'siguio_en_otro_telefono') = 1);

  -- C15: un pendiente que siempre da error, y otro sano.
  c := latido.caso(); h := latido.caso(); perform pg_temp.frena(true); perform latido.late(c); perform latido.late(h); perform pg_temp.frena(false);
  execute format($x$create or replace function private.location_flag(p_company uuid, p_site uuid, p_user uuid, p_role text, p_what text, p_accuracy real, p_mocked boolean, p_at timestamptz)
    returns void language plpgsql security definer set search_path = '' as $y$ begin if p_user = %L then raise exception 'este latido siempre falla'; end if; end $y$ $x$, c.g);
  delete from public.app_errors where area = 'beat_settle';
  call private.beat_finish();
  r := pg_temp.t(r, 'C15 el que falla sigue pendiente y queda en la lista de fallos; el otro se termina', pg_temp.pendientes(c.g) = 1 and pg_temp.pendientes(h.g) = 0
    and exists (select 1 from public.app_errors where area = 'beat_settle' and message like '%latido sin terminar: este latido siempre falla%'));
  delete from public.app_errors where area = 'beat_settle'; perform pg_temp.pasan(c.g, 86401); call private.beat_finish();
  r := pg_temp.t(r, 'C15 ... y al día se deja de intentar', pg_temp.pendientes(c.g) = 1 and not exists (select 1 from public.app_errors where area = 'beat_settle'));
  execute (select d from texto where f = 'private.location_flag');
  raise exception E'\nINFORME:%', r;
end $$;
