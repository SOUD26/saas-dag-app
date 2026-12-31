-- Entra quien tiene turno (docs/disenos/entra-quien-tiene-turno.md, casos C1 a C23, C29, C30 y C32 a C40). Usa las puertas de verdad, con los
-- permisos de cada persona, y un reloj de prueba. Esperado: todo "ok". Cada caso va en su propia transacción: en una sola, dos toques seguidos
-- quedarían con la misma hora. Lo que escribe se queda, y por eso corre en su propia copia de la base, como todas.
begin;
\ir dos_conexiones/comun/reloj.sql
\ir dos_conexiones/comun/estancias.sql
create temp table informe (n serial, renglon text);
create function pg_temp.di(p_caso text, p_bien boolean, p_salio text default '') returns void language sql as $$
  insert into informe (renglon) values (p_caso || case when coalesce(p_bien, false) then ': ok' else ' [' || coalesce(p_salio, 'nulo') || ']: FALLA' end) $$;
create function pg_temp.es(p_caso text, p_salio text, p_espera text) returns void language sql as $$ select pg_temp.di(p_caso, p_salio = p_espera, p_salio) $$;
create function pg_temp.turno(p_quien text, p_puesto text, p_de numeric, p_a numeric) returns uuid language sql as $$
  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at)
  select gen_random_uuid(), sp.company_id, sp.site_id, sp.id, est.i(p_quien), est.hora(p_de), est.hora(p_a) from public.site_posts sp where sp.id = est.i(p_puesto) returning id $$;
-- Una recepción o una entrega, con señal o tocada antes [p_toque]. Con [p_dudosa] el teléfono no puede probar esa hora. "entra", o lo que lee.
create function pg_temp.toca(p_quien text, p_puesto text, p_toque numeric default null, p_tipo text default 'reception', p_dudosa boolean default false) returns text language plpgsql as $$
declare v text := est.pide(p_quien, format('select r_id from public.record_handover(gen_random_uuid(), %L, %L, ''[]'', p_happened_at => %L, p_clock => %L)', est.i(p_puesto), p_tipo, est.hora(p_toque),
  case when p_toque is not null then jsonb_build_object('age_s', case when p_dudosa then -1 else round((est.min() - p_toque) * 60) end, 'sent', reloj.now()) end));
begin return case when v like 'ERROR%' then regexp_replace(v, '^ERROR \S+ ', '') else 'entra' end; end $$;
create function pg_temp.inicia(p_quien text) returns text language plpgsql as $$
declare v text := est.pide(p_quien, format('select r_id from public.record_verification(gen_random_uuid(), %L, null, ''shift_start'', ''password_fallback'', null, null, 14.6, -90.5, null, null)', est.i('Casa')));
begin return case when v like 'ERROR%' then regexp_replace(v, '^ERROR \S+ ', '') else 'entra' end; end $$;
create function pg_temp.rota(p_quien text, p_de text, p_a text) returns text language plpgsql as $$
declare v text := est.pide(p_quien, format('select public.rotate_post(gen_random_uuid(), %L, ''[]'', %L, ''[]'')', est.i(p_de), est.i(p_a)));
begin return case when v like 'ERROR%' then regexp_replace(v, '^ERROR \S+ ', '') else 'entra' end; end $$;
create function pg_temp.relojes(p_de int, p_a int) returns void language plpgsql as $$
begin
  for v in p_de..p_a loop
    perform est.va(v); perform private.presence_tick(); perform private.shift_rules_tick(); perform private.relief_tick(); perform private.start_tick();
    perform private.shift_end_tick(); perform private.cover_arrival_tick(); perform private.alert_ladder_tick();
  end loop;
end $$;
-- Las alertas de Casa: título, puesto y de quién es, sin la que inventa est.manda.
create function pg_temp.alertas() returns text language sql stable as $$
  select coalesce(string_agg(split_part(a.title, ' · ', 1) || ' (' || coalesce(sp.name, 'sitio') || ', ' || coalesce(p.full_name, '-') || ')', ', ' order by a.title, p.full_name), 'ninguna')
    from public.alerts a left join public.site_posts sp on sp.id = a.post_id left join public.profiles p on p.id = a.guard_id
   where a.site_id = est.i('Casa') and a.detail is distinct from 'prueba' and a.kind <> 'puesto_sin_turno' and a.case_state <> 'closed' $$;
