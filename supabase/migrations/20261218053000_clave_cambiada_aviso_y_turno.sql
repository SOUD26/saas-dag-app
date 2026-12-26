-- Cambio de clave de otra persona (2026-12-18). Aditivo.
-- 1) La persona recibe un aviso en su teléfono: "Su clave cambió, vuelva a entrar" (la app lo comprueba también al abrirse).
-- 2) Si es un guarda con puesto recibido y sin entregar, su supervisor (o los administradores si el sitio no tiene)
--    recibe "Se cambió la clave de X durante su turno en [puesto]. Confirme quién cubre."
-- 3) El cuadro de cambiar clave del administrador consulta si el guarda está en turno (guard_duty_for_admin).
-- No cierra el turno ni toca el pánico: solo avisa.

-- Puestos que el guarda tiene recibidos y sin entregar (mismo criterio que private.photo_duty, pero por guarda).
create or replace function private.guard_duty_posts(p_guard uuid)
returns table (company_id uuid, site_id uuid, site_name text, post_id uuid, post_name text)
language sql stable security definer set search_path = '' as $$
  select l.company_id, l.site_id, s.name, l.post_id, sp.name
  from (select distinct on (h.post_id) h.company_id, h.site_id, h.post_id, h.kind, h.actor_id
        from public.post_handovers h
        where h.created_at > now() - interval '15 days'
          and h.kind in ('reception', 'delivery')
        order by h.post_id, h.created_at desc, h.id desc) l
  join public.site_posts sp on sp.id = l.post_id and sp.active
  join public.sites s on s.id = l.site_id
  where l.kind = 'reception' and l.actor_id = p_guard
$$;
revoke all on function private.guard_duty_posts(uuid) from public, anon, authenticated;

-- Para el cuadro del administrador: ¿está en turno? Misma regla de "quién puede" que el cambio de clave.
create or replace function public.guard_duty_for_admin(p_user uuid)
returns table (site_name text, post_name text)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.authorize_user_management(auth.uid(), p_user);
  return query select d.site_name, d.post_name from private.guard_duty_posts(p_user) d;
end $$;
revoke all on function public.guard_duty_for_admin(uuid) from public, anon;
grant execute on function public.guard_duty_for_admin(uuid) to authenticated;

-- Efectos del cambio de clave. Solo la llama admin-users (llave de servicio), después de cambiar la clave.
create or replace function public.password_reset_effects(p_caller uuid, p_target uuid)
returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  t public.profiles%rowtype;
  d record;
  r record;
  v_id uuid := gen_random_uuid();
begin
  perform public.authorize_user_management(p_caller, p_target);
  select * into t from public.profiles where id = p_target;

  perform private.push_enqueue(p_target, t.company_id, 'session_revoked', 'Su clave cambió',
    'Vuelva a entrar con la clave nueva. Su turno y lo pendiente se conservan.',
    'session_revoked:' || v_id, '{}'::jsonb, interval '1 day');

  for d in select * from private.guard_duty_posts(p_target) loop
    for r in
      select ss.supervisor_id as uid from public.supervisor_sites ss
        join public.profiles p on p.id = ss.supervisor_id and p.active
       where ss.site_id = d.site_id
      union
      select p.id from public.profiles p
       where p.company_id = d.company_id and p.role = 'company_admin' and p.active
         and not exists (select 1 from public.supervisor_sites ss2
                           join public.profiles p2 on p2.id = ss2.supervisor_id and p2.active
                          where ss2.site_id = d.site_id)
    loop
      perform private.push_enqueue(r.uid, d.company_id, 'relief_password',
        'Clave cambiada en turno: ' || d.site_name,
        'Se cambió la clave de ' || coalesce(t.full_name, 'un guarda') || ' durante su turno en ' || d.post_name ||
        '. Confirme quién cubre.',
        'pwd_duty:' || v_id || ':' || r.uid, jsonb_build_object('site_id', d.site_id, 'post_id', d.post_id),
        interval '2 hours');
    end loop;
  end loop;
end $$;
revoke all on function public.password_reset_effects(uuid, uuid) from public, anon, authenticated;
grant execute on function public.password_reset_effects(uuid, uuid) to service_role;
