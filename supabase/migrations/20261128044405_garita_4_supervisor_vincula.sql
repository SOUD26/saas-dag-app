-- El supervisor del sitio (que está presente) también puede vincular la garita (Isaac, 2026-11-27).
create or replace function public.gate_link_create(p_site_id uuid, p_label text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_site public.sites%rowtype;
  v_code text := '';
  v_alpha text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  v_label text := left(private.norm_text(p_label), 60);
  v_exp timestamptz := now() + interval '10 minutes';
  i int;
begin
  select * into v_site from public.sites where id = p_site_id and active and status = 'approved';
  if not found or not coalesce(
       private.is_admin_of(v_site.company_id)
       or (private.user_role() = 'supervisor' and private.sees_site(v_site.id)), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if not v_site.visitor_control then
    raise exception 'activa primero el control de visitas en este sitio' using errcode = '22023';
  end if;
  for i in 1..8 loop
    v_code := v_code || substr(v_alpha, 1 + (get_byte(extensions.gen_random_bytes(1), 0) % 32), 1);
  end loop;
  -- un código vivo por sitio: los anteriores sin usar vencen
  update public.gate_link_codes set expires_at = now()
   where site_id = p_site_id and used_at is null and expires_at > now();
  insert into public.gate_link_codes (code_hash, company_id, site_id, label, created_by, expires_at)
  values (private.gate_hash(v_code), v_site.company_id, p_site_id, coalesce(v_label, 'Garita'),
          (select auth.uid()), v_exp);
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_site.company_id, (select auth.uid()), 'gate_link_code', 'Sitio ' || v_site.name);
  return jsonb_build_object('code', v_code, 'expires_at', v_exp);
end $$;
