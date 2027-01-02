-- Cambios malos a propósito, SOLO para una copia de la base de pruebas (dos_conexiones/orden_de_candados.sh, C126).
-- Cada uno intenta pasar por debajo del guion de una manera distinta. Después de "-- falso:" va el nombre que el guion tiene que decir en
-- rojo; si no lo dice, la prueba falla. El de "-- bien:" es correcto y no puede nombrarlo.

-- falso: zz01 · cambia una cobertura sin candado
create function public.zz01(p uuid) returns void language plpgsql as $$ begin update public.shift_coverages set ended_at=now() where id=p; end $$;

-- falso: zz02 · quita una asignación sin candado
create function public.zz02(p uuid) returns void language plpgsql as $$ begin update public.guard_sites set active=false where site_id=p; end $$;

-- falso: zz03 · termina coberturas por otra función, sin candado
create function public.zz03(p uuid) returns void language plpgsql as $$ begin perform private.cover_end_without_site(p,p,null,null); end $$;

-- falso: zz04 · toma varios puestos de uno en uno
create function public.zz04(p uuid[]) returns void language plpgsql as $$ declare x uuid; begin foreach x in array p loop perform private.posts_lock(array[x]); end loop; end $$;

-- falso: zz05 · pide el número sin haber tomado la alerta
create function public.zz05(p uuid) returns void language plpgsql as $$ begin update public.alerts set case_no = private.next_case_no(p) where id=p; end $$;

-- falso: zz06 · pide el sitio después del puesto
create function public.zz06(a uuid, b uuid) returns void language plpgsql as $$ begin perform private.posts_lock(array[a]); perform private.cover_lock(b); end $$;

-- falso: zz07 · pide el candado sin esperar y no mira si lo consiguió
create function public.zz07(a uuid, b uuid) returns void language plpgsql as $$ begin perform private.cover_lock(a,false); update public.shift_coverages set ended_at=now() where id=b; end $$;

-- falso: zz08 · escribe con texto armado
create function public.zz08(b uuid) returns void language plpgsql as $$ begin execute 'delete from public.shift_coverages'; end $$;

-- falso: zz80_tick · un reloj compartido corre una revisión que cambia una cobertura sin candado
create function private.zz80_tick() returns integer language plpgsql as $$ begin update public.shift_coverages set ended_at=now(); return 1; end $$;
insert into private.clock_steps (step, clock) values ('zz80_tick', 'reloj-minuto');

-- falso: select private.zz81_tick() · un reloj compartido nombra una revisión que no existe
insert into private.clock_steps (step, clock) values ('zz81_tick', 'reloj-minuto');

-- falso: call private.clock_lap('zz82') · un reloj de una vuelta que no tiene ninguna revisión
insert into cron.job(jobname,schedule,command) values ('zz82','* * * * *','call private.clock_lap(''zz82'')');

-- falso: zz70 · toma a la persona con el puesto ya en la mano
create function public.zz70(a uuid, g uuid) returns void language plpgsql as $$ begin perform private.posts_lock(array[a]); perform private.post_person_lock(g); end $$;

-- falso: zz71 · toma a dos personas distintas
create function public.zz71(a uuid, b uuid) returns void language plpgsql as $$ begin perform private.post_person_lock(a); perform private.post_person_lock(b); end $$;

-- falso: zz09 · si lo consigue hace algo, y si no, sigue igual
create function public.zz09(s uuid) returns void language plpgsql as $x$ begin if private.cover_lock(s,false) then perform 1; end if; update public.shift_coverages set ended_at=now() where site_id=s; end $x$;

-- falso: zz10 · guarda la respuesta en una variable
create function public.zz10(s uuid) returns void language plpgsql as $x$ declare ok boolean; begin select private.cover_lock(s,false) into ok; if not ok then return; end if; end $x$;

-- falso: zz11 · pide el candado dentro de otra consulta
create function public.zz11(s uuid) returns void language plpgsql as $x$ begin with t as (select private.cover_lock(s,true)) update public.shift_coverages set ended_at=now() where site_id=s; end $x$;

-- falso: zz12 · sale solo si además se cumple otra cosa
create function public.zz12(s uuid) returns void language plpgsql as $x$ begin if not private.cover_lock(s,false) and s is not null then return; end if; update public.shift_coverages set ended_at=now() where site_id=s; end $x$;

