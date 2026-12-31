-- Cada botón y cada cierre de una alerta, con cada rol: qué le contesta, cómo queda y a quién le suena después (docs/disenos/una-alerta-no-se-calla-gratis.md).
-- Se corre desde la raíz del repositorio, sobre una copia de la réplica. Se deshace sola (INFORME). Esperado: todo "ok".
-- El sitio de prueba y las órdenes se leen de sus archivos, no se copian.
\set ON_ERROR_STOP on
\o /dev/null
begin;
\set sitio `sed -n '/^-- >>> SITIO DE PRUEBA/,/^-- <<< SITIO DE PRUEBA/p' supabase/tests/hecho_antes_y_despues.sql`
:sitio
\ir dos_conexiones/comun/turnos.sql
\set ordenes `sed -n '/^-- >>> ÓRDENES DE ALERTAS/,/^-- <<< ÓRDENES DE ALERTAS/p' supabase/tests/escalera_de_alertas.sql`
:ordenes

do $$
declare
  r text := ''; a uuid; b uuid; x public.alerts; y public.alerts; q text; v text; w text; n int; i int; j jsonb;
begin
  perform prueba.mundo();

  -- ══ C60: cada botón y cada cierre, con cada rol, en una naranja del guarda ("Sin señales" y un incidente) y en una roja del puesto vacío.
  -- Dice: qué le contesta, cómo queda la alerta (estado, paso, número) y a los cuántos minutos le suena a cada quien en la hora que sigue.
  create temp table botones (t text, b text, q text, resp text, estado text, paso int, numero boolean, oye text) on commit drop;
  insert into botones values
    ('naranja', 'ack', 'sup', 'ya no suena por esta alerta', 'open', 1, false, '16 mon sup sup2 · 36 adm'),
    ('naranja', 'ack', 'mon adm', 'ya no suena por esta alerta', 'open', 1, false, '16 mon sup sup2 · 36 adm'),
    ('naranja', 'calling', 'sup', 'ya no suena por esta alerta', 'open', 1, false, '16 mon sup sup2 · 36 adm'),
    ('naranja', 'calling', 'mon adm', 'ya no suena por esta alerta', 'open', 1, false, '16 mon sup sup2 · 36 adm'),
    ('naranja', 'help', 'sup', 'ya no suena por esta alerta', 'open', 1, false, '16 mon sup sup2 · 36 adm'),
    ('naranja', 'help', 'mon adm', 'ya no suena por esta alerta', 'open', 1, false, '16 mon sup sup2 · 36 adm'),
    ('naranja', 'text', 'sup', 'ok', 'open', 1, false, '16 mon sup sup2 · 36 adm'),
    ('naranja', 'text', 'mon adm', 'ok', 'open', 1, false, '16 mon sup sup2 · 36 adm'),
    ('naranja', 'on_way', 'sup adm', 'Queda a su nombre hasta', 'open', 1, false, '21 mon sup sup2 · 41 adm'),
    ('naranja', 'voy y llegue', 'sup adm', 'ok', 'open', 1, false, '16 mon sup sup2 · 36 adm'),
    ('naranja', 'on_way', 'mon', 'ya no suena por esta alerta', 'open', 1, false, '16 mon sup sup2 · 36 adm'),
    ('naranja', 'abrir', 'sup mon adm', 'Se abrió el caso #', 'open', 1, true, '16 mon sup sup2 · 36 adm'),
    ('naranja', 'pasar', 'sup mon', 'case_escalate', 'escalated', 3, true, '60 adm mon sup sup2'),
    ('naranja', 'pasar', 'adm', 'ERROR 22023 tú eres el administrador', 'open', 1, false, '16 mon sup sup2 · 36 adm'),
    ('naranja', 'cerrar', 'sup mon adm', 'case_close', 'closed', 1, false, 'nadie'),
    ('naranja', 'subio y cerrar', 'sup mon adm', 'case_close', 'closed', 3, true, 'nadie'),
    ('naranja', 'pasada y cerrar', 'sup mon', 'ERROR 42501 Este caso solo lo cierra el administrador', 'escalated', 3, true, '60 adm mon sup sup2'),
    ('naranja', 'pasada y cerrar', 'adm', 'case_close', 'closed', 3, true, 'nadie'),
    ('naranja', 'falta', 'adm', 'case_close', 'closed', 1, true, 'nadie'),
    ('naranja', 'falta', 'sup mon', 'case_close', 'open', 1, true, 'nadie'),  -- la reportan: calla y falta que la administración decida (regla base 36; C22 de docs/disenos/quien-decide-la-falta.md)
    ('naranja', 'cerrar y falta', 'adm', 'case_change', 'closed', 1, true, 'nadie'),
    ('naranja', 'cerrar y falta', 'sup mon', 'ERROR 42501', 'closed', 1, false, 'nadie'),
    ('naranja', 'cerrar y reabrir', 'sup mon', 'ERROR 42501', 'closed', 1, false, 'nadie'),
    ('naranja', 'cerrar y reabrir', 'adm', 'case_reopen', 'escalated', 3, true, '60 adm mon sup sup2'),
    ('naranja', 'vista', 'sup mon adm', 'ERROR 22023 Actualiza la app', 'open', 1, false, '16 mon sup sup2 · 36 adm'),
    ('roja', 'ack', 'sup', 'ya no suena por esta alerta', 'open', 1, false, '5 sup2 · 8 mon sup · 18 adm'),
    ('roja', 'ack', 'mon adm', 'ya no suena por esta alerta', 'open', 1, false, '5 sup sup2 · 8 mon · 18 adm'),
    ('roja', 'calling', 'sup', 'ya no suena por esta alerta', 'open', 1, false, '5 sup2 · 8 mon sup · 18 adm'),
    ('roja', 'calling', 'mon adm', 'ya no suena por esta alerta', 'open', 1, false, '5 sup sup2 · 8 mon · 18 adm'),
    ('roja', 'help', 'sup', 'ya no suena por esta alerta', 'open', 1, false, '5 sup2 · 8 mon sup · 18 adm'),
    ('roja', 'help', 'mon adm', 'ya no suena por esta alerta', 'open', 1, false, '5 sup sup2 · 8 mon · 18 adm'),
    ('roja', 'text', 'sup', 'ok', 'open', 1, false, '5 sup2 · 8 mon sup · 18 adm'),
    ('roja', 'text', 'mon adm', 'ok', 'open', 1, false, '5 sup sup2 · 8 mon · 18 adm'),
    ('roja', 'on_way', 'sup adm', 'ERROR 22023 Este puesto está sin guarda', 'open', 1, false, '5 sup sup2 · 8 mon · 18 adm'),
    ('roja', 'cubre', 'sup mon adm', 'site_cover_open', 'open', 1, false, '21 mon sup sup2 · 31 adm'),
    ('roja', 'on_way', 'mon', 'ya no suena por esta alerta', 'open', 1, false, '5 sup sup2 · 8 mon · 18 adm'),
    ('roja', 'abrir', 'sup mon adm', 'Se abrió el caso #', 'open', 1, true, '5 sup sup2 · 8 mon · 18 adm'),
    ('roja', 'pasar', 'sup mon', 'case_escalate', 'escalated', 3, true, '5 adm mon sup sup2'),
    ('roja', 'pasar', 'adm', 'ERROR 22023 tú eres el administrador', 'open', 1, false, '5 sup sup2 · 8 mon · 18 adm'),
    ('roja', 'cerrar', 'sup mon adm', 'case_close', 'closed', 1, false, 'nadie'),
    ('roja', 'subio y cerrar', 'sup mon adm', 'case_close', 'closed', 3, true, 'nadie'),
    ('roja', 'pasada y cerrar', 'sup mon', 'ERROR 42501 Este caso solo lo cierra el administrador', 'escalated', 3, true, '5 adm mon sup sup2'),
    ('roja', 'pasada y cerrar', 'adm', 'case_close', 'closed', 3, true, 'nadie'),
    ('roja', 'falta', 'sup mon adm', 'ERROR 22023 esta alerta no es de un guarda', 'open', 1, false, '5 sup sup2 · 8 mon · 18 adm'),
    ('roja', 'cerrar y falta', 'adm', 'ERROR 22023 esta alerta no es de un guarda', 'closed', 1, false, 'nadie'),
    ('roja', 'cerrar y falta', 'sup mon', 'ERROR 42501', 'closed', 1, false, 'nadie'),
    ('roja', 'cerrar y reabrir', 'sup mon', 'ERROR 42501', 'closed', 1, false, 'nadie'),
    ('roja', 'cerrar y reabrir', 'adm', 'case_reopen', 'escalated', 3, true, '5 adm mon sup sup2'),
    ('roja', 'vista', 'sup mon adm', 'ERROR 22023 Actualiza la app', 'open', 1, false, '5 sup sup2 · 8 mon · 18 adm');
  for j in select to_jsonb(z) || jsonb_build_object('hecho', h.hecho, 'q', p.quien) from botones z cross join lateral unnest(string_to_array(z.q, ' ')) p(quien)
      cross join lateral unnest(case z.t when 'roja' then array['puesto_sin_guarda'] else case when z.b = 'abrir' then array['sin_senales'] else array['sin_senales', 'incidente'] end end) h(hecho) order by h.hecho, z.b collate "C", p.quien
  loop
    continue when j ->> 'hecho' = 'incidente' and j ->> 'b' in ('calling', 'help', 'vista', 'text');
    begin
      q := j ->> 'q'; n := case when j ->> 't' = 'roja' then 17 else 35 end;
      a := pg_temp.nace(j ->> 'hecho', case when j ->> 't' = 'roja' then 'red' else 'orange' end, 'garita-sitio', case when j ->> 't' <> 'roja' then 'g1' end, case when j ->> 't' = 'roja' then 'garita' end, case j ->> 'hecho' when 'sin_senales' then 'presence' when 'puesto_sin_guarda' then 'relief' else 'other' end);
      set constraints all immediate; set constraints all deferred; i := (pg_temp.al(a)).case_no; perform pg_temp.corre(a, 1);
      if j ->> 'b' = 'subio y cerrar' then perform pg_temp.corre(a, n, 1); set constraints all immediate; set constraints all deferred;
      elsif j ->> 'b' = 'pasada y cerrar' then perform pg_temp.haz(format('sup2: select public.case_escalate(%L, ''Vea esto'')', a));
      elsif j ->> 'b' in ('cerrar y falta', 'cerrar y reabrir') then perform pg_temp.cierra('sup', a);
      elsif j ->> 'b' = 'voy y llegue' then perform pg_temp.haz(format('%s: select public.alert_respond(%L, ''on_way'', null, now() + interval ''20 minutes'')', q, a)); end if;
      v := case j ->> 'b' when 'text' then pg_temp.haz(format('%s: select public.alert_respond(%L, ''text'', ''Estoy viendo'')', q, a))
        when 'on_way' then pg_temp.haz(format('%s: select public.alert_respond(%L, ''on_way'', null, now() + interval ''20 minutes'')', q, a))
        when 'voy y llegue' then pg_temp.haz(format('%s: select public.alert_arrive(%L, 14.6, -90.5)', q, a))
        when 'abrir' then pg_temp.haz(format('%s: select public.alert_case_open(%L)', q, a))
        when 'pasar' then pg_temp.haz(format('%s: select public.case_escalate(%L, ''Vea esto'')', q, a))
        when 'falta' then pg_temp.haz(format('%s: select public.case_close(%L, ''fault'', ''late'', ''Se fue'')', q, a))
        when 'cerrar y falta' then pg_temp.haz(format('%s: select public.case_change(%L, ''fault'', ''late'', ''Se fue'', ''Lo revisé'')', q, a))
        when 'cerrar y reabrir' then pg_temp.haz(format('%s: select public.case_reopen(%L, ''Falta revisar'')', q, a))
        when 'vista' then pg_temp.haz(format('%s: select public.review_alert(%L, ''justified'')', q, a))
        when 'cubre' then pg_temp.manda(q, 'g2', 20)
        when 'ack' then pg_temp.haz(format('%s: select public.alert_respond(%L, ''ack'')', q, a)) when 'calling' then pg_temp.haz(format('%s: select public.alert_respond(%L, ''calling'')', q, a))
        when 'help' then pg_temp.haz(format('%s: select public.alert_respond(%L, ''help'')', q, a)) else pg_temp.cierra(q, a) end;
      set constraints all immediate; set constraints all deferred; x := pg_temp.al(a); perform pg_temp.suena(a); w := pg_temp.corre(a, case when x.case_state = 'closed' then 6 else coalesce((select max(m[1]::int) from regexp_matches(j ->> 'oye', '(\d+)', 'g') m), 9) end, 1);
      r := pg_temp.t(r, 'C60 ' || (j ->> 'hecho') || ' · ' || (j ->> 'b') || ' · ' || q, strpos(v, j ->> 'resp') > 0 and x.case_state = j ->> 'estado' and x.step = (j ->> 'paso')::int
             and (x.case_no is not null) = ((j ->> 'numero')::boolean or i is not null) and w = j ->> 'oye', concat_ws(' | ', left(v, 160), x.case_state, x.step, x.case_no, w));
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;
  drop table botones;

  raise exception E'\nINFORME:%', r;
end $$;
