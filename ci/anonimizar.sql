-- SOLO STAGING. Se corre en un Postgres TEMPORAL dentro del runner (nunca en la real ni en el staging).
-- Recibe la copia de la real ya restaurada, la deja sin datos personales y falla si queda algo sin clasificar.
-- Variable psql: -v pw=<clave de staging>
\set ON_ERROR_STOP on
\set VERBOSITY terse
set session_replication_role = replica;   -- sin triggers: no se escribe auditoría ni se tocan fechas

-- Antes de este archivo, quien lo llama debe haber creado anon.reglas y cargado ci/anonimizar-reglas.tsv (ver staging-datos.yml).

-- ============ funciones (todas deterministas: el mismo valor real da siempre el mismo falso) ============
-- Sal al azar en cada corrida (vive solo en la base temporal): nadie puede adivinar un dato real probando nombres.
create table anon.sal(s text); insert into anon.sal values (md5(random()::text||clock_timestamp()::text||random()::text));
create function anon.s() returns text language sql stable as $$ select s from anon.sal $$;
create function anon.h(v text) returns bigint language sql stable as $$ select hashtextextended(anon.s()||coalesce(v,''),0) & 2147483647 $$;
create function anon.name(v text) returns text language sql stable as $$
  select (array['Ana','Luis','María','José','Carla','Pedro','Sofía','Diego','Lucía','Mario','Elena','Raúl','Marta','Andrés','Rosa','Hugo','Irene','Pablo','Julia','Óscar'])[1+(anon.h(v)%20)::int]
   ||' '|| (array['Pérez','López','García','Morales','Ramírez','Castillo','Mejía','Rivera','Cruz','Ortiz','Soto','Vargas','Reyes','Solís','Méndez'])[1+((anon.h(v)/20)%15)::int] $$;
create function anon.username(v text) returns text language sql stable as $$ select 'usuario'||substr(md5(anon.s()||coalesce(v,'')),1,8) $$;
create function anon.org(v text) returns text language sql stable as $$ select 'Nombre '||substr(md5(anon.s()||coalesce(v,'')),1,6) $$;
create function anon.digits(v text) returns text language sql stable as $$
  select coalesce(string_agg(case when t.ch ~ '[0-9]' then (get_byte(decode(md5(anon.s()||v||t.i::text),'hex'),0)%10)::text else t.ch end,'' order by t.i),'')
  from regexp_split_to_table(v,'') with ordinality as t(ch,i) $$;
create function anon.phone(v text) returns text language sql stable as $$ select anon.digits(v) $$;
create function anon.last4(v text) returns text language sql stable as $$ select anon.digits(v) $$;
create function anon.plate(v text) returns text language sql stable as $$
  select coalesce(string_agg(case when t.ch ~ '[0-9]' then (get_byte(decode(md5(anon.s()||v||t.i::text),'hex'),0)%10)::text
                                  when t.ch ~ '[A-Za-z]' then chr(65+get_byte(decode(md5(anon.s()||v||t.i::text),'hex'),0)%26) else t.ch end,'' order by t.i),'')
  from regexp_split_to_table(v,'') with ordinality as t(ch,i) $$;
create function anon.addr(v text) returns text language sql stable as $$ select 'Calle Falsa '||(1+anon.h(v)%99)||', Zona '||(1+(anon.h(v)/99)%20) $$;
create function anon.text(v text) returns text language sql stable as $$ select left(repeat('texto de prueba ', length(v)/16+1), length(v)) $$;
create function anon.code(v text) returns text language sql stable as $$ select upper(left(md5(anon.s()||v)||md5(anon.s()||v||'x'), length(v))) $$;
create function anon.secret(v text) returns text language sql stable as $$ select 'staging-'||md5(anon.s()||v) $$;
create function anon.ip(v text) returns text language sql stable as $$ select '203.0.113.'||(1+anon.h(v)%250) $$;
create function anon.path(v text) returns text language sql stable as $$
  select regexp_replace(v, '[^/]*$', '') || md5(anon.s()||v) || coalesce((regexp_match(v, '(\.[A-Za-z0-9]{1,5})$'))[1], '') $$;
