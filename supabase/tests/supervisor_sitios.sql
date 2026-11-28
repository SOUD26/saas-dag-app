-- Prueba: asignar sitios a un supervisor y mensajes de números de emergencia.
-- Corre en un bloque que se deshace (raise al final). Resultado esperado: todo "ok".
do $$
declare
  adm uuid; sup uuid; sup2 uuid; s1 uuid; s2 uuid; other_site uuid; n int; r text := '';
begin
  select id into adm from auth.users where email = 'admin@dag.test';
  select p.id into sup from public.profiles p where p.role = 'supervisor' and p.email = 'supervisor@dag.test';
  select p.id into sup2 from public.profiles p where p.role = 'supervisor' and p.company_id = (select company_id from public.profiles where id = sup) and p.id <> sup limit 1;
  select id into s1 from public.sites where company_id = (select company_id from public.profiles where id = sup) order by name limit 1;
  select id into s2 from public.sites where company_id = (select company_id from public.profiles where id = sup) order by name offset 1 limit 1;
  select id into other_site from public.sites where company_id <> (select company_id from public.profiles where id = sup) limit 1;

  -- Como admin
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  set local role authenticated;
  n := public.set_supervisor_sites(sup2, array[s1, s2]);
  r := r || 'admin asigna 2: ' || case when n = 2 then 'ok' else 'FALLA ' || n end;
  n := public.set_supervisor_sites(sup2, array[s1]);
  r := r || ' | admin quita 1: ' || case when n = 1 then 'ok' else 'FALLA ' || n end;
  n := public.set_site_supervisors(s2, array[sup, sup2]);
  r := r || ' | desde el sitio: ' || case when n = 2 then 'ok' else 'FALLA ' || n end;
  r := r || ' | lista del sitio: ' || case when (select count(*) from public.site_supervisors(s2)) = 2 then 'ok' else 'FALLA' end;
  if other_site is not null then
    begin
      perform public.set_supervisor_sites(sup2, array[other_site]);
      r := r || ' | sitio de otra empresa: FALLA (pasó)';
    exception when others then r := r || ' | sitio de otra empresa: ok';
    end;
  end if;
  begin
    perform public.save_site_emergency(s1, '[{"kind":"police","label":"PNC","phone":"7761-1234 / 7761-5678"}]'::jsonb);
    r := r || ' | dos números en una fila: FALLA (pasó)';
  exception when others then r := r || ' | dos números en una fila: ' || case when sqlerrm like '%un solo número%' then 'ok' else 'FALLA ' || sqlerrm end;
  end;
  perform public.save_site_emergency(s1, '[{"kind":"police","label":"P","phone":"+502 7761-1234"},{"kind":"fire","label":"Bomberos","phone":"122"}]'::jsonb);
  r := r || ' | número con +502 y nombre corto: ' ||
       case when exists (select 1 from public.site_emergency_numbers where site_id = s1 and active and label = 'Policía' and phone = '+50277611234') then 'ok' else 'FALLA' end;

  -- Como supervisor: no puede asignar
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    perform public.set_supervisor_sites(sup, array[s1, s2]);
    r := r || ' | supervisor se asigna: FALLA (pasó)';
  exception when others then r := r || ' | supervisor se asigna: ok';
  end;
  raise exception 'RESULTADO: %', r;
end $$;
