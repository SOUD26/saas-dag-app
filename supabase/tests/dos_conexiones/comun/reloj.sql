-- Reloj de prueba: solo en una copia de la réplica. Las funciones y los valores de fábrica que leen la hora pasan a leer la que diga la
-- prueba en `reloj.t` (vacío = la de verdad). Así doce horas se prueban sin esperar y sin cambiar a mano las horas ya guardadas.
create schema reloj;
grant usage on schema reloj to public;
create function reloj.now() returns timestamptz language sql stable as $$
  select coalesce(nullif(current_setting('reloj.t', true), '')::timestamptz, pg_catalog.now()) $$;
-- La hora que avanza dentro de una misma transacción: la de la prueba más lo que lleva de verdad. Nunca suma 20 segundos, para no pasarse
-- de minuto, y siempre avanza: con un tope fijo, en una máquina lenta dos toques seguidos quedaban con la misma hora.
create function reloj.clock() returns timestamptz language sql volatile as $$
  select reloj.now() + make_interval(secs => 20 * e / (20 + e)) from (select extract(epoch from pg_catalog.clock_timestamp() - pg_catalog.now())::float8) x(e) $$;
do $$
declare
  r record;
  d text;
begin
  for r in select p.oid from pg_proc p join pg_namespace s on s.oid = p.pronamespace
            where s.nspname in ('public', 'private') and p.prokind in ('f', 'p')
              and pg_get_functiondef(p.oid) ~* '\ynow\s*\(|clock_timestamp|current_date|current_timestamp' loop
    d := pg_get_functiondef(r.oid);
    d := regexp_replace(d, '(pg_catalog\.)?\yclock_timestamp\s*\(\s*\)', 'reloj.clock()', 'gi');
    d := regexp_replace(d, '(?<![\w.])(pg_catalog\.)?now\s*\(\s*\)', 'reloj.now()', 'gi');
    d := regexp_replace(d, '\ycurrent_date\y', '(reloj.now()::date)', 'gi');
    d := regexp_replace(d, '\ycurrent_timestamp\y', 'reloj.now()', 'gi');
    execute d;
  end loop;
  for r in select c.oid::regclass as tabla, a.attname, pg_get_expr(ad.adbin, ad.adrelid) as x
             from pg_attrdef ad join pg_class c on c.oid = ad.adrelid join pg_attribute a on a.attrelid = c.oid and a.attnum = ad.adnum
             join pg_namespace s on s.oid = c.relnamespace
            where s.nspname in ('public', 'private') and a.attgenerated = '' and pg_get_expr(ad.adbin, ad.adrelid) ~* 'now\(|clock_timestamp\(' loop
    execute format('alter table %s alter column %I set default %s', r.tabla, r.attname,
      regexp_replace(regexp_replace(r.x, 'clock_timestamp\(\)', 'reloj.clock()', 'g'), '(?<![\w.])now\(\)', 'reloj.now()', 'g'));
  end loop;
end $$;