-- Un turno como lo ve quien manda: estado, llegada y entrega.
create function pg_temp.va_asi(p_turno uuid) returns text language sql stable as $$
  select (private.shift_state(p_turno) ->> 'state') || ', llegó ' || coalesce(to_char((f ->> 'arrived_at')::timestamptz at time zone 'America/Guatemala', 'HH24:MI'), 'no')
      || ', entregó ' || coalesce(to_char((f ->> 'delivered_at')::timestamptz at time zone 'America/Guatemala', 'HH24:MI'), 'no')
      || case when (f ->> 'clock_flag')::boolean and not (f ->> 'clock_reviewed')::boolean then ', hora por revisar' else '' end from (select private.shift_facts(p_turno) as f) x $$;
create function pg_temp.perdio(p_quien text) returns text language sql as $$ select coalesce(est.pide(p_quien, 'select public.guard_duty_ended() ->> ''say'''), 'nada') $$;
create function pg_temp.bitacora(p_como text) returns text language sql stable as $$
  select coalesce(string_agg(l.body, ' ## ' order by l.body), 'nada') from public.site_log l where l.company_id = est.i('empresa') and l.body like p_como $$;
-- Quién está y qué quedó escrito, leído después del toque: una función "stable" en la misma orden vería lo de antes.
create function pg_temp.estan() returns text language plpgsql as $$ begin return est.abiertas(); end $$;
create function pg_temp.hay() returns text language plpgsql as $$ begin return est.hay(); end $$;
commit;
set request.jwt.claims = '{}';  -- entre un caso y otro no hay nadie adentro

