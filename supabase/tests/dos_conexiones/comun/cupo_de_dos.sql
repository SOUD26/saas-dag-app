-- CUPO DE DOS: se borra con el cupo (PR 224, etapa 2), junto con las pruebas que lo incluyen.
-- Desde el PR 260 ningún puesto pide más de un guarda a la vez: lo impide private.site_post_one_guard. Ocho funciones todavía leen ese
-- número hasta el PR 224, y sus pruebas arman un puesto de dos para medirlas. Aquí, y solo en la copia de la prueba, se apaga la regla.
do $$ begin
  if exists (select 1 from pg_trigger where tgrelid = 'public.site_posts'::regclass and tgname = 'site_post_one_guard') then
    alter table public.site_posts disable trigger site_post_one_guard;
  end if;
end $$;
