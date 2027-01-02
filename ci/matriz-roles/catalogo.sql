-- Catálogo para la matriz de roles en base local: lo que la base TIENE de verdad después de las migraciones del PR
-- (no lo que se lee del texto de las migraciones). Así una función nueva del PR siempre se ataca, una borrada no se
-- busca, y cada variante de una función con el mismo nombre va por separado.
-- No entran: funciones de extensiones, disparadores (no se pueden llamar) ni agregados.
-- `sin_nombre`: funciones con algún parámetro sin nombre; la API no las puede llamar: la matriz las da por "sin comprobar".
with f as (
  select p.oid, p.proname,
         coalesce((select json_agg(json_build_object('name', u.n, 'type', format_type(u.t, null)) order by u.ord)
                     from unnest(coalesce(p.proallargtypes, p.proargtypes::oid[]), p.proargnames, p.proargmodes)
                          with ordinality as u(t, n, m, ord)
                    where coalesce(u.m, 'i') in ('i', 'b', 'v')), '[]'::json) as args,
         exists (select 1 from unnest(coalesce(p.proallargtypes, p.proargtypes::oid[]), p.proargnames, p.proargmodes)
                          as u(t, n, m)
                  where coalesce(u.m, 'i') in ('i', 'b', 'v') and coalesce(u.n, '') = '') as sin_nombre
    from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.prokind = 'f'
     and p.prorettype <> 'trigger'::regtype
     and not exists (select 1 from pg_depend d where d.classid = 'pg_proc'::regclass and d.objid = p.oid and d.deptype = 'e')
)
select json_build_object(
  'tablas', (select coalesce(json_agg(c.relname order by c.relname), '[]'::json) from pg_class c
              where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p', 'v', 'm')
                and not exists (select 1 from pg_depend d where d.classid = 'pg_class'::regclass and d.objid = c.oid and d.deptype = 'e')),
  'funciones', (select coalesce(json_agg(json_build_object('f', proname, 'args', args) order by proname, oid), '[]'::json) from f where not sin_nombre),
  'sin_nombre', (select coalesce(json_agg(proname order by proname), '[]'::json) from f where sin_nombre),
  -- Carpetas de archivos: todas las que existen, no una lista escrita a mano (patrol_photos se quedó fuera así).
  'buckets', (select coalesce(json_agg(b.id order by b.id), '[]'::json) from storage.buckets b)
);
