-- Reabrir un caso cuando alguien iba a cubrir, no llegó o ya está en el puesto (docs/disenos/una-alerta-no-se-calla-gratis.md).
-- Se corre desde la raíz del repositorio, sobre una copia de la réplica. Se deshace sola (INFORME). Esperado: todo "ok".
-- El sitio de prueba y las órdenes se leen de sus archivos, no se copian.
\set ON_ERROR_STOP on
\o /dev/null
begin;
\ir dos_conexiones/comun/cupo_de_dos.sql
\set sitio `sed -n '/^-- >>> SITIO DE PRUEBA/,/^-- <<< SITIO DE PRUEBA/p' supabase/tests/hecho_antes_y_despues.sql`
:sitio
\set ordenes `sed -n '/^-- >>> ÓRDENES DE ALERTAS/,/^-- <<< ÓRDENES DE ALERTAS/p' supabase/tests/escalera_de_alertas.sql`
:ordenes

do $$
declare
  r text := ''; a uuid; b uuid; x public.alerts; y public.alerts; q text; v text; w text; n int; i int; j jsonb;
begin
  perform prueba.mundo();

  -- Reabrir un caso: quién va, quién no cumplió o quién ya está lo dicen los hechos, igual que en una alerta que nace.
  begin
    a := pg_temp.vacia(); v := pg_temp.manda('sup', 'g2', 20) || pg_temp.cierra('adm', a) || pg_temp.reabre(a); perform pg_temp.suena(); x := pg_temp.al(a); n := (x.attend_eta = (select m.till from private.cover_promise(x.cover_event) m))::int; w := pg_temp.minutos(15);
    r := pg_temp.t(r, 'C114 se cierra y se reabre con alguien en camino: dice quién va y a qué hora, con administración, y espera callada', v !~ 'ERROR' and x.step = 3 and x.attend_state = 'en_camino' and x.attend_how = 'cubre'
      and x.attend_by = prueba.u('g2') and n = 1 and x.cover_by = x.attend_by and w = 'nadie', v || w || coalesce(x.attend_state, 'nada'));
    v := pg_temp.llega('g2'); w := pg_temp.minutos(20); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C114 ... llega: no suena, y administración recibe "Puesto cubierto, falta por decidir"', v !~ 'ERROR' and w = 'nadie' and x.attend_state = 'cumplido' and x.case_state = 'escalated'
      and exists (select 1 from public.push_outbox o where o.user_id = prueba.u('adm') and o.title like '%Puesto cubierto, falta por decidir%'), v || w || x.attend_state || x.case_state);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.vacia(); v := pg_temp.manda('sup', 'g2', 20) || pg_temp.cierra('adm', a) || pg_temp.reabre(a); perform pg_temp.suena(); w := pg_temp.minutos(25); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C115 reabierta, y a su hora no llega: suena, y dice quién no llegó', v !~ 'ERROR' and w ~ '^2[01] adm mon sup sup2$' and x.attend_state = 'tarde' and x.attend_by = prueba.u('g2') and pg_temp.historia(a, '%Guarda Dos%no llegó%'), v || w || coalesce(x.attend_state, 'nada'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.vacia(); v := pg_temp.manda('sup', 'g2', 20) || pg_temp.cierra('adm', a) || pg_temp.reabre(a); perform pg_temp.suena(); v := v || pg_temp.atrasa('g2', 30); w := pg_temp.minutos(28); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C116 reabierta, y se atrasa por primera vez: lo espera callada hasta la hora nueva', v !~ 'ERROR' and w = 'nadie' and x.attend_state = 'en_camino' and x.attend_moved, v || w || coalesce(x.attend_state, 'nada'));
    v := pg_temp.atrasa('g2', 10); w := pg_temp.minutos(0);
    r := pg_temp.t(r, 'C116 ... la segunda vez suena', v !~ 'ERROR' and w ~ 'adm', v || w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.vacia(); v := pg_temp.manda('sup', 'g2', 20) || pg_temp.otra_hora('sup', 30) || pg_temp.cierra('adm', a) || pg_temp.reabre(a); perform pg_temp.suena(); x := pg_temp.al(a);
    v := v || pg_temp.atrasa('g2', 40); w := pg_temp.minutos(0);
    r := pg_temp.t(r, 'C116 ... y si ya había corrido su hora antes de cerrarla, reabrir no le da otra vez', v !~ 'ERROR' and x.attend_state = 'en_camino' and x.attend_moved and w ~ 'adm', v || w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.vacia(); v := pg_temp.manda('sup', 'g2', 20) || pg_temp.cierra('adm', a) || pg_temp.reabre(a); perform pg_temp.suena(); v := v || pg_temp.no_puede('g2'); w := pg_temp.minutos(0); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C117 reabierta, y avisa que no puede: suena de una vez', v !~ 'ERROR' and w = '0 adm mon sup sup2' and x.attend_state = 'tarde', v || w || coalesce(x.attend_state, 'nada'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    insert into public.guard_sites (guard_id, site_id, company_id) values (prueba.u('g3'), prueba.u('garita-sitio'), prueba.u('empresa'));
    a := pg_temp.vacia(); v := pg_temp.manda('sup', 'g2', 20) || pg_temp.cierra('adm', a) || pg_temp.reabre(a); perform pg_temp.suena(); v := v || pg_temp.manda('sup', 'g3', 10); w := pg_temp.minutos(8); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C118 reabierta, y lo cambian por otro que llega antes: dice quién va ahora, callada, y al primero le llega "Ya no vaya"', v !~ 'ERROR' and w = 'nadie' and x.attend_by = prueba.u('g3') and x.cover_by = prueba.u('g3') and pg_temp.ya_no('g2') = 1, v || w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.vacia(); v := pg_temp.manda('sup', 'g2', 20) || pg_temp.cierra('adm', a); v := v || pg_temp.llega('g2'); v := v || pg_temp.reabre(a); x := pg_temp.al(a); w := pg_temp.minutos(20);
    r := pg_temp.t(r, 'C119 llega con el caso cerrado y después lo reabren: no suena, dice quién lo cubre y queda abierta para decidir', v !~ 'ERROR' and w = 'nadie' and x.attend_state = 'cumplido' and x.attend_name = 'Guarda Dos' and x.case_state = 'escalated' and x.resolved_at is null and x.review_pending, v || w || coalesce(x.attend_state, 'nada') || x.case_state);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.vacia(); v := pg_temp.manda('sup', 'g2', 20); v := v || pg_temp.llega('g2'); v := v || pg_temp.cierra('adm', a) || pg_temp.reabre(a); x := pg_temp.al(a); w := pg_temp.minutos(20);
    r := pg_temp.t(r, 'C120 ya estaba cubierto al cerrarla y la reabren: no suena y queda por decidir', v !~ 'ERROR' and w = 'nadie' and x.attend_state = 'cumplido' and x.attend_name = 'Guarda Dos' and x.case_state = 'escalated' and x.review_pending, v || w || coalesce(x.attend_state, 'nada') || x.case_state);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.vacia(); v := pg_temp.manda('sup', 'g2', 20); perform pg_temp.minutos(22); v := v || pg_temp.cierra('adm', a) || pg_temp.reabre(a); perform pg_temp.suena(); x := pg_temp.al(a); w := pg_temp.minutos(6);
    r := pg_temp.t(r, 'C121 no había llegado, se cierra y se reabre: suena, y sigue diciendo quién no llegó', v !~ 'ERROR' and w ~ 'adm' and x.attend_state = 'tarde' and x.attend_by = prueba.u('g2') and x.cover_failed, v || w || coalesce(x.attend_state, 'nada'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.nace('sin_ubicacion', 'orange', 'garita-sitio', 'g1'); v := pg_temp.voy('sup', a, 30) || pg_temp.cierra('sup', a) || pg_temp.reabre(a); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C122 un "voy en camino" que no es de cubrir se borra al reabrir', v !~ 'ERROR' and x.attend_state is null and x.attend_by is null and x.step = 3 and private.alert_hold(x) is null, v || coalesce(x.attend_state, 'nada'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    v := coalesce(pg_temp.haz(prueba.turno_porton('porton-tarde', 'g3')), ''); a := pg_temp.nace('no_inicio_turno', 'orange', 'porton-sitio', 'g3', 'porton', 'late_start');
    v := v || pg_temp.haz(format('mon: select public.shift_cover(%L, prueba.u(''g2''), null, ''Va para allá'', now() + interval ''20 minutes'', true)', (select h.id from public.shifts h where h.guard_id = prueba.u('g3') order by h.created_at desc limit 1))); y := pg_temp.al(a); v := v || pg_temp.cierra('adm', a) || pg_temp.reabre(a); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C123 lo mismo con "No ha iniciado su turno", que no es de puesto vacío: dice quién va en su lugar', v !~ 'ERROR' and y.attend_how = 'cubre' and x.attend_how = 'cubre' and x.attend_by = prueba.u('g2') and private.alert_hold(x) > now(), v || coalesce(x.attend_state, 'nada'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    perform pg_temp.lleva(16, 'lejos'); select z.id into a from public.alerts z where private.case_post_empty(z); v := pg_temp.cierra('adm', a); perform pg_temp.lleva(6, 'dentro'); v := v || pg_temp.reabre(a); perform pg_temp.suena(); x := pg_temp.al(a); w := pg_temp.lleva(65, 'dentro');
    r := pg_temp.t(r, 'C125 el guarda salió, su puesto quedó sin guarda, volvió sin recibir otra vez y la reabren: no suena y queda por decidir', a is not null and v !~ 'ERROR' and w = 'nadie' and x.attend_state = 'cumplido' and x.case_state = 'escalated' and x.review_pending, concat_ws(' ', a, v, w, x.attend_state, x.case_state));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    v := coalesce(pg_temp.haz('g1: select public.trigger_panic(prueba.n(''sos1''), prueba.u(''garita-sitio''), prueba.u(''garita''), 14.6, -90.5, now())'), '');
    select z.id into a from public.alerts z where z.source = 'panic'; v := v || pg_temp.cierra('adm', a); perform pg_temp.suena(); v := v || pg_temp.reabre(a); w := '';
    for n in 1..65 loop perform prueba.pasa(1); perform private.panic_help_tick(); perform private.panic_escalate_tick(); perform private.panic_admin_tick(); perform private.alert_ladder_tick(); w := w || replace(pg_temp.suena(a), 'nadie', ''); end loop;
    r := pg_temp.t(r, 'C126 un pánico reabierto queda en administración y no le suena a nadie en 65 minutos, como hoy', a is not null and v !~ 'ERROR' and w = '' and (pg_temp.al(a)).case_state = 'escalated', v || w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- Lo que lee administración en el caso reabierto: quién lo resolvió y cómo.
  begin
    a := pg_temp.vacia(); v := pg_temp.manda('sup', 'g2', 20) || pg_temp.cierra('adm', a); v := v || pg_temp.llega('g2'); v := v || pg_temp.reabre(a);
    r := pg_temp.t(r, 'C127 dice "llegó a cubrir"', v !~ 'ERROR' and pg_temp.historia(a, 'Guarda Dos llegó a cubrir. Falta decidir si fue falta.'), v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.vacia(); v := pg_temp.cierra('adm', a) || pg_temp.recibe('g1') || pg_temp.reabre(a);
    r := pg_temp.t(r, 'C127 dice "recibió el puesto"', v !~ 'ERROR' and pg_temp.historia(a, 'Guarda Uno recibió el puesto. Falta decidir si fue falta.'), v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    insert into public.guard_sites (guard_id, site_id, company_id) values (prueba.u('g3'), prueba.u('porton-sitio'), prueba.u('empresa')) on conflict do nothing;
    v := coalesce(pg_temp.haz(prueba.turno_porton('porton-tarde', 'g3')), ''); a := pg_temp.nace('no_inicio_turno', 'orange', 'porton-sitio', 'g3', 'porton', 'late_start');
    v := v || pg_temp.cierra('adm', a); perform prueba.pasa(1); v := v || pg_temp.haz('g3: ' || prueba.inicia('g3', 'porton-sitio', 'inicio-tarde')) || pg_temp.reabre(a);
    r := pg_temp.t(r, 'C127 dice "inició turno"', v !~ 'ERROR' and pg_temp.historia(a, 'Guarda Tres inició turno. Aquí no queda falta por decidir: la administración cierra el caso.'), v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.vacia(); v := pg_temp.manda('sup', 'sup', 20) || pg_temp.cierra('adm', a) || pg_temp.recibe('g1') || pg_temp.reabre(a);
    r := pg_temp.t(r, 'C127 si un guarda releva al supervisor que cubría o venía, dice al guarda y no al supervisor', v !~ 'ERROR' and (pg_temp.al(a)).attend_name = 'Guarda Uno'
      and (pg_temp.historia(a, 'Guarda Uno relevó a Supervisor Uno. Falta decidir si fue falta.') or pg_temp.historia(a, 'Guarda Uno recibió el puesto. Falta decidir si fue falta.')), v || (pg_temp.al(a)).attend_name);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  raise exception E'\nINFORME:%', r;
end $$;
