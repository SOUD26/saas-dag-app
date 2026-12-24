-- Un puesto vacío que pide guarda siempre tiene una roja abierta, o una persona la cerró hace menos del plazo (contrato de turnos, R19).
-- Recorre combinaciones de lo que puede pasar en un puesto (salir, volver, apagar el teléfono, vencer el turno, cubrir, entregar,
-- cerrar a mano, y todo el cruce con "Voy a cubrir": mandan a alguien y llega, no llega a su hora, avisa "No puedo llegar" o le
-- cancelan la ida; el puesto cierra por hoy mientras va, y vuelve a pedir guarda después) con el reloj avanzando de 3 en 3 minutos y todos los relojes del servidor, y exige siempre lo mismo.
-- Cada combinación es un sitio. Lo que "debería" pasar se calcula aquí con lo que cada persona hizo, sin preguntarle al servidor.
-- Para que el tiempo avance dentro de una sola transacción, now() se cambia por un reloj de prueba en todas las funciones y se deshace
-- al final (INFORME). Corre las combinaciones escritas abajo; para sumar otras al azar: psql -v casos=200 (unos 5 s cada una). Esperado: todo "ok".
\if :{?casos}
\else
  \set casos 0
\endif
select set_config('prueba.casos', :'casos', false) \g /dev/null

create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.mk(p_role text, p_co uuid, p_name text) returns uuid language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email, username)
  values (u, p_co, p_role::public.app_role, p_name, case when p_role = 'guard' then null else u || '@prueba.invalid' end,
          case when p_role = 'guard' then 'v' || left(replace(u::text, '-', ''), 12) end);
  if p_role <> 'guard' then
    insert into auth.sessions (id, user_id) values (u, u);
    insert into public.device_tokens (user_id, company_id, token, session_id) values (u, p_co, 'ficha-' || u, u);
  end if;
  return u;