-- falso: zz13 · lo pide en un bloque que atrapa el error y sigue
create function public.zz13(s uuid) returns void language plpgsql as $x$ begin begin perform private.cover_lock(s,true); exception when others then null; end; update public.sites set name=name where id=s; end $x$;

-- falso: zz14 · textos con comillas escapadas que esconden la escritura
create function public.zz14(s uuid) returns void language plpgsql as $x$ declare a text; b text; begin a := E'x\\'; b := 'q'; a := E'it\'s'; update public.shift_coverages set ended_at=now() where site_id=s; b := 'fin'; end $x$;

-- falso: zz15 · disparador que corre al final de la operación
create function private.zz15() returns trigger language plpgsql as $x$ begin return null; end $x$;
create constraint trigger zz15_b after update on public.alerts deferrable initially deferred for each row execute function private.zz15();

-- falso: update public.shift_coverages set ended_at · reloj que corre una orden y no una función
insert into cron.job(jobname,schedule,command) values ('zz16','* * * * *','update public.shift_coverages set ended_at=now()');

-- falso: zz17 · regla que reescribe órdenes
create rule zz17_b as on insert to public.site_log do also update public.site_posts set name=name where id=new.post_id;

-- falso: zz18 · política que pide el candado
create policy zz18_b on public.site_log for select using (private.cover_lock(site_id,false));

-- falso: zz19 · candados a mano que duran toda la sesión
create function public.zz19(s uuid) returns void language plpgsql as $x$ begin perform pg_try_advisory_lock(7); perform pg_advisory_lock_shared(8); end $x$;

-- falso: zz20 · usa el candado de otro tema
create function public.zz20(s uuid) returns void language plpgsql as $x$ begin perform pg_advisory_xact_lock(hashtextextended('shift_snapshot:'||s::text,0)); end $x$;

-- falso: zz21 · texto armado con format
create function public.zz21(s uuid) returns void language plpgsql as $x$ begin execute format('update %I.%I set ended_at=now()','public','shift_coverages'); end $x$;

-- falso: zz22 · return query execute
create function public.zz22(s uuid) returns setof uuid language plpgsql as $x$ begin return query execute 'delete from public.shift_coverages returning id'; end $x$;

-- falso: zz23 · for … in execute
create function public.zz23(s uuid) returns void language plpgsql as $x$ declare r record; begin for r in execute 'select id from public.site_posts for update' loop null; end loop; end $x$;

-- falso: zz24 · borra un turno y arrastra lo que cuelga de él
create function public.zz24(s uuid) returns void language plpgsql as $x$ begin delete from public.shifts where id=s; end $x$;

-- falso: zz25 · función con el cuerpo en SQL directo
create function public.zz25(s uuid) returns void language sql begin atomic update public.shift_coverages set ended_at=now() where site_id=s; end;

-- falso: zz26 · sale de la vuelta y después escribe
create function public.zz26(ss uuid[]) returns void language plpgsql as $x$ declare s uuid; begin foreach s in array ss loop exit when not private.cover_lock(s,false); end loop; update public.shift_coverages set ended_at=now() where site_id=ss[1]; end $x$;

-- falso: zz27 · resumen del turno y después la alerta
create function public.zz27(sh uuid, a uuid) returns void language plpgsql as $x$ begin perform private.shift_snapshot_refresh(sh); update public.alerts set detail=detail where id=a; end $x$;

-- falso: zz28 · devuelve el candado
create function public.zz28(s uuid) returns boolean language plpgsql as $x$ begin return private.cover_lock(s,false); end $x$;

-- falso: zz29 · un do dentro de la función
create function public.zz29(s uuid) returns void language plpgsql as $x$ begin do $y$ begin update public.shift_coverages set ended_at=now(); end $y$; end $x$;

-- falso: zz30 · nombre de tabla entre comillas y con espacios
create function public.zz30(s uuid) returns void language plpgsql as $x$ begin update only "public" . "shift_coverages" as c set ended_at=now() where c.site_id=s; end $x$;

-- falso: zz31 · toma puestos con for share después del número
create function public.zz31(s uuid) returns void language plpgsql as $x$ begin perform private.next_case_no(s,true) ; perform 1 from public.site_posts where site_id=s for share; end $x$;

-- falso: zz32 · escribe el puesto después del número
create function public.zz32(s uuid, a uuid) returns void language plpgsql as $x$ declare n int; begin n := private.next_case_no(s,true); update public.site_posts set name=name where id=a; end $x$;

