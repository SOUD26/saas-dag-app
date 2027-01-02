-- La hora del toque: lo que no puede cambiar (docs/disenos/la-hora-del-toque.md, casos C2, C21 y C23). Compara private.note_hour con las tres
-- funciones que había antes, copiadas aquí tal como estaban, en todas las combinaciones de hora, contador, reinicio, contacto y piso. Las únicas
-- diferencias son las que el diseño nombra, y cada una se cuenta. Se deshace al final. Esperado: todo "ok".
begin;  -- una sola transacción: así "ahora" es el mismo en toda la prueba
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
\ir dos_conexiones/comun/latido.sql
-- ── Las de antes, sin tocarles nada ──
create function pg_temp.antes_entry_at(p_at timestamp with time zone, p_clock jsonb DEFAULT NULL::jsonb, p_floor timestamp with time zone DEFAULT NULL::timestamp with time zone, OUT at timestamp with time zone, OUT sure boolean)
 RETURNS record
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select case when x.ok then greatest(least(x.t, now()), now() - interval '24 hours') else now() end, x.ok
    from (select y.t, y.age >= 0 or p_at is null
                   or y.t between coalesce(greatest((p_clock ->> 'good_at')::timestamptz, p_floor), now() - interval '2 hours') - interval '1 minute'
                              and now() + interval '1 minute' as ok
            from (select z.age,
                         case when p_at is null then now()
                              when z.age >= 0 then case when abs(extract(epoch from now() - p_at) - z.age) < 60 then p_at else now() - make_interval(secs => z.age) end
                              when abs(extract(epoch from now() - (p_clock ->> 'sent')::timestamptz)) >= 60 then p_at + (now() - (p_clock ->> 'sent')::timestamptz)
                              else p_at end as t
                    from (select coalesce((p_clock ->> 'age_s')::double precision, -1) as age) z) y) x
$function$;
create function pg_temp.antes_device_time(p timestamp with time zone)
 RETURNS timestamp with time zone
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select case
    when p is null or p > now() + interval '2 minutes' then now()
    when p < now() - interval '2 hours' then now() - interval '2 hours'
    else p end
$function$;
create function pg_temp.antes_is_offline(p timestamp with time zone)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select p is not null and p < now() - interval '5 minutes'
$function$;

-- private.note_hour antes de comparar con la hora del servidor al enviar (docs/disenos/la-hora-de-un-envio-demorado.md, C95).
create function pg_temp.antes_note_hour(p_said timestamptz, p_clock jsonb default null, p_floor timestamptz default null, p_now timestamptz default now(),
  out at timestamptz, out decides_at timestamptz, out sure boolean, out said timestamptz, out late boolean)
language sql stable set search_path = ''
as $$
  -- Solo calcula. p_clock es lo que el teléfono sabe de su reloj: age_s, cuántos segundos contó desde el toque; sent, qué hora marcaba al
  -- enviar; good_at, su último contacto con el servidor. p_floor: antes de esa hora no pudo ser.
  -- El número de fila es el de la tabla del diseño.
  select case when f.n in (2, 5, 6, 7) then least(f.t, p_now) else p_now end,
         case when f.n in (2, 5, 6) then least(f.t, p_now) else p_now end,
         f.n not in (4, 7, 8),
         least(coalesce(f.t, p_now), p_now),
         -- Una hora vieja sin comprobar nunca pasa por reciente.
         f.n in (7, 8) or (f.n in (2, 5, 6) and f.t < p_now - interval '5 minutes')
    from (select c.t,
                 case when p_said is null then 1
                      when c.age >= 0 then 2
                      when c.t > p_now + interval '5 minutes' then 4
                      when c.t > p_now then 3
                      when c.since is not null and c.t >= c.since - interval '1 minute' then 5
                      when c.since is null and c.t >= p_now - interval '2 hours' - interval '1 minute' then 6
                      when c.t >= p_now - interval '48 hours' then 7
                      else 8 end as n
            from (select a.age,
                         greatest((p_clock ->> 'good_at')::timestamptz, p_floor) as since,
                         case when a.age >= 0 and abs(extract(epoch from p_now - p_said) - a.age) >= 60 then p_now - make_interval(secs => a.age)
                              when a.age < 0 and abs(extract(epoch from p_now - (p_clock ->> 'sent')::timestamptz)) >= 60
                                then p_said + (p_now - (p_clock ->> 'sent')::timestamptz)
                              else p_said end as t
                    from (select coalesce((p_clock ->> 'age_s')::double precision, -1) as age) a) c) f
$$;

