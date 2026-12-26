-- Prueba: admin-users cierra las sesiones al resetear la clave y frena el uso repetido.
-- Se deshace sola: termina en error con el INFORME. Esperado: todo "ok".
do $$
declare
  u uuid := gen_random_uuid(); a uuid := gen_random_uuid(); b uuid := gen_random_uuid();
  r text := ''; ok boolean; n int; i int; allowed int := 0;
begin
  -- En la réplica no existe auth.sessions; en Supabase sí (esto no hace nada allí).
  create table if not exists auth.sessions (id uuid primary key default gen_random_uuid(), user_id uuid not null);
  grant all on auth.sessions to public;
  insert into auth.sessions (user_id) values (u), (u), (a);

  set local role service_role;
  n := public.revoke_user_sessions(u);
  r := r || ' | 1a cierra las sesiones de esa persona: ' || case when n = 2 then 'ok' else 'FALLA ' || n end;
  reset role;
  r := r || ' | 1b no toca las de otra persona: ' || case when (select count(*) from auth.sessions where user_id = a) = 1 and (select count(*) from auth.sessions where user_id = u) = 0 then 'ok' else 'FALLA' end;

  set local role service_role;
  for i in 1..25 loop
    if public.admin_action_attempt(a) then allowed := allowed + 1; end if;
  end loop;
  r := r || ' | 2a deja pasar 20 y frena el resto: ' || case when allowed = 20 then 'ok' else 'FALLA ' || allowed end;
  r := r || ' | 2b otro administrador no se ve afectado: ' || case when public.admin_action_attempt(b) then 'ok' else 'FALLA' end;
  reset role;
  update private.admin_action_attempts set at = now() - interval '11 minutes' where caller = a;
  set local role service_role;
  r := r || ' | 2c pasados 10 min vuelve a dejar pasar: ' || case when public.admin_action_attempt(a) then 'ok' else 'FALLA' end;
  reset role;

  set local role anon;
  begin perform public.revoke_user_sessions(a); ok := false; exception when insufficient_privilege then ok := true; end;
  r := r || ' | 3a la llave pública no cierra sesiones: ' || case when ok then 'ok' else 'FALLA' end;
  begin perform public.admin_action_attempt(a); ok := false; exception when insufficient_privilege then ok := true; end;
  r := r || ' | 3b la llave pública no usa el freno: ' || case when ok then 'ok' else 'FALLA' end;
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin perform public.revoke_user_sessions(u); ok := false; exception when insufficient_privilege then ok := true; end;
  r := r || ' | 3c un usuario con sesión no cierra sesiones ajenas: ' || case when ok then 'ok' else 'FALLA' end;
  reset role;

  raise exception E'\nINFORME:\n%', replace(r, ' | ', E'\n');
end $$;