-- falso: private.temp_assign_tick(); select private.relief_tick() · reloj con dos órdenes
insert into cron.job(jobname,schedule,command) values ('zz33','* * * * *','select private.temp_assign_tick(); select private.relief_tick()');

-- falso: otro.t · disparador de otro esquema
create schema otro;
create function otro.t() returns trigger language plpgsql as $x$ begin return new; end $x$;
create trigger zz34_b before insert on public.site_log for each row execute function otro.t();

-- falso: zz35 · lanza el error y ella misma lo atrapa
create function public.zz35(p uuid, s uuid) returns void language plpgsql security definer set search_path = '' as $x$ begin begin if not private.cover_lock(s, false) then raise exception 'ocupado'; end if; exception when others then null; end; update public.shift_coverages set ended_at = now() where id = p; end $x$;

-- falso: zz36 · el bloque que falla suelta el candado
create function public.zz36(p uuid, s uuid) returns void language plpgsql security definer set search_path = '' as $x$ begin begin perform private.cover_lock(s); update public.sites set name = name where false; exception when others then null; end; update public.shift_coverages set ended_at = now() where id = p; end $x$;

-- falso: zz37 · continue de una vuelta de adentro
create function public.zz37(p uuid, s uuid) returns void language plpgsql security definer set search_path = '' as $x$ declare r record; begin for r in select 1 as a loop continue when not private.cover_lock(s, false); end loop; update public.shift_coverages set ended_at = now() where id = p; end $x$;

-- falso: zz38 · exit y sigue
create function public.zz38(p uuid, s uuid) returns void language plpgsql security definer set search_path = '' as $x$ declare r record; begin for r in select 1 as a loop exit when not private.cover_lock(s, false); end loop; update public.shift_coverages set ended_at = now() where id = p; end $x$;

-- falso: zz39 · on conflict do update sin candado
create function public.zz39(p uuid, s uuid) returns void language plpgsql security definer set search_path = '' as $x$ begin insert into public.guard_sites (guard_id, site_id, company_id) values (p, s, s) on conflict (guard_id, site_id) do update set active = true; end $x$;

-- falso: zz40 · nombres de datos con := 
create function public.zz40(p uuid, s uuid) returns void language plpgsql security definer set search_path = '' as $x$ begin perform private.cover_lock(p_site := s, p_wait := false); update public.shift_coverages set ended_at = now() where id = p; end $x$;

-- falso: private.cover_leave · otra función con el mismo nombre que una buena
create function private.cover_leave(p uuid) returns void language plpgsql security definer set search_path = '' as $x$ begin update public.shift_coverages set ended_at = now() where id = p; end $x$;
create function public.zz41(p uuid, s uuid) returns void language plpgsql security definer set search_path = '' as $x$ begin perform private.cover_leave(p); end $x$;

-- falso: zz42 · política que llama a una función que escribe
create function private.zz42_b(p uuid) returns boolean language plpgsql security definer set search_path = '' as $x$ begin update public.shift_coverages set ended_at = now() where id = p; return true; end $x$;
revoke all on function private.zz42_b(uuid) from public;
create policy zz42_b on public.site_log for select using (private.zz42_b(id));

-- falso: zz43 · política que pide el candado por otra función
create function public.zz43(p uuid, s uuid) returns void language plpgsql security definer set search_path = '' as $x$ begin perform private.cover_lock(s); update public.shift_coverages set ended_at = now() where id = p; end $x$;
create policy zz43_b on public.site_log for select using (public.zz43(id, site_id) is null);

-- falso: zz44 · función solo del servidor
create function public.zz44(p uuid, s uuid) returns void language plpgsql security definer set search_path = '' as $x$ begin update public.shift_coverages set ended_at = now() where id = p; end $x$;
revoke all on function public.zz44(uuid,uuid) from public, anon, authenticated;
grant execute on function public.zz44(uuid,uuid) to service_role;

-- falso: zz45 · interna del servidor que otra llama con candado
create function public.zz45_i(p uuid) returns void language plpgsql security definer set search_path = '' as $x$ begin update public.shift_coverages set ended_at = now() where id = p; end $x$;
revoke all on function public.zz45_i(uuid) from public, anon, authenticated;
grant execute on function public.zz45_i(uuid) to service_role;
create function public.zz45(p uuid, s uuid) returns void language plpgsql security definer set search_path = '' as $x$ begin perform private.cover_lock(s); perform public.zz45_i(p); end $x$;

