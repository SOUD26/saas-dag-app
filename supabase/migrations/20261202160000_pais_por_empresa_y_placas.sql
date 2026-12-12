-- País por empresa + reglas por país (placas hoy; documento, moneda y emergencias quedan reservados).
-- Solo agrega: no cambia ni borra nada existente. Las empresas que ya existen quedan en Guatemala.
-- Agregar un país nuevo = insertar una fila en public.countries (sin APK nuevo).

create table if not exists public.countries (
  code text primary key check (code ~ '^[A-Z]{2}$'),            -- ISO 3166-1 alfa-2
  name text not null,
  active boolean not null default true,                         -- solo los activos se ofrecen al crear empresas
  currency text,                                                -- reservado: moneda de cobro
  plate_rules jsonb not null default '{}'::jsonb,               -- {"prefixes": {"M": {"kind": "motorcycle", "label": "Moto"}, ...}}
  id_rules jsonb not null default '{}'::jsonb,                  -- reservado: documento de identidad
  emergency_numbers jsonb not null default '[]'::jsonb,         -- reservado: números de emergencia del país
  created_at timestamptz not null default now()
);

alter table public.countries enable row level security;
drop policy if exists countries_select on public.countries;
create policy countries_select on public.countries for select to authenticated using (true);
revoke all on public.countries from anon;
revoke insert, update, delete on public.countries from authenticated; -- se carga por migración

-- Guatemala. kind: 'motorcycle' (moto) o 'vehicle' (carro o camión). Lo que no esté en la lista queda sin marcar.
-- Verificado en varias fuentes públicas: P, A, C, M, U, O, CD, TC. Las demás (CC, MI, TRC) varían según la fuente.
insert into public.countries (code, name, currency, plate_rules)
values ('GT', 'Guatemala', 'GTQ', jsonb_build_object(
  'format', '^([A-Z]{1,3})([0-9]{3}[A-Z]{3})$',
  'prefixes', jsonb_build_object(
    'M',   jsonb_build_object('kind', 'motorcycle', 'label', 'Moto'),
    'P',   jsonb_build_object('kind', 'vehicle', 'label', 'Particular'),
    'C',   jsonb_build_object('kind', 'vehicle', 'label', 'Comercial'),
    'A',   jsonb_build_object('kind', 'vehicle', 'label', 'Alquiler'),
    'U',   jsonb_build_object('kind', 'vehicle', 'label', 'Bus urbano'),
    'O',   jsonb_build_object('kind', 'vehicle', 'label', 'Oficial'),
    'CD',  jsonb_build_object('kind', 'vehicle', 'label', 'Cuerpo diplomático'),
    'CC',  jsonb_build_object('kind', 'vehicle', 'label', 'Cuerpo consular'),
    'MI',  jsonb_build_object('kind', 'vehicle', 'label', 'Misión internacional'),
    'TC',  jsonb_build_object('kind', 'vehicle', 'label', 'Tráiler o remolque'),
    'TRC', jsonb_build_object('kind', 'vehicle', 'label', 'Maquinaria')
  )))
on conflict (code) do nothing;

-- País de la empresa. Las existentes quedan en Guatemala.
alter table public.companies
  add column if not exists country_code text not null default 'GT' references public.countries(code);

-- Solo el súper admin cambia el país de una empresa (el mantenimiento por SQL queda libre).
create or replace function private.companies_country_guard() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.country_code is distinct from old.country_code
     and (select auth.uid()) is not null
     and private.user_role() is distinct from 'super_admin' then
    raise exception 'solo el súper admin cambia el país de la empresa' using errcode = '42501';
  end if;
  return new;
end $$;

drop trigger if exists trg_companies_country_guard on public.companies;
create trigger trg_companies_country_guard before update of country_code on public.companies
  for each row execute function private.companies_country_guard();

-- País y reglas de la empresa de quien llama (guarda o garita). null si no tiene empresa.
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
                                    'plate_rules', k.plate_rules)
            from public.companies c join public.countries k on k.code = c.country_code
           where c.id = v_company);
end $$;

revoke all on function public.my_country() from public, anon;
grant execute on function public.my_country() to authenticated;
