-- EL JUEZ de las estancias: cómo se deducía quién tenía y quién cubría un puesto antes de docs/disenos/quien-esta-en-el-puesto.md, tal como
-- estaba publicado, sin el tope de 12 horas de quien cubre, que quitó la regla base 28. La base ya no lo tiene; se queda aquí para que las pruebas de todos los órdenes tengan contra qué comparar lo guardado.
CREATE OR REPLACE FUNCTION est.antes_tenia(p_post uuid)
 RETURNS TABLE(reception_id uuid, guard_id uuid, since timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER ROWS 3
 SET search_path TO ''
AS $function$
  select l.id, l.actor_id, l.created_at
    from public.site_posts sp
    cross join lateral (
      select distinct on (h.actor_id) h.id, h.post_id, h.kind, h.actor_id, h.created_at
        from public.post_handovers h
       where h.site_id = sp.site_id and h.kind in ('reception', 'delivery') and h.actor_id is not null
         and h.created_at > reloj.now() - interval '15 days'
       order by h.actor_id, h.created_at desc, h.id desc) l
   where sp.id = p_post and l.post_id = p_post and l.kind = 'reception'
     and not exists (select 1 from public.post_holder_ends e where e.reception_id = l.id)
   order by l.created_at desc, l.id desc
$function$;
CREATE OR REPLACE FUNCTION est.antes_cubria(p_post uuid)
 RETURNS TABLE(event_id uuid, shift_id uuid, user_id uuid, since timestamp with time zone, ends_at timestamp with time zone, left_at timestamp with time zone, gone_at timestamp with time zone, inside_at timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER ROWS 2
 SET search_path TO ''
AS $function$
  -- materialized: primero las coberturas de este sitio, después las funciones (se llama en cada vuelta del reloj, por cada puesto).
  with k as materialized (
    select e.id as event_id, sh.id as shift_id, sh.site_id, e.covered_by as user_id, a.happened_at as since, sh.ends_at, e.cover_kind = 'guard' as sent, e.happened_at as sent_at
      from public.site_posts sp
      join public.shifts sh on sh.site_id = sp.site_id
      join public.shift_events e on e.shift_id = sh.id and e.event = 'covered'
      join public.shift_events a on a.event = 'cover_arrived' and a.ref_id = e.id
     where sp.id = p_post)
  select k.event_id, k.shift_id, k.user_id, k.since, k.ends_at, g.left_at, g.gone_at,
         coalesce(f.outside_since, f.last_fix_at)  -- la última vez que se supo que estaba adentro
    from k
    join public.profiles p on p.id = k.user_id
    -- El guarda enviado reporta como guarda; el supervisor y el administrador, por su propio latido.
    left join lateral (
      select c.last_fix_at, c.outside_since, c.by_phone from private.cover_presence c
       where not k.sent and c.user_id = k.user_id and c.site_id = k.site_id and c.last_fix_at >= k.since
      union all
      select greatest(b.last_beat_at, k.since), case when b.last_beat_at >= k.since then b.outside_since end, true
        from (select 1) o left join public.guard_presence b on b.guard_id = k.user_id and b.site_id = k.site_id
       where k.sent) f on true
    cross join lateral private.presence_rule('silent', k.site_id) l
    left join lateral (
      select v.left_at, v.gone_at from (values
        (1, not p.active, coalesce(f.last_fix_at, k.since), coalesce(f.last_fix_at, k.since)),
        (2, f.outside_since is not null, f.outside_since, f.outside_since),
        (3, f.by_phone and f.last_fix_at <= reloj.now() - make_interval(secs => l.red_s), f.last_fix_at, f.last_fix_at + make_interval(secs => l.red_s)),
        (4, k.ends_at <= reloj.now() and coalesce(f.last_fix_at, k.since) <= reloj.now() - interval '5 minutes',
            greatest(k.ends_at + interval '5 minutes', f.last_fix_at), greatest(k.ends_at, f.last_fix_at) + interval '5 minutes')
      ) v(ord, applies, left_at, gone_at) where v.applies order by v.ord limit 1) g on true
   where private.shift_post(k.shift_id) = p_post and private.cover_open(k.event_id)
     -- El guarda enviado cuenta por su llegada hasta que recibe el puesto (desde ahí lo tiene él) o recibe otro.
     and not (k.sent and exists (select 1 from public.post_handovers h where h.actor_id = k.user_id
                                    and (h.post_id = p_post and h.created_at >= k.sent_at or h.kind = 'reception' and h.created_at >= k.since)))
$function$;
