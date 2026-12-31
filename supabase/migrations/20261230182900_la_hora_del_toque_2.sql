-- Paso 2 de 2 (el 1 es 20261230181700_la_hora_del_toque_1.sql). Se borra lo viejo.
-- Diseño: docs/disenos/la-hora-del-toque.md. Ya nadie llama a estas funciones: solo podía hacerlo algo que empezó antes del paso 1.

-- ───────────────────────── 1. Que termine lo que venía de antes ─────────────────────────
do $$
declare
  v_antes text[];
begin
  select array_agg(l.virtualtransaction) into v_antes
    from pg_locks l join pg_stat_activity s on s.pid = l.pid
   where l.locktype = 'virtualxid' and l.granted and l.virtualxid = l.virtualtransaction
     and l.pid <> pg_backend_pid() and s.datname = current_database() and s.backend_type <> 'autovacuum worker';
  for i in 1..600 loop
    if not exists (select 1 from pg_locks l where l.locktype = 'virtualxid' and l.granted and l.virtualxid = l.virtualtransaction
                                              and l.virtualtransaction = any (v_antes)) then return; end if;
    perform pg_sleep(0.1);
  end loop;
  raise exception 'Algo que empezó antes de publicar no terminó en un minuto: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;

-- ───────────────────────── 2. Fuera lo viejo ─────────────────────────
drop function private.beat_settle(uuid, boolean);
drop function private.cover_auto_arrive(uuid, timestamptz, double precision, double precision, real, boolean, boolean);
drop function private.device_time_stale(timestamptz);
drop function private.device_time(timestamptz);
drop function private.is_offline(timestamptz);
drop function private.entry_at(timestamptz, jsonb, timestamptz);

-- private.beat_finish termina lo que quedó a medias y no sabe si el latido entró tarde: quien no sabe, no marca una llegada.
CREATE OR REPLACE FUNCTION private.beat_settle(p_id uuid, p_live boolean, p_late boolean default true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  b public.guard_beats%rowtype;
  gp public.guard_presence%rowtype;
  v_phone text;
begin
  select * into b from public.guard_beats where id = p_id;
  if p_live then
    perform private.cover_arrive_lock(b.guard_id, null);
    -- De quién es el turno se decide aquí, con la fila tomada. Lo que se preguntó antes solo sirvió para no guardar un latido ajeno.
    perform 1 from private.guard_duty_phone where guard_id = b.guard_id for update;
    v_phone := private.duty_phone_says(b.guard_id, b.phone_key, b.inside_site);
    if v_phone <> 'mine' then
      v_phone := private.duty_phone_check(b.guard_id, b.phone_key, b.inside_site);
      if v_phone = 'other_phone' then
        return jsonb_build_object('ok', true, 'stored', false, 'other_phone', true,
                                  'since', (select x.duty_since from private.guard_duty_phone x where x.guard_id = b.guard_id));
      end if;
    end if;
    select * into gp from public.guard_presence where guard_id = b.guard_id and happened_at = b.happened_at;
    if found then  -- solo si sigue siendo el último: un latido atrasado no marca la llegada
      perform private.cover_auto_arrive(b.guard_id, b.happened_at, gp.lat, gp.lng, b.accuracy_m, b.is_mocked, false, p_late);
    end if;
  end if;
  update public.guard_beats set settled = true where id = b.id and not settled;
  if not found then return null; end if;
  if p_live then
    begin perform private.presence_check(b.guard_id);
    exception when others then perform private.server_error('presence_check', sqlerrm); end;
    if b.phone_key is not null and b.perms <> '{}'::jsonb then
      update public.company_phones f set ready = b.perms, ready_at = now(), last_seen_at = now()
       where f.company_id = b.company_id and f.phone_key = b.phone_key;
    end if;
  end if;
  perform private.location_flag(b.company_id, b.site_id, b.guard_id, 'guard', 'latido', b.accuracy_m, b.is_mocked, b.happened_at);
  if b.slept_s is not null then
    perform private.phone_sleep_check(b.guard_id, b.company_id, b.site_id, b.happened_at, b.slept_s, b.battery_pct, b.perms);
  end if;
  if not p_live then return null; end if;
  -- 'missing': qué le falta al teléfono, para que la pantalla del guarda lo diga con las mismas palabras del tablero.
  -- 'on_post': ¿el guarda tiene un puesto recibido AHORA? (la misma regla del tablero, private.guard_duty_now). El
  -- servicio de turno del teléfono solo corre con un puesto recibido; si el puesto ya es de otro (relevo en otro
  -- teléfono, turno cerrado desde la web) y la app está cerrada, con esto se apaga solo: fuera del turno el
  -- teléfono no sigue leyendo ni mandando la ubicación. (El horario ±30 min sigue contando para guardar el latido.)
  return jsonb_build_object('ok', true, 'stored', true, 'taken_over', v_phone = 'taken_over',
                            'missing', to_jsonb(private.guard_perms_missing(b.perms)),
                            'on_post', private.guard_duty_now(b.guard_id) is not null or exists (select 1 from private.cover_on_way(b.guard_id)));
end $function$;

