-- Prueba: reopen_verification y review_verification no las puede ejecutar la llave pública (anon) ni PUBLIC,
-- pero sí un usuario con sesión (authenticated) y el servicio. Esperado: todo "ok".
do $$
declare r text := '';
begin
  r := r || ' | 1a anon no ejecuta reopen_verification: ' || case when not has_function_privilege('anon', 'public.reopen_verification(uuid)', 'execute') then 'ok' else 'FALLA' end;
  r := r || ' | 1b anon no ejecuta review_verification: ' || case when not has_function_privilege('anon', 'public.review_verification(uuid, text)', 'execute') then 'ok' else 'FALLA' end;
  r := r || ' | 2a un usuario con sesión sí ejecuta reopen_verification: ' || case when has_function_privilege('authenticated', 'public.reopen_verification(uuid)', 'execute') then 'ok' else 'FALLA' end;
  r := r || ' | 2b un usuario con sesión sí ejecuta review_verification: ' || case when has_function_privilege('authenticated', 'public.review_verification(uuid, text)', 'execute') then 'ok' else 'FALLA' end;
  r := r || ' | 3 PUBLIC no tiene permiso (solo roles con nombre): ' || case when not exists (
    select 1 from pg_proc p, aclexplode(p.proacl) a
     where p.oid in ('public.reopen_verification(uuid)'::regprocedure, 'public.review_verification(uuid, text)'::regprocedure)
       and a.grantee = 0) then 'ok' else 'FALLA' end;
  raise exception E'\nINFORME:\n%', replace(r, ' | ', E'\n');
end $$;
