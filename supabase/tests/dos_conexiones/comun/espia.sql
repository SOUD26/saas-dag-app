-- Espía: solo en una COPIA de la base de pruebas. Anota cada candado que toma cada operación, con la cadena de llamadas,
-- y dice si va hacia atrás o si escribe sin tenerlo. El orden: fila del sitio, (sitio, candado, puesto), turnos, alerta, numeración.
create schema espia;
create table espia.tiene (tx bigint, paso int, sitio uuid, clave text, propia boolean default false, n bigserial) with (autovacuum_enabled = false);
create index on espia.tiene (tx);
create table espia.vio (tx bigint, puerta text, tipo text, camino text, veredicto text, detalle text) with (autovacuum_enabled = false);
create function espia.camino() returns text language plpgsql as $$
declare c text; r text[] := '{}'; m text[];
begin
  get diagnostics c = pg_context;
  for m in select regexp_matches(c, '(?:PL/pgSQL function|SQL function) "?([\w.]+)', 'g') loop
    if m[1] !~ '^espia\.' and m[1] !~ '^cruces\.' and m[1] <> 'inline_code_block' then r := regexp_replace(m[1], '^(public|private)\.', '') || r; end if;
  end loop;
  return array_to_string(r, ' > ');
end $$;
create function espia.on() returns boolean language sql as $$ select coalesce(current_setting('espia.puerta', true), '') <> '' $$;
-- p_paso: 1 fila del sitio, 2 candado, 3 puesto, 5 turnos, 6 alerta, 7 numeración
create function espia.toma(p_paso int, p_claves text[], p_espera boolean default true) returns void language plpgsql security definer as $$
declare k text; t bigint := txid_current(); v_s uuid; v_ver text; v_det text; h record;
begin
  if not espia.on() then return; end if;
  p_claves := array_remove(p_claves, null);  -- pedir el candado de ningún sitio no toma nada
  if cardinality(coalesce(p_claves, '{}')) = 0 then
    insert into espia.vio values (t, current_setting('espia.puerta'), p_paso::text, espia.camino(), 'nada', null); return; end if;
  for k in select x from unnest(p_claves) x left join public.site_posts sp on p_paso = 3 and sp.id::text = x order by sp.site_id, x loop
    if exists (select 1 from espia.tiene e where e.tx = t and e.paso = p_paso and e.clave = k) then v_ver := 'ya la tenía'; v_det := null;
    else
      v_s := case p_paso when 1 then k::uuid when 2 then k::uuid when 3 then (select site_id from public.site_posts where id::text = k) end;
      select * into h from espia.tiene e where e.tx = t and not e.propia and case
          when p_paso in (2, 3) then e.paso > 3 or (e.paso in (2, 3) and (e.sitio, e.paso, e.clave) > (v_s, p_paso, k))
          when p_paso = 1 then e.paso > 1 or e.clave > k
          when p_paso = 6 then e.paso >= 6
          else e.paso > p_paso end order by e.paso desc limit 1;
      v_ver := case when not found then 'en orden' when not p_espera then 'no espera' when p_paso = 6 then 'otra alerta' else 'ATRÁS' end;
      v_det := case when v_ver in ('ATRÁS', 'otra alerta') then 'tenía ' || h.paso || ' ' || h.clave || ', toma ' || k end;
      insert into espia.tiene (tx, paso, sitio, clave) values (t, p_paso, v_s, k);
    end if;
    insert into espia.vio values (t, current_setting('espia.puerta'), p_paso::text, espia.camino(), v_ver, v_det);
  end loop;
end $$;
create function espia.fila() returns trigger language plpgsql security definer as $$
declare j jsonb; p int := case tg_table_name when 'sites' then 1 when 'site_posts' then 3 when 'alerts' then 6 end;
        v_sitio uuid; v_puesto uuid; ok boolean;