-- C1 y C2 (reglas base 3, 4 y 5)
do $$ begin
  perform est.mundo(false);
  perform pg_temp.es('C1 sin turno no recibe', pg_temp.toca('Ana', 'Garita'), 'No tiene turnos asignados en Casa. Por favor llame a su supervisor.');
  perform pg_temp.es('C1 ni inicia turno', pg_temp.inicia('Ana'), 'No tiene turnos asignados en Casa. Por favor llame a su supervisor.');
  perform pg_temp.turno('Ana', 'Garita', 0, 300);
  perform pg_temp.es('C1 con turno sí inicia', pg_temp.inicia('Ana'), 'entra');
  perform pg_temp.di('C1 y su inicio dice de qué turno es', (select count(*) from public.shift_verifications v join public.shifts s on s.id = v.shift_id where v.guard_id = est.i('Ana')) = 1);
  perform pg_temp.es('C1 otro puesto no, y lee el suyo', pg_temp.toca('Ana', 'Portón'), 'Su turno es en Garita, no en Portón. Si debe estar aquí, llame a su supervisor.');
  perform pg_temp.es('C1 su puesto sí', pg_temp.toca('Ana', 'Garita'), 'entra');
  perform pg_temp.di('C1 y su acta dice de qué turno es', (select count(*) from public.post_handovers h join public.shifts s on s.id = h.shift_id where h.actor_id = est.i('Ana')) = 1);
  delete from public.guard_sites where guard_id = est.i('Ana') and site_id = est.i('Norte');
  perform pg_temp.di('C1 una comprobación al azar en un sitio que no es suyo se rechaza', est.pide('Ana', format('select r_id from public.record_verification(gen_random_uuid(), %L, null, ''random_check'',
    ''password_fallback'', null, null, 14.6, -90.5, null, null)', est.i('Norte'))) like 'ERROR 42501 Este sitio no está entre los suyos.%');
end $$;
do $$ begin
  perform est.mundo(); perform pg_temp.toca('Leo', 'Garita'); perform est.va(200);
  update public.shifts set cancelled = true where id = est.i('turno');
  perform pg_temp.es('C2 entrega aunque ya no tenga turno', pg_temp.toca('Leo', 'Garita', null, 'delivery') || ', ' || pg_temp.estan(), 'entra, nadie');
end $$;

-- C3 a C5 (regla base 5)
do $$ begin
  perform est.mundo(false); perform pg_temp.turno('Ana', 'Garita', -300, -180); perform est.va(-99);
  perform pg_temp.es('C3 turno de 7 a 9 y recibe a las 10:21', pg_temp.toca('Ana', 'Garita'), 'Su turno en Garita terminó a las 9:00 AM. Por favor llame a su supervisor.');
  perform est.mundo(false); perform pg_temp.turno('Ana', 'Garita', 1080, 1440);
  perform pg_temp.es('C4 turno de mañana, hoy', pg_temp.toca('Ana', 'Garita'),
    'Su turno en Garita empieza a las 6:00 AM de mañana. Puede recibir desde las 4:00 AM de mañana. Si lo necesitan antes, llame a su supervisor.');
  perform est.mundo(false); perform pg_temp.turno('Ana', 'Garita', 180, 480);
  perform pg_temp.es('C5 vacío, 3 horas antes', pg_temp.toca('Ana', 'Garita'), 'Su turno en Garita empieza a las 3:00 PM. Puede recibir desde la 1:00 PM. Si lo necesitan antes, llame a su supervisor.');
  perform est.va(60);
  perform pg_temp.es('C5 2 horas antes sí', pg_temp.toca('Ana', 'Garita') || ', ' || pg_temp.estan(), 'entra, Ana tiene Garita');
end $$;

-- C6 y C7 (reglas base 1, 27 y 28)
do $$ begin
  perform est.mundo(); perform pg_temp.turno('Juan', 'Garita', 120, 360); perform pg_temp.toca('Leo', 'Garita'); perform est.va(70);
  perform pg_temp.es('C6 relevo 50 minutos antes', pg_temp.toca('Juan', 'Garita') || ' ' || pg_temp.estan(), 'Leo tiene Garita. Usted puede recibir desde la 1:30 PM. Leo tiene Garita');
  perform est.va(95);
  perform pg_temp.es('C6 25 antes sí, y quien estaba sale', pg_temp.toca('Juan', 'Garita') || ', ' || pg_temp.estan(), 'entra, Juan tiene Garita');
end $$;
do $$ begin
  perform est.mundo(); perform est.manda('Eva'); perform est.va(10); perform est.llega('Eva'); perform pg_temp.toca('Eva', 'Garita'); perform est.va(30);
  perform pg_temp.es('C7 Eva cubrió y firmó: el dueño que llega tarde no la saca', pg_temp.toca('Leo', 'Garita') || ' ' || pg_temp.estan(), 'Eva tiene Garita hasta las 2:00 PM. Por favor llame a su supervisor. Eva tiene Garita');
  perform est.mundo(); perform est.manda('Sahir'); perform est.va(10); perform est.llega('Sahir');
  perform pg_temp.es('C7 Sahir cubre sin acta', pg_temp.estan(), 'Sahir cubre Garita');
  perform est.va(30);
  perform pg_temp.es('C7 llega el dueño: recibe y Sahir queda libre', pg_temp.toca('Leo', 'Garita') || ', ' || pg_temp.estan(), 'entra, Leo tiene Garita');
end $$;

-- C8 y C9
do $$ begin
  perform est.mundo(); perform est.manda('Eva'); perform est.va(5); perform est.manda('Juan', true); perform est.va(10);
  perform pg_temp.es('C8 "Ya no vaya" y vacío: recibe', pg_temp.toca('Eva', 'Garita') || ', ' || pg_temp.estan(), 'entra, Eva tiene Garita');
  perform est.mundo(); perform est.manda('Eva'); perform est.va(5); perform est.manda('Juan', true); perform est.va(10); perform pg_temp.toca('Juan', 'Garita');
  perform pg_temp.es('C8 "Ya no vaya" y ocupado: no', pg_temp.toca('Eva', 'Garita') || ' ' || pg_temp.estan(), 'Ya no vaya: Juan ya tiene Garita. Llame a su supervisor para nuevas instrucciones. Juan tiene Garita');
  perform est.mundo(); perform est.manda('Eva'); perform est.va(5); perform est.manda('Juan', true); perform est.va(125);
  perform pg_temp.es('C8 pasada la hora que tenía, tampoco', pg_temp.toca('Eva', 'Garita'), 'Su turno en Garita terminó a las 2:00 PM. Por favor llame a su supervisor.');
  perform est.mundo(); perform est.manda('Eva'); perform est.va(3);
  perform est.ya('Eva', format('select public.cover_cant_arrive(%L, ''otro'', ''se varó el bus'')', est.i('turno'))); perform est.va(12);
  perform pg_temp.es('C9 dijo "No puedo llegar", llega y sigue vacío: recibe', pg_temp.toca('Eva', 'Garita') || ', ' || pg_temp.estan(), 'entra, Eva tiene Garita');
end $$;

-- C10 y C11 (regla base 33): lo que hizo mientras el turno era suyo vale; lo de después, no.
do $$ begin
  perform est.mundo(); perform est.va(20); update public.shifts set guard_id = est.i('Beto') where id = est.i('turno'); perform est.va(40);
  perform pg_temp.es('C10 le dieron su turno a otro: lo de después no vale', pg_temp.toca('Leo', 'Garita', 30), 'No tiene turnos asignados en Casa. Por favor llame a su supervisor.');
  perform pg_temp.es('C10 lo de antes sí', pg_temp.toca('Leo', 'Garita', 10) || ', ' || pg_temp.hay(), 'entra, Leo tiene Garita 12:10');
  perform pg_temp.es('C10 y a Beto no le vale lo que tocó cuando el turno todavía era de Leo', pg_temp.toca('Beto', 'Garita', 5), 'No tiene turnos asignados en Casa. Por favor llame a su supervisor.');
  perform pg_temp.di('C10 y no queda como llegada de Beto', private.shift_facts(est.i('turno')) ->> 'arrived_at' is null);
  perform est.mundo(); perform est.va(20); update public.shifts set cancelled = true where id = est.i('turno'); perform est.va(40);
  perform pg_temp.es('C11 se lo cancelaron: lo de después no vale', pg_temp.toca('Leo', 'Garita', 30), 'No tiene turnos asignados en Casa. Por favor llame a su supervisor.');
  perform pg_temp.es('C11 lo de antes sí', pg_temp.toca('Leo', 'Garita', 10) || ', ' || pg_temp.hay(), 'entra, Leo tiene Garita 12:10');
  perform est.mundo(); perform est.va(20); perform est.ya('Sahir', format('select public.post_move(%L, %L)', est.i('turno'), est.i('Portón'))); perform est.va(40);
  perform pg_temp.es('C11 lo movieron de puesto: en el viejo, lo de después no', pg_temp.toca('Leo', 'Garita', 30), 'Su turno es en Portón, no en Garita. Si debe estar aquí, llame a su supervisor.');
  perform pg_temp.es('C11 en el nuevo sí', pg_temp.toca('Leo', 'Portón', 35) || ', ' || pg_temp.estan(), 'entra, Leo tiene Portón');
end $$;

-- C12 y C13 (regla base 33): vale quien recibió primero, entren como entren.
do $$ begin
  perform est.mundo(); perform est.manda('Eva'); perform est.va(30); perform pg_temp.toca('Eva', 'Garita', 20);
  perform pg_temp.es('C12 entra primero el de más tarde: queda quien recibió primero', pg_temp.toca('Leo', 'Garita', 10) || ', ' || pg_temp.estan(), 'entra, Leo tiene Garita');
  perform pg_temp.es('C34 Eva lee quién lo recibió, a qué hora y qué hacer', pg_temp.perdio('Eva'),
    'Leo recibió Garita a las 12:10 PM, antes que usted. Lo que usted registró quedó guardado. Si su turno no ha terminado, llame a su supervisor para que le diga a qué puesto ir.');
  perform pg_temp.es('C34 y el aviso dice lo mismo', (select string_agg(o.title || '. ' || o.body, ' ## ') from public.push_outbox o where o.user_id = est.i('Eva') and o.kind = 'post_lost'),
    'Ya no tiene el puesto. ' || pg_temp.perdio('Eva'));
  perform est.mundo(); perform est.manda('Eva'); perform est.va(30); perform pg_temp.toca('Leo', 'Garita', 10);
  perform pg_temp.es('C12 en el otro orden, igual', pg_temp.toca('Eva', 'Garita', 20) || ' ' || pg_temp.estan(), 'Leo tiene Garita hasta las 2:00 PM. Por favor llame a su supervisor. Leo tiene Garita');
  perform est.mundo(); perform pg_temp.turno('Juan', 'Garita', 120, 360); perform est.va(100); perform pg_temp.toca('Juan', 'Garita'); perform est.va(110);
  perform pg_temp.es('C13 una recepción vieja no saca al relevo', pg_temp.toca('Leo', 'Garita', 5) || ', ' || pg_temp.hay(), 'entra, Leo tuvo Garita 12:05 a 13:40 displaced | Juan tiene Garita 13:40');
  perform pg_temp.es('C34 y Leo lee que lo relevaron', pg_temp.perdio('Leo'),
    'Juan recibió Garita a la 1:40 PM. Lo que usted registró quedó guardado. Si su turno no ha terminado, llame a su supervisor para que le diga a qué puesto ir.');
  perform pg_temp.es('C34 si detrás entra su entrega, se quita solo', pg_temp.toca('Leo', 'Garita', 99, 'delivery') || ', ' || pg_temp.perdio('Leo'), 'entra, nada');
end $$;

-- C14 a C17 (regla base 33 y P7): un día sin sistema, con la hora comprobada y sin comprobar.
do $$ declare t uuid; begin
  perform est.mundo(); perform pg_temp.turno('Juan', 'Garita', 120, 360); perform est.va(1800);
  perform pg_temp.es('C14 treinta horas después entran las cuatro', concat_ws(' ', pg_temp.toca('Leo', 'Garita', 0), pg_temp.toca('Leo', 'Garita', 120, 'delivery'), pg_temp.toca('Juan', 'Garita', 120),
    pg_temp.toca('Juan', 'Garita', 360, 'delivery')), 'entra entra entra entra');
  perform pg_temp.es('C14 con sus horas', pg_temp.hay(), 'Leo tuvo Garita 12:00 a 14:00 delivered | Juan tuvo Garita 14:00 a 18:00 delivered');
  perform est.mundo(); t := pg_temp.turno('Juan', 'Garita', 120, 360); perform pg_temp.turno('Eva', 'Garita', 1700, 2100); perform est.va(1710); perform pg_temp.toca('Eva', 'Garita'); perform est.va(1800);
  perform pg_temp.es('C15 con los teléfonos reiniciados también entran', concat_ws(' ', pg_temp.toca('Leo', 'Garita', 0, 'reception', true), pg_temp.toca('Leo', 'Garita', 120, 'delivery', true),
    pg_temp.toca('Juan', 'Garita', 120, 'reception', true), pg_temp.toca('Juan', 'Garita', 360, 'delivery', true)), 'entra entra entra entra');
  perform pg_temp.es('C15 y Eva no se mueve', pg_temp.estan(), 'Eva tiene Garita');
  perform pg_temp.di('C15 los dos turnos quedan por revisar', pg_temp.va_asi(est.i('turno')) ~ 'por revisar$' and pg_temp.va_asi(t) ~ 'por revisar$', pg_temp.va_asi(est.i('turno')) || ' y ' || pg_temp.va_asi(t));
  perform pg_temp.es('C29 (regla base 36) y no nace "Relevo sin entrega" contra nadie', (select count(*)::text from public.alerts a where a.company_id = est.i('empresa') and a.kind = 'relevo_sin_entrega'), '0');
  perform est.mundo(); perform est.va(3000);
  perform pg_temp.di('C16 sin comprobar y de hace 50 horas no entra', pg_temp.toca('Leo', 'Garita', 0, 'reception', true) <> 'entra' and pg_temp.estan() = 'nadie', pg_temp.estan());
end $$;
do $$ begin
  perform est.mundo(); perform pg_temp.turno('Juan', 'Garita', 120, 360); perform est.va(120); perform pg_temp.toca('Juan', 'Garita'); perform est.va(300);
  perform pg_temp.es('C17 Leo atrasa el reloj sobre Juan: Juan sigue', pg_temp.toca('Leo', 'Garita', 60, 'reception', true) || ', ' || pg_temp.estan(), 'entra, Juan tiene Garita');
  perform pg_temp.di('C17 y lo de Leo queda por revisar', pg_temp.va_asi(est.i('turno')) ~ 'por revisar$', pg_temp.va_asi(est.i('turno')));
  perform pg_temp.es('C29 sin "Relevo sin entrega" contra Juan', (select count(*)::text from public.alerts a where a.company_id = est.i('empresa') and a.kind = 'relevo_sin_entrega'), '0');
end $$;

-- C18 (reglas base 3 y 16): 7 por 7.
do $$ begin
  perform est.mundo(false); perform pg_temp.turno('Beto', 'Garita', 0, 10080); perform pg_temp.turno('Juan', 'Garita', 10080, 20160);
  perform pg_temp.es('C18 Beto recibe el día 1', pg_temp.toca('Beto', 'Garita'), 'entra'); perform est.va(2880);
  perform pg_temp.es('C18 Juan, el día 3, no', pg_temp.toca('Juan', 'Garita'), 'Beto tiene Garita. Usted puede recibir desde las 11:30 AM del 12/06.'); perform est.va(10055);
  perform pg_temp.es('C18 Juan, el día 8 a las 11:35 AM, sí, y Beto sale', pg_temp.toca('Juan', 'Garita') || ', ' || pg_temp.estan(), 'entra, Juan tiene Garita'); perform est.va(11500);
  perform pg_temp.es('C18 Beto, en sus días libres, no', pg_temp.toca('Beto', 'Garita') || ' ' || pg_temp.estan(), 'Su turno en Garita terminó a las 12:00 PM de ayer. Por favor llame a su supervisor. Juan tiene Garita');
end $$;

-- C19 y C20 (R12): el envío y el turno abren un sitio que no es de los suyos.
do $$ begin
  perform est.mundo(false); delete from public.guard_sites where guard_id = est.i('Eva') and site_id = est.i('Casa'); perform est.manda('Eva'); perform est.va(10);
  perform pg_temp.es('C19 enviada a un sitio que no es suyo, con el inicio estricto apagado: entra', pg_temp.toca('Eva', 'Garita') || ', ' || pg_temp.estan(), 'entra, Eva tiene Garita');
  perform est.mundo(false); delete from public.guard_sites where guard_id = est.i('Ana') and site_id = est.i('Casa'); perform pg_temp.turno('Ana', 'Portón', 0, 300);
  perform private.temp_assign_tick(); perform private.temp_assign_tick();
  perform pg_temp.es('C20 el turno le abre el sitio, una sola vez', (select string_agg(g.active || ' ' || g.temp, ', ') from public.guard_sites g where g.guard_id = est.i('Ana') and g.site_id = est.i('Casa'))
    || ', ' || (select count(*) from public.guard_temp_assignments t where t.guard_id = est.i('Ana')), 'true true, 1');
  perform pg_temp.di('C20 y su app lo muestra', est.pide('Ana', 'select count(*) from jsonb_array_elements(public.guard_context() -> ''sites'') s where s ->> ''name'' = ''Casa''') = '1');
  perform pg_temp.es('C20 recibe', pg_temp.toca('Ana', 'Portón'), 'entra'); perform est.va(430); perform private.temp_assign_tick();
  perform pg_temp.es('C20 pasadas las 2 horas, con el puesto en la mano no se le quita', (select active::text from public.guard_sites g where g.guard_id = est.i('Ana') and g.site_id = est.i('Casa')), 'true');
  perform est.entrega('Ana', 'Portón'); perform private.temp_assign_tick();
  perform pg_temp.es('C20 al entregar, sí', (select active::text from public.guard_sites g where g.guard_id = est.i('Ana') and g.site_id = est.i('Casa')), 'false');
end $$;

-- C21 a C23
do $$ begin
  perform est.mundo(); perform pg_temp.toca('Leo', 'Garita');
  perform pg_temp.es('C21 cambiarse por su cuenta no', pg_temp.rota('Leo', 'Garita', 'Portón') || ' ' || pg_temp.estan(), 'Su turno es en Garita, no en Portón. Si debe estar aquí, llame a su supervisor. Leo tiene Garita'); perform est.va(30);
  perform est.ya('Sahir', format('select public.post_move(%L, %L)', est.i('turno'), est.i('Portón'))); perform est.va(31);
  perform pg_temp.es('C21 si el supervisor lo cambió, sí', pg_temp.rota('Leo', 'Garita', 'Portón') || ', ' || pg_temp.estan(), 'entra, Leo tiene Portón'); perform est.va(33);
  perform pg_temp.es('C21 y no puede volver', pg_temp.rota('Leo', 'Portón', 'Garita') || ' ' || pg_temp.estan(), 'Su turno es en Portón, no en Garita. Si debe estar aquí, llame a su supervisor. Leo tiene Portón');
  perform est.mundo(false);
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at) values (est.i('empresa'), est.i('Casa'), est.i('Garita'), 'reception', est.i('Ana'), reloj.now(), reloj.now());
  perform est.va(60);
  perform pg_temp.es('C22 el que ya lo tenía sin turno al publicar lo conserva', pg_temp.estan() || ', ' || pg_temp.toca('Ana', 'Garita'), 'Ana tiene Garita, entra');
  perform pg_temp.es('C22 y puede entregar', pg_temp.toca('Ana', 'Garita', null, 'delivery') || ', ' || pg_temp.estan(), 'entra, nadie');
end $$;
do $$ begin
  perform est.mundo(); perform pg_temp.toca('Leo', 'Garita');
  perform pg_temp.es('C23 entregar un puesto que nunca tuvo no se puede', pg_temp.toca('Ana', 'Garita', null, 'delivery') || ' ' || pg_temp.estan(),
    'Usted no ha recibido Garita, así que no puede entregarlo. Por favor llame a su supervisor. Leo tiene Garita');
  update public.profiles set company_id = (select c.id from public.companies c where c.id <> est.i('empresa') limit 1) where id = est.i('Beto') and exists (select 1 from public.companies c where c.id <> est.i('empresa'));
  perform pg_temp.di('C23 el de otra empresa, tampoco', pg_temp.toca('Beto', 'Garita', null, 'delivery') <> 'entra' and pg_temp.estan() = 'Leo tiene Garita', pg_temp.estan());
  perform est.mundo(); perform est.manda('Eva'); perform est.llega('Eva'); perform est.va(5);
  perform pg_temp.es('C23 quien cubrió sin firmar sí', pg_temp.toca('Eva', 'Garita', null, 'delivery') || ', ' || pg_temp.estan(), 'entra, nadie');
  perform est.mundo(); perform pg_temp.turno('Juan', 'Garita', 120, 360); perform pg_temp.toca('Leo', 'Garita'); perform est.va(118); perform pg_temp.toca('Juan', 'Garita'); perform est.va(121);
  perform pg_temp.es('C23 quien ya fue relevado también, y el relevo sigue', pg_temp.toca('Leo', 'Garita', null, 'delivery') || ', ' || pg_temp.estan(), 'entra, Juan tiene Garita');
end $$;

-- C30 (regla base 17): nadie calla la alerta de otro pasándose solo a su puesto.
do $$ declare v text; begin
  perform est.mundo(); perform pg_temp.turno('Beto', 'Portón', 0, 300); perform pg_temp.toca('Leo', 'Garita'); perform pg_temp.toca('Beto', 'Portón'); perform est.va(30);
  perform pg_temp.toca('Leo', 'Garita', null, 'delivery'); perform pg_temp.relojes(31, 45); v := pg_temp.alertas();
  perform pg_temp.di('C30 Leo se fue antes y suena por él', v like '%(Garita, Leo)%', v);
  perform pg_temp.es('C30 Beto no se pasa solo', pg_temp.rota('Beto', 'Portón', 'Garita'), 'Su turno es en Portón, no en Garita. Si debe estar aquí, llame a su supervisor.');
  perform pg_temp.es('C30 y la alerta sigue', pg_temp.alertas(), v);
end $$;

-- C32 y C33 (regla base 27): el reloj atrasado con el puesto vacío.
do $$ begin
  perform est.mundo(); perform est.va(300);
  perform pg_temp.es('C32 con la hora comprobada se rechaza', pg_temp.toca('Leo', 'Garita'), 'Su turno en Garita terminó a las 2:00 PM. Por favor llame a su supervisor.');
  perform pg_temp.es('C32 sin turno en 48 horas, también', pg_temp.toca('Ana', 'Garita', 60, 'reception', true), 'No tiene turnos asignados en Casa. Por favor llame a su supervisor.');
  perform pg_temp.es('C32 si no se puede comprobar, entra', pg_temp.toca('Leo', 'Garita', 60, 'reception', true) || ', ' || pg_temp.hay(), 'entra, Leo tiene Garita 17:00');
  perform pg_temp.di('C32 y su turno queda por revisar', pg_temp.va_asi(est.i('turno')) ~ 'por revisar$', pg_temp.va_asi(est.i('turno')));
  perform pg_temp.es('C32 la bitácora lo dice', pg_temp.bitacora('%por revisar%'),
    'Leo recibió Garita con una hora por revisar: su teléfono marcaba la 1:00 PM y no se puede comprobar. El registro entró a las 5:00 PM.');
end $$;
do $$ begin
  perform est.mundo(); perform pg_temp.toca('Leo', 'Garita'); perform est.va(120); perform pg_temp.toca('Leo', 'Garita', null, 'delivery'); perform est.va(300);
  perform pg_temp.es('C33 ya entregó a las 2:00: su teléfono dice la 1:00 y no entra', pg_temp.toca('Leo', 'Garita', 60, 'reception', true) || ' ' || pg_temp.estan(),
    'Su turno en Garita terminó a las 2:00 PM. Por favor llame a su supervisor. nadie');
  perform est.mundo(); perform pg_temp.toca('Leo', 'Garita'); perform est.va(90); perform pg_temp.toca('Leo', 'Garita', null, 'delivery'); perform est.va(300);
  perform pg_temp.es('C33 entregó a la 1:30 y dice la 1:40: entra', pg_temp.toca('Leo', 'Garita', 100, 'reception', true) || ', ' || pg_temp.estan(), 'entra, Leo tiene Garita');
  perform pg_temp.di('C33 queda por revisar aunque su primera llegada fuera buena', pg_temp.va_asi(est.i('turno')) ~ 'llegó 12:00.*por revisar$', pg_temp.va_asi(est.i('turno')));
  perform est.ya('Sahir', format('select public.shift_clock_review(%L, ''accept'')', est.i('turno')));
  perform pg_temp.di('C33 al revisarla se quita y su llegada sigue siendo la primera', pg_temp.va_asi(est.i('turno')) ~ 'llegó 12:00' and pg_temp.va_asi(est.i('turno')) !~ 'revisar', pg_temp.va_asi(est.i('turno')));
end $$;

-- C35 a C40: lo que se recibió antes de esta puerta, sin decir de qué turno era. Se escribe directo: por la puerta ya no se puede.
create function pg_temp.antes(p_quien text, p_puesto text, p_tipo text) returns void language sql as $$
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
  select sp.company_id, sp.site_id, sp.id, p_tipo, est.i(p_quien), reloj.now(), reloj.now() from public.site_posts sp where sp.id = est.i(p_puesto) $$;
do $$ declare t uuid; begin
  perform est.mundo(false); perform pg_temp.antes('Leo', 'Garita', 'reception'); perform est.va(50); perform pg_temp.antes('Leo', 'Garita', 'delivery'); perform est.va(51); t := pg_temp.turno('Leo', 'Garita', 60, 300);
  perform pg_temp.es('C35 un turno cargado después no hereda la llegada vieja', split_part(pg_temp.va_asi(t), ',', 2) || ',' || split_part(pg_temp.va_asi(t), ',', 3), ' llegó no, entregó no');
  perform pg_temp.relojes(52, 100);
  perform pg_temp.di('C35 y si no llega, suena por él', pg_temp.alertas() like '%Leo%', pg_temp.alertas());
end $$;
do $$ declare t uuid; begin
  perform est.mundo(false); perform pg_temp.antes('Leo', 'Portón', 'reception'); perform est.va(19); perform pg_temp.antes('Leo', 'Portón', 'delivery'); perform est.va(20);
  perform est.manda('Leo'); perform pg_temp.di('C36 a quien acaba de salir de Portón se le puede mandar a Garita', true);
  perform est.va(25); perform pg_temp.es('C36 y recibe', pg_temp.toca('Leo', 'Garita') || ', ' || pg_temp.estan(), 'entra, Leo tiene Garita');
  perform est.mundo(false); perform pg_temp.antes('Leo', 'Portón', 'reception'); perform est.va(66); t := pg_temp.turno('Leo', 'Garita', 60, 300);
  perform pg_temp.di('C37 tiene Portón y su turno es de Garita: ese turno lo espera', pg_temp.va_asi(t) like '%llegó no%', pg_temp.va_asi(t));
end $$;
do $$ declare t uuid; begin
  perform est.mundo(false); perform pg_temp.antes('Leo', 'Garita', 'reception'); perform est.va(66); t := pg_temp.turno('Leo', 'Garita', 60, 300);
  perform pg_temp.di('C38 ya tiene Garita y le cargan su turno ahí: cuenta desde que recibió', pg_temp.va_asi(t) like '%llegó 12:00%', pg_temp.va_asi(t));
  perform est.va(200); perform pg_temp.toca('Leo', 'Garita', null, 'delivery');
  perform pg_temp.di('C38 y al entregar termina', pg_temp.va_asi(t) like '%entregó 15:20%', pg_temp.va_asi(t));
  perform est.mundo(); t := pg_temp.turno('Leo', 'Garita', 120, 600); perform pg_temp.toca('Leo', 'Garita'); perform est.va(125);
  perform est.ya('Leo', 'select public.record_verification(gen_random_uuid(), est.i(''Casa''), null, ''shift_start'', ''password_fallback'', null, null, 14.6, -90.5, null, null, reloj.now())');
  perform pg_temp.di('C38 (R16) tiene Garita, empieza su segundo turno ahí y toca iniciar: cuenta en el segundo y no en el primero',
    pg_temp.va_asi(t) like '%llegó 14:05%' and pg_temp.va_asi(est.i('turno')) like '%llegó 12:00%', pg_temp.va_asi(est.i('turno')) || ' y ' || pg_temp.va_asi(t));
  perform est.mundo(false); perform pg_temp.antes('Leo', 'Garita', 'reception'); perform est.va(120); perform pg_temp.antes('Leo', 'Garita', 'delivery'); perform est.va(130); t := pg_temp.turno('Leo', 'Garita', 0, 120);
  perform pg_temp.di('C38 trabajó y le cargan el turno cuando ya terminó: también', pg_temp.va_asi(t) like '%llegó 12:00, entregó 14:00%', pg_temp.va_asi(t));
  perform est.mundo(); perform est.manda('Eva'); perform est.llega('Eva'); perform pg_temp.toca('Eva', 'Garita'); perform est.va(40); perform pg_temp.toca('Eva', 'Garita', null, 'delivery');
  update public.shifts set cancelled = true where id = est.i('turno'); perform est.va(50); t := pg_temp.turno('Eva', 'Garita', 60, 300);
  perform pg_temp.di('C39 cubrió, entregó y le cargan uno propio: ese la espera', pg_temp.va_asi(t) like '%llegó no, entregó no%', pg_temp.va_asi(t));
  perform est.mundo(false); perform pg_temp.antes('Leo', 'Garita', 'reception'); perform est.va(120); perform pg_temp.antes('Leo', 'Garita', 'delivery'); perform est.va(130);
  set local session_replication_role = replica;
  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at, cancelled) values (gen_random_uuid(), est.i('empresa'), est.i('Casa'), null, est.i('Leo'), est.hora(0), est.hora(120), true) returning id into t;
  set local session_replication_role = origin;
  perform pg_temp.di('C40 un turno viejo sin puesto, cancelado, muestra lo mismo que antes', pg_temp.va_asi(t) like '%llegó 12:00, entregó 14:00%', pg_temp.va_asi(t));
end $$;

-- correr_todo.sh solo da por buena una prueba que dice INFORME.
\pset format unaligned
\pset tuples_only on
select 'INFORME:' || E'\n' || string_agg(renglon, E'\n' order by n) from informe;