create function anon.json(j jsonb) returns jsonb language plpgsql stable as $$
declare r jsonb; k text; e jsonb;
begin
  case jsonb_typeof(j)
    when 'object' then r := '{}'; for k, e in select * from jsonb_each(j) loop r := r || jsonb_build_object(k, anon.json(e)); end loop; return r;
    when 'array'  then select coalesce(jsonb_agg(anon.json(x)), '[]') into r from jsonb_array_elements(j) x; return r;
    when 'string' then
      if (j #>> '{}') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then return j; end if;
      return to_jsonb(anon.text(j #>> '{}'));
    else return j;
  end case;
end $$;

-- Correos: uno legible por rol (admin-1@..., guarda-2@...) para poder entrar a probar; el resto, por hash.
create table anon.mapa_email as
  select lower(email) as viejo, lower(role::text)||'-'||row_number() over (partition by role order by id)||'@staging.example.com' as nuevo
  from public.profiles where email is not null;
create function anon.email(v text) returns text language sql stable as $$
  select coalesce((select nuevo from anon.mapa_email where viejo = lower(v)), 'u'||substr(md5(anon.s()||lower(v)),1,10)||'@staging.example.com') $$;

-- ============ 1) todo lo que no esté clasificado hace FALLAR (solo nombres de columna, nunca datos) ============
create table anon.columnas as
select c.table_schema||'.'||c.table_name as tabla, c.column_name as columna, c.data_type, c.udt_name
from information_schema.columns c join information_schema.tables t using (table_schema, table_name)
where t.table_type = 'BASE TABLE' and c.table_schema in ('public','private')
  and (c.data_type in ('text','character varying','character','json','jsonb','bytea','inet','cidr','ARRAY','xml','point')
       or c.udt_name in ('citext','varchar','bpchar'));
do $$
declare falta text; sobra text;
begin
  select string_agg(c.tabla||'.'||c.columna||' ('||c.data_type||')', E'\n  ' order by c.tabla, c.columna) into falta
  from anon.columnas c left join anon.reglas r on r.tabla = c.tabla and r.columna = c.columna where r.accion is null;
  if falta is not null then
    raise exception E'COLUMNAS SIN CLASIFICAR en ci/anonimizar-reglas.tsv (decidir cada una: keep o anonimizar):\n  %', falta;
  end if;
  select string_agg(r.tabla||'.'||r.columna, ', ') into sobra
  from anon.reglas r left join anon.columnas c on c.tabla = r.tabla and c.columna = r.columna where c.tabla is null;
  if sobra is not null then raise notice 'Reglas de columnas que ya no existen (limpiar el archivo): %', sobra; end if;
end $$;

-- La base temporal se descarta al terminar y solo sale de ella el CONTENIDO (volcado de datos, sin estructura):
-- se quitan sus restricciones CHECK para que un valor falso nunca choque con reglas de formato. Las del staging siguen intactas
-- y son las que vigilan la carga.
do $$
declare r record;
begin
  for r in select n.nspname, c.relname, k.conname from pg_constraint k join pg_class c on c.oid = k.conrelid
           join pg_namespace n on n.oid = c.relnamespace where k.contype = 'c' and n.nspname in ('public','private') loop
    execute format('alter table %I.%I drop constraint %I', r.nspname, r.relname, r.conname);
  end loop;
end $$;

-- ============ 2) tablas que no se copian (sin push/SMS/biometría en staging) ============
delete from public.device_tokens;  delete from public.push_outbox;  delete from private.push_tickets;
delete from private.door_attempts; delete from public.face_templates; delete from public.gate_link_codes;
delete from public.member_invites; delete from public.app_errors;
-- Hechos guardados de cada turno (PR 159): copian nombres y notas de los eventos. No se copian; el staging los
-- vuelve a calcular desde los eventos ya anonimizados (private.shift_snapshots_rebuild, en staging-datos).
delete from private.shift_snapshots;
-- Marcas y relojes en falla del vigilante: hablan de las corridas de la base real, no de las del staging.
delete from private.cron_watch_marks; delete from private.cron_failing;
-- Por dónde caminó cada guarda, el resumen por zonas (sus cuadros dicen el lugar real) y a quién se le avisó: nada de eso sale de la base real.
delete from private.guard_track; delete from private.site_track_month; delete from private.guard_track_notice;

-- ============ 3) valores originales sensibles, para la prueba de fuga del final ============
create table anon.originales(v text);
do $$
declare r record;
begin
  for r in select * from anon.reglas where accion in ('name','username','email','phone','digits','addr','plate') loop
    execute format('insert into anon.originales select distinct lower(%I::text) from %s where %I is not null and length(%I::text) >= 8', r.columna, r.tabla, r.columna, r.columna);
  end loop;
  insert into anon.originales select distinct lower(email) from auth.users where email is not null and length(email) >= 8;
