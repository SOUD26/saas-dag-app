-- Freno de intentos de gate-link y resident-invite (S8). Se deshace al final: INFORME; pasa si no hay "FALLA".
do $$
declare
  r text := '';
  i int;
  ok boolean;
  n int := 0;
  denied boolean;
begin
  set local role service_role;
  for i in 1..15 loop
    if public.door_attempt('gate-link', '203.0.113.9') then n := n + 1; end if;
  end loop;
  r := r || ' | 1 los primeros 15 intentos de una IP pasan: ' || case when n = 15 then 'ok' else 'FALLA ' || n end;
  r := r || ' | 2 el 16.º de la misma IP se frena: ' ||
       case when public.door_attempt('gate-link', '203.0.113.9') then 'FALLA' else 'ok' end;
  r := r || ' | 3 otra IP en la misma puerta sigue pasando: ' ||
       case when public.door_attempt('gate-link', '203.0.113.10') then 'ok' else 'FALLA' end;
  r := r || ' | 4 la misma IP en la otra puerta tiene su propia cuenta: ' ||
       case when public.door_attempt('resident-invite', '203.0.113.9') then 'ok' else 'FALLA' end;
  reset role;

  -- 5 los intentos viejos (más de 10 min) ya no cuentan
  update private.door_attempts set at = now() - interval '11 minutes' where door = 'gate-link' and ip = '203.0.113.9';
  set local role service_role;
  r := r || ' | 5 pasados 10 min la IP vuelve a pasar: ' ||
       case when public.door_attempt('gate-link', '203.0.113.9') then 'ok' else 'FALLA' end;

  -- 6 tope global por minuto: 200 IPs distintas llenan la puerta y la 201.ª se frena
  reset role;
  delete from private.door_attempts;
  insert into private.door_attempts (door, ip) select 'resident-invite', 'ip' || g from generate_series(1, 200) g;
  set local role service_role;
  r := r || ' | 6 con 200 intentos en 1 min la puerta se frena para todos: ' ||
       case when public.door_attempt('resident-invite', '198.51.100.1') then 'FALLA' else 'ok' end;
  begin perform public.door_attempt('otra', '1.1.1.1'); ok := false; exception when sqlstate '22023' then ok := true; end;
  r := r || ' | 7 puerta desconocida se rechaza: ' || case when ok then 'ok' else 'FALLA' end;
  reset role;

  -- 8 ni anon ni un usuario con sesión pueden llamarla ni leer la tabla
  foreach i in array array[1, 2] loop
    denied := false;
    begin
      if i = 1 then set local role anon; else set local role authenticated; end if;
      perform public.door_attempt('gate-link', '1.2.3.4');
    exception when insufficient_privilege then denied := true;
    end;
    reset role;
    r := r || ' | 8' || i || ' ' || case when i = 1 then 'anon' else 'con sesión' end || ' no llama a door_attempt: ' || case when denied then 'ok' else 'FALLA' end;
    denied := false;
    begin
      if i = 1 then set local role anon; else set local role authenticated; end if;
      perform count(*) from private.door_attempts;
    exception when insufficient_privilege then denied := true;
    end;
    reset role;
    r := r || ' | 9' || i || ' no lee la tabla de intentos: ' || case when denied then 'ok' else 'FALLA' end;
  end loop;

  raise exception E'\nINFORME:\n%', replace(r, ' | ', E'\n');
end $$;