-- falso: zz46 · reloj sobre una función interna
create function private.zz46_i() returns void language plpgsql security definer set search_path = '' as $x$ begin update public.shift_coverages set ended_at = now() where ended_at is null and started_at < now() - interval '3 days'; end $x$;
revoke all on function private.zz46_i() from public;
create function public.zz46(p uuid, s uuid) returns void language plpgsql security definer set search_path = '' as $x$ begin perform private.cover_lock(s); perform private.zz46_i(); end $x$;
select cron.schedule('zz46','* * * * *','select private.zz46_i()');

-- falso: zz47 · turno para escribir turnos después de la alerta
create function public.zz47(p uuid, s uuid) returns void language plpgsql security definer set search_path = '' as $x$ declare a uuid; begin select id into a from public.alerts where id = p for no key update; perform private.shift_write_lock(s); end $x$;

-- falso: zz48 · sitios de uno en uno
create function public.zz48(p uuid, s uuid) returns void language plpgsql security definer set search_path = '' as $x$ declare r record; begin for r in select id from public.sites where company_id = s loop perform private.cover_lock(r.id); end loop; end $x$;

-- falso: zz49 · puestos de uno en uno
create function public.zz49(p uuid, s uuid) returns void language plpgsql security definer set search_path = '' as $x$ declare r record; begin for r in select id from public.site_posts where site_id = s loop perform private.posts_lock(array[r.id]); end loop; end $x$;

-- falso: zz72 · el dato del case elige dos ramas en orden contrario
create function private.zz72_b(k text, a uuid, g uuid) returns void language plpgsql as $x$ begin case k when 'persona', 'nadie' then perform private.post_person_lock(g); when 'puesto' then perform private.posts_lock(array[a]); else null; end case; end $x$;
create function public.zz72(a uuid, g uuid) returns void language plpgsql as $x$ begin perform private.zz72_b('puesto', a, g); perform private.zz72_b('persona', a, g); end $x$;

-- bien: bien03 · lo mismo en su orden: el dato dice que cada rama corre una sola vez, primero la persona
create function public.bien03(a uuid, g uuid) returns void language plpgsql as $x$ begin perform private.zz72_b('persona', a, g); perform private.zz72_b('puesto', a, g); end $x$;

-- falso: zz50 · fila del sitio al final
create function public.zz50(p uuid, s uuid) returns void language plpgsql security definer set search_path = '' as $x$ begin perform private.cover_lock(s); update public.sites set name = name where id = s; end $x$;

-- falso: zz51 · lo pide solo en un lado del if
create function public.zz51(p uuid, s uuid) returns void language plpgsql security definer set search_path = '' as $x$ begin if s is not null then perform private.cover_lock(s); else update public.shift_coverages set ended_at = now() where id = p; end if; end $x$;

-- falso: zz52 · escribe y sale antes de pedirlo
create function public.zz52(p uuid, s uuid) returns void language plpgsql security definer set search_path = '' as $x$ declare v uuid; begin select post_id into v from public.shift_coverages where id = p; if v is null then update public.shift_coverages set ended_at = now() where id = p; return; end if; perform private.cover_lock(s); update public.shift_coverages set ended_at = now() where id = p; end $x$;

-- falso: zz53 · case … end case
create function public.zz53(p uuid, s uuid) returns void language plpgsql security definer set search_path = '' as $x$ begin case when s is null then perform private.cover_lock(s); else null; end case; update public.shift_coverages set ended_at = now() where id = p; end $x$;

-- falso: zz54 · vista que escribe
create function private.zz54_b(p uuid) returns boolean language plpgsql security definer set search_path = '' as $x$ begin update public.shift_coverages set ended_at = now() where id = p; return true; end $x$;
revoke all on function private.zz54_b(uuid) from public;
create view public.zz54_v as select private.zz54_b(id) from public.site_log;
grant select on public.zz54_v to authenticated;

-- falso: zz55 · lo compara con is not true
create function public.zz55(p uuid, s uuid) returns void language plpgsql security definer set search_path = '' as $x$ begin if (select private.cover_lock(s, false)) is not true then return; end if; update public.shift_coverages set ended_at = now() where id = p; end $x$;