end $f$;
create function pg_temp.como(u uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated', 'session_id', u)::text, true);
  execute 'set local role authenticated';
end $f$;

-- Un sitio por combinación, con lo que cada persona está haciendo de verdad.
create table pg_temp.caso (
  n int primary key, pasos text, turno text,          -- turno: 'suelto' (sin cargar) o 'relevo' (cargado, y con otro guarda que debía llegar)
  s uuid, p uuid, p2 uuid, sup uuid, a uuid, b uuid, c uuid, turno_a uuid, turno_c uuid,
  fin timestamptz,                                     -- a qué hora termina el turno de A
  solo_desde timestamptz,                              -- desde cuándo no lo tiene ni lo cubre nadie
  cierre timestamptz, vacio_al_cerrar boolean,         -- la última vez que una persona cerró la alerta
  plazo interval,                                      -- cuánto vale ese cierre en este sitio (30 min de fábrica; en uno de cada tres, 6)
  va_turno uuid, va_activo boolean not null default false,  -- Beto va en camino a cubrir y todavía no llega
  va_hasta timestamptz,                                -- hasta cuándo va a tiempo; si dejó de ir, desde cuándo
  cerrado boolean not null default false,              -- el puesto ya no pide guarda por su horario
  cerro timestamptz, abre timestamptz, tf time, tt time,
  tomada uuid, tomada_hasta timestamptz,               -- la roja que alguien atendió ("Entendido", "Voy en camino") y hasta cuándo vale
  mal text);
-- Quién responde por el puesto: 'a' lo recibió, 'b' lo recibió, 'enviado' (b, mandado a cubrir) y 'sup' (supervisor que cubre).
create table pg_temp.persona (
  n int, que text, adentro boolean not null default true, telefono boolean not null default true,
  cambio timestamptz not null, callo timestamptz, primary key (n, que));

create function pg_temp.latido(x pg_temp.caso, q pg_temp.persona) returns void language plpgsql as $f$
declare v_lat float8 := case when q.adentro then 14.6 else 14.61 end;
begin
  if not q.telefono then return; end if;
  if q.que = 'sup' then
    perform private.cover_beat_store(x.sup, private.reloj_prueba(), v_lat, -90.5, 10, false, true);
  else
    perform private.guard_beat_store(case when q.que = 'a' then x.a else x.b end, gen_random_uuid(), private.reloj_prueba(), v_lat, -90.5, 10, 80, false,
      '{"location":"ok","gps_on":true,"notifications":true,"battery_ok":true}'::jsonb, false, null, null, null, null, null, null);
  end if;
end $f$;
-- Desde cuándo se sabe que esa persona no está (null = está, o no hay cómo saberlo todavía).
create function pg_temp.ausente(x pg_temp.caso, q pg_temp.persona) returns timestamptz language sql as $f$
  select case
    when q.que in ('sup', 'enviado') then
      case when not q.adentro then q.cambio + interval '5 minutes' when not q.telefono then q.callo + interval '35 minutes' end
    -- Quien tiene el puesto: afuera 10 min confirmados por su teléfono, o con el turno vencido y ya no está.
    else least(case when not q.adentro and coalesce(q.callo, 'infinity') >= q.cambio + interval '10 minutes' then q.cambio + interval '10 minutes' end,
               case when q.que = 'a' and (not q.adentro or not q.telefono)
                    then greatest(x.fin, least(case when not q.adentro then q.cambio end, q.callo) + interval '5 minutes') + interval '5 minutes' end) end $f$;

create function pg_temp.accion(p_n int, k text) returns void language plpgsql as $f$
declare x pg_temp.caso; q pg_temp.persona; t timestamptz := private.reloj_prueba(); v uuid; j jsonb;
begin
  select * into x from pg_temp.caso where n = p_n;
  select * into q from pg_temp.persona where n = p_n and que = case when k in ('N', 'n') then 'sup' when k in ('g', 'h') then 'enviado' else 'a' end;
  perform set_config('request.jwt.claims', '{}', true);
  if k = 'S' and q.n is not null and q.adentro then                       -- A sale del sitio
    update pg_temp.persona set adentro = false, cambio = t where n = p_n and que = 'a';
  elsif k = 'V' and q.n is not null then                                   -- A vuelve, con el teléfono encendido
    update pg_temp.persona set cambio = case when adentro and telefono then cambio else t end, adentro = true, telefono = true, callo = null where n = p_n and que = 'a';
  elsif k = 'T' and q.n is not null and q.telefono then                    -- a A se le apaga el teléfono
    update pg_temp.persona set telefono = false, callo = t where n = p_n and que = 'a';
  elsif k = 'F' and x.turno_a is not null and x.fin > t then             -- vence el turno de A y empieza el del relevo
    update public.shifts set ends_at = t where id = x.turno_a;
    update public.shifts set starts_at = t where id = x.turno_c;
    update pg_temp.caso set fin = t where n = p_n;
  elsif k in ('N', 'g') and q.n is not null and q.adentro then             -- quien cubre sale
    update pg_temp.persona set adentro = false, cambio = t where n = p_n and que = q.que;
  elsif k in ('n', 'h') and q.n is not null and not q.adentro then         -- quien cubre vuelve
    update pg_temp.persona set adentro = true, cambio = t where n = p_n and que = q.que;
  elsif k = 'E' and q.n is not null then                                   -- A entrega
    perform pg_temp.como(x.a);
    perform public.record_handover(gen_random_uuid(), x.p, 'delivery', '[]'::jsonb);
    execute 'reset role';
    delete from pg_temp.persona where n = p_n and que = 'a';
  elsif k = 'P' and q.n is not null then                                   -- A recibe otro puesto sin entregar este
    perform pg_temp.como(x.a);
    perform public.record_handover(gen_random_uuid(), x.p2, 'reception', '[]'::jsonb);
    execute 'reset role';
    delete from pg_temp.persona where n = p_n and que = 'a';
  elsif k = 'R' then                                                       -- B recibe el puesto
    perform pg_temp.como(x.b);
    perform public.record_handover(gen_random_uuid(), x.p, 'reception', '[]'::jsonb);
    execute 'reset role';
    delete from pg_temp.persona where n = p_n;
    insert into pg_temp.persona (n, que, cambio) values (p_n, 'b', t);
    update pg_temp.caso set va_activo = false, va_hasta = null where n = p_n;
  elsif k = 'M' then                                                       -- el supervisor manda a Beto, que sale para allá
    if x.va_activo or exists (select 1 from pg_temp.persona z where z.n = p_n and z.que in ('b', 'sup', 'enviado')) then return; end if;
    perform pg_temp.como(x.sup);
    v := public.site_cover_open(p_site => x.s, p_covered_by => x.b, p_until => t + interval '6 hours', p_note => 'Va Beto', p_post => x.p,
                                p_eta => t + interval '40 minutes');
    execute 'reset role';
    update pg_temp.caso set va_turno = v, va_activo = true, va_hasta = t + interval '40 minutes' where n = p_n;
  elsif k = 'L' and x.va_activo then                                       -- Beto llega
    perform pg_temp.como(x.b);
    j := public.shift_cover_arrive(x.va_turno, 14.6, -90.5);
    execute 'reset role';
    if not (j ->> 'ok')::boolean then raise exception 'llegada: %', j; end if;
    insert into pg_temp.persona (n, que, cambio) values (p_n, 'enviado', t);
    update pg_temp.caso set va_activo = false, va_hasta = null where n = p_n;
  elsif k = 'Q' and x.va_activo then                                       -- Beto avisa "No puedo llegar"
    perform pg_temp.como(x.b);
    perform public.cover_cant_arrive(x.va_turno, 'averia');
    execute 'reset role';
    update pg_temp.caso set va_activo = false, va_hasta = t where n = p_n;
  elsif k = 'K' and x.va_activo then                                       -- le cancelan la ida
    update public.shifts set cancelled = true where id = x.va_turno;
    update pg_temp.caso set va_activo = false, va_hasta = t where n = p_n;
  elsif k = 'Z' and not x.cerrado then                                     -- el puesto cierra por hoy (su horario ya no pide guarda)
    update public.site_posts set cover_from = ((t + interval '5 hours') at time zone private.photo_tz())::time,
                                 cover_to = ((t + interval '6 hours') at time zone private.photo_tz())::time where id = x.p;
    update pg_temp.caso set cerrado = true, cerro = t where n = p_n;
  elsif k = 'A' and x.cerrado then                                         -- el puesto vuelve a pedir guarda (el día siguiente)
    update public.site_posts set cover_from = x.tf, cover_to = x.tt where id = x.p;
    update pg_temp.caso set cerrado = false, abre = t where n = p_n;
  elsif k in ('C', 'G') then                                               -- el supervisor llega a cubrir, o llega el guarda que mandó
    if x.va_activo or exists (select 1 from pg_temp.persona z where z.n = p_n and z.que in ('b', 'sup', 'enviado')) then return; end if;
    perform pg_temp.como(x.sup);
    v := public.site_cover_open(p_site => x.s, p_covered_by => case when k = 'G' then x.b end, p_until => t + interval '6 hours', p_note => 'Cubrir', p_post => x.p);
    if k = 'G' then perform pg_temp.como(x.b); end if;
    j := public.shift_cover_arrive(v, 14.6, -90.5);
    execute 'reset role';
    if not (j ->> 'ok')::boolean then raise exception 'llegada: %', j; end if;
    insert into pg_temp.persona (n, que, cambio) values (p_n, case when k = 'G' then 'enviado' else 'sup' end, t);
  elsif k in ('D', 'W') then                                               -- el supervisor atiende la roja: "Entendido" o "Voy en camino"
    select a.id into v from public.alerts a
     where a.post_id = x.p and private.relief_case_open(a) and a.severity = 'red' and a.title = 'Puesto sin guarda' and a.attend_state is null
     order by a.created_at limit 1;
    if v is null then return; end if;
    perform pg_temp.como(x.sup);
    perform public.alert_respond(v, case k when 'D' then 'ack' else 'on_way' end, null, case when k = 'W' then t + interval '20 minutes' end);
    execute 'reset role';
    update pg_temp.caso c set tomada = v, tomada_hasta = (select a.attend_eta from public.alerts a where a.id = v and a.severity = 'yellow') where c.n = p_n;
  elsif k = 'X' then                                                       -- una persona cierra todo lo abierto del sitio
    update pg_temp.caso set tomada = null, tomada_hasta = null where n = p_n;
    if exists (select 1 from public.alerts a where a.post_id = x.p and private.relief_case_open(a) and a.cover_state is distinct from 'cubierto'
                  and (a.title = 'Puesto sin guarda' or a.title like 'El puesto sigue sin guarda%')) then
      update pg_temp.caso set cierre = t, vacio_al_cerrar = true where n = p_n;
    end if;
    for v in select a.id from public.alerts a where a.site_id = x.s and a.case_state <> 'closed' loop
      perform pg_temp.como(x.sup);
      perform public.case_close(v, 'justified', null, 'Ya lo vi');
      execute 'reset role';
    end loop;
  end if;
end $f$;

-- Lo que se exige a esta hora. Devuelve qué se rompió, o null.
create function pg_temp.revisa(x pg_temp.caso) returns text language plpgsql as $f$
declare
  t timestamptz := private.reloj_prueba();
  v_vacio timestamptz;      -- desde cuándo le toca la roja
  v_lleno boolean;          -- alguien está ahí, con el teléfono encendido, desde hace un rato
  v_rojas int; v_casos int; v_reloj int; v_repite int;
  v_va boolean := x.va_activo and t < x.va_hasta;   -- alguien va en camino y a tiempo
begin
  select case when count(*) = 0 then x.solo_desde + interval '5 minutes' when bool_or(pg_temp.ausente(x, q) is null) then null
              else max(pg_temp.ausente(x, q)) end,
         coalesce(bool_or(q.adentro and q.telefono and q.cambio <= t - interval '15 minutes'), false)
    into v_vacio, v_lleno from pg_temp.persona q where q.n = x.n;
  select count(*) filter (where a.severity = 'red'), count(*), count(*) filter (where a.source = 'relief') into v_rojas, v_casos, v_reloj
    from public.alerts a
   where a.post_id = x.p and private.relief_case_open(a) and a.cover_state is distinct from 'cubierto'
     and (a.title = 'Puesto sin guarda' or a.title like 'El puesto sigue sin guarda%');
  -- El cruce con "Voy a cubrir" (R17). Con alguien en camino y a tiempo no suena otra roja, aunque una persona cierre el caso.
  if v_va and x.va_hasta - interval '37 minutes' <= t and v_rojas > 0 then return 'roja con alguien en camino y a tiempo'; end if;
  -- La roja que alguien atendió (F10): mientras su plazo no venza, sigue amarilla con quien la tomó. La devuelve a rojo solo su
  -- dueña (private.attend_tick) al vencer.
  if x.tomada_hasta > t and exists (select 1 from public.alerts a where a.id = x.tomada and private.relief_case_open(a) and a.severity = 'red'
                                       and a.attend_state in ('tomada', 'en_camino', 'en_sitio')) then
    return 'la roja atendida volvió a rojo antes de su plazo';
  end if;
  if x.tomada_hasta <= t - interval '4 minutes' and exists (select 1 from public.alerts a where a.id = x.tomada and private.relief_case_open(a)
                                       and a.severity <> 'red' and a.attend_state in ('tomada', 'en_camino', 'en_sitio')
                                       and a.cover_state is distinct from 'cubierto') then  -- ya lo cubren: solo falta decidir
    return 'venció el plazo de quien la atendió y no volvió a rojo';
  end if;
  -- Con el puesto cerrado por su horario y sin turno cargado a esa hora, no nace ninguna roja.
  if x.cerrado and exists (select 1 from public.alerts a where a.post_id = x.p and a.title = 'Puesto sin guarda' and a.created_at >= x.cerro + interval '6 minutes'
                              and not exists (select 1 from public.shifts sh where sh.site_id = x.s and not sh.cancelled
                                                 and sh.starts_at <= a.created_at - interval '6 minutes' and sh.ends_at > a.created_at)) then
    return 'nació una roja con el puesto cerrado';
  end if;
  -- Vacío y pidiendo guarda: roja. No se exige mientras alguien va a tiempo, ni con el puesto cerrado, ni en los primeros minutos
  -- después de que dejó de ir o de que el puesto volvió a abrir.
  if v_vacio <= t - interval '10 minutes' and v_rojas = 0 and not x.cerrado and coalesce(x.abre, '-infinity') <= t - interval '10 minutes'
     and not v_va and coalesce(x.va_hasta, '-infinity') <= t - interval '10 minutes'
     and coalesce(x.tomada_hasta, '-infinity') <= t - interval '10 minutes'
     and not coalesce(x.cierre > t - x.plazo - interval '7 minutes', false) then return 'vacío desde las ' || to_char(v_vacio, 'HH24:MI') || ' y sin roja'; end if;
  if v_lleno and v_rojas > 0 then return 'con alguien en el puesto y la roja abierta'; end if;
  if v_casos > 1 then return v_casos || ' casos abiertos a la vez'; end if;
  -- La cerró una persona con el puesto vacío y nadie ha vuelto: vale el plazo. (Que el relevo cargado cumpla 30 min sin llegar es otro
  -- hecho, con su propia roja: 'late_start'.)
  if v_reloj > 0 and v_vacio <= x.cierre and x.cierre > t - x.plazo then return 'volvió antes del plazo de cerrarla'; end if;
  select max(z.c) into v_repite from (select count(*) as c from public.alert_messages m join public.alerts a on a.id = m.alert_id
                                        where a.site_id = x.s and m.author_name = 'Sistema' group by m.alert_id, m.body) z;
  if v_repite > 4 then return 'un mensaje repetido ' || v_repite || ' veces'; end if;
  return null;
end $f$;

do $$
declare
  co uuid; co2 uuid; adm uuid; x pg_temp.caso; q pg_temp.persona; f record; k text; r text := ''; t timestamptz; m int; v text; i int; v_n int := 0;
  letras constant text := 'SVTFCNnGghEPRXMLQKZADW';
  fijos constant text[] := array[
    'FSVS', 'SVSV', 'FSVSXV', 'FSXVS', 'FTVT', 'STFV', 'SXVS', 'SXFX',            -- se va y vuelve, con el turno vencido o no
    'EGR', 'EGghg', 'EGX', 'SGRV', 'FSGV',                                          -- llega el guarda que mandaron
    'ECNnN', 'ECNXnN', 'ECNX', 'SCVN', 'ECNR', 'FSCNV',                             -- cubre el supervisor, sale y vuelve
    'PX', 'PC', 'PR', 'FEX', 'EXX', 'EXCN', 'SEX', 'TFX', 'TFVS',                  -- otro puesto, entregas y cierres a mano
    'EML', 'EMX', 'EMLg', 'EMQ', 'EMQX', 'EMK', 'EM', 'EMR', 'EMXL',               -- mandan a Beto: llega, no llega, avisa, le cancelan, cierran el caso
    'EMZQA', 'EMZKA', 'EMZQXA', 'EMZA', 'EMZL', 'EMZQX', 'SMZQA', 'EZA', 'EMQZA',   -- el puesto cierra mientras va, y vuelve a pedir guarda
    'ED', 'EW', 'SD', 'SW', 'EDR', 'EWX', 'EDZA', 'EMQD', 'EMQW', 'EDM', 'FSDV', 'EWC',  -- atienden la roja: Entendido o Voy en camino
    -- F11: la atienden, se vence su plazo ('.' = 18 min sin que nadie haga nada), mandan a Beto, el puesto cierra, Beto deja de ir y abre otra vez
    'ED.MZKA', 'ED.MZQA', 'EW.MZKA', 'EW.MZQA', 'ED.MQZA', 'EW..MKZA', 'SD.MZQA', 'ED..MZA', 'EW.MZQXA', 'ED.MZL'];
begin
  -- El reloj de la prueba.
  perform set_config('prueba.reloj', (date_trunc('day', now()) + interval '15 hours')::text, true);
  create function private.reloj_prueba() returns timestamptz language sql stable set search_path to '' as 'select current_setting(''prueba.reloj'')::timestamptz';
  grant execute on function private.reloj_prueba() to public;
  for f in select pg_get_functiondef(p.oid) as def from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname in ('public', 'private') and p.prokind = 'f' and p.proname <> 'reloj_prueba' and p.prosrc ~ '\m(now|clock_timestamp)\(\)' loop
    execute regexp_replace(f.def, '(pg_catalog\.)?\m(now|clock_timestamp)\(\)', 'private.reloj_prueba()', 'g');
  end loop;
  for f in select d.adrelid::regclass as tabla, a.attname, pg_get_expr(d.adbin, d.adrelid) as def
             from pg_attrdef d join pg_attribute a on a.attrelid = d.adrelid and a.attnum = d.adnum join pg_class c on c.oid = d.adrelid
            where c.relnamespace in ('public'::regnamespace, 'private'::regnamespace) and pg_get_expr(d.adbin, d.adrelid) ~ '\mnow\(\)' loop
    execute format('alter table %s alter column %I set default %s', f.tabla, f.attname, replace(f.def, 'now()', 'private.reloj_prueba()'));
  end loop;
  t := private.reloj_prueba();

  -- Dos empresas: con el cierre de turno estricto y sin él.
  co := gen_random_uuid(); co2 := gen_random_uuid();
  insert into public.companies (id, name) values (co, 'Empresa Combinaciones'), (co2, 'Empresa Combinaciones estricta');
  insert into public.company_shift_rules (company_id, strict_start, strict_end) values (co, false, false), (co2, false, true)
    on conflict (company_id) do update set strict_start = excluded.strict_start, strict_end = excluded.strict_end;
  adm := pg_temp.mk('company_admin', co, 'Admin C'); adm := pg_temp.mk('company_admin', co2, 'Admin C2');

  perform setseed(0.216);
  for i in 1..greatest(array_length(fijos, 1), current_setting('prueba.casos')::int) loop
    x := null; x.n := i;
    x.pasos := fijos[i];
    if x.pasos is null then
      select string_agg(substr(letras, 1 + floor(random() * length(letras))::int, 1), '') into x.pasos from generate_series(1, 5);
    end if;
    x.turno := case when i % 2 = 1 then 'suelto' else 'relevo' end;
    declare e uuid := case when i % 4 < 2 then co2 else co end;
    begin
      x.s := gen_random_uuid(); x.p := gen_random_uuid(); x.p2 := gen_random_uuid();
      x.sup := pg_temp.mk('supervisor', e, 'Supervisor ' || i); x.a := pg_temp.mk('guard', e, 'Ana ' || i);
      x.b := pg_temp.mk('guard', e, 'Beto ' || i); x.c := pg_temp.mk('guard', e, 'Caro ' || i);
      insert into public.sites (id, company_id, name, lat, lng, radius_m) values (x.s, e, 'Sitio ' || i, 14.6, -90.5, 100);
      insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (x.sup, x.s, e);
      insert into public.guard_sites (guard_id, site_id, company_id) select g, x.s, e from unnest(array[x.a, x.b, x.c]) g;
      insert into public.site_posts (id, company_id, site_id, name, shift_hours) values (x.p, e, x.s, 'Garita', 8), (x.p2, e, x.s, 'Portón', 8);
      select sp.cover_from, sp.cover_to into x.tf, x.tt from public.site_posts sp where sp.id = x.p;
      x.va_activo := false; x.cerrado := false;
      -- En uno de cada tres sitios la administración bajó a 6 min el plazo de una alerta cerrada (lo demás, de fábrica).
      x.plazo := case when i % 3 = 0 then interval '6 minutes' else interval '30 minutes' end;
      if i % 3 = 0 then
        insert into public.site_presence_timing (site_id, company_id, kind, orange_s, red_s) values (x.s, e, 'reopen', 360, 360);
      end if;
      update public.site_posts set guards_required = 0 where id = x.p2;
      -- Suelto: recibió hace 7 h un puesto de 8. Cargado: su turno termina en 3 h, o cuando la combinación diga.
      if x.turno = 'relevo' then
        x.turno_a := gen_random_uuid(); x.turno_c := gen_random_uuid();
        x.fin := t + interval '3 hours';
        insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at)
        values (x.turno_a, e, x.s, x.p, x.a, t - interval '5 hours', x.fin), (x.turno_c, e, x.s, x.p, x.c, x.fin, x.fin + interval '8 hours');
      else
        x.fin := t + interval '1 hour';
      end if;
      insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
      values (e, x.s, x.p, 'reception', x.a, x.fin - interval '8 hours', x.fin - interval '8 hours');
    end;
    insert into pg_temp.caso select x.*;
    insert into pg_temp.persona (n, que, cambio) values (i, 'a', t - interval '7 hours') returning * into q;
    perform pg_temp.latido(x, q);
  end loop;

  -- Una acción cada 18 min; al final, 48 min más sin que nadie haga nada.
  for m in 0 .. (select max(length(pasos)) from pg_temp.caso) * 6 + 16 loop
    t := t + interval '3 minutes';
    perform set_config('prueba.reloj', t::text, true);
    for x in select * from pg_temp.caso order by n loop
      k := case when m % 6 = 0 then nullif(substr(x.pasos, m / 6 + 1, 1), '') end;
      if k is not null then
        begin
          perform pg_temp.accion(x.n, k);
        exception when sqlstate '22023' or sqlstate '42501' or sqlstate 'P0001' then
          execute 'reset role';  -- el servidor no lo permite ahora (p. ej. cubrir sin alerta): no pasó nada
        end;
      end if;
      -- Quien cubría y no volvió en 30 min ya no cubre: si aparece después, tiene que marcar otra vez que va.
      delete from pg_temp.persona z where z.n = x.n and z.que = 'sup' and not z.adentro and z.cambio <= t - interval '30 minutes';
      update pg_temp.caso c set solo_desde = case when exists (select 1 from pg_temp.persona z where z.n = c.n) then null else coalesce(c.solo_desde, t) end where c.n = x.n;
      for q in select * from pg_temp.persona z where z.n = x.n loop perform pg_temp.latido(x, q); end loop;
    end loop;
    perform private.presence_tick(); perform private.shift_rules_tick(); perform private.relief_tick(); perform private.start_tick();
    perform private.cover_arrival_tick(); perform private.case_escalate_tick(); perform private.attend_tick(); perform private.alarm_repeat_tick();
    for x in select * from pg_temp.caso where mal is null order by n loop
      v := pg_temp.revisa(x);
      if v is not null then update pg_temp.caso set mal = to_char(t, 'HH24:MI') || ' (paso ' || (m / 6 + 1) || '): ' || v where n = x.n; end if;
      v_n := v_n + 1;
    end loop;
  end loop;

  for x in select * from pg_temp.caso order by n loop
    r := pg_temp.t(r, x.n || ' ' || x.pasos || ' ' || x.turno || case when x.n % 4 < 2 then ' estricto' else '' end || coalesce(' — ' || x.mal, ''), x.mal is null);
  end loop;
  r := pg_temp.t(r, 'se comprobó en cada vuelta (' || v_n || ')', v_n > 1000);
  raise exception E'\nINFORME:%', r;
end $$;
