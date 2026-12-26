-- Seguridad S12 (2026-12-17): en la base REAL se les quitó a mano el permiso de ejecutar a `anon` y PUBLIC en
-- reopen_verification y review_verification (cambio hecho fuera de las migraciones). Aquí queda escrito en los archivos,
-- para que reconstruir la base desde cero no los deje abiertos al público. En la real no cambia nada (idempotente).
-- Las dos comprueban sesión y rol adentro; solo los usuarios con sesión las usan.
revoke all on function public.reopen_verification(uuid) from public, anon;
revoke all on function public.review_verification(uuid, text) from public, anon;
grant execute on function public.reopen_verification(uuid) to authenticated, service_role;
grant execute on function public.review_verification(uuid, text) to authenticated, service_role;