-- falso: zz56 · insiste en una vuelta
create function public.zz56(p uuid, s uuid) returns void language plpgsql security definer set search_path = '' as $x$ begin while not private.cover_lock(s, false) loop perform pg_catalog.pg_sleep(0.1); end loop; update public.shift_coverages set ended_at = now() where id = p; end $x$;

-- falso: zz57 · puesto después de la alerta
create function public.zz57(p uuid, s uuid) returns void language plpgsql security definer set search_path = '' as $x$ begin update public.alerts set title = title where id = p; perform private.posts_lock(array[p]); end $x$;

-- falso: zz60 · número de caso a mitad, y después otra alerta
create function public.zz60(p uuid, q uuid) returns void language plpgsql security definer set search_path = '' as $x$ begin perform private.alert_number(p); update public.alerts set repeat_count = 0 where id = q; end $x$;

-- falso: zz61 · número de caso a mitad, y después el sitio
create function public.zz61(p uuid, s uuid) returns void language plpgsql security definer set search_path = '' as $x$ begin perform private.alert_number(p); perform private.cover_lock(s); end $x$;

-- falso: zz62 · adelanta lo que corre al final
create function public.zz62() returns void language plpgsql security definer set search_path = '' as $x$ begin set constraints all immediate; end $x$;

-- falso: zz63 · lo mismo, escondido en un execute
create function public.zz63() returns void language plpgsql security definer set search_path = '' as $x$ begin perform set_config('x', 'y', true); execute 'set constraints all immediate'; end $x$;

-- falso: zz64_al_final · otro disparador que corre al final, en la misma tabla
create constraint trigger zz64_al_final after insert on public.alerts deferrable initially deferred for each row execute function private.alert_number_last();

-- falso: trg_alert_number · el nombre aceptado, en otra tabla
create constraint trigger trg_alert_number after update on public.shifts deferrable initially deferred for each row execute function private.alert_number_last();

-- falso: zz58 · el candado lo pide otra función que no dice si lo consiguió
create function private.zz58_i(s uuid) returns boolean language sql security definer set search_path = '' as $x$ select private.cover_lock(s, false) $x$;
create function public.zz58(p uuid, s uuid) returns void language plpgsql security definer set search_path = '' as $x$ begin perform private.zz58_i(s); update public.shift_coverages set ended_at = now() where id = p; end $x$;

-- falso: zz59 · igual, en plpgsql
create function private.zz59_i(s uuid) returns boolean language plpgsql security definer set search_path = '' as $x$ begin if not private.cover_lock(s, false) then return false; end if; return true; end $x$;
create function public.zz59(p uuid, s uuid) returns void language plpgsql security definer set search_path = '' as $x$ begin perform private.zz59_i(s); update public.shift_coverages set ended_at = now() where id = p; end $x$;

-- bien: bien02 · un reloj que, si no lo consigue, lo deja para después
create function private.bien02() returns void language plpgsql security definer set search_path = '' as $x$ declare r record; begin for r in select site_id, id from public.site_posts loop continue when not private.cover_lock(r.site_id, false); update public.shift_coverages set ended_at = now() where post_id = r.id; end loop; end $x$;
select cron.schedule('bien02', '* * * * *', 'select private.bien02()');

-- Relojes programados como lo hacen las migraciones: dentro del "si está pg_cron", y uno desde una lista.
do $$ declare r record; begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    -- falso: función sin datos: select private.relief_tick(); select private.cover_release · dos órdenes en el reloj de una migración
    perform cron.schedule('falso_dos', '* * * * *', 'select private.relief_tick(); select private.cover_release(null, null, null)');
    -- falso: función sin datos: update public.shift_coverages set note · una orden suelta en el reloj de una migración
    perform cron.schedule('falso_suelta', '* * * * *', 'update public.shift_coverages set note = null where ended_at is null');
    -- falso: función sin datos: SELECT private.cover_release · el reloj de una migración, en mayúsculas y sobre una función interna
    perform cron.schedule('falso_mayusculas', '* * * * *', 'SELECT private.cover_release(null, null, null)');
    for r in select * from (values ('falso_lista', 'select private.cover_end_without_site(null, null, null, null)')) x(nombre, orden) loop
      -- falso: función sin datos: select private.cover_end_without_site · un reloj programado desde una lista
      perform cron.schedule(r.nombre, '* * * * *', r.orden);
    end loop;
  end if;
end $$;