end $$;

-- Un nombre real que casualmente sea igual a uno falso de la lista no cuenta como fuga.
delete from anon.originales where v in (select lower(anon.name(v)) from anon.originales);

-- ============ 4) anonimizar ============
do $$
declare r record; n int := 0;
begin
  for r in select * from anon.reglas where accion <> 'keep' order by tabla, columna loop
    if r.accion = 'arr_empty' then
      execute format('update %s set %I = ''{}'' where %I is not null', r.tabla, r.columna, r.columna);
    elsif r.accion = 'json' then
      execute format('update %s set %I = anon.json(%I) where %I is not null', r.tabla, r.columna, r.columna, r.columna);
    else
      execute format('update %s set %I = anon.%s(%I) where %I is not null', r.tabla, r.columna, r.accion, r.columna, r.columna);
    end if;
    n := n + 1;
  end loop;
  raise notice 'Columnas anonimizadas: %', n;
end $$;

-- Coordenadas: TODAS se mueven con el MISMO desplazamiento (al azar en cada corrida, no se guarda ni se imprime).
-- Se conservan distancias y radios (geocercas), pero ningún sitio queda donde está en la realidad.
create table anon.delta as
  select (1 + random()*3) * (case when random() < .5 then -1 else 1 end) as dlat,
         (1 + random()*3) * (case when random() < .5 then -1 else 1 end) as dlng;
do $$
declare r record;
begin
  for r in
    select c.table_schema||'.'||c.table_name as tabla, c.column_name as col
    from information_schema.columns c join information_schema.tables t using (table_schema, table_name)
    where t.table_type = 'BASE TABLE' and c.table_schema in ('public','private')
      and c.data_type in ('double precision','real','numeric') and c.column_name ~ '(^|_)(lat|lng|latitude|longitude)$'
  loop
    execute format('update %s set %I = %I + (select %s from anon.delta) where %I is not null', r.tabla, r.col, r.col,
                   case when r.col ~ 'lat' then 'dlat' else 'dlng' end, r.col);
  end loop;
end $$;
-- Los lugares que anota una ronda al cerrarse van dentro de un json ({punto: [lat, lng]}): se mueven igual que los de arriba.
update public.patrol_rounds r set point_spots = (
  select coalesce(jsonb_object_agg(k, jsonb_build_array((v ->> 0)::float8 + d.dlat, (v ->> 1)::float8 + d.dlng)), '{}') from jsonb_each(r.point_spots) x(k, v), anon.delta d)
 where r.point_spots is not null;
update public.staff_records set birth_date = birth_date + ((anon.h(ctid::text) % 721)::int - 360) where birth_date is not null;

-- Cuentas de acceso: correo falso, sin teléfono, sin datos de perfil, clave única de staging.
update auth.users set email = anon.email(email), phone = null, raw_user_meta_data = anon.json(coalesce(raw_user_meta_data,'{}')),
       encrypted_password = extensions.crypt(:'pw', extensions.gen_salt('bf')), last_sign_in_at = last_sign_in_at;

-- ============ 5) prueba de fuga: si algún dato sensible original sigue en alguna parte, FALLA ============
do $$
declare r record; c bigint; total bigint := 0; donde text := '';
begin
  for r in select * from anon.reglas where accion in ('name','username','email','phone','digits','addr','plate') loop
    execute format('select count(*) from %s where lower(%I::text) in (select v from anon.originales)', r.tabla, r.columna) into c;
    if c > 0 then total := total + c; donde := donde || r.tabla||'.'||r.columna||' ('||c||') '; end if;
  end loop;
  select count(*) into c from auth.users where lower(email) in (select v from anon.originales);
  if c > 0 then total := total + c; donde := donde || 'auth.users.email ('||c||') '; end if;
  if total > 0 then raise exception 'FUGA: quedan % valores originales en: %', total, donde; end if;
  raise notice 'Prueba de fuga: limpio';
end $$;
