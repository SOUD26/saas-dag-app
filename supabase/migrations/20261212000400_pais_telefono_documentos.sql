-- País por empresa, parte 2: código de país del teléfono y documentos según el país.
-- Solo agrega. Las empresas existentes (todas Guatemala) conservan todo y reciben la tarjeta de salud.
-- Agregar un país = una fila en countries (+ sus tipos de documento con country_code); sin APK nuevo.

alter table public.countries
  add column if not exists dial_code text check (dial_code ~ '^[0-9]{1,3}$'),
  add column if not exists phone_digits smallint check (phone_digits between 6 and 12);

update public.countries set dial_code = '502', phone_digits = 8 where code = 'GT';

-- Costa Rica: se ofrece al crear empresa. Sin reglas de placa todavía (no se inventan): la placa queda sin marcar.
insert into public.countries (code, name, currency, dial_code, phone_digits)
values ('CR', 'Costa Rica', 'CRC', '506', 8)
on conflict (code) do nothing;

-- Tipos de documento: country_code vacío = todos los países; con código = solo empresas de ese país.
alter table public.document_types
  add column if not exists country_code text references public.countries(code);

-- Lo propio de Guatemala (DIGESSP, DIGECAM, SAT) deja de ofrecerse a empresas de otro país.
update public.document_types set country_code = 'GT'
 where key in ('digessp_credential', 'weapon_license', 'digessp_license', 'digecam_authorization', 'rtu')
   and country_code is null;

create or replace function private.seed_document_types(p_company uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_country text := coalesce((select c.country_code from public.companies c where c.id = p_company), 'GT');
begin
  perform set_config('app.seeding_types', 'on', true);
  insert into public.document_types (company_id, key, name, applies_to, roles, has_expiry, required, sort_order, country_code)
  select p_company, v.key, v.name, v.applies_to, v.roles::public.app_role[], v.has_expiry, v.required, v.sort_order, v.country_code
  from (values
    ('dpi',                   'DPI',                                     'staff',   '{company_admin,supervisor,guard}', true,  true,  10,  null),
    ('digessp_credential',    'Credencial de agente (DIGESSP)',          'staff',   '{supervisor,guard}',               true,  false, 20,  'GT'),
    ('weapon_license',        'Licencia de portación de arma (DIGECAM)', 'staff',   '{supervisor,guard}',               true,  false, 30,  'GT'),
    ('criminal_record',       'Antecedentes penales',                    'staff',   '{company_admin,supervisor,guard}', true,  false, 40,  null),
    ('police_record',         'Antecedentes policíacos',                 'staff',   '{company_admin,supervisor,guard}', true,  false, 50,  null),
    ('training',              'Curso de capacitación de agente',         'staff',   '{supervisor,guard}',               false, false, 60,  null),
    ('driver_license',        'Licencia de vehículo (tipo A, B o C)',    'staff',   '{supervisor,guard}',               true,  false, 70,  null),
    ('motorcycle_license',    'Licencia de moto (tipo M)',               'staff',   '{supervisor,guard}',               true,  false, 75,  null),
    ('health_card',           'Tarjeta de salud',                        'staff',   '{company_admin,supervisor,guard}', true,  false, 80,  'GT'),
    ('social_security',       'Seguro social (CCSS)',                    'staff',   '{company_admin,supervisor,guard}', false, false, 85,  'CR'),
    ('digessp_license',       'Licencia de operación (DIGESSP)',         'company', '{}',                               true,  true,  10,  'GT'),
    ('legal_rep_appointment', 'Nombramiento del representante legal',    'company', '{}',                               true,  false, 20,  null),
    ('commerce_patent',       'Patente de comercio',                     'company', '{}',                               false, false, 30,  null),
    ('rtu',                   'RTU (SAT)',                               'company', '{}',                               false, false, 40,  'GT'),
    ('digecam_authorization', 'Autorización de armas de la empresa (DIGECAM)', 'company', '{}',                         true,  false, 50,  'GT'),
    ('insurance',             'Póliza de seguro o fianza',               'company', '{}',                               true,  false, 60,  null),
    ('service_contract',      'Contrato de servicio',                    'client',  '{}',                               false, false, 10,  null)
  ) as v(key, name, applies_to, roles, has_expiry, required, sort_order, country_code)
  where v.country_code is null or v.country_code = v_country
  on conflict do nothing;
  perform set_config('app.seeding_types', 'off', true);
end $$;

-- Las empresas existentes reciben lo que les falte (la tarjeta de salud de Guatemala).
select private.seed_document_types(id) from public.companies;

-- Si el súper admin cambia el país de una empresa, se le suman los tipos del país nuevo (los viejos no se borran).
create or replace function private.companies_country_seed() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform private.seed_document_types(new.id);
  return null;
end $$;
drop trigger if exists trg_companies_country_seed on public.companies;
create trigger trg_companies_country_seed after update of country_code on public.companies
  for each row when (new.country_code is distinct from old.country_code)
  execute function private.companies_country_seed();

-- País de quien llama: ahora también el código y el largo del teléfono.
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
                                    'plate_rules', k.plate_rules, 'dial_code', k.dial_code, 'phone_digits', k.phone_digits)
            from public.companies c join public.countries k on k.code = c.country_code
           where c.id = v_company);
end $$;
revoke all on function public.my_country() from public, anon;
grant execute on function public.my_country() to authenticated;
