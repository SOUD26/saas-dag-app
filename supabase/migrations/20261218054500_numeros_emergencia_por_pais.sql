-- Números de emergencia por país (2026-12-18). Aditivo.
-- countries.emergency_numbers (ya existía, vacía) pasa a llevar los números nacionales: [{kind, label, phone}].
-- La app los toma de my_country según el país de la empresa; nada queda fijo en el código salvo el respaldo de Guatemala.
update public.countries set emergency_numbers = jsonb_build_array(
  jsonb_build_object('kind', 'police',  'label', 'Policía (PNC)',                    'phone', '110'),
  jsonb_build_object('kind', 'fire',    'label', 'Bomberos Voluntarios (ambulancia)', 'phone', '122'),
  jsonb_build_object('kind', 'fire',    'label', 'Bomberos Municipales',              'phone', '123'),
  jsonb_build_object('kind', 'medical', 'label', 'Cruz Roja',                         'phone', '125')
) where code = 'GT';

-- Costa Rica: solo el número de emergencias, para que ya esté cuando se active el país. Va INACTIVO (no se ofrece al
-- crear empresas): sus reglas legales, de documentos y placas se cargan después, con revisión de abogado.
insert into public.countries (code, name, active, dial_code, phone_digits, emergency_numbers)
values ('CR', 'Costa Rica', false, '506', 8,
        jsonb_build_array(jsonb_build_object('kind', 'police', 'label', 'Emergencias (911)', 'phone', '911')))
on conflict (code) do update set emergency_numbers = excluded.emergency_numbers
  where public.countries.emergency_numbers = '[]'::jsonb;

create or replace function public.my_country() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_company uuid;
  v_uid uuid := (select auth.uid());
begin
  select p.company_id into v_company from public.profiles p where p.id = v_uid and p.active;
  if v_company is null then
    select d.company_id into v_company from public.devices d
     where d.auth_user_id = v_uid and d.kind = 'gate' and d.active limit 1;
  end if;
  if v_company is null then return null; end if;
  return (select jsonb_build_object('code', k.code, 'name', k.name, 'currency', k.currency,
                                    'plate_rules', k.plate_rules, 'dial_code', k.dial_code, 'phone_digits', k.phone_digits,
                                    'emergency_numbers', k.emergency_numbers)
            from public.companies c join public.countries k on k.code = c.country_code
           where c.id = v_company);
end $$;
revoke all on function public.my_country() from public, anon;
grant execute on function public.my_country() to authenticated;
