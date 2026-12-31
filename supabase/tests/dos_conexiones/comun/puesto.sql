-- Lo que comparten las pruebas de un puesto: el informe, el estado en un renglón, el teléfono, un turno y los relojes. Va después de
-- reloj.sql y estancias.sql.
create temp table informe (n serial, renglon text);
create function pg_temp.di(p_caso text, p_bien boolean, p_salio text default '') returns void language sql as $$
  insert into informe (renglon) values (p_caso || case when coalesce(p_bien, false) then ': ok' else ' [' || coalesce(p_salio, 'nulo') || ']: FALLA' end) $$;
-- Una hora, en minutos desde el mediodía de la prueba.
create function pg_temp.m(t timestamptz) returns text language sql stable as $$ select coalesce(to_char(extract(epoch from t - est.hora(0)) / 60, 'FM999990'), '-') $$;
-- El estado de un puesto en un renglón: "empty red desde 30; está Ana desde 5; va Sahir hasta 40 tarde".
create function pg_temp.ve(p_puesto text) returns text language sql stable as $$
  select coalesce((select s.state || ' ' || s.level || ' desde ' || pg_temp.m(s.since) || case when s.no_shift then ' sin turno' else '' end
      || coalesce('; está ' || (select string_agg((p ->> 'name') || case when (p ->> 'cover')::boolean then ' cubriendo' else '' end || ' desde ' || pg_temp.m((p ->> 'since')::timestamptz)
                                                  || coalesce(' (' || (p ->> 'away') || ')', ''), ', ') from jsonb_array_elements(s.people) p), '')
      || coalesce('; va ' || (s.coming ->> 'name') || ' hasta ' || pg_temp.m((s.coming ->> 'until')::timestamptz) || case when (s.coming ->> 'late')::boolean then ' tarde' else '' end, '')
    from private.post_state(est.i(p_puesto)) s), 'sin estado') $$;
create function pg_temp.es(p_caso text, p_puesto text, p_espera text) returns void language plpgsql as $$
declare v text := pg_temp.ve(p_puesto); begin perform pg_temp.di(p_caso, v = p_espera, v); end $$;
-- El teléfono de un guarda: reporta ahora, o por última vez en el minuto p_ultimo; fuera del sitio desde p_fuera.
create function pg_temp.late(p_quien text, p_sitio text default 'Casa', p_ultimo numeric default null, p_fuera numeric default null) returns void language sql as $$
  insert into public.guard_presence (guard_id, site_id, company_id, last_beat_at, happened_at, inside_site, outside_since)
  values (est.i(p_quien), est.i(p_sitio), est.i('empresa'), coalesce(est.hora(p_ultimo), reloj.now()), coalesce(est.hora(p_ultimo), reloj.now()), p_fuera is null, est.hora(p_fuera))
  on conflict (guard_id) do update set site_id = excluded.site_id, last_beat_at = excluded.last_beat_at, happened_at = excluded.happened_at,
    inside_site = excluded.inside_site, outside_since = excluded.outside_since $$;
create function pg_temp.reporta(p_quien text, p_sitio text, p_fuera numeric default null) returns void language sql as $$
  insert into private.cover_presence (user_id, site_id, happened_at, last_fix_at, inside_site, outside_since, by_phone)
  values (est.i(p_quien), est.i(p_sitio), reloj.now(), reloj.now(), p_fuera is null, est.hora(p_fuera), true)
  on conflict (user_id) do update set site_id = excluded.site_id, happened_at = excluded.happened_at, last_fix_at = excluded.last_fix_at,
    inside_site = excluded.inside_site, outside_since = excluded.outside_since, by_phone = true $$;
create function pg_temp.turno(p_quien text, p_puesto text, p_de numeric, p_a numeric) returns uuid language sql as $$
  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at)
  select gen_random_uuid(), sp.company_id, sp.site_id, sp.id, est.i(p_quien), est.hora(p_de), est.hora(p_a) from public.site_posts sp where sp.id = est.i(p_puesto) returning id $$;
create function pg_temp.relojes() returns void language plpgsql as $$
begin
  perform private.presence_tick(); perform private.shift_rules_tick(); perform private.relief_tick(); perform private.start_tick();
  perform private.shift_end_tick(); perform private.cover_arrival_tick(); perform private.alert_ladder_tick();
end $$;
create function pg_temp.rojas(p_puesto text) returns int language sql stable as $$
  select count(*)::int from public.alerts a where a.post_id = est.i(p_puesto) and a.kind = 'puesto_sin_guarda' $$;