begin
  if not espia.on() then return coalesce(new, old); end if;
  j := to_jsonb(coalesce(new, old));
  if tg_op = 'INSERT' and p is not null then
    if tg_when = 'AFTER' then insert into espia.tiene (tx, paso, sitio, clave, propia) values (txid_current(), p, case p when 1 then new.id when 3 then (j ->> 'site_id')::uuid end, new.id::text, true);
      if p = 1 then insert into espia.tiene (tx, paso, sitio, clave, propia) values (txid_current(), 2, new.id, new.id::text, true); end if; end if;
  elsif p is not null then perform espia.toma(p, array[j ->> 'id']); end if;
  if tg_table_name = 'shift_events' and j ->> 'event' not in ('covered', 'cover_arrived', 'cover_ended') then return coalesce(new, old); end if;
  if tg_table_name in ('sites', 'alerts') then return coalesce(new, old); end if;
  v_puesto := case when tg_table_name = 'site_posts' then (j ->> 'id')::uuid else (j ->> 'post_id')::uuid end;
  v_sitio := coalesce((j ->> 'site_id')::uuid, (select site_id from public.site_posts where id = v_puesto),
                      (select site_id from public.shift_events where id = (j ->> 'event_id')::uuid),
                      (select h.site_id from public.post_handovers h where h.id = (coalesce(j ->> 'reception_id', j ->> 'handover_id'))::uuid));
  ok := exists (select 1 from espia.tiene e where e.tx = txid_current() and (e.paso = 2 and e.sitio = v_sitio
                or e.paso = 3 and (e.clave = v_puesto::text or v_puesto is null and e.sitio = v_sitio)));
  insert into espia.vio values (txid_current(), current_setting('espia.puerta'), lower(tg_op) || ' ' || tg_table_name, espia.camino(), case when ok then 'con candado' else 'SIN CANDADO' end,
                                case when not ok then left(j::text, 200) end);
  return coalesce(new, old);
end $$;
do $$ declare t text; begin
  foreach t in array array['sites','site_posts','alerts','shift_events','shift_coverages','shift_cover_eta','post_handovers','post_holder_ends','guard_sites','supervisor_sites','guard_temp_assignments'] loop
    if to_regclass('public.' || t) is not null then
      execute format('create trigger "AAA_espia_a" before update or delete on public.%I for each row execute function espia.fila()', t);
      execute format('create trigger "AAA_espia_b" after insert on public.%I for each row execute function espia.fila()', t);
    else raise notice 'no existe %', t; end if;
  end loop;
end $$;
-- Las dueñas avisan antes de tomar.
do $$ declare f record; s text; begin
  for f in select p.oid, p.proname, pg_get_functiondef(p.oid) d from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private'
       and p.proname in ('post_person_lock', 'site_rows_lock', 'cover_lock', 'posts_lock', 'next_case_no') loop
    s := case f.proname when 'post_person_lock' then 'perform espia.toma(0, array[p_guard::text]);' when 'site_rows_lock' then 'perform espia.toma(1, array(select x::text from unnest(p_sites) x where x is not null));'
      when 'cover_lock' then 'perform espia.toma(2, array[p_site::text], p_wait);'
      when 'posts_lock' then 'perform espia.toma(3, array(select sp.id::text from public.site_posts sp where sp.id = any(p_posts)), p_wait);'
      else 'perform espia.toma(7, array[''n''], p_wait);' end;
    execute regexp_replace(f.d, '\mbegin\M', 'begin ' || replace(s, '\', '\\'), '');
  end loop;
  execute $x$create or replace function private.shift_write_lock(p_company uuid) returns void language plpgsql set search_path to '' as
   $b$ begin perform espia.toma(5, array[p_company::text]); perform pg_advisory_xact_lock(hashtextextended('shift-company:' || p_company::text, 0)); end $b$ $x$;
end $$;
grant usage on schema espia to public; grant execute on all functions in schema espia to public;