-- Todas las combinaciones. Los minutos son hacia atrás; negativos, adelantado.
create temp table caso as
with dicho as (select m, now() - make_interval(secs => m * 60) as said
                 from unnest(array[-1440, -181, -6, -5.5, -5, -4.5, -3, -2, -1.5, -1, -0.5, 0, 0.5, 1, 3, 4.9, 5, 5.1, 10, 59, 100, 119, 120, 120.5, 121, 122, 180, 600, 1200, 1439, 1440, 1441, 1800, 2879, 2880, 2881, 4000, 525600]::double precision[]) m),
     reloj as (select k.n, k.clock from (values
       ('sin reloj', null::jsonb), ('vacío', '{}'::jsonb), ('contador', null), ('contador que no cuadra', null), ('hora al enviar bien', null), ('hora al enviar 3 h adelantada', null),
       ('hora al enviar 1 día atrasada', null), ('contacto antes', null), ('contacto después', null), ('contacto de hace 5 h', null), ('contacto y hora al enviar', null)) k(n, clock)),
     piso as (select p, case when p is not null then now() - make_interval(mins => p) end as piso from unnest(array[null, 30, 300, 2000]) p)
select d.m, d.said, r.n as reloj, p.piso,
       case r.n when 'sin reloj' then null when 'vacío' then '{}'::jsonb
                when 'contador' then jsonb_build_object('age_s', greatest(d.m * 60, 0))
                when 'contador que no cuadra' then jsonb_build_object('age_s', 5400, 'sent', now())
                when 'hora al enviar bien' then jsonb_build_object('sent', now() + interval '20 seconds')
                when 'hora al enviar 3 h adelantada' then jsonb_build_object('sent', now() + interval '3 hours')
                when 'hora al enviar 1 día atrasada' then jsonb_build_object('sent', now() - interval '1 day')
                when 'contacto antes' then jsonb_build_object('good_at', d.said - interval '10 minutes')
                when 'contacto después' then jsonb_build_object('good_at', d.said + interval '10 minutes')
                when 'contacto de hace 5 h' then jsonb_build_object('good_at', now() - interval '5 hours')
                else jsonb_build_object('good_at', now() - interval '6 hours', 'sent', now() - interval '1 day') end as clock
  from dicho d cross join reloj r cross join piso p;
insert into caso select null, null, 'sin hora ' || n, null, c from (values ('a', null::jsonb), ('b', '{"age_s":600}'), ('c', jsonb_build_object('sent', now() - interval '1 day'))) v(n, c);

create temp table lado as
select c.*, a.at as a_at, a.sure as a_sure, h.at, h.decides_at, h.sure, h.said as h_said, h.late,
       -- La hora dicha, corregida: para saber en qué fila del diseño cae cada diferencia.
       case when (c.clock ->> 'age_s')::double precision >= 0 then now() - make_interval(secs => (c.clock ->> 'age_s')::double precision)
            when abs(extract(epoch from now() - (c.clock ->> 'sent')::timestamptz)) >= 60 then c.said + (now() - (c.clock ->> 'sent')::timestamptz) else c.said end as corregida
  from caso c cross join lateral pg_temp.antes_entry_at(c.said, c.clock, c.piso) a cross join lateral private.note_hour(c.said, c.clock, c.piso) h;

do $$
declare
  r text := ''; n int; v text; c latido.caso; k uuid; e text; x record;
