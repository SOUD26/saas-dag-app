-- La puerta del cuaderno, como la usa un teléfono (docs/disenos/la-puerta-del-cuaderno.md). La usan las pruebas puerta_*.sql y las de dos_conexiones.
-- Si la base no tiene la puerta, cada pregunta contesta "no existe": la prueba falla por la regla y no por un error suelto.
create schema puerta;
create function puerta.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function puerta.como(u uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', case when u is null then '{"role":"anon"}' else json_build_object('sub', u, 'role', 'authenticated')::text end, true);
  execute case when u is null then 'set local role anon' else 'set local role authenticated' end;
end $f$;
-- Lo que diga una consulta, como texto. Nulo si la base no la conoce.
create function puerta.dice(q text) returns text language plpgsql as $f$
declare v text;
begin
  execute q into v; return v;
exception when undefined_function or undefined_table or undefined_column then return null;
end $f$;
-- Entra en un teléfono hace p_hace y recibe su llave.
create function puerta.llave(p_u uuid, p_tel uuid, p_hace interval default '10 hours') returns text language plpgsql as $f$
declare v text;
begin
  perform puerta.como(p_u);
  begin
    execute 'select public.note_key_issue($1, $2, $3)' into v using p_tel, now() - p_hace, jsonb_build_object('age_s', extract(epoch from p_hace));
  exception when undefined_function then v := null; end;
  execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
  return v;
end $f$;
-- Lo de hace p_hace, contado por el teléfono. "Solo contacto": el teléfono se reinició y no hay contador.
create function puerta.contador(p_hace interval) returns jsonb language sql stable as $f$ select jsonb_build_object('age_s', extract(epoch from p_hace)) $f$;
create function puerta.contacto(p_hace interval) returns jsonb language sql stable as $f$ select jsonb_build_object('sent', now(), 'good_at', now() - p_hace) $f$;
-- Una anotación: con la sesión de p_u, o como visitante con la llave.
create function puerta.manda(p_u uuid, p_key text, p_id uuid, p_kind text, p_data jsonb, p_hace interval, p_clock jsonb default null, p_owner uuid default null) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform puerta.como(case when p_key is null then p_u end);
  begin
    execute 'select public.note_send($1, $2, $3, $4, $5, $6, $7)' into j using p_id, p_kind, p_data, now() - p_hace, p_clock, p_key, p_owner;
  exception when undefined_function then j := '{"answer":"no existe"}';
    when query_canceled or others then j := jsonb_build_object('answer', 'error', 'code', sqlstate, 'reason', sqlerrm); end;
  execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
  return j;
end $f$;
create function puerta.pide_foto(p_u uuid, p_key text, p_id uuid, p_kind text, p_data jsonb, p_hace interval, p_clock jsonb default null) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform puerta.como(case when p_key is null then p_u end);
  begin
    execute 'select public.note_photo_open($1, $2, $3, $4, $5, $6)' into j using p_id, p_kind, p_data, now() - p_hace, p_clock, p_key;
  exception when undefined_function then j := '{"answer":"no existe"}';
    when query_canceled or others then j := jsonb_build_object('answer', 'error', 'code', sqlstate, 'reason', sqlerrm); end;
  execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
  return j;
end $f$;
create function puerta.persona(p_co uuid, p_role public.app_role, p_nombre text) returns uuid language plpgsql as $f$
declare u uuid := gen_random_uuid(); cl uuid;
begin
  if p_role in ('client', 'resident') then insert into public.clients (company_id, name) values (p_co, p_nombre) returning id into cl; end if;
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, client_id, role, full_name, username, email)
  values (u, p_co, cl, p_role, p_nombre, case when p_role = 'guard' then 'g' || left(replace(u::text, '-', ''), 12) end, case when p_role <> 'guard' then u || '@prueba.invalid' end);
  return u;
end $f$;
-- Juan, guarda del mismo sitio que ese caso.
create function puerta.otro_guarda(c latido.caso, p_nombre text default 'Juan') returns uuid language plpgsql as $f$
declare u uuid := puerta.persona(c.co, 'guard', p_nombre);
begin
  insert into public.guard_sites (guard_id, site_id, company_id) values (u, c.s, c.co);
  return u;
end $f$;
create function puerta.novedad(c latido.caso, p_id uuid, p_texto text default 'La puerta quedó abierta') returns jsonb language sql as $f$
  select jsonb_build_object('p_id', p_id, 'p_site_id', c.s, 'p_post_id', c.po, 'p_category', 'novedad', 'p_body', p_texto, 'p_device_id', null, '_label', 'Novedad', '_site', c.s) $f$;
create function puerta.modulos(p_co uuid) returns void language sql as $f$
  insert into public.company_modules (company_id, module, enabled) select p_co, key, true from public.modules where not always_on
    on conflict (company_id, module) do update set enabled = true $f$;
create function puerta.constancias(p_ref uuid) returns int language sql as $f$ select count(*)::int from private.note_receipts where ref_id = p_ref $f$;
-- "Aplicar", "Dejarlo sin aplicar" y la lista, con la sesión de p_u (docs/disenos/aplicar-lo-que-no-entro.md).
create function puerta.toca(p_u uuid, p_sql text, p_id uuid, p_why text default null) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform puerta.como(p_u);
  begin
    if p_why is null then execute p_sql into j using p_id; else execute p_sql into j using p_id, p_why; end if;
  exception when undefined_function then j := '{"answer":"no existe"}';
    when query_canceled or others then j := jsonb_build_object('answer', 'error', 'code', sqlstate, 'message', sqlerrm); end;
  execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
  return j;
end $f$;
create function puerta.aplica(p_u uuid, p_id uuid) returns jsonb language sql as $f$ select puerta.toca(p_u, 'select public.note_apply($1)', p_id) $f$;
create function puerta.deja(p_u uuid, p_id uuid, p_why text) returns jsonb language sql as $f$ select puerta.toca(p_u, 'select public.note_leave($1, $2)', p_id, p_why) $f$;
-- Los renglones que ve p_u, por id. Con p_turno, los de ese turno; con p_hechos, los resueltos.
create function puerta.lista(p_u uuid, p_turno uuid default null, p_hechos boolean default false) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform puerta.como(p_u);
  begin
    execute 'select coalesce(jsonb_object_agg(t.id, to_jsonb(t)), ''{}'') from public.notes_to_review(null, $1, $2) t' into j using p_turno, p_hechos;
  exception when undefined_function then j := null; end;
  execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
  return j;
end $f$;
-- Lo que manda el teléfono al iniciar turno y al firmar un acta.
create function puerta.inicio(c latido.caso, p_id uuid) returns jsonb language sql as $f$
  select jsonb_build_object('p_client_id', p_id, 'p_site_id', c.s, 'p_kind', 'shift_start', 'p_method', 'password_fallback', 'p_lat', 14.6, 'p_lng', -90.5, 'p_accuracy_m', 10,
    'p_fallback_reason', 'prueba', 'p_phone_key', c.k, '_label', 'Inicio de turno') $f$;
create function puerta.acta(c latido.caso, p_id uuid, p_kind text) returns jsonb language sql as $f$
  select jsonb_build_object('p_client_id', p_id, 'p_post_id', c.po, 'p_kind', p_kind, 'p_items', '[]'::jsonb, 'p_orders_seen', true, 'p_phone_key', c.k, '_label', 'Relevo') $f$;
