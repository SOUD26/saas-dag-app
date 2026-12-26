-- Una base que no es la real no le llama a la real (ci/staging-redirigir.sql y ci/sin-direccion-ajena.sql, con TODAS las
-- migraciones de este PR). Se corre desde la raíz del repositorio. Los errores que salen son los que se esperan: el vigilante
-- avisa con un error. Pasa si todas las líneas del INFORME terminan en "ok".
\set ON_ERROR_STOP off
\set stg aaaaaaaaaaaaaaaaaaaa
\echo INFORME
\set permitida :stg
\ir ../../ci/sin-direccion-ajena.sql
\if :ERROR
  \echo 'D1 con las migraciones tal cual (dirección de la real) el vigilante frena: ok'
\else
  \echo 'D1 con las migraciones tal cual (dirección de la real) el vigilante frena: FALLA'
\endif
\set real_ref tkjgavqmiyinhnvvckvo
\set stg_ref :stg
\set stg_anon llave-de-mentira
\ir ../../ci/staging-redirigir.sql
\ir ../../ci/sin-direccion-ajena.sql
\if :ERROR
  \echo 'D2 redirigida al staging ya no queda ninguna función ni reloj con la de la real: FALLA'
\else
  \echo 'D2 redirigida al staging ya no queda ninguna función ni reloj con la de la real: ok'
\endif
\set permitida ''
\ir ../../ci/sin-direccion-ajena.sql
\if :ERROR
  \echo 'D3 en una base local tampoco vale la del staging: ok'
\else
  \echo 'D3 en una base local tampoco vale la del staging: FALLA'
\endif
\set permitida :stg
select cron.schedule('reloj-malo', '30 seconds', 'select net.http_post(''https://tkjgavqmiyinhnvvckvo.supabase.co/x'')') \gset
\ir ../../ci/sin-direccion-ajena.sql
\if :ERROR
  \echo 'D4 un reloj que la lleva escrita en su comando también frena: ok'
\else
  \echo 'D4 un reloj que la lleva escrita en su comando también frena: FALLA'
\endif
