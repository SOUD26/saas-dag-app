-- Una sola regla de hora (auditoría 2026-12-19, falla 5): todo aviso del servidor escribe la hora con private.hora,
-- en el formato de la empresa y con fecha si no es de hoy. Datos propios; se deshace sola (INFORME). Esperado: todo "ok".
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;

do $$
declare
  c12 uuid := gen_random_uuid(); c24 uuid := gen_random_uuid(); s uuid := gen_random_uuid(); u uuid := gen_random_uuid();
  r text := ''; v text; hoy date := (now() at time zone private.photo_tz())::date;
  tarde timestamptz; manana timestamptz; ayer timestamptz;
begin
  insert into public.companies (id, name, time_format) values (c12, 'Empresa Hora 12', '12h'), (c24, 'Empresa Hora 24', '24h');
  tarde := (hoy + time '17:05') at time zone private.photo_tz();
  manana := (hoy + time '05:14') at time zone private.photo_tz();
  ayer := (hoy - 6 + time '09:42') at time zone private.photo_tz();

  r := pg_temp.t(r, 'A1 12 h, tarde', private.hora(c12, tarde) = '5:05 PM');
  r := pg_temp.t(r, 'A2 12 h, madrugada', private.hora(c12, manana) = '5:14 AM');
  r := pg_temp.t(r, 'A3 24 h', private.hora(c24, tarde) = '17:05' and private.hora(c24, manana) = '05:14');
  r := pg_temp.t(r, 'A4 otro día lleva fecha', private.hora(c12, ayer) = to_char(hoy - 6, 'DD/MM') || ' 9:42 AM'
                                              and private.hora(c24, ayer) = to_char(hoy - 6, 'DD/MM') || ' 09:42');
  r := pg_temp.t(r, 'A4 de hace un año, también el año', private.hora(c12, ayer - interval '1 year') = to_char(ayer - interval '1 year', 'DD/MM/YYYY') || ' 9:42 AM');
  r := pg_temp.t(r, 'A5 sin momento no inventa', private.hora(c12, null::timestamptz) is null);
  r := pg_temp.t(r, 'A6 hora del día sin fecha', private.hora(c12, time '18:30') = '6:30 PM' and private.hora(c24, time '18:30') = '18:30');
  r := pg_temp.t(r, 'A7 empresa desconocida: 24 h', private.hora(gen_random_uuid(), tarde) = '17:05');

  -- Nadie más arma la hora por su cuenta: solo private.hora_formato conoce el formato.
  select string_agg(n.nspname || '.' || p.proname, ', ') into v
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in ('public', 'private') and p.prosrc ~ 'HH(24|12):MI' and p.proname <> 'hora_formato';
  r := pg_temp.t(r, 'B1 ninguna función escribe la hora a mano' || coalesce(' (' || v || ')', ''), v is null);

  -- Un aviso real, de punta a punta: ubicación imprecisa en empresa de 12 h y de 24 h.
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, username) values (u, c12, 'guard', 'Guarda Hora', 'guardahora1');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, c12, 'Sitio Hora', 14.6, -90.5, 100);
  perform private.location_flag(c12, s, u, 'guard', 'inicio de turno', 900, false, tarde);
  select detail into v from public.alerts where site_id = s order by created_at desc limit 1;
  r := pg_temp.t(r, 'C1 el aviso sale en 12 h (' || coalesce(v, 'sin aviso') || ')', v like '%5:05 PM%' and v not like '%17:05%');

  raise exception E'\nINFORME:%', r;
end $$;
