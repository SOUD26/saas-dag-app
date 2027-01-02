-- La falta la decide solo la administración (docs/disenos/quien-decide-la-falta.md, reglas base 34, 36 y 38). Los números C1 a C49 son los de ese diseño.
-- C8 está en consecuencias_de_casos.sql, C22 en escalera_botones.sql, C23 y C39 en una_regla_un_dueno.sql, C24 en dos_conexiones, C25 y C26 en la app.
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

-- Cerrar con resultado, como lo manda la pantalla.
create function pg_temp.resuelve(quien text, a uuid, que text default 'fault', falta text default 'photo_missing', nota text default 'No mandó la foto') returns text language sql as $f$
  select pg_temp.haz(format('%s: select public.case_close(%L, %L, %L, %L)', quien, a, que, case when que = 'fault' then falta end, nota)) $f$;
-- Una alerta de Beto (Guarda Uno) con posible falta (de rondas) o sin ella.
create function pg_temp.posible(p_color text default 'orange') returns uuid language sql as $f$ select pg_temp.nace('ronda_incompleta', p_color, 'garita-sitio', 'g1', 'garita', 'round') $f$;
create function pg_temp.sin_falta(p_color text default 'orange') returns uuid language sql as $f$ select pg_temp.nace('ronda_incompleta', p_color, 'garita-sitio', 'g1', 'garita') $f$;
-- Cómo quedó: "por decidir", "cerrada <resultado> <quién>" o "sonando"; quién la terminó y qué falta parece.
create function pg_temp.quedo(a uuid) returns text language sql stable as $f$
  select case when x.case_state = 'closed' then 'cerrada ' || coalesce(x.case_outcome, '?') || ' ' || coalesce(x.closed_name, 'Sistema')
              when x.review_pending and x.reviewed_at is null and x.case_outcome is null and x.closed_by is null
                   and (x.resolved_at is not null or x.attend_state is not distinct from 'cumplido') then 'por decidir'
              else 'sonando' end
         || ' · terminó ' || case when x.resolved_at is null then '-' when x.resolved_by is null then 'Sistema' else coalesce((select p.full_name from public.profiles p where p.id = x.resolved_by), '?') end
         || ' · ' || coalesce(x.suggested_fault, '-')
    from public.alerts x where x.id = a $f$;
create function pg_temp.numera() returns void language plpgsql as $f$ begin set constraints all immediate; set constraints all deferred; end $f$;
create function pg_temp.reportes(a uuid) returns text language sql stable as $f$
  select coalesce(string_agg(e.actor_name || ' ' || coalesce(e.fault_type, 'no fue') || case when e.outcome is null then '' else ' CON RESULTADO' end, ', ' order by e.created_at, e.id), '-')
    from public.alert_case_events e where e.alert_id = a and e.kind = 'reported' $f$;
create function pg_temp.dato(a uuid, p text) returns int language sql stable as $f$ select count(*)::int from public.alert_messages m where m.alert_id = a and m.body ~* p $f$;
create function pg_temp.faltas(quien text default 'g1') returns int language sql as $f$
  select coalesce(jsonb_array_length((pg_temp.haz(quien || ': select public.guard_faults() as v')::jsonb -> 0 -> 'v')), 0) $f$;
-- "Mis faltas" de un guarda: la de esa alerta, como la recibe el teléfono. Y dar su versión, con el id que pone la cola.
create function pg_temp.mia(a uuid, quien text default 'g1') returns jsonb language sql as $f$
  select f from jsonb_array_elements(pg_temp.haz(quien || ': select public.guard_faults() as v')::jsonb -> 0 -> 'v') f where f ->> 'alert_id' = a::text $f$;
create function pg_temp.dice(a uuid, p text, quien text default 'g1', m uuid default gen_random_uuid()) returns text language sql as $f$
  select pg_temp.haz(format('%s: select public.fault_reply(%L, %L, %L)', quien, a, p, m)) $f$;
create function pg_temp.de_la_falta(a uuid, quien text) returns jsonb language sql as $f$
  select pg_temp.haz(format('%s: select public.alert_card(x) as v from public.alerts x where x.id = %L', quien, a))::jsonb -> 0 -> 'v' -> 'fault' $f$;
-- Los avisos que le salieron al guarda por algo por decidir.
create function pg_temp.le_avisan(a uuid) returns int language sql stable as $f$
  select count(*)::int from public.push_outbox o where o.subject_id = a and o.title = 'Le reportaron algo por revisar' $f$;
create function pg_temp.avisos(quien text) returns int language sql stable as $f$ select count(*)::int from public.push_outbox where user_id = prueba.u(quien) $f$;

do $$
declare
  r text := ''; a uuid; b uuid; x public.alerts; y public.alerts; q text; v text; w text; t timestamptz; n int; j jsonb; c text; o text;