begin
  select count(*) into n from lado;
  r := pg_temp.t(r, 'C2 combinaciones comparadas (' || n || ')', n > 1500);
  r := pg_temp.t(r, 'C95 sin la hora del servidor al enviar, todo da lo mismo que antes', not exists (
    select 1 from lado l cross join lateral pg_temp.antes_note_hour(l.said, l.clock, l.piso) h
     where (l.at, l.decides_at, l.sure, l.h_said, l.late) is distinct from (h.at, h.decides_at, h.sure, h.said, h.late)));
  -- 1. Contra la regla de los turnos.
  select string_agg(l.m || ' min, ' || l.reloj, '; ') into v from lado l
   where l.sure is distinct from l.a_sure and not (l.sure and l.corregida > now() and l.corregida <= now() + interval '5 minutes');
  r := pg_temp.t(r, 'C2 se comprueba lo mismo que antes, salvo un adelanto de hasta 5 minutos' || coalesce(' (' || left(v, 300) || ')', ''), v is null);
  select string_agg(l.m || ' min, ' || l.reloj, '; ') into v from lado l
   where l.decides_at is distinct from l.a_at and not (l.sure and l.a_sure and l.corregida < now() - interval '24 hours' and l.a_at = now() - interval '24 hours');
  r := pg_temp.t(r, 'C2 la hora que decide un turno es la misma, salvo la comprobada de más de 24 h, que ya no se recorta' || coalesce(' (' || left(v, 300) || ')', ''), v is null);
  r := pg_temp.t(r, 'C2 ... y las dos diferencias sí salen en esta comparación', (select count(*) > 0 from lado where sure and not a_sure) and (select count(*) > 0 from lado where decides_at < a_at));
  -- 2. Contra la de lo que no trae reloj.
  select string_agg(l.m || ' min', '; ') into v from lado l
   where l.reloj = 'sin reloj' and l.piso is null and l.m <= 120
     and (l.at is distinct from least(pg_temp.antes_device_time(l.said), now()) or l.late is distinct from pg_temp.antes_is_offline(l.said));
  r := pg_temp.t(r, 'C2 sin reloj y hasta 2 h: la misma hora y el mismo "sin señal"' || coalesce(' (' || v || ')', ''), v is null);
  select string_agg(l.m || ' min', '; ') into v from lado l
   where l.reloj = 'sin reloj' and l.piso is null and l.m > 120 and (l.late is distinct from true or l.at is distinct from case when l.m <= 2880 then l.said else now() end);
  r := pg_temp.t(r, 'C2 sin reloj y de más de 2 h: la dicha hasta 48 h y la de entrada después, siempre "sin señal"' || coalesce(' (' || v || ')', ''), v is null);
  -- 3. Lo que nunca puede pasar.
  r := pg_temp.t(r, 'C2 ninguna hora queda en el futuro', not exists (select 1 from lado where at > now() or decides_at > now() or h_said > now()));
  r := pg_temp.t(r, 'C2 sin comprobar, un turno se decide siempre con la de entrada', not exists (select 1 from lado where not sure and decides_at <> now()));
  r := pg_temp.t(r, 'C2 comprobada, las dos horas son la misma', not exists (select 1 from lado where sure and at <> decides_at));
  r := pg_temp.t(r, 'C2 sin hora vale ahora', (select bool_and(at = now() and decides_at = now() and h_said = now() and sure and not late) and count(*) = 3 from lado where said is null));
  -- ── C21: "sin señal" en inicio, recibir y entregar ──
  select string_agg(l.m || ' min, ' || l.reloj, '; ') into v from lado l where (l.sure and l.late) is distinct from pg_temp.antes_is_offline(l.a_at);
  r := pg_temp.t(r, 'C21 "sin señal" de un turno sale igual que antes en todas las combinaciones' || coalesce(' (' || left(v, 300) || ')', ''), v is null);
  e := '';
  for x in select * from (values (180, null::jsonb), (180, '{"age_s":10800}'), (30, null), (2, null)) q(m, clock) loop
    c := latido.caso(); delete from public.post_handovers where site_id = c.s; delete from public.shift_events where site_id = c.s; k := gen_random_uuid();
    update public.shifts set starts_at = now() - interval '4 hours' where id = c.sh;
    perform set_config('request.jwt.claims', json_build_object('sub', c.g, 'role', 'authenticated')::text, true);
    set local role authenticated;
    perform public.record_verification(k, c.s, null, 'shift_start', 'password_fallback', null, null, 14.6, -90.5, null, null, now() - make_interval(mins => x.m), null, 10, null, x.clock);
    perform public.record_handover(p_client_id => k, p_post_id => c.po, p_kind => 'reception', p_items => '[]', p_happened_at => now() - make_interval(mins => x.m), p_clock => x.clock);
    reset role;
    e := e || (select s.offline::int from public.shift_verifications s where s.client_id = k) || (select h.offline::int from public.post_handovers h where h.client_id = k) || ' ';
  end loop;
  r := pg_temp.t(r, 'C21 ... y así queda escrito: 3 h sin comprobar no, 3 h comprobadas sí, 30 min sí, 2 min no (' || e || ')', e = '00 11 11 00 ');
  -- ── C23: el reloj 3 horas adelantado y sin comprobar ──
  c := latido.caso(); delete from public.post_handovers where site_id = c.s; delete from public.shift_events where site_id = c.s; k := gen_random_uuid();
  perform set_config('request.jwt.claims', json_build_object('sub', c.g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.record_verification(k, c.s, null, 'shift_start', 'password_fallback', null, null, 14.6, -90.5, null, null, now() + interval '3 hours', null, 10);
  reset role;
  r := pg_temp.t(r, 'C23 llegada con el reloj 3 h adelantado: hora de entrada y una sola marca "Hora por revisar"',
    (select count(*) = 1 and bool_and(happened_at = now()) from public.shift_events where site_id = c.s and event = 'arrival')
    and (select count(*) = 1 from public.shift_events where site_id = c.s and event = 'clock_flag') and private.shift_state(c.sh) ->> 'state' = 'reloj_revisar');
  c := latido.caso(); delete from public.post_handovers where site_id = c.s; delete from public.shift_events where site_id = c.s; k := gen_random_uuid();
  perform set_config('request.jwt.claims', json_build_object('sub', c.g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.record_handover(p_client_id => k, p_post_id => c.po, p_kind => 'reception', p_items => '[]', p_happened_at => now() + interval '3 hours');
  reset role;
  r := pg_temp.t(r, 'C23 ... y lo mismo si llega recibiendo el puesto',
    (select count(*) = 1 and bool_and(happened_at = now()) from public.shift_events where site_id = c.s and event = 'arrival')
    and (select count(*) = 1 from public.shift_events where site_id = c.s and event = 'clock_flag'));

  raise exception E'\nINFORME la hora del toque, igual que antes:%', r;
end $$;
