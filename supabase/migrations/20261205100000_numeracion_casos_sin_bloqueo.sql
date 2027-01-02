-- Numeración de casos sin bloqueo cruzado (deadlock).
-- Causa: varias tareas automáticas (start-tick, relief-tick, overstay-tick, patrol-tick...) corren a la vez cada
-- 5 min y cada una inserta avisos de varias empresas en orden distinto; cada aviso toma la fila del contador
-- de su empresa (company_case_counter) hasta el final de la transacción, y dos tareas se esperaban entre sí.
-- PostgreSQL mataba una de las dos y ese aviso (p. ej. "El guarda no ha iniciado su turno") no nacía.
-- Arreglo: antes de numerar, toda transacción toma UN mismo candado global (en el mismo orden para todos),
-- así nunca hay dos esperándose en cruz. Además start_tick reintenta por turno si aun así lo matan.

-- BEGIN numeracion
create or replace function private.alert_assign_case_no()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v int;
begin
  if new.case_no is null then
    -- Un solo candado para todos: quien numera primero termina y recién entonces numera el siguiente.
    perform pg_advisory_xact_lock(hashtextextended('saasdag.numeracion_casos', 0));
    insert into public.company_case_counter (company_id, last_no) values (new.company_id, 1)
    on conflict (company_id) do update set last_no = public.company_case_counter.last_no + 1
    returning last_no into v;
    new.case_no := v;
  end if;
  return new;
end $$;
-- END numeracion

create or replace function private.start_tick()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  sh record;
  v_n int;
  v_alerts int := 0;
  v_late int;
  v_try int;
begin
  for sh in
    select x.id, x.company_id, x.site_id, x.guard_id, x.starts_at, x.grace_minutes, p.full_name as gname,
           st.name as sname
      from public.shifts x
      join public.sites st on st.id = x.site_id and st.active
      join public.profiles p on p.id = x.guard_id and p.active
     where not x.cancelled
       and x.starts_at + make_interval(mins => x.grace_minutes) <= now()
       and x.ends_at > now()
       and x.starts_at > now() - interval '24 hours'
       and private.shift_state(x.id) ->> 'state' = 'sin_llegada'
     order by x.company_id, x.id
  loop
    -- Cada turno va en su propio bloque: si lo matan por bloqueo se reintenta y no se pierde el aviso ni los demás.
    for v_try in 1..3 loop
      begin
        v_late := floor(extract(epoch from (now() - sh.starts_at)) / 60)::int;
        insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
        values (sh.company_id, sh.site_id, sh.guard_id, 'late_start', md5(sh.id::text || '|late')::uuid, 'orange',
                'El guarda no ha iniciado su turno',
                sh.sname || ': ' || coalesce(sh.gname, 'El guarda') || ' debía entrar a las ' ||
                to_char(sh.starts_at at time zone private.photo_tz(), 'HH24:MI') || ' y no ha iniciado turno.')
        on conflict (source, source_id) do nothing;
        get diagnostics v_n = row_count;
        v_alerts := v_alerts + v_n;
        if v_late >= 30 then
          insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
          values (sh.company_id, sh.site_id, sh.guard_id, 'late_start', md5(sh.id::text || '|30')::uuid, 'red',
                  'El puesto sigue sin guarda (30 min)',
                  sh.sname || ': ' || coalesce(sh.gname, 'El guarda') || ' debía entrar a las ' ||
                  to_char(sh.starts_at at time zone private.photo_tz(), 'HH24:MI') ||
                  '. Confirme si viene o mande a alguien.')
          on conflict (source, source_id) do nothing;
          get diagnostics v_n = row_count;
          v_alerts := v_alerts + v_n;
        end if;
        exit;
      exception when deadlock_detected or lock_not_available then
        if v_try = 3 then
          raise warning 'start_tick: el turno % no pudo crear su aviso tras 3 intentos', sh.id;
        else
          perform pg_sleep(0.3 * v_try);
        end if;
      end;
    end loop;
  end loop;
  return jsonb_build_object('late_start_alerts', v_alerts);
end $$;