begin
  perform prueba.mundo();

  -- ══ Reportar y decidir ══
  foreach q in array array['sup', 'mon'] loop
    begin
      c := case q when 'sup' then 'C1' else 'C2' end; w := case q when 'sup' then 'Supervisor Uno' else 'Monitoreo Uno' end;
      a := pg_temp.posible(); perform pg_temp.suena(); n := (select count(*) from public.push_outbox);
      v := pg_temp.resuelve(q, a); perform pg_temp.numera(); x := pg_temp.al(a);
      r := pg_temp.t(r, c || ' cierra con falta: queda por decidir, con su nombre y sin resultado', pg_temp.quedo(a) = 'por decidir · terminó ' || w || ' · round_missed' and x.case_outcome is null and x.fault_type is null, v || pg_temp.quedo(a));
      r := pg_temp.t(r, c || ' ... con su nota, su hora y número de caso', x.resolved_note = 'No mandó la foto' and x.resolved_at = now() and x.case_no is not null and private.alert_status(x) = 'por_decidir', coalesce(x.resolved_note, '-') || ' ' || coalesce(x.case_no::text, 'sin número') || private.alert_status(x));
      r := pg_temp.t(r, c || ' ... y en el registro, sin decir que fue falta', pg_temp.reportes(a) = w || ' photo_missing' and pg_temp.historia(a, 'Reportó una posible falta · No mandó la foto · La administración decide.'), pg_temp.reportes(a));
      select string_agg((select e.nombre from prueba.nombres e where e.id = p.user_id) || '|' || p.kind || '|' || p.title || '|' || p.body, ' / ') into v from public.push_outbox p where p.subject_id = a and p.title ~ 'reportaron';
      r := pg_temp.t(r, 'C7 ' || q || ' reporta: solo le sale un aviso normal al guarda, con la nota y sin nombre', n + 1 = (select count(*) from public.push_outbox) and pg_temp.corre(a, 60) = 'nadie' and pg_temp.le_avisan(a) = 1
                     and v like 'g1|alert_response|Le reportaron algo por revisar|%«No mandó la foto». Todavía no es una falta: toque para dar su versión antes de que la administración decida.' and v !~ w, v);
      v := pg_temp.haz('g1: select public.guard_alert_threads() as v');
      r := pg_temp.t(r, 'C7 ' || q || ' ... en su conversación no aparece ni la nota ni el nombre', v !~ 'ERROR' and v !~ ('No mandó la foto|Reportó|' || w), v);
      j := pg_temp.mia(a);
      r := pg_temp.t(r, 'C7 ' || q || ' ... en "Mis faltas" ve la nota y el rol, no el nombre', (j ->> 'pending')::boolean and j -> 'reports' -> 0 ->> 'note' = 'No mandó la foto'
                     and j -> 'reports' -> 0 ->> 'role' = case q when 'sup' then 'supervisor' else 'monitor' end and j::text !~ w, j::text);
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  begin
    a := pg_temp.posible(); v := pg_temp.resuelve('sup', a, 'justified', null, 'Lo mandé a otra cosa');
    r := pg_temp.t(r, 'C3 justifica una con posible falta: queda por decidir y dice que para esa persona no lo fue', pg_temp.quedo(a) = 'por decidir · terminó Supervisor Uno · round_missed' and pg_temp.reportes(a) = 'Supervisor Uno no fue'
                   and pg_temp.historia(a, 'Reportó: cree que no fue falta · Lo mandé a otra cosa · La administración decide.'), v || pg_temp.quedo(a) || pg_temp.reportes(a));
    foreach q in array array['sup', 'mon'] loop
      b := pg_temp.sin_falta(); v := pg_temp.resuelve(q, b, 'justified', null, 'Todo bien');
      r := pg_temp.t(r, 'C4 ' || q || ' cierra sin falta una sin posible falta: se cierra como hoy', pg_temp.quedo(b) like 'cerrada justified ' || case q when 'sup' then 'Supervisor Uno · terminó Supervisor Uno' else 'Monitoreo Uno · terminó Monitoreo Uno' end || ' · -', v || pg_temp.quedo(b));
    end loop;
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  foreach q in array array['fault', 'justified'] loop
    begin
      a := pg_temp.posible(); perform pg_temp.resuelve('sup', a); t := now(); perform prueba.pasa(600); n := pg_temp.avisos('g1');
      v := pg_temp.resuelve('adm', a, q, 'photo_missing', 'Revisado con el historial'); perform pg_temp.numera(); x := pg_temp.al(a);
      if q = 'fault' then
        r := pg_temp.t(r, 'C5 la administración confirma: falta en el historial del guarda y con aviso', pg_temp.quedo(a) = 'cerrada fault Administración · terminó Supervisor Uno · round_missed' and pg_temp.faltas() = 1 and pg_temp.avisos('g1') = n + 1, v || pg_temp.quedo(a) || ' ' || pg_temp.avisos('g1') - n);
      else
        r := pg_temp.t(r, 'C6 la administración justifica: ni historial ni aviso', pg_temp.quedo(a) = 'cerrada justified Administración · terminó Supervisor Uno · round_missed' and pg_temp.faltas() = 0 and pg_temp.avisos('g1') = n, v || pg_temp.quedo(a));
      end if;
      r := pg_temp.t(r, case q when 'fault' then 'C5' else 'C6' end || ' ... la hora del reporte sigue intacta y la decisión lleva la suya', x.resolved_at = now() - interval '600 minutes' and x.resolved_note = 'No mandó la foto' and x.closed_at = now() and x.case_note = 'Revisado con el historial', x.resolved_at || ' ' || x.closed_at);
      foreach w in array array['sup', 'mon'] loop
        v := pg_temp.haz(format('%s: select public.case_change(%L, %L, %L, ''otra nota'', ''me equivoqué'')', w, a, case q when 'fault' then 'justified' else 'fault' end, case q when 'fault' then null else 'other' end));
        r := pg_temp.t(r, 'C9 ' || w || ' no cambia el resultado de un caso cerrado (' || q || ')', v like '%El resultado solo lo cambia la administración. Escriba en el caso por qué debe cambiar.%' and (pg_temp.al(a)).case_outcome = q, v);
      end loop;
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  begin
    a := pg_temp.posible(); perform pg_temp.corre(a, 37); x := pg_temp.al(a);
    v := pg_temp.resuelve('sup', a); w := pg_temp.corre(a, 60); y := pg_temp.al(a);
    r := pg_temp.t(r, 'C10 ya había subido sola y el supervisor reporta: deja de sonar y sigue en la lista de la administración', x.case_state = 'escalated' and w = 'nadie' and y.case_state = 'escalated' and pg_temp.quedo(a) = 'por decidir · terminó Supervisor Uno · round_missed'
                   and y.attend_state is distinct from 'cumplido' and private.alert_status(y) = 'por_decidir', v || x.case_state || w || pg_temp.quedo(a));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.nace('llego_sin_qr', 'orange', 'porton-sitio', 'g2', 'porton'); x := pg_temp.al(a);
    v := pg_temp.resuelve('sup', a); w := pg_temp.resuelve('sup', a, 'justified', null, 'Ya lo vi'); y := pg_temp.al(a);
    r := pg_temp.t(r, 'C11 lo que solo cierra la administración sigue rechazado para el supervisor, también como reporte', private.case_admin_only(x) and v like 'ERROR%' and w like 'ERROR%' and to_jsonb(x) = to_jsonb(y) and pg_temp.reportes(a) = '-', v || w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.posible(); perform pg_temp.resuelve('mon', a, 'fault', 'photo_missing', 'No contestó'); perform prueba.pasa(12); t := (pg_temp.al(a)).resolved_at;
    v := pg_temp.resuelve('sup', a, 'justified', null, 'Estaba conmigo'); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C15 reportan los dos: manda la hora y el nombre del primero, y quedan los dos en el registro', pg_temp.quedo(a) = 'por decidir · terminó Monitoreo Uno · round_missed' and x.resolved_at = t and x.resolved_at = now() - interval '12 minutes'
                   and x.resolved_note = 'No contestó' and pg_temp.reportes(a) = 'Monitoreo Uno photo_missing, Supervisor Uno no fue', v || pg_temp.quedo(a) || pg_temp.reportes(a));
    j := pg_temp.tarjeta('adm', a, 'fault')::jsonb;
    r := pg_temp.t(r, 'C15 ... y la tarjeta de la administración trae los dos, con nombre y hora', jsonb_array_length(j -> 'reports') = 2 and j -> 'reports' -> 0 ->> 'name' = 'Monitoreo Uno' and j -> 'reports' -> 0 ->> 'note' = 'No contestó' and j -> 'reports' -> 0 ->> 'fault' = 'photo_missing'
                   and j -> 'reports' -> 1 ->> 'name' = 'Supervisor Uno' and j -> 'reports' -> 1 -> 'fault' = 'null' and (j ->> 'decides')::boolean and (j ->> 'pending')::boolean and j -> 'reports' -> 0 ->> 'at' <> j -> 'reports' -> 1 ->> 'at', j::text);
    j := pg_temp.tarjeta('sup', a, 'fault')::jsonb;
    r := pg_temp.t(r, 'C15 ... y la del supervisor dice que no decide', not (j ->> 'decides')::boolean and not (j ->> 'clears')::boolean and (j ->> 'pending')::boolean, j::text);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.sin_falta(); v := pg_temp.resuelve('mon', a, 'fault', 'other', 'Se fue a dormir'); perform prueba.pasa(1); w := pg_temp.resuelve('sup', a, 'justified', null, 'Yo lo mandé'); 
    r := pg_temp.t(r, 'C29 monitoreo reporta una sin posible falta y el supervisor la cierra "sin falta": sigue por decidir, con los dos reportes', pg_temp.quedo(a) = 'por decidir · terminó Monitoreo Uno · other' and pg_temp.reportes(a) = 'Monitoreo Uno other, Supervisor Uno no fue', v || w || pg_temp.quedo(a) || pg_temp.reportes(a));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ══ El pánico ══
  begin
    perform pg_temp.haz('g1: select public.trigger_panic(prueba.n(''sos1''), prueba.u(''garita-sitio''), prueba.u(''garita''), 14.6, -90.5, now())'); a := (select id from public.alerts where source = 'panic');
    v := pg_temp.resuelve('g1', a, 'fault', 'other', 'Fue sin querer');
    r := pg_temp.t(r, 'C17 quien pidió auxilio no lo termina reportándolo', v like 'ERROR%' and pg_temp.quedo(a) like 'sonando · terminó -%' and pg_temp.reportes(a) = '-', v || pg_temp.quedo(a));
    v := pg_temp.resuelve('sup', a, 'fault', 'other', 'Lo apretó jugando'); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C16 un pánico cerrado con falta por el supervisor: termina y la falta queda por decidir', pg_temp.quedo(a) = 'por decidir · terminó Supervisor Uno · other', v || pg_temp.quedo(a));
    r := pg_temp.t(r, 'C16 ... y termina en todos los teléfonos, como hoy', (select closed_at = now() from public.panic_events where id = x.source_id) and v !~ 'ERROR');
    j := pg_temp.tarjeta('adm', a, 'fault')::jsonb;
    r := pg_temp.t(r, 'C16 ... la administración ve quién lo reportó y que le toca decidir', (j ->> 'decides')::boolean and (j ->> 'pending')::boolean and j -> 'reports' -> 0 ->> 'name' = 'Supervisor Uno' and j -> 'reports' -> 0 ->> 'note' = 'Lo apretó jugando', j::text);
    v := pg_temp.resuelve('adm', a, 'fault', 'other', 'Confirmado'); j := pg_temp.tarjeta('sup', a, 'fault')::jsonb;
    r := pg_temp.t(r, 'C8 ya decidida, la tarjeta le dice al supervisor que no decide y a la administración que sí', (pg_temp.al(a)).case_outcome = 'fault' and not (j ->> 'decides')::boolean and not (j ->> 'pending')::boolean
                   and (pg_temp.tarjeta('adm', a, 'fault')::jsonb ->> 'decides')::boolean, v || j::text);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    perform pg_temp.haz('sup: select public.trigger_panic(prueba.n(''sos1''), prueba.u(''garita-sitio''), null, 14.6, -90.5, now())'); a := (select id from public.alerts where source = 'panic');
    v := pg_temp.resuelve('sup', a, 'fault', 'other', 'Fue sin querer'); w := pg_temp.resuelve('sup', a, 'justified', null, 'Fue sin querer');
    r := pg_temp.t(r, 'C17 ... tampoco el supervisor el suyo', a is not null and v like 'ERROR%' and w like 'ERROR%' and pg_temp.quedo(a) like 'sonando%' and pg_temp.reportes(a) = '-', v || w || coalesce(pg_temp.quedo(a), 'no nació'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ══ Reabrir ══
  foreach q in array array['reportada', 'decidida'] loop
    begin
      a := pg_temp.sin_falta(); perform pg_temp.resuelve('sup', a, 'fault', 'photo_missing'); perform pg_temp.resuelve('adm', a, case q when 'decidida' then 'fault' else 'justified' end, 'photo_missing');
      v := pg_temp.reabre(a); b := a; w := pg_temp.quedo(a); v := v || pg_temp.resuelve('sup', a, 'justified', null, 'Ya lo hablamos');
      r := pg_temp.t(r, 'C18 reabre una ' || q || ' como falta: el supervisor sigue sin poder decidirla', w = 'sonando · terminó - · photo_missing' and pg_temp.quedo(a) = w and v ~ 'Este caso solo lo cierra el administrador', v || w || pg_temp.quedo(a));
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;
  begin
    a := pg_temp.sin_falta(); perform pg_temp.resuelve('adm', a, 'fault', 'other'); v := pg_temp.reabre(a); w := pg_temp.quedo(a); v := v || pg_temp.resuelve('sup', a, 'justified', null, 'Ya lo hablamos');
    r := pg_temp.t(r, 'C18 ... tampoco una que la administración decidió sin reporte, y no hereda "fuera del sitio"', w = 'sonando · terminó - · other' and pg_temp.quedo(a) = w and v ~ 'Este caso solo lo cierra el administrador', v || w || pg_temp.quedo(a));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ══ Quién no puede ══
  begin
    a := pg_temp.posible(); x := pg_temp.al(a);
    delete from public.supervisor_sites where supervisor_id = prueba.u('sup2') and site_id = prueba.u('garita-sitio');
    v := pg_temp.resuelve('sup2', a) || pg_temp.resuelve('sup2', a, 'justified', null, 'Ya lo vi') || pg_temp.resuelve('g1', a);
    insert into public.companies (id, name) values (prueba.u('otra'), 'Empresa Dos');
    update public.profiles set company_id = prueba.u('otra') where id = prueba.u('sup2');
    w := pg_temp.resuelve('sup2', a);
    r := pg_temp.t(r, 'C19 un supervisor de otro sitio, uno de otra empresa y el guarda: rechazados', (length(v) - length(replace(v, '42501', ''))) / 5 = 3 and w ~ '42501' and to_jsonb(x) = to_jsonb(pg_temp.al(a)) and pg_temp.reportes(a) = '-', v || w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  foreach q in array array['sup', 'adm'] loop
    begin
      update public.site_posts set guards_on_duty = 1, guards_required = 1 where id = prueba.u('porton');
      perform prueba.haz(prueba.turno_porton('turno2')); perform prueba.pasa(5);
      v := pg_temp.haz(q || ': select public.close_shift_absence(prueba.u(''turno2''), ''fault'', ''No vino'')'); a := (select id from public.alerts where source = 'late_start' limit 1);
      r := pg_temp.t(r, 'C20 "Cerrar ausencia" hecha por ' || q, pg_temp.quedo(a) = case q when 'sup' then 'por decidir · terminó Supervisor Uno · late' else 'cerrada fault Administración · terminó Administración · late' end and v ~ '1', v || pg_temp.quedo(a));
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  -- ══ C38: cada rechazo dice por qué y qué hacer ══
  begin
    a := pg_temp.posible(); perform pg_temp.resuelve('adm', a);
    v := pg_temp.haz(format('sup: select public.case_consequence_set(%L, ''verbal'', ''Hablamos'')', a));
    r := pg_temp.t(r, 'C38 consecuencia: dice quién decide y qué hacer', v like '%La consecuencia la decide la administración. Escriba lo que vio en el caso y ella la decide.%', v);
    v := pg_temp.haz(format('mon: select public.case_change(%L, ''justified'', null, null, ''me equivoqué'')', a));
    r := pg_temp.t(r, 'C38 resultado: dice quién decide y qué hacer', v like '%El resultado solo lo cambia la administración. Escriba en el caso por qué debe cambiar.%', v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ══ El puesto vacío: calla y vuelve igual que hoy ══
  begin
    a := pg_temp.vacia(); update public.alerts set guard_id = prueba.u('g1') where id = a;
    v := pg_temp.resuelve('sup', a, 'fault', 'absent', 'Se fue'); w := pg_temp.minutos(29); q := pg_temp.minutos(1); x := pg_temp.ultima();
    r := pg_temp.t(r, 'C12 puesto vacío reportado y sigue vacío: vuelve a los 30, ni antes ni después, en el paso siguiente', pg_temp.quedo(a) like 'por decidir · terminó Supervisor Uno%' and w = 'nadie' and q = '1 mon sup sup2' and x.id <> a and x.step = 2 and x.related_alert_id = a, v || pg_temp.quedo(a) || w || ' / ' || q || ' ' || x.step);
    r := pg_temp.t(r, 'C12 ... y dice quién la reportó y qué toca', x.detail like 'Garita sigue sin guarda y nadie va en camino. Supervisor Uno reportó esta alerta como posible falta a las %__:__. Mande a alguien.', x.detail);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- C13 y C27: la de ayer se decide hoy, dos minutos después de que el puesto volvió a quedar solo. El hueco avisa a su hora de siempre.
  foreach q in array array['C13', 'C27'] loop
    begin
      a := pg_temp.vacia(); update public.alerts set guard_id = prueba.u('g1'), suggested_fault = 'off_site', review_pending = true where id = a;
      if q = 'C13' then perform pg_temp.resuelve('sup', a, 'fault', 'off_site', 'Se fue'); perform pg_temp.minutos(2); end if;
      v := pg_temp.recibe('g2'); perform pg_temp.numera(); w := pg_temp.quedo(a);
      perform prueba.pasa(300); perform pg_temp.minutos(10); v := v || pg_temp.entrega('g2'); perform pg_temp.minutos(2);
      v := v || pg_temp.resuelve('adm', a, 'fault', 'off_site', 'Se fue sin avisar'); c := pg_temp.minutos(5); x := pg_temp.ultima();
      r := pg_temp.t(r, q || case q when 'C13' then ' reportada ayer' else ' la terminó el sistema y nadie la reportó' end || ', el puesto queda vacío y a los 2 minutos la deciden: la roja de hoy sale a su hora de siempre',
                     w like 'por decidir%' and (pg_temp.al(a)).case_state = 'closed' and x.id <> a and c = '4 sup sup2', v || w || ' ' || pg_temp.quedo(a) || ' ' || c);
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  begin
    foreach q in array array['adm', 'sup'] loop
      begin
        perform pg_temp.lleva(7, 'lejos'); x := pg_temp.del('fuera_del_puesto'); a := x.id; perform pg_temp.resuelve(q, a, 'fault', 'off_site', 'Estaba lejos'); o := pg_temp.quedo(a);
        c := pg_temp.lleva(45, 'lejos'); y := pg_temp.del('fuera_del_puesto');
        raise exception '%', case when y.id is distinct from a and y.related_alert_id = a then 'liga ' else 'no liga ' end || c || ' # ' || o using errcode = 'P0F03';
      exception when sqlstate 'P0F03' then if q = 'adm' then v := sqlerrm; else w := sqlerrm; end if; end;
    end loop;
    r := pg_temp.t(r, 'C14 "fuera del puesto" reportada y la causa sigue: vuelve igual que tras un cierre', split_part(v, ' # ', 1) = split_part(w, ' # ', 1) and v ~ '[0-9]+ .*sup' and v ~ '# cerrada fault' and w ~ '# por decidir', v || ' // ' || w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    foreach q in array array['decide', 'no decide'] loop
      begin
        perform pg_temp.lleva(15, 'callado'); x := pg_temp.del('sin_senales'); a := x.id; perform pg_temp.resuelve('sup', a, 'fault', 'other', 'No contesta'); o := pg_temp.quedo(a);
        perform pg_temp.lleva(60, 'dentro'); perform pg_temp.lleva(3, 'callado');
        if q = 'decide' then o := o || pg_temp.resuelve('adm', a, 'fault', 'other', 'Apagó el teléfono'); end if;
        c := pg_temp.lleva(20, 'callado'); y := pg_temp.del('sin_senales');
        raise exception '%', case when y.id is distinct from a then 'nueva ' else 'la misma ' end || c || ' # ' || o using errcode = 'P0F03';
      exception when sqlstate 'P0F03' then if q = 'decide' then v := sqlerrm; else w := sqlerrm; end if; end;
    end loop;
    r := pg_temp.t(r, 'C28 "Sin señales" reportada, volvió y calla otra vez cuando la deciden: la nueva sale a su tiempo normal', split_part(v, ' # ', 1) = split_part(w, ' # ', 1) and v ~ '^nueva [0-9]+ .*sup' and v ~ '# por decidir', v || ' // ' || w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ══ Lo que trae un dato después ══
  insert into public.photo_points (id, company_id, site_id, name) values (prueba.u('foto-punto'), prueba.u('empresa'), prueba.u('garita-sitio'), 'Portón de foto');
  -- La foto pedida vence sin respuesta, la reportan y entra tomada a tiempo.
  foreach q in array array['C30', 'C45'] loop
    begin
      perform pg_temp.haz('sup: select public.photo_request(prueba.u(''garita-sitio''), prueba.u(''foto-punto''), null, null, ''nota'', null, 5)'); perform prueba.pasa(6); perform private.photo_tick();
      a := (select id from public.alerts where source = 'photo' and source_id = prueba.tarea()); w := pg_temp.quedo(a);
      if q = 'C30' then perform pg_temp.resuelve('sup', a); w := w || ' ' || pg_temp.quedo(a); end if;
      perform prueba.haz('datos: insert into storage.objects (bucket_id, name) values (''photo_reports'', prueba.u(''empresa'') || ''/'' || prueba.u(''garita-sitio'') || ''/'' || prueba.tarea() || ''.jpg'')');
      v := pg_temp.haz('g1: select public.photo_submit(prueba.tarea(), 14.6, -90.5, null, now() - interval ''4 minutes'')');
      if q = 'C30' then
        r := pg_temp.t(r, 'C30 reportada "foto no tomada" y la foto entra al volver la señal: sigue por decidir, con el dato una vez', v !~ 'ERROR' and pg_temp.quedo(a) = 'por decidir · terminó Supervisor Uno · photo_missing' and pg_temp.dato(a, 'La foto se tomó a tiempo y llegó tarde \(sin señal\)\. Falta que la administración decida') = 1, v || w || pg_temp.quedo(a));
      else
        r := pg_temp.t(r, 'C45 nadie la reportó y el sistema la desmiente: se cierra sola, como hoy', w = 'sonando · terminó - · photo_missing' and v !~ 'ERROR' and pg_temp.quedo(a) like 'cerrada justified Sistema%' , v || w || pg_temp.quedo(a));
      end if;
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  begin
    insert into public.company_shift_rules (company_id, strict_start, strict_end) values (prueba.u('empresa'), true, true) on conflict (company_id) do update set strict_start = true, strict_end = true;
    perform prueba.haz(prueba.turno_porton('turno2')); perform prueba.haz('g2: ' || prueba.inicia('g2', 'porton-sitio', 'i2', 'selfie'));
    a := (select id from public.alerts where source = 'verification' limit 1); v := pg_temp.resuelve('sup', a, 'fault', 'off_site', 'No está'); w := pg_temp.quedo(a);
    perform prueba.pasa(3); perform prueba.haz('g2: ' || prueba.late('b2', 'dentro', 'tel-g2')); perform private.shift_location_tick();
    r := pg_temp.t(r, 'C31 reportada una entrada sin ubicación y llega la primera ubicación dentro: sigue por decidir, con el dato', w like 'por decidir%' and pg_temp.quedo(a) = w and pg_temp.dato(a, 'dentro del perímetro\. Falta que la administración decida') = 1, v || coalesce(w, 'sin alerta') || ' ' || coalesce(pg_temp.quedo(a), '') || pg_temp.dato(a, 'perímetro'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  foreach q in array array['cancela', 'no puede', 'la ve'] loop
    begin
      perform pg_temp.haz('sup: select public.photo_request(prueba.u(''garita-sitio''), prueba.u(''foto-punto''), null, null, ''nota'', null, 5)');
      if q = 'la ve' then perform prueba.pasa(6); perform private.photo_tick(); else perform prueba.pasa(1); end if;
      a := (select id from public.alerts where source = 'photo' and source_id = prueba.tarea()); v := pg_temp.resuelve('sup', a); w := pg_temp.quedo(a); perform pg_temp.suena();
      if q = 'cancela' then v := v || pg_temp.haz('dueño: select public.set_company_module(prueba.u(''empresa''), ''fotos'', false)');
      elsif q = 'no puede' then v := v || pg_temp.haz('g1: select public.photo_cannot_leave(prueba.tarea(), ''estoy solo'')');
      else
        perform prueba.haz('datos: insert into storage.objects (bucket_id, name) values (''photo_reports'', prueba.u(''empresa'') || ''/'' || prueba.u(''garita-sitio'') || ''/'' || prueba.tarea() || ''.jpg'')');
        v := v || pg_temp.haz('g1: select public.photo_submit(prueba.tarea(), 14.6, -90.5, null, now())') || pg_temp.haz(format('sup: select public.alert_mark_seen(%L)', a)) || pg_temp.haz(format('sup: select public.alert_mark_read(%L)', a));
      end if;
      c := pg_temp.corre(a, 60);
      r := pg_temp.t(r, 'C32 reportada, y ' || q || ' la foto: sigue por decidir y no vuelve a sonar', v !~ 'ERROR' and w like 'por decidir · terminó Supervisor Uno%' and pg_temp.quedo(a) = w and c = 'nadie', v || w || ' / ' || pg_temp.quedo(a) || ' ' || c);
      if q = 'la ve' then r := pg_temp.t(r, 'C32 ... y dice quién la vio, una vez', pg_temp.dato(a, 'Supervisor Uno vio la foto a las \d\d:\d\d\. Falta que la administración decida') = 1, (select string_agg(m.body, ' | ') from public.alert_messages m where m.alert_id = a)); end if;
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  -- C40 a C42: la foto llega tarde y la abre quien la pidió. C44: la misma pantalla cuando la foto llegó a tiempo.
  foreach q in array array['sup', 'mon', 'adm', 'a tiempo'] loop
    begin
      c := case q when 'a tiempo' then 'sup' else q end; w := case c when 'sup' then 'Supervisor Uno' when 'mon' then 'Monitoreo Uno' else 'Administración' end;
      v := pg_temp.haz(c || ': select public.photo_request(prueba.u(''garita-sitio''), prueba.u(''foto-punto''), null, null, ''nota'', null, 5)');
      if q = 'a tiempo' then perform prueba.pasa(2); else perform prueba.pasa(6); perform private.photo_tick(); perform prueba.pasa(4); end if;
      a := (select id from public.alerts where source = 'photo' and source_id = prueba.tarea());
      perform prueba.haz('datos: insert into storage.objects (bucket_id, name) values (''photo_reports'', prueba.u(''empresa'') || ''/'' || prueba.u(''garita-sitio'') || ''/'' || prueba.tarea() || ''.jpg'')');
      v := v || pg_temp.haz('g1: select public.photo_submit(prueba.tarea(), 14.6, -90.5, null, now())') || pg_temp.haz(format('%s: select public.alert_mark_seen(%L)', c, a)) || pg_temp.haz(format('%s: select public.alert_mark_read(%L)', c, a));
      perform pg_temp.suena(); 
      if q = 'a tiempo' then
        r := pg_temp.t(r, 'C44 la foto llegó a tiempo y la abre quien la pidió: se cierra como hoy', v !~ 'ERROR' and pg_temp.quedo(a) like 'cerrada justified Supervisor Uno · terminó %· -', v || pg_temp.quedo(a));
      else
        r := pg_temp.t(r, case q when 'sup' then 'C40' when 'mon' then 'C41' else 'C42' end || ' la foto llega tarde y ' || q || ' la abre: deja de sonar y queda por decidir', v !~ 'ERROR' and pg_temp.quedo(a) = 'por decidir · terminó ' || w || ' · photo_missing' and pg_temp.corre(a, 60) = 'nadie'
                       and pg_temp.dato(a, w || ' vio la foto a las \d\d:\d\d\. Falta que la administración decida') = 1, v || pg_temp.quedo(a));
        if q = 'adm' then
          perform pg_temp.resuelve('adm', a, 'justified', null, 'No tenía señal');
          r := pg_temp.t(r, 'C42 ... y la decide al cerrarla con resultado', pg_temp.quedo(a) = 'cerrada justified Administración · terminó Administración · photo_missing', pg_temp.quedo(a));
        end if;
      end if;
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  -- ══ El relevo que no llegó ══
  foreach c in array array['C33', 'C43', 'C44'] loop
    foreach q in array array['stay', 'supervisor'] loop
      begin
        update public.shifts set ends_at = now() where id = prueba.u('turno1');
        insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at) values (prueba.u('turno2'), prueba.u('empresa'), prueba.u('garita-sitio'), prueba.u('garita'), prueba.u('g2'), now(), now() + interval '8 hours');
        perform prueba.pasa(16); perform prueba.haz('g1: ' || prueba.late('b2')); perform private.relief_tick();
        a := (select id from public.alerts where source = 'relief' and title like 'El relevo no llegó%' limit 1);
        if c = 'C33' then perform pg_temp.resuelve('sup', a, 'fault', 'absent', 'No vino'); elsif c = 'C43' then update public.alerts set guard_id = prueba.u('g2'), suggested_fault = 'absent', review_pending = true where id = a; end if;
        w := pg_temp.quedo(a); perform prueba.pasa(1);
        v := pg_temp.haz(format('sup: select public.relief_decide(prueba.u(''garita''), %L, ''Se queda'')', q));
        n := (select count(*) from public.shift_coverages s where s.post_id = prueba.u('garita') and s.decided_by = prueba.u('sup'));
        r := pg_temp.t(r, c || ' ' || q || case c when 'C33' then ' con el relevo reportado' when 'C43' then ' con "posible falta: ausente" sonando' else ' sin posible falta' end || case c when 'C44' then ': se cierra como hoy' else ': el relevo queda decidido y la falta por decidir' end,
          v !~ 'ERROR' and n > 0 and pg_temp.quedo(a) = case c when 'C44' then 'cerrada justified Supervisor Uno · terminó Supervisor Uno · -' else 'por decidir · terminó Supervisor Uno · absent' end
          and (c = 'C44' or pg_temp.dato(a, 'Supervisor Uno, a las \d\d:\d\d: .*Falta que la administración decida') = 1), v || w || ' / ' || pg_temp.quedo(a) || ' ' || n || ' ' || (select string_agg(m.body, ' | ') from public.alert_messages m where m.alert_id = a));
        raise exception using errcode = 'P0F02';
      exception when sqlstate 'P0F02' then null; end;
    end loop;
  end loop;

  begin
    alter table public.site_posts disable trigger site_post_one_guard;  -- el aviso es de puestos viejos con dos guardas a la vez
    perform pg_temp.de_dos(); a := (select id from public.alerts where kind = 'puesto_incompleto' limit 1); update public.alerts set guard_id = prueba.u('g2') where id = a;
    v := pg_temp.resuelve('sup', a, 'fault', 'absent', 'No vino'); w := pg_temp.quedo(a);
    update public.site_posts set guards_on_duty = 1 where id = prueba.u('garita'); perform private.shift_rules_tick();  -- se corrige el puesto: pide uno
    r := pg_temp.t(r, 'C34 reportado "puesto incompleto" y se completa: sigue por decidir, con el dato', not exists (select 1 from private.post_short) and w = 'por decidir · terminó Supervisor Uno · absent' and pg_temp.quedo(a) = w and pg_temp.dato(a, 'ya tiene los guardas que pide.*Falta que la administración decida') = 1, v || w || ' / ' || pg_temp.quedo(a));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    a := pg_temp.posible(); b := pg_temp.posible('red'); perform pg_temp.resuelve('sup', a); perform pg_temp.suena();
    v := pg_temp.haz('dueño: select public.set_company_module(prueba.u(''empresa''), ''rondas'', false)');
    r := pg_temp.t(r, 'C35 se apaga el módulo: la que está por decidir sigue, con el dato y sin sonar', pg_temp.quedo(a) = 'por decidir · terminó Supervisor Uno · round_missed' and pg_temp.dato(a, 'Módulo desactivado. Falta que la administración decida') = 1 and pg_temp.corre(a, 60) = 'nadie', v || pg_temp.quedo(a));
    r := pg_temp.t(r, 'C35 ... y las demás se cierran como hoy', pg_temp.quedo(b) like 'cerrada justified Sistema · terminó Sistema%', pg_temp.quedo(b));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ══ Lo que termina el sistema ══
  begin
    a := pg_temp.vacia(); perform pg_temp.minutos(19); w := (pg_temp.al(a)).case_state; v := pg_temp.recibe('g2'); c := pg_temp.quedo(a); x := pg_temp.al(a);
    perform pg_temp.minutos(5); v := v || pg_temp.entrega('g2'); q := pg_temp.minutos(8);
    r := pg_temp.t(r, 'C36 la dejó por decidir en administración, el puesto se vuelve a quedar solo y suena como hoy', w = 'escalated' and c like 'por decidir%' and x.attend_state = 'cumplido' and q ~ 'sup|adm|mon', v || w || ' ' || c || ' ' || q);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- El puesto que se queda solo sin que se sepa de quién fue: subió a la administración y después lo cubre otro.
  begin
    a := pg_temp.vacia(); update public.alerts set guard_id = null where id = a; perform pg_temp.minutos(19); w := (pg_temp.al(a)).case_state;
    v := pg_temp.recibe('g2'); x := pg_temp.al(a);
    r := pg_temp.t(r, 'C36 puesto sin guarda conocido, ya en administración y cubierto: queda por decidir', v !~ 'ERROR' and w = 'escalated' and x.guard_id is null and pg_temp.quedo(a) like 'por decidir%', v || w || ' ' || pg_temp.quedo(a));
    foreach q in array array['adm', 'sup', 'mon'] loop
      j := (pg_temp.haz(format('%s: select public.alert_card(x) as v from public.alerts x where x.id = %L', q, a))::jsonb -> 0 -> 'v' -> 'fault');
      r := pg_temp.t(r, 'C36 ... la tarjeta de ' || q || ' dice que está por decidir, a quién le toca y no nombra a nadie',
        (j ->> 'pending')::boolean and (j ->> 'decides')::boolean = (q = 'adm') and (j ->> 'clears')::boolean = (q = 'adm') and j -> 'reports' = '[]', coalesce(j::text, 'sin tarjeta'));
    end loop;
    v := pg_temp.resuelve('sup', a, 'justified', null, 'Ya hay guarda');
    r := pg_temp.t(r, 'C36 ... el supervisor no la cierra: lo suyo queda como reporte', pg_temp.quedo(a) like 'por decidir%' and pg_temp.reportes(a) = 'Supervisor Uno no fue', v || pg_temp.quedo(a) || ' ' || pg_temp.reportes(a));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  foreach q in array array['antes de subir', 'ya en administración'] loop
    begin
      update public.site_posts set guards_on_duty = 1, guards_required = 1 where id = prueba.u('porton');
      perform prueba.haz(prueba.turno_porton('turno2')); perform prueba.pasa(16); perform private.start_tick(); a := (select id from public.alerts where source = 'late_start' and severity = 'orange' limit 1); 
      if q like 'ya%' then perform pg_temp.corre(a, 37); else perform prueba.pasa(4); end if;
      w := (pg_temp.al(a)).case_state; t := now(); perform pg_temp.suena(); v := pg_temp.haz('g2: ' || prueba.inicia('g2', 'porton-sitio', 'i2')) || pg_temp.haz('g2: ' || prueba.recibe('porton', 'r2')); x := pg_temp.al(a); c := pg_temp.corre(a, 60);
      r := pg_temp.t(r, 'C47 inicia turno tarde, ' || q || ': deja de sonar y queda por decidir, con su hora y sin nombre de persona', w = case when q like 'ya%' then 'escalated' else 'open' end and x.case_state = w and pg_temp.quedo(a) = 'por decidir · terminó Sistema · late' and x.resolved_at = t
                     and x.resolved_by is null and c = 'nadie', v || w || ' ' || pg_temp.quedo(a) || ' ' || c || ' ' || x.resolved_at || ' ' || t);
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  foreach q in array array['llega', 'recibe', 'se apaga'] loop
    begin
      alter table public.site_posts disable trigger site_post_one_guard;
      perform pg_temp.de_dos(); perform pg_temp.manda('sup', 'g2', 10); perform pg_temp.atrasa('g2', 20); v := pg_temp.atrasa('g2', 40); a := (select id from public.alerts where kind = 'quien_cubria_no_llego'); w := pg_temp.quedo(a);
      if q = 'se apaga' then perform pg_temp.entrega(); w := pg_temp.quedo(a); perform prueba.haz('datos: update public.sites set active = false where id = prueba.u(''garita-sitio'')'); else v := v || pg_temp.llega('g2'); end if;
      if q = 'recibe' then v := v || pg_temp.recibe('g2'); end if;
      r := pg_temp.t(r, 'C48 "Dijo que cubría y no ha llegado" y ' || case q when 'llega' then 'al fin llega' when 'recibe' then 'llega y recibe el puesto' else 'el sitio se apaga' end || ': se cierra sola, como hoy',
                     v !~ 'ERROR' and w = 'sonando · terminó - · -' and pg_temp.quedo(a) = 'cerrada justified Sistema · terminó Sistema · -', v || coalesce(w, 'sin alerta') || ' / ' || coalesce(pg_temp.quedo(a), ''));
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  begin
    update public.site_posts set guards_on_duty = 1, guards_required = 1 where id = prueba.u('porton');
    perform prueba.haz(prueba.turno_porton('turno2')); perform prueba.pasa(16); perform private.start_tick(); a := (select id from public.alerts where source = 'late_start' and severity = 'orange' limit 1); w := pg_temp.quedo(a);
    v := pg_temp.haz('sup: select public.shift_cover(prueba.u(''turno2''), prueba.u(''g3''), null, ''Lo mando yo'', now() + interval ''10 minutes'', true)') || pg_temp.haz('g3: select public.shift_cover_arrive(prueba.u(''turno2''), 14.6, -90.5)');
    x := pg_temp.al(a);
    r := pg_temp.t(r, 'C49 llega quien cubría el puesto de Juan: su ausencia queda por decidir en administración, como hoy', v !~ 'ERROR' and x.case_state = 'escalated' and x.attend_state = 'cumplido' and x.guard_id = prueba.u('g2') and pg_temp.quedo(a) = 'por decidir · terminó - · absent', v || w || ' / ' || pg_temp.quedo(a) || ' ' || x.case_state);
    v := pg_temp.resuelve('sup', a, 'fault', 'absent', 'No vino');
    r := pg_temp.t(r, 'C49 ... y el supervisor no la decide', (pg_temp.al(a)).case_state = 'escalated' and pg_temp.quedo(a) like 'por decidir%', v || pg_temp.quedo(a));
    v := pg_temp.resuelve('adm', a, 'justified', null, 'Avisó a tiempo');
    r := pg_temp.t(r, 'C49 ... la administración sí, y ninguna persona queda como quien la terminó', pg_temp.quedo(a) = 'cerrada justified Administración · terminó Sistema · absent', v || pg_temp.quedo(a));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ══ Lo de antes ══
  begin
    a := pg_temp.posible(); perform pg_temp.resuelve('adm', a); perform pg_temp.haz(format('adm: select public.case_consequence_set(%L, ''verbal'', ''Se habló con él'')', a));
    -- Así quedaba cuando la podía poner el supervisor.
    update public.alerts set closed_by = prueba.u('sup'), closed_name = 'Supervisor Uno', closed_role = 'supervisor', resolved_by = prueba.u('sup'), resolved_name = 'Supervisor Uno' where id = a;
    update public.alert_case_events set actor_id = prueba.u('sup'), actor_name = 'Supervisor Uno', actor_role = 'supervisor' where alert_id = a;
    update public.case_consequences set decided_by = prueba.u('sup'), decided_name = 'Supervisor Uno' where alert_id = a;
    r := pg_temp.t(r, 'C21 la falta que puso antes un supervisor sigue igual y en el historial del guarda', pg_temp.quedo(a) = 'cerrada fault Supervisor Uno · terminó Supervisor Uno · round_missed' and pg_temp.faltas() = 1, pg_temp.quedo(a) || pg_temp.faltas());
    r := pg_temp.t(r, 'C21 ... y su consecuencia también', (select count(*) = 1 from public.case_consequences where alert_id = a and decided_by = prueba.u('sup') and state <> 'void'));
    v := pg_temp.haz(format('sup: select public.case_change(%L, ''justified'', null, ''Avisó'', ''Me equivoqué'')', a)); w := pg_temp.haz(format('adm: select public.case_change(%L, ''justified'', null, ''Avisó'', ''Me equivoqué'')', a));
    r := pg_temp.t(r, 'C21 ... la corrige solo la administración, y sigue diciendo quién la cerró', v like '%El resultado solo lo cambia la administración%' and w !~ 'ERROR' and pg_temp.quedo(a) like 'cerrada justified Supervisor Uno%', v || w || pg_temp.quedo(a));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ══ Desde cuándo una persona la dio por terminada, fila por fila ══
  foreach q in array array['la cierra una persona', 'la reporta una persona', 'reportada y decidida después', 'la termina el sistema y la decide una persona', 'la cierra una persona por otra pantalla', 'la cierra el sistema', 'reabierta'] loop
    begin
      a := case when q in ('la cierra una persona', 'la cierra una persona por otra pantalla', 'la cierra el sistema') then pg_temp.sin_falta() else pg_temp.posible() end; t := now();
      case q when 'la cierra una persona' then perform pg_temp.resuelve('sup', a, 'justified', null, 'Todo en orden');
             when 'la termina el sistema y la decide una persona' then update public.alerts set resolved_at = now(), resolved_name = 'Sistema', resolved_note = 'Terminó' where id = a;
             when 'la cierra una persona por otra pantalla' then update public.alerts set reviewed_at = now(), reviewed_by = prueba.u('sup'), review_note = 'Vista' where id = a;
             when 'la cierra el sistema' then update public.alerts set reviewed_at = now(), review_note = 'Un dato la desmintió' where id = a;
             else perform pg_temp.resuelve('sup', a); end case;
      perform prueba.pasa(30);
      if q like '%decid%' or q = 'reabierta' then perform pg_temp.resuelve('adm', a); end if;
      if q = 'reabierta' then v := pg_temp.reabre(a); else v := ''; end if;
      x := pg_temp.al(a);
      r := pg_temp.t(r, 'C37 ' || q || ': ' || case when q in ('la cierra el sistema', 'reabierta') or q like 'la termina%' then 'nadie' else 'la hora de esa persona' end,
        private.ended_by_person_at(x) is not distinct from case when q in ('la cierra el sistema', 'reabierta') or q like 'la termina%' then null else now() - interval '30 minutes' end
        and x.case_state = case q when 'la reporta una persona' then 'open' when 'reabierta' then 'escalated' else 'closed' end, v || coalesce(private.ended_by_person_at(x)::text, 'nadie') || ' ' || x.case_state);
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  -- ══ La tabla del candado, casilla por casilla: qué llega × cómo estaba ══
  foreach q in array array['decide quien puede', 'decide quien no puede', 'la da por vista', 'el sistema la da por revisada', 'el sistema dice que terminó'] loop
    foreach c in array array['sin falta', 'sonando', 'por decidir'] loop
      continue when q = 'decide quien no puede' and c = 'sin falta';  -- no existe: sin falta de por medio, justificar puede siempre
      begin
        a := case c when 'sin falta' then pg_temp.sin_falta() else pg_temp.posible() end;
        if c = 'por decidir' then perform pg_temp.resuelve('mon', a); end if;
        perform prueba.pasa(5); w := pg_temp.quedo(a); t := (pg_temp.al(a)).resolved_at; n := (select count(*) from public.alert_messages where alert_id = a);
        -- Directo en la tabla, como lo haría cualquier función que no pregunta antes.
        perform prueba.como(case when q = 'decide quien puede' then 'adm' when q like 'el sistema%' then null else 'sup' end);
        if q like 'decide%' then
          update public.alerts set case_state = 'closed', case_outcome = 'justified', case_note = 'Dato nuevo', closed_at = now(), closed_by = prueba.u(case q when 'decide quien puede' then 'adm' else 'sup' end), closed_name = 'Quien sea' where id = a;
        elsif q = 'la da por vista' then update public.alerts set reviewed_at = now(), reviewed_by = prueba.u('sup'), review_outcome = 'justified', review_note = 'Dato nuevo' where id = a;
        elsif q = 'el sistema la da por revisada' then update public.alerts set reviewed_at = now(), review_outcome = 'justified', review_note = 'Dato nuevo' where id = a;
        else update public.alerts set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema', resolved_note = 'Dato nuevo' where id = a and resolved_at is null; end if;
        perform prueba.como(null); x := pg_temp.al(a); v := pg_temp.quedo(a); j := to_jsonb(pg_temp.dato(a, 'Dato nuevo'));
        r := pg_temp.t(r, 'C46 ' || q || ', ' || c, case
            when c = 'por decidir' and q <> 'decide quien puede' then v = w and x.resolved_at = t and j::int = case when q like '%terminó' then 0 else 1 end
            when c = 'sonando' and q in ('decide quien no puede', 'la da por vista') then v = 'por decidir · terminó Supervisor Uno · round_missed' and x.resolved_at = now() and j::int = 1
            when c = 'sonando' and q like '%terminó' then v = 'por decidir · terminó Sistema · round_missed' and x.resolved_at = now()
            else v like 'cerrada justified%' and j::int = 0 end, w || ' / ' || v || ' ' || j::text);
        -- Vuelve a llegar lo mismo: no se anota otra vez.
        if c = 'por decidir' and q in ('la da por vista', 'el sistema la da por revisada') then
          update public.alerts set reviewed_at = now(), reviewed_by = case when q like 'la da%' then prueba.u('sup') end, review_note = 'Dato nuevo' where id = a;
          r := pg_temp.t(r, 'C46 ' || q || ', otra vez: el dato sigue anotado una sola vez', pg_temp.quedo(a) = w and pg_temp.dato(a, 'Dato nuevo') = 1, pg_temp.dato(a, 'Dato nuevo')::text);
        end if;
        raise exception using errcode = 'P0F02';
      exception when sqlstate 'P0F02' then null; end;
    end loop;
  end loop;

  -- ══ La versión del guarda, antes de decidir ══
  begin
    a := pg_temp.posible(); perform pg_temp.resuelve('sup', a); n := (select count(*) from public.push_outbox); v := pg_temp.dice(a, 'Se me apagó el teléfono');
    j := pg_temp.de_la_falta(a, 'adm');
    r := pg_temp.t(r, 'C50 da su versión sin que se haya decidido: la administración la lee en el caso y sigue por decidir', v !~ 'ERROR' and pg_temp.quedo(a) like 'por decidir%' and j -> 'said' -> 0 ->> 'body' = 'Se me apagó el teléfono' and j ->> 'guard' = 'Guarda Uno', v || coalesce(j::text, '-'));
    r := pg_temp.t(r, 'C50 ... sin aviso al teléfono de nadie', n = (select count(*) from public.push_outbox));
    foreach q in array array['sup', 'mon'] loop
      j := pg_temp.de_la_falta(a, q);
      r := pg_temp.t(r, 'C61 ' || q || ' abre la tarjeta: ni la versión ni si la dio', (j ->> 'pending')::boolean and not j ? 'said' and not j ? 'guard', coalesce(j::text, '-'));
    end loop;
    v := pg_temp.resuelve('adm', a); j := pg_temp.mia(a);
    r := pg_temp.t(r, 'C50 ... y al decidirla como falta sale en su historial, decidida y con su versión', v !~ 'ERROR' and not (j ->> 'pending')::boolean and not j ? 'reports' and j::text ~ 'apagó', coalesce(j::text, '-'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.posible(); perform pg_temp.resuelve('sup', a); j := pg_temp.de_la_falta(a, 'adm'); v := pg_temp.resuelve('adm', a);
    r := pg_temp.t(r, 'C51 no contesta: la tarjeta dice que no hay versión y la administración decide igual', j -> 'said' = '[]' and v !~ 'ERROR' and pg_temp.quedo(a) like 'cerrada fault%', v || coalesce(j::text, '-'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  foreach q in array array['fault', 'justified'] loop
    begin
      a := pg_temp.posible(); perform pg_temp.resuelve('sup', a); perform pg_temp.resuelve('adm', a, q); w := pg_temp.quedo(a); v := pg_temp.dice(a, 'Estaba con una visita');
      r := pg_temp.t(r, 'C52 la deciden (' || q || ') mientras escribe: su versión queda en el caso y no cambia lo decidido', v !~ 'ERROR' and pg_temp.dato(a, 'Estaba con una visita') = 1 and pg_temp.quedo(a) = w, v || w);
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;
  begin
    a := pg_temp.posible(); perform pg_temp.resuelve('sup', a); v := '';
    for n in 1..3 loop perform prueba.pasa(1); v := v || pg_temp.dice(a, 'Versión ' || n); end loop;
    j := pg_temp.mia(a); w := pg_temp.dice(a, 'Versión 4');
    r := pg_temp.t(r, 'C53 tres versiones antes de decidir; la cuarta se rechaza y dice por qué', v !~ 'ERROR' and (j ->> 'replies_left')::int = 0 and w ~ 'ya dio su versión 3 veces .*podrá responder otra vez cuando decida', v || w);
    perform prueba.pasa(1); perform pg_temp.resuelve('adm', a); j := pg_temp.mia(a); perform prueba.pasa(1); v := pg_temp.dice(a, 'No es justo');
    r := pg_temp.t(r, 'C53 ... decidida, puede responder otra vez', (j ->> 'replies_left')::int = 3 and v !~ 'ERROR' and (pg_temp.mia(a) ->> 'replies_left')::int = 2, v || coalesce(j::text, '-'));
    v := pg_temp.reabre(a); j := pg_temp.mia(a);
    r := pg_temp.t(r, 'C53 ... reabrir no devuelve ninguna', v !~ 'ERROR' and (j ->> 'replies_left')::int = 2, v || coalesce(j::text, '-'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    update public.site_posts set guards_on_duty = 1, guards_required = 1 where id = prueba.u('porton');
    perform prueba.haz(prueba.turno_porton('turno2')); perform prueba.pasa(16); perform private.start_tick(); a := (select id from public.alerts where source = 'late_start' and severity = 'orange' limit 1); perform prueba.pasa(24);
    perform pg_temp.haz('g2: ' || prueba.inicia('g2', 'porton-sitio', 'i2')); perform pg_temp.haz('g2: ' || prueba.recibe('porton', 'r2')); j := pg_temp.mia(a, 'g2'); v := pg_temp.dice(a, 'No pasó el bus', 'g2');
    r := pg_temp.t(r, 'C54 la que dejó el sistema: la ve por decidir, con "Sistema", su hora y lo que pasó, y da su versión', (j ->> 'pending')::boolean and j ->> 'recorded_role' = 'system' and j ->> 'recorded_at' is not null and j ->> 'note' is not null and j -> 'reports' = '[]'
                   and j ->> 'fault_type' = 'late' and pg_temp.le_avisan(a) = 1 and v !~ 'ERROR' and pg_temp.quedo(a) like 'por decidir%', v || coalesce(j::text, '-') || pg_temp.le_avisan(a));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.posible(); b := pg_temp.sin_falta('red'); v := pg_temp.dice(a, 'Todavía suena'); perform pg_temp.resuelve('sup', a); perform pg_temp.resuelve('sup', b, 'justified', null, 'Todo en orden');
    w := pg_temp.dice(a, 'Yo lo vi', 'g2') || pg_temp.dice(b, 'Yo no fui');
    r := pg_temp.t(r, 'C55 otro guarda ni la ve ni la contesta; mientras suena o sin posible falta no se acepta versión', pg_temp.mia(a, 'g2') is null and pg_temp.mia(b) is null and w ~ 'no autorizado.*no tiene una falta por decidir ni registrada' and v ~ 'no tiene una falta por decidir ni registrada', v || w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.posible(); perform pg_temp.resuelve('sup', a); b := gen_random_uuid(); v := pg_temp.dice(a, 'Una sola vez', 'g1', b) || pg_temp.dice(a, 'Una sola vez', 'g1', b);
    r := pg_temp.t(r, 'C56 la misma versión dos veces por la cola queda una', v !~ 'ERROR' and pg_temp.dato(a, 'Una sola vez') = 1 and (pg_temp.mia(a) ->> 'replies_left')::int = 2, v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  foreach q in array array['sin guarda', 'guarda dado de baja'] loop
    begin
      a := pg_temp.posible();
      if q = 'sin guarda' then update public.alerts set guard_id = null where id = a; else update public.profiles set active = false where id = prueba.u('g1'); end if;
      v := pg_temp.resuelve('sup', a, 'justified', null, 'Ya hay guarda'); j := pg_temp.de_la_falta(a, 'adm');
      r := pg_temp.t(r, 'C57 ' || q || ': queda por decidir y no sale aviso', v !~ 'ERROR' and pg_temp.quedo(a) like 'por decidir%' and pg_temp.le_avisan(a) = 0 and j ? 'said' = (q <> 'sin guarda'), v || pg_temp.quedo(a) || coalesce(j::text, '-'));
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;
  begin
    a := pg_temp.posible(); perform pg_temp.resuelve('sup', a, 'fault', 'photo_missing', 'La primera nota'); perform prueba.pasa(1); perform pg_temp.resuelve('mon', a, 'fault', 'other', 'Otro reporte'); n := pg_temp.le_avisan(a);
    j := pg_temp.mia(a); perform prueba.pasa(1); perform pg_temp.resuelve('adm', a); perform prueba.pasa(1); v := pg_temp.reabre(a); perform prueba.pasa(1);
    update public.alerts set resolved_at = now(), resolved_name = 'Sistema', resolved_note = 'Ya reporta' where id = a;
    r := pg_temp.t(r, 'C58 dos reportes: un solo aviso, y ve los dos en orden', n = 1 and jsonb_array_length(j -> 'reports') = 2 and j ->> 'note' = 'La primera nota', n || coalesce(j::text, '-'));
    j := pg_temp.mia(a);
    r := pg_temp.t(r, 'C58 ... reabierta y otra vez por decidir: avisa de nuevo y no trae los reportes de antes', v !~ 'ERROR' and pg_temp.le_avisan(a) = 2 and j -> 'reports' = '[]' and j ->> 'note' = 'Ya reporta' and (j ->> 'pending')::boolean, v || pg_temp.le_avisan(a) || coalesce(j::text, '-'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.vacia(); update public.alerts set guard_id = prueba.u('g1') where id = a; perform pg_temp.minutos(19); v := pg_temp.recibe('g2'); w := pg_temp.quedo(a); perform prueba.pasa(5);
    -- Lo que hace private.alert_fact cuando el puesto vuelve a quedar vacío, y private.post_guard_back cuando se cubre otra vez.
    perform private.alert_commit('suelta', a); c := pg_temp.quedo(a); perform prueba.pasa(5); v := v || pg_temp.haz(format('reloj: select private.fault_report(%L, ''Garita ya tiene guarda'', p_who => ''Guarda Dos'')', a)); o := pg_temp.quedo(a);
    r := pg_temp.t(r, 'C62 el sistema la saca de "por decidir" y la vuelve a dejar: un solo aviso', v !~ 'ERROR' and w like 'por decidir%' and c like 'sonando%' and o like 'por decidir%' and pg_temp.le_avisan(a) = 1, v || w || ' / ' || c || ' / ' || o || ' ' || pg_temp.le_avisan(a));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.posible(); perform pg_temp.resuelve('sup', a); t := (pg_temp.al(a)).resolved_at; perform prueba.pasa(5); j := pg_temp.mia(a); w := '';
    foreach q in array array['status', 'fault_type', 'recorded_role', 'recorded_by', 'note'] loop w := w || coalesce(j ->> q, 'vacío') || '|'; end loop;
    r := pg_temp.t(r, 'C63 lo que recibe el APK de hoy, dato por dato', w = 'review|round_missed|supervisor|vacío|No mandó la foto|' and (j ->> 'recorded_at')::timestamptz = t - interval '5 minutes', w || (j ->> 'recorded_at') || ' ' || t);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.posible(); perform prueba.como('sup'); update public.alerts set reviewed_at = now(), reviewed_by = prueba.u('sup'), review_note = 'Ya la vi' where id = a; perform prueba.como(null); j := pg_temp.mia(a);
    r := pg_temp.t(r, 'C54 la que una persona dio por vista en otra pantalla: dice "Supervisión" y su nota, no el nombre', j ->> 'recorded_role' = 'staff' and j ->> 'note' = 'Ya la vi' and j::text !~ 'Supervisor Uno', coalesce(j::text, '-'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    a := pg_temp.posible(); perform pg_temp.resuelve('sup', a, 'fault', 'photo_missing', repeat('muy largo ', 40)); select body into v from public.push_outbox where subject_id = a and title ~ 'reportaron';
    r := pg_temp.t(r, 'C7 una nota larga se corta y el aviso conserva qué hacer', length(v) < 300 and v like '%…». Todavía no es una falta: toque para dar su versión antes de que la administración decida.', v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- La que el sistema dejó por decidir en administración no tiene hora de término; si el problema termina, la toma.
  begin
    a := pg_temp.vacia(); update public.alerts set guard_id = prueba.u('g1') where id = a; perform pg_temp.minutos(19); perform pg_temp.recibe('g2'); w := pg_temp.quedo(a);
    update public.alerts set resolved_at = now(), resolved_name = 'Sistema', resolved_note = 'Dato nuevo' where id = a and resolved_at is null; x := pg_temp.al(a);
    r := pg_temp.t(r, 'C46 el sistema dice que terminó, por decidir en administración sin hora: toma la hora y sigue por decidir', w like 'por decidir · terminó -%' and pg_temp.quedo(a) like 'por decidir · terminó Sistema%' and x.resolved_at = now() and x.case_state = 'escalated', w || ' / ' || pg_temp.quedo(a));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  raise exception E'\nINFORME:%', r;
end $$;
