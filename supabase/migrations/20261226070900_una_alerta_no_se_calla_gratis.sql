-- Una sola escalera para todas las alertas, 2 de 4: pasa a decidir la escalera.
-- Diseño: docs/disenos/una-alerta-no-se-calla-gratis.md. La 1 (20261226070700) agregó lo que falta; la 3 (20261226071300) borra lo viejo, y la 4 (20261226071700), lo que solo sirvió para el cambio.

-- Lo que estas funciones dejan de decidir (cada una, a quién se lo pregunta ahora):
-- barrera: quita líneas de private.alert_alarm_plan: la cuenta de minutos desde que nació; ahora devuelve los pasos con quien puede oír y el momento lo lleva la alerta (step, step_since).
-- barrera: quita líneas de private.alert_ring: escribía el aviso por su lista; ahora le suena a quienes dice private.alert_alarm_plan.
-- barrera: quita líneas de private.cover_deadline: el corte a los minutos de la empresa aunque se hubiera aceptado una hora más tarde; la hora aceptada manda.
-- barrera: quita líneas de private.post_on_way: contaba los minutos de la empresa; ahora pregunta si la promesa vale a private.cover_promise.
-- barrera: quita líneas de private.alert_notify: su lista de a quién y cómo suena al nacer; ahora le pide el primer paso a private.alert_climb.
-- barrera: quita líneas de private.alert_ladder_tick: el reloj de prueba que solo anotaba en public.alert_ladder_shadow; ahora es el reloj de verdad.
-- barrera: quita líneas de public.alert_respond: la hora que inventaba, el amarillo que pintaba y su texto; la promesa la escribe private.alert_commit.
-- barrera: quita líneas de public.alert_arrive: lo mismo; "Llegué" lo escribe private.alert_commit.
-- barrera: quita líneas de private.patrol_missed_alert: su lista de a quién le suena; el color y el aviso son de private.alert_fact y private.alert_ring.
-- barrera: quita líneas de private.entry_alert_open: le sonaba a todos menos al administrador; lo que toca a administración lo dice la fila, y aquí queda el aviso al supervisor.
-- barrera: quita líneas de private.alert_state: leía el espejo (cover_state); lee el compromiso (attend_*).
-- barrera: quita líneas de private.alert_overdue: leía el espejo; lee el compromiso.
-- barrera: quita líneas de private.alert_status: leía el espejo; lee el compromiso.
-- barrera: quita líneas de private.alert_color: el color guardado aparte (attend_orig_sev); severity ya no se pinta y el amarillo se calcula aquí.
-- barrera: quita líneas de public.case_escalate: escribía "escalated" por su cuenta; lo escribe private.alert_climb.
-- barrera: quita líneas de public.case_reopen: escribía "escalated" por su cuenta; lo escribe private.alert_climb.
-- barrera: quita líneas de private.cover_link: escribía la hora, el color y el espejo; los escribe private.alert_commit.
-- barrera: quita líneas de private.shift_cover_do: el texto de "Ya no vaya" (private.cover_off_text), a quién le suena el envío y el cierre de "quien cubría no llegó" (private.alert_commit).
-- barrera: quita líneas de public.cover_cant_arrive: buscaba el envío y hacía sonar por su cuenta; lo busca private.cover_at_tap y lo decide private.alert_commit.
-- barrera: quita líneas de private.cover_end_without_site: el texto de "Ya no vaya"; lo escribe private.cover_off_text.
-- barrera: quita líneas de private.cover_alerts: la condición de qué alertas resuelve quien cubre; la contesta private.cover_ends.
-- barrera: quita líneas de private.late_start_close: la condición de qué alertas resuelve quien inicia turno; la contesta private.start_ends.
-- barrera: quita líneas de private.shift_end_close: la condición de qué alertas resuelve quien recibe o entrega; la contesta private.handover_ends.
-- barrera: quita líneas de private.post_empty_case: la condición de qué alertas dicen que el puesto está solo; la contesta private.post_empty_cases.
-- barrera: quita líneas de private.cover_release: el texto de "Ya no vaya", el color y "escalated"; los escriben private.cover_off_text, private.alert_commit y private.alert_climb.
-- barrera: quita líneas de private.cover_arrived_apply: el color, el espejo y "escalated"; los escriben private.alert_commit y private.alert_climb.
-- barrera: quita líneas de private.cover_keep: escribía en la alerta; se lo pide a private.alert_commit.
-- barrera: quita líneas de private.cover_arrival_tick: decidía quién no llegó y abría la alerta ya subida; lo ve private.alert_ladder_tick y lo decide private.alert_commit. Queda avisarle a quien iba que el turno terminó.
-- barrera: quita líneas de private.alert_return_case: su lista de resultados que pasan directo (lo dice la fila) y el "exception" que guardaba a medias: si falla, se deshace y se reintenta.
-- barrera: quita líneas de private.alert_return_settle: el pase directo del corte a mano sin respuesta (private.alert_goes_straight) y el "exception" que guardaba a medias.
-- barrera: quita líneas de private.presence_check: su lista de a quién le suena al pasar a roja y el color a mano; los cambia private.alert_fact, que avisa.
-- barrera: quita líneas de private.fault_to_decide: el color y el espejo; los escribe private.alert_commit.
-- barrera: quita líneas de private.relief_coverage_notify: su lista de supervisores y administradores; suena la alerta por su paso. Queda lo que se le dice al guarda.
-- barrera: quita líneas de private.supervisor_idle_tick: su lista de monitoreo y administradores; lo dice su fila.
-- barrera: quita líneas de private.shift_location_tick: cerraba la naranja y abría una roja por lo mismo; es la misma alerta, que cambia de hecho con private.alert_fact.
-- barrera: quita líneas de private.alert_one_case: el color y la alarma a mano al juntar; los decide private.alert_fact, que avisa a private.alert_climb.
-- barrera: quita líneas de private.post_empty_check: decidía cuándo vuelve una cerrada mientras alguien va y el color; lo deciden private.alert_commit y private.alert_fact.
-- barrera: quita líneas de private.duty_end: el color, el espejo y contar si ya había sonado; los deciden private.alert_fact y private.alert_climb.
-- barrera: quita líneas de public.sites_attention: contaba sin atender por su cuenta; lo contesta private.alert_unattended.
-- barrera: quita líneas de public.supervisors_status: contaba sin atender por su cuenta; lo contesta private.alert_unattended.
-- barrera: quita líneas de public.set_alert_escalation: guardaba un tiempo por empresa; ahora contesta que se cambia en la ficha del sitio.
-- Las seis que siguen quedan solo para el texto viejo hasta 20261226071300, que las borra:
-- barrera: quita líneas de private.alert_auto_escalate: escribía "escalated"; le pide el paso a private.alert_climb.
-- barrera: quita líneas de private.alert_escalate_unreachable: pasaba a administración la que nadie podía oír; lo decide private.alert_climb al hacerla sonar.
-- barrera: quita líneas de private.cover_notify: su lista de administradores y monitoreo; queda el aviso a la persona de la que se habla.
-- barrera: quita líneas de private.cover_alert_sync: a quién le suena y qué se escribe cuando alguien deja de ir; lo decide private.alert_commit.
-- barrera: quita líneas de private.alert_recipients: la lista de a quién le suena; contesta el supervisor del sitio, menos a quien esta misma acción ya le avisó.
-- barrera: quita líneas de private.alert_ring_audience: la lista de a quién se le repite; contesta los de los pasos que ya sonaron, según private.alert_alarm_plan.

-- ---------------------------------------------------------------- Que termine lo que venía de antes, sin ocupar ninguna tabla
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

-- ---------------------------------------------------------------- Las tablas de los tipos, juntas y sin formarse
-- Las alertas no: se toman al final. Leer los tipos y los hechos sigue abierto. Los pasos y los minutos de un sitio no los lee nada de lo que
-- hoy suena ni el pánico: solo la lista de tipos que ve la administración, que espera a que esto termine.
do $$
declare
  v_antes text := current_setting('lock_timeout');
begin
  perform set_config('lock_timeout', '800ms', true);
  for i in 1..10 loop
    begin
      lock table public.alert_rules, private.alert_kinds in share row exclusive mode;
      lock table public.alert_alarm_steps, public.site_alert_timing in access exclusive mode;
      perform set_config('lock_timeout', v_antes, true);
      return;
    exception when lock_not_available then
      raise notice 'Las tablas de los tipos están ocupadas: intento % de 10', i;
    end;
    if i < 10 then perform pg_sleep(3); end if;
  end loop;
  raise exception 'Las tablas de los tipos siguieron ocupadas después de 10 intentos: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;

-- ---------------------------------------------------------------- Las filas
insert into public.alert_rules (kind, label, seen_by, alarm, enabled, level, can_disable, sort) values
  ('roja',                      'Todas las rojas',               '{supervisor,monitoreo,admin}', true, true, 'red',    false, 0),
  ('naranja',                   'Todas las naranjas',            '{supervisor,monitoreo,admin}', true, true, 'orange', false, 0),
  ('guarda_no_responde',        'Guarda no responde',            '{supervisor,monitoreo,admin}', true, true, 'red',    false, 2),
  ('sitio_sin_guarda',          'Sitio sin ningún guarda',       '{supervisor,monitoreo,admin}', true, true, 'red',    false, 2),
  ('llegada_por_revisar',       'Llegada por revisar',           '{supervisor,monitoreo,admin}', true, true, 'orange', true, 18),
  ('justificaciones_repetidas', 'Justificaciones repetidas',     '{supervisor,monitoreo,admin}', true, true, 'orange', true, 18);

update public.alert_rules set call_max_min = case kind when 'sin_senales' then 60 else 15 end
 where kind in ('sin_senales', 'sin_ubicacion', 'fuera_del_puesto');
update public.alert_rules set straight_to_admin = '{revisar,sin_comprobar,a_mano,repetido}' where kind = 'sin_senales';
update public.alert_rules set alarm = true where kind = 'puesto_incompleto'; -- es naranja: usa los pasos de su color

-- ---------------------------------------------------------------- Los pasos
-- El número del paso dice a quién le toca, siempre el mismo: 1 supervisor del sitio, 2 monitoreo, 3 administración.
alter table public.site_alert_timing drop constraint site_alert_timing_kind_step_fkey;
delete from public.alert_alarm_steps where kind <> 'panic';
alter table public.alert_alarm_steps
  add constraint alert_alarm_steps_who_check check (audience = (array['supervisor', 'monitoreo', 'admin'])[step]);
insert into public.alert_alarm_steps (kind, step, audience, minutes, parallel, floor_min, super_floor_min, max_min) values
  ('roja', 1, 'supervisor', 8, false, 5, 5, 60),    ('roja', 2, 'monitoreo', 10, false, 5, 5, 60),    ('roja', 3, 'admin', null, false, null, null, null),
  ('naranja', 1, 'supervisor', 16, false, 5, 5, 60), ('naranja', 2, 'monitoreo', 20, false, 5, 5, 60), ('naranja', 3, 'admin', null, false, null, null, null),
  ('guarda_no_responde', 1, 'supervisor', 2, false, 2, 2, 60), ('guarda_no_responde', 2, 'monitoreo', 3, false, 3, 3, 60),
  ('guarda_no_responde', 3, 'admin', null, false, null, null, null),
  ('supervisor_sin_actividad', 1, 'supervisor', null, false, null, null, null),
  ('supervisor_sin_actividad', 2, 'monitoreo', null, true, null, null, null),
  ('supervisor_sin_actividad', 3, 'admin', null, true, null, null, null);
insert into public.alert_alarm_steps (kind, step, audience)
select k, 3, 'admin' from unnest(array['puesto_sin_turno', 'sin_monitoreo', 'sitio_sin_emergencia', 'llegada_por_revisar', 'justificaciones_repetidas']) k;

-- Los minutos de un sitio van por tipo y paso, tenga el tipo pasos propios o use los de su color.
delete from public.site_alert_timing;
alter table public.site_alert_timing
  add constraint site_alert_timing_kind_fkey foreign key (kind) references public.alert_rules (kind) on delete cascade,
  add constraint site_alert_timing_step_check check (step in (1, 2)),
  add constraint site_alert_timing_panic_check check (kind <> 'panic');
create policy site_alert_timing_select on public.site_alert_timing for select to authenticated
  using ((select private.user_role()) = 'super_admin'
         or site_id in (select s.id from public.sites s where s.company_id = (select private.my_admin_company())));
revoke all on public.site_alert_timing from anon, authenticated;
grant select on public.site_alert_timing to authenticated;

-- ---------------------------------------------------------------- Los hechos
insert into private.alert_kinds (kind, rule, post_empty, needs_guard, on_way, problem_of, title)
values ('sitio_sin_guarda', 'sitio_sin_guarda', true, true, true, 'puesto', 'Puesto sin guarda (y no queda nadie en el sitio)');
update private.alert_kinds set rule = 'llegada_por_revisar' where kind in ('llegada_no_cuadra', 'llego_sin_qr');
update private.alert_kinds set rule = 'justificaciones_repetidas' where kind = 'justificaciones_repetidas';
-- Quien dijo que cubría y no llegó deja el puesto sin guarda: solo la calma alguien que vaya a ese puesto.
update private.alert_kinds set needs_guard = true where kind = 'quien_cubria_no_llego';

-- ---------------------------------------------------------------- 1. A quién y cuándo
-- Quiénes son los de un paso en ese sitio: 1 sus supervisores, 2 monitoreo, 3 administración. Nunca el guarda de la alerta.
create function private.step_people(p_company uuid, p_site uuid, p_step int, p_except uuid default null)
returns uuid[] language sql stable security definer set search_path = '' as $$
  select array(select p.id from public.profiles p
                where p.company_id = p_company and p.active and p.id is distinct from p_except
                  and case p_step
                        when 1 then p.role::text = 'supervisor' and exists (select 1 from public.supervisor_sites ss
                                                                             where ss.site_id = p_site and ss.supervisor_id = p.id)
                        when 2 then p.role::text = 'monitoreo'
                        when 3 then p.role::text = 'company_admin' end
                order by p.id)
$$;

-- De qué fila de la tabla salen los pasos de un tipo: de la suya si la tiene, y si no, de la de su color.
create function private.alert_row(p_kind text, p_level text)
returns text language sql stable security definer set search_path = '' as $$
  select case when exists (select 1 from public.alert_alarm_steps s where s.kind = p_kind) then p_kind
              when p_level = 'red' then 'roja' when p_level = 'orange' then 'naranja' end
$$;

drop function private.alert_alarm_plan(uuid);
-- Los pasos de esta alerta en su sitio: a quién le toca cada uno, cuántos minutos antes de subir y si alguien puede oír.
-- grp es el paso al que se llega: los que suenan a la vez comparten el mismo.
create function private.alert_alarm_plan(p_alert uuid)
returns table (step int, audience text, grp int, minutes int, who uuid[], hears boolean)
language sql stable security definer set search_path = '' as $$
  with a as (
    select x.*, private.alert_kind(x) as rule
      from public.alerts x where x.id = p_alert
  ), r as (
    select a.*, private.alert_row(a.rule, a.severity) as fila
      from a join public.alert_rules q on q.kind = a.rule
     where a.severity in ('red', 'orange') and q.alarm
  ), s as (
    select r.id, s.step, s.audience, s.parallel, r.company_id, r.site_id, r.guard_id,
           coalesce((select t.minutes from public.site_alert_timing t where t.site_id = r.site_id and t.kind = r.rule and t.step = s.step),
                    (select t.minutes from public.site_alert_timing t where t.site_id = r.site_id and t.kind = r.fila and t.step = s.step),
                    s.minutes) as minutes,
           sum(case when s.parallel then 0 else 1 end) over (order by s.step) as g
      from r join public.alert_alarm_steps s on s.kind = r.fila
  ), w as (
    select s.*, max(s.step) over (partition by s.g) as grp,
           private.step_people(s.company_id, s.site_id, s.step, s.guard_id) as who
      from s
  )
  select w.step, w.audience, w.grp::int, w.minutes, w.who, exists (select 1 from unnest(w.who) u where private.can_hear(u))
    from w order by w.step
$$;

-- Cómo se llama el siguiente que puede oír: lo que se le dice a quien se compromete, a quien la cierra y a quien va.
create function private.alert_next(p_alert uuid)
returns text language sql stable security definer set search_path = '' as $$
  select case coalesce((select p.audience from private.alert_alarm_plan(p_alert) p, public.alerts a
                         where a.id = p_alert and p.hears and p.step > coalesce(a.step, 0) order by p.step limit 1), 'admin')
           when 'supervisor' then 'el supervisor' when 'monitoreo' then 'monitoreo' else 'la administración' end
$$;

-- Lo que se le agrega a "vuelve a sonar": a quién sube, o nada si ya está arriba.
create function private.alert_climbs_to(p_alert uuid)
returns text language sql stable security definer set search_path = '' as $$
  select case when a.step = 3 then '' else replace(' y sube a ' || private.alert_next(p_alert), ' a el ', ' al ') end from public.alerts a where a.id = p_alert
$$;

-- La misma pregunta de siempre, y desde hace cuánto: una alerta que sigue abierta solo porque falta decidirla no se traga lo de ahora.
create function private.alert_cause_ended(p_alert uuid, p_for interval)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.alerts a where a.id = p_alert and a.cause_ended_at is not null and (p_for = interval '0' or a.cause_ended_at <= now() - p_for))
$$;

-- ---------------------------------------------------------------- 2. Qué la calla
-- Hasta cuándo está callada para todos (sin p_user) o para el teléfono de una persona. Vacío: le suena.
create function private.alert_hold(a public.alerts, p_user uuid default null)
returns timestamptz language sql stable security definer set search_path = '' as $$
  select case
    when a.case_state = 'closed' or a.resolved_at is not null or a.reviewed_at is not null or private.alert_cause_over(a)
         or a.attend_state = 'cumplido' or a.cause_ended_at is not null and a.cause_hold then 'infinity'::timestamptz
    when a.attend_state in ('en_camino', 'tomada', 'en_sitio') and a.attend_eta > now() then a.attend_eta
    -- A esta hora el puesto ya no pide guarda (R19): no hay a quién mandar. Si lo vuelve a pedir y sigue vacío, suena otra vez.
    when a.post_id is not null and private.case_post_empty(a) and not private.post_needs_guard(a.post_id)
         and not exists (select 1 from private.post_empty(a.post_id)) then 'infinity'::timestamptz
    -- "Entendido", "Lo llamo", "Envío apoyo", el "voy" de monitoreo y un texto: solo su teléfono, hasta que la alerta suba o
    -- alguien no cumpla. En administración no hay a dónde subir: menos de una hora.
    when p_user is not null then (
      select max(q.till) from (
        select case when a.step = 3 then m.created_at + interval '59 minutes' else 'infinity'::timestamptz end as till
          from public.alert_messages m
         where m.alert_id = a.id and m.author_id = p_user and m.kind in ('ack', 'calling', 'help', 'on_way', 'text')
           and m.created_at > a.step_since) q
       where q.till > now())
  end
$$;

-- Sin nadie que la lleve: su hecho sigue y nadie dio su hora. También cuenta la que no le suena a nadie porque nadie tiene
-- dónde recibirla: esa es la que menos se puede perder de vista.
create function private.alert_unattended(a public.alerts)
returns boolean language sql stable security definer set search_path = '' as $$
  select a.source <> 'panic' and a.severity in ('red', 'orange') and private.alert_hold(a) is null
$$;

-- ---------------------------------------------------------------- 3. Hacer sonar
create or replace function private.alert_ring(p_alert uuid, p_title text default null, p_body text default null)
returns integer language plpgsql security definer set search_path = '' as $$
declare
  a public.alerts%rowtype;
  v_site text;
  v_text text;
  v_n int;
  v_min int;
  v_first boolean;
  v_who uuid[];
  u uuid;
begin
  perform private.alert_old_settle(p_alert);  -- Hasta la 20261226071300: quien la hace sonar puede ser un texto viejo que la acaba de escribir como antes.
  select * into a from public.alerts where id = p_alert;
  if a.id is null or a.step is null or private.alert_hold(a) is not null then return 0; end if;
  select array_agg(distinct x) into v_who
    from private.alert_alarm_plan(a.id) p cross join lateral unnest(p.who) x
   where p.step <= a.step and private.alert_hold(a, x) is null;
  if v_who is null then return 0; end if;
  select s.name into v_site from public.sites s where s.id = a.site_id;
  v_n := private.ring_mark(a.id);
  v_first := v_n = 1;
  v_min := greatest(1, round(extract(epoch from now() - a.created_at) / 60)::int);
  v_text := coalesce(p_body, case when v_first then left(a.detail, 300) else 'Nadie la está atendiendo. Ábrala y atiéndala.' end, '');
  -- El aviso ya empieza con el sitio: que el texto no lo repita.
  if left(v_text, length(v_site) + 2) = v_site || ': ' then v_text := substr(v_text, length(v_site) + 3); end if;
  foreach u in array v_who loop
    perform private.push_enqueue(u, a.company_id, 'alert',
      coalesce(p_title, case when v_first then case a.severity when 'red' then '🔴 ' else '🟠 ' end || a.title
                             else case a.severity when 'red' then '🔴' else '🟠' end || ' Sin atender hace ' || v_min || ' min: ' || left(a.title, 70) end),
      coalesce(v_site || ' · ', '') || v_text,
      case when v_first then 'alert:' else 'alert_ring:' end || a.id::text || case when v_first then '' else ':' || v_n end || ':' || u::text,
      jsonb_build_object('site_id', a.site_id, 'alert_id', a.id, 'ring', v_n - 1, 'sev', a.severity, 'notice_key', 'alert:' || a.id::text),
      case when v_first then interval '6 hours' else make_interval(mins => private.alarm_repeat_minutes() * 2) end);
  end loop;
  return cardinality(v_who);
end $$;

-- ---------------------------------------------------------------- 4. Subir
-- La única que mueve el paso, hace sonar al subir y pasa a administración. p_why:
--   nace      la alerta acaba de nacer (o de heredar su paso)
--   cambia    cambió de hecho o de color
--   tiempo    se cumplieron los minutos de su paso
--   falla     alguien no cumplió, avisó que no puede o pidió otra hora: sube un paso ya
--   directo   el resultado del teléfono va directo a administración
--   persona   alguien tocó "Pasar al administrador"        reabre  el administrador la reabrió
--   decidir   el puesto quedó cubierto: solo falta decidir (no suena)
-- Devuelve si se movió o sonó.
create function private.alert_climb(p_alert uuid, p_why text, p_note text default null, p_title text default null,
                                    p_body text default null, p_by uuid default null, p_now text default null)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  a public.alerts%rowtype;
  v_to int;
  v_mins int;
  v_groups int;
  v_aud text;
  v_due timestamptz;
  v_note text := p_note;
  v_name text;
  v_was int;
  v_steps boolean;
  v_heard boolean;
begin
  if p_why not in ('nace', 'cambia', 'tiempo', 'falla', 'directo', 'persona', 'reabre', 'decidir') then
    raise exception 'alert_climb: motivo desconocido: %', p_why using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert for no key update;
  -- El pánico tiene su propio motor: aquí solo se pasa a administración o se reabre, y sin pasos.
  if a.id is null or a.source = 'panic' and p_why not in ('persona', 'reabre') or a.case_state = 'closed' or a.resolved_at is not null or a.reviewed_at is not null then return false; end if;
  v_was := a.step;
  select count(distinct p.grp), max(p.minutes) filter (where p.step = a.step), bool_or(p.hears) filter (where p.step <= a.step)
    into v_groups, v_mins, v_heard from private.alert_alarm_plan(a.id) p;
  v_steps := v_groups > 1;

  -- Mientras no haya a qué ir, no sube. Si la causa terminó o ya está cubierto, sus minutos siguen: si vuelve antes de 30 es el mismo
  -- problema y un teléfono que reporta un momento de vez en cuando no los devuelve a cero (después de 30 nace otra). Si a esta hora el
  -- puesto no pide guarda, el reloj del paso se para: cuando lo pida otra vez, suena en el paso en que iba y sus minutos empiezan ahí.
  if p_why = 'tiempo' and a.step is not null then
    if private.alert_hold(a) = 'infinity' then
      update public.alerts set step_since = null where id = a.id and step_since is not null
         and not private.alert_cause_over(a) and a.attend_state is distinct from 'cumplido';
      return false;
    elsif a.step_since is null then
      update public.alerts set step_since = now() where id = a.id;
      if private.alert_hold(a) is not null then return false; end if;
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', 'El problema sigue y nadie lo está atendiendo: vuelve a sonar.');
      return private.alert_ring(a.id) > 0;
    end if;
  end if;

  if p_why in ('directo', 'persona', 'reabre', 'decidir') then
    v_to := 3;
  elsif private.alert_cause_over(a) or v_groups = 0 then
    return false;
  elsif a.step is null then
    select min(p.grp) into v_to from private.alert_alarm_plan(a.id) p where p.hears;
  else
    -- Un paso que se quedó sin nadie que oiga no espera sus minutos.
    v_due := case when v_mins is null then null when not v_heard then least(now(), a.step_since + make_interval(mins => v_mins))
                  else a.step_since + make_interval(mins => v_mins) end;
    if p_why = 'falla' or (private.alert_hold(a) is null and v_due <= now()) then
      select min(p.grp) into v_to from private.alert_alarm_plan(a.id) p where p.hears and p.step > a.step;
      if v_to is null and p_why <> 'falla' then
        -- Arriba no hay quien oiga: sigue en su paso, se dice una vez y se vuelve a mirar cada minuto.
        update public.alerts set step_since = now() - make_interval(mins => v_mins) where id = a.id;
        perform private.alert_nobody(a);
        return false;
      end if;
    end if;
  end if;

  if v_to is null and a.step is null then
    perform private.alert_nobody(a);
    return false;
  elsif v_to is null and p_why = 'tiempo' then
    return false;
  end if;

  if v_to is not null then
    update public.alerts x
       set step = case when x.source <> 'panic' then greatest(coalesce(x.step, 0), v_to) end,
           -- El reloj pudo pasar tarde: los minutos del paso siguiente cuentan desde que le tocaba.
           step_since = case when x.source = 'panic' then null when p_why = 'tiempo' and v_due is not null then v_due else now() end
     where x.id = a.id;
    if v_to = 3 and (v_steps or p_why in ('directo', 'persona', 'reabre', 'decidir')) and (a.case_state <> 'escalated' or p_why = 'reabre') then
      select full_name into v_name from public.profiles where id = p_by;
      update public.alerts set case_state = 'escalated', escalated_at = now(), escalated_by = p_by, escalated_name = coalesce(v_name, 'Sistema'), escalated_auto = p_by is null
       where id = a.id;
      if p_why not in ('persona', 'reabre') then
        insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role, note)
        values (a.company_id, a.id, a.site_id, a.guard_id, 'auto_escalated', 'Sistema', 'system',
                left(coalesce(v_note, 'Pasó sola a administración: nadie la atendió a tiempo.'), 600));
      end if;
    end if;
  elsif p_why = 'falla' then
    -- Ya está en el último paso: le vuelve a sonar al mismo, y lo que tocaron antes ya no calla a nadie.
    update public.alerts set step_since = now() where id = a.id;
  end if;
  if p_why in ('persona', 'reabre', 'decidir') then return true; end if;

  select p.audience into v_aud from private.alert_alarm_plan(a.id) p where p.grp = v_to order by p.step desc limit 1;
  v_aud := case v_aud when 'supervisor' then 'Le toca al supervisor.' when 'monitoreo' then 'Le toca a monitoreo.' when 'admin' then 'Le toca a la administración.' end;
  if p_why = 'nace' and a.step_from is not null then
    v_note := 'Es el mismo problema de una alerta anterior: sigue donde iba.';
  end if;
  if v_was is not null and v_to is not null or v_note is not null then
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (a.company_id, a.id, a.site_id, 'Sistema', 'system', case when v_to = 3 then 'escalated' else 'timeline' end,
            left(coalesce(v_note, case when v_heard then 'Nadie la atendió en ' || v_mins || ' minutos.' else 'Quien debía atenderla no tiene dónde recibirla.' end) || coalesce(p_now, '')
                 || case when v_to > coalesce(v_was, 0) and v_steps then ' ' || v_aud else '' end, 600));
  end if;
  return private.alert_ring(a.id,
    coalesce(p_title, case when p_why = 'tiempo' and v_was is not null then '⏱ Nadie la atendió: ' || left(a.title, 70) end),
    coalesce(p_body, case when p_why = 'tiempo' and v_was is not null then 'Nadie la atendió a tiempo. ' || v_aud end, p_note)) > 0;
exception when others then
  -- Si lo que se guarda es otro hecho (nace, cambia, reciben el puesto), que no se pueda avisar no lo deshace. Si lo que se
  -- hace es justamente subirla, no se guarda a medias: el reloj la vuelve a intentar al minuto y a la persona se le dice.
  if p_why not in ('nace', 'cambia', 'directo', 'decidir') or sqlstate in ('22023', '40001', '40P01', '55P03') then raise; end if;
  perform private.server_error('alert_climb', p_why || ': ' || sqlerrm);
  return false;
end $$;

-- Nadie puede oír: se dice una vez en el caso y el reloj lo vuelve a intentar.
create function private.alert_nobody(a public.alerts)
returns void language sql security definer set search_path = '' as $$
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'note', t.body
    from (select case when a.step is null then 'Nadie tiene dónde recibir esta alerta (ni teléfono con la app ni la página abierta). Suena en cuanto alguien se conecte.'
                      else 'Le tocaba subir y nadie más arriba tiene dónde recibirla. Sigue sonando a los mismos y sube en cuanto alguien se conecte.' end as body) t
   where not exists (select 1 from public.alert_messages m where m.alert_id = a.id and m.kind = 'note' and m.body = t.body)
$$;

-- ---------------------------------------------------------------- 5. Quién se comprometió y hasta cuándo
-- Los minutos de la empresa valen solo si no se dijo hora.
create or replace function private.cover_deadline(p_ev uuid, p_happened timestamptz, p_from timestamptz, p_mins integer)
returns timestamptz language sql stable security definer set search_path = '' as $$
  select coalesce((select t.eta from public.shift_cover_eta t where t.event_id = p_ev), greatest(p_happened, p_from) + make_interval(mins => p_mins))
$$;

-- La promesa de un envío: hasta cuándo, si todavía vale y si no, desde cuándo y por qué.
create function private.cover_promise(p_event uuid)
returns table (event_id uuid, user_id uuid, name text, till timestamptz, valid boolean, moved boolean, broken_at timestamptz, broken_why text,
               asked_eta timestamptz, note text)
language sql stable security definer rows 1 set search_path = '' as $$
  select e.id, e.covered_by, e.covered_by_name, d.till,
         t.broken_at is null and d.till > now() and coalesce(p.active, false), t.moved_at is not null,
         coalesce(t.broken_at, case when d.till <= now() then d.till when not coalesce(p.active, false) then now() end),
         coalesce(t.broken_why, case when d.till <= now() then 'hora' when not coalesce(p.active, false) then 'sin_poder' end),
         t.asked_eta, coalesce(t.asked_note, e.reason)
    from public.shift_events e
    join public.companies c on c.id = e.company_id
    left join public.profiles p on p.id = e.covered_by
    left join public.shift_cover_eta t on t.event_id = e.id
    cross join lateral (select private.cover_deadline(e.id, e.happened_at, e.cover_from, c.cover_arrival_minutes) as till) d
   where e.id = p_event and e.event = 'covered'
$$;

-- Si ese turno es de ese puesto. En un sitio sin puestos, o de uno solo, el turno o la alerta pueden no decir cuál.
create function private.shift_at_post(p_shift uuid, p_post uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select sp.post is not distinct from p_post
         or (sp.post is null or p_post is null) and (select count(*) from public.site_posts x where x.site_id = s.site_id and x.active) <= 1
    from public.shifts s cross join lateral (select private.shift_post(s.id) as post) sp where s.id = p_shift
$$;

create or replace function private.post_on_way(p_site uuid, p_post uuid)
returns table (event_id uuid, shift_id uuid, user_id uuid, name text, eta timestamptz, deadline timestamptz, sent_by uuid, sent_name text, sent_role text, late boolean)
language sql stable security definer rows 1 set search_path = '' as $$
  with k as materialized (
    select e.id, sh.id as shift_id, e.covered_by, e.covered_by_name, e.happened_at, e.actor_id, e.actor_name, e.actor_role
      from public.shifts sh
      join public.shift_events e on e.shift_id = sh.id and e.event = 'covered' and e.needs_arrival
     where sh.site_id = p_site and not sh.cancelled and sh.ends_at > now()
       and not exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id))
  select k.id, k.shift_id, k.covered_by, k.covered_by_name,
         (select t.eta from public.shift_cover_eta t where t.event_id = k.id), m.till, k.actor_id, k.actor_name, k.actor_role, not m.valid
    from k
    cross join lateral private.cover_promise(k.id) m
   where private.cover_open(k.id) and private.shift_at_post(k.shift_id, p_post)
   order by (not m.valid) desc, k.happened_at desc
$$;

-- La alerta de este puesto que cerró una persona con el puesto vacío, si el problema sigue vivo: nadie lo ha tenido desde entonces.
create function private.post_closed_case(p_post uuid, p_guard uuid default null)
returns public.alerts language sql stable security definer set search_path = '' as $$
  select x from (select a.* from public.alerts a
                  where a.post_id = p_post and a.source in ('relief', 'late_start') and a.created_at > now() - interval '30 days'
                    and private.case_post_empty(a)
                  order by a.created_at desc, a.id desc limit 1) z
    join public.alerts x on x.id = z.id
   where private.closed_by_person(x) and x.attend_state is distinct from 'cumplido'
     and not private.post_manned_since(p_post, coalesce(p_guard, x.guard_id), x.closed_at)
$$;

-- La última promesa de este puesto que se rompió después de p_since, si nadie más va a tiempo.
create function private.post_broken(p_site uuid, p_post uuid, p_since timestamptz)
returns table (event_id uuid, user_id uuid, name text, till timestamptz, broken_at timestamptz, broken_why text, asked_eta timestamptz, note text)
language sql stable security definer rows 1 set search_path = '' as $$
  select e.id, m.user_id, m.name, m.till, m.broken_at, m.broken_why, m.asked_eta, m.note
    from public.shift_events e
    join public.shifts sh on sh.id = e.shift_id and sh.site_id = p_site
    left join public.shift_cover_eta t on t.event_id = e.id
    cross join lateral private.cover_promise(e.id) m
   where e.event = 'covered' and e.needs_arrival and e.site_id = p_site and e.happened_at > p_since - interval '24 hours'
     and private.shift_at_post(e.shift_id, p_post) and m.broken_at > p_since
     -- Que no cumplió lo escribe solo private.alert_commit, y ahí sube el paso. Mientras no esté escrito, no pasó: así nadie lo cuenta dos veces.
     and t.broken_at is not null
     and not exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id)
     and not exists (select 1 from private.post_on_way(p_site, p_post) o where not o.late)
   order by m.broken_at desc limit 1
$$;

-- De qué paso es quien toca, en ese sitio: quien cubre monitoreo decide como monitoreo donde no lleva el sitio (private.acting_role).
-- Vacío = no decide en ningún paso, tampoco en una alerta que todavía no tiene paso.
create function private.step_of(p_site uuid)
returns int language sql stable security definer set search_path = '' as $$
  select case private.acting_role(p_site) when 'supervisor' then 1 when 'monitor' then 2 when 'admin' then 3 end
$$;

-- ¿Quien toca puede decidir que se espere otra vez a [p_who]? Quien va en ese paso o en uno más alto, y no quien va; en administración sí.
create function private.commit_can_wait(p_site uuid, p_step int, p_who uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce(private.step_of(p_site) >= coalesce(p_step, 0) and ((select auth.uid()) is distinct from p_who or p_step = 3), false)
$$;

-- La única que escribe el compromiso y la única que contesta si una hora se acepta callada o suena. p_act:
--   va, llamada, llego           una persona, con hora, en una alerta (p_alert)
--   cubre                        mandaron a alguien a un puesto, o le cambiaron la hora (p_event; p_prev: el envío al que reemplaza, o el mismo)
--   vence, no_puede, sin_poder   no llegó a su hora, avisó que no puede, o ya no puede ir (p_event o p_alert)
--   cubierto                     quien iba, u otra persona, ya tiene el puesto
--   suelta                       cambió lo que pasa: ese "voy" no era para esto
-- Contesta: callada | pedida (queda en el caso y decide otro) | suena | nada
create function private.alert_commit(p_act text, p_alert uuid default null, p_event uuid default null, p_who uuid default null,
                                     p_until timestamptz default null, p_note text default null, p_by uuid default null, p_prev uuid default null)
returns text language plpgsql security definer set search_path = '' as $$
declare
  e public.shift_events%rowtype;
  a public.alerts%rowtype;
  c public.alerts%rowtype;
  q record;
  w record;
  v_ids uuid[];
  v_id uuid;
  v_who uuid;
  v_name text;
  v_first text;  -- quien iba antes
  v_by text;
  v_site uuid;
  v_post uuid;
  v_place text;
  v_co uuid;
  v_step int;
  v_moved boolean;
  v_ringing boolean;
  v_same boolean;
  v_later boolean;
  v_decides boolean;
  v_ans text;
  v_till timestamptz := p_until;
  v_old timestamptz;
  v_note text;
  v_hm text;
  v_text text;
  v_title text;
  v_why text;
  v_gap text;
  v_ask text;
  v_counted boolean := false;  -- esa misma promesa ya había fallado
begin
  if p_act not in ('va', 'llamada', 'llego', 'cubre', 'vence', 'no_puede', 'sin_poder', 'cubierto', 'suelta') then
    raise exception 'alert_commit: acto desconocido: %', p_act using errcode = '22023';
  end if;
  if p_event is not null then
    select * into e from public.shift_events where id = p_event and event = 'covered';
    if e.id is null then return 'nada'; end if;
    v_site := e.site_id; v_co := e.company_id; v_who := e.covered_by; v_name := coalesce(e.covered_by_name, 'Quien iba');
    v_post := private.shift_post(e.shift_id);
    -- Los candados, siempre en este orden: el sitio y después sus alertas.
    perform private.cover_lock(v_site);
    -- El reloj lo vio vencido antes de tener el candado: si entretanto llegó, terminó su ida o le dieron más tiempo, no venció nada.
    if p_act = 'vence' and (not private.cover_open(p_event) or exists (select 1 from public.shift_events x where x.event = 'cover_arrived' and x.ref_id = p_event)
                            or exists (select 1 from private.cover_promise(p_event) m where m.valid)) then
      return 'nada';
    end if;
    v_ids := array(select x.id from public.alerts x
                    where x.id in (select private.cover_alerts(v_site, v_post, (select s.guard_id from public.shifts s where s.id = e.shift_id)))
                       or x.cover_event = e.id and x.source in ('relief', 'late_start', 'other') and x.resolved_at is null and x.case_state <> 'closed'
                          and x.attend_state is distinct from 'cumplido'
                    order by x.created_at, x.id for no key update);
    perform private.alert_old_settle(x) from unnest(v_ids) x;  -- Hasta la 20261226071300: la pudo escribir un texto viejo.
    if cardinality(v_ids) = 0 and v_post is not null then c := private.post_closed_case(v_post); end if;
    if c.id is not null then perform 1 from public.alerts where id = c.id for no key update; end if;
    select coalesce(max(x.step), 0) into v_step from public.alerts x where x.id = any(v_ids) or x.id = c.id;
    v_moved := private.cover_moved(p_event) or p_prev is not null and private.cover_moved(p_prev);
  else
    perform private.alert_old_settle(p_alert);  -- Hasta la 20261226071300: la pudo escribir un texto viejo.
    select * into a from public.alerts where id = p_alert for no key update;
    if a.id is null or a.source = 'panic' then return 'nada'; end if;
    v_site := a.site_id; v_co := a.company_id; v_post := a.post_id; v_ids := array[a.id]; v_step := coalesce(a.step, 0); v_moved := a.attend_moved;
    v_who := coalesce(p_who, a.attend_by);
    select full_name into v_name from public.profiles where id = v_who;
    v_name := coalesce(v_name, a.attend_name, 'Quien iba');
  end if;
  v_place := coalesce((select sp.name from public.site_posts sp where sp.id = v_post), (select s.name from public.sites s where s.id = v_site), 'el puesto');
  select full_name into v_by from public.profiles where id = p_by;

  -- ---------------------------------------------------------------- Terminó: ya hay quien lo cubra
  if p_act = 'cubierto' then
    update public.alerts x
       set attend_state = 'cumplido', attend_since = now(), attend_name = coalesce(p_note, x.attend_name), attend_by = coalesce(p_who, x.attend_by),
           -- "Cubierto" es del puesto. A un guarda que se salió nadie lo cubrió: su alerta solo deja de sonar.
           cover_state = case when x.source = 'presence' then x.cover_state else 'cubierto' end, cover_name = coalesce(p_note, x.cover_name)
     where x.id = any(v_ids) and (p_event is null or x.cover_event = p_event);
    return case when found then 'callada' else 'nada' end;
  elsif p_act = 'suelta' then
    update public.alerts x set attend_state = null, attend_how = null, attend_eta = null, attend_by = null, attend_name = null, attend_note = null
     where x.id = any(v_ids) and x.attend_how is distinct from 'cubre' and x.attend_state is not null;
    return case when found then 'suena' else 'nada' end;
  end if;

  -- ---------------------------------------------------------------- No cumplió
  if p_act in ('vence', 'no_puede', 'sin_poder') then
    v_why := case p_act when 'vence' then 'hora' else p_act end;
    if p_act = 'sin_poder' then p_note := coalesce(p_note, 'su cuenta está desactivada'); end if;
    if p_event is not null then
      select * into q from private.cover_promise(p_event);
      v_old := q.till; v_note := q.note;
      v_counted := exists (select 1 from public.shift_cover_eta t where t.event_id = p_event and t.broken_why in ('hora', 'no_puede', 'sin_poder'));
      insert into public.shift_cover_eta (event_id, eta, broken_at, broken_why, asked_note) values (p_event, q.till, now(), v_why, p_note)
      on conflict (event_id) do update set broken_at = coalesce(public.shift_cover_eta.broken_at, now()), broken_why = excluded.broken_why,
                                           asked_note = coalesce(excluded.asked_note, public.shift_cover_eta.asked_note)
      where public.shift_cover_eta.broken_why is distinct from excluded.broken_why;
    else
      v_old := a.attend_eta; v_note := a.attend_note;
    end if;
    v_hm := private.hora(v_co, v_old);
    v_text := case
      when p_act = 'no_puede' then v_name || ' avisó que no puede llegar a ' || v_place || '. Motivo: ' || coalesce(p_note, 'no lo dijo') || '.'
      when p_act = 'sin_poder' then v_name || ' ya no puede ir a ' || v_place || ': ' || p_note || '.'
      when p_event is not null then v_name || ' iba a llegar a ' || v_place || ' a las ' || v_hm || ' y no llegó.'
      when a.attend_state = 'en_sitio' then v_name || ' llegó al sitio y a las ' || v_hm || ' la alerta sigue sin resolver.'
      when a.attend_how = 'llamada' then v_name || ' confirmó por llamada hasta las ' || v_hm || ' y la alerta sigue.'
      when a.attend_state = 'tomada' then v_name || ' se hizo cargo hasta las ' || v_hm || ' y la alerta sigue.'
      else v_name || ' dijo que llegaba a las ' || v_hm || ' y no llegó.' end;
    v_title := case p_act when 'no_puede' then '🔴 ' || v_name || ' no puede llegar a ' || v_place when 'sin_poder' then '🔴 ' || v_name || ' ya no puede ir a ' || v_place
               else case when a.attend_state = 'en_sitio' then case a.severity when 'red' then '🔴' else '🟠' end || ' Sigue sin resolver: ' || left(a.title, 70) else '🔴 No llegó: ' || v_name end end;
    foreach v_id in array v_ids loop
      select * into a from public.alerts where id = v_id;
      -- Había pedido otra hora y la alerta ya suena por eso: queda anotado que no llegó, sin subir otra vez.
      if a.attend_state = 'tarde' and a.cover_event is not distinct from p_event and p_event is not null then
        continue when v_counted and p_act = 'vence';
        update public.alerts set cover_failed = true where id = v_id;
        if p_act = 'vence' then
          insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
          values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', left(v_text, 600));
          continue;
        end if;
      end if;
      -- A esta hora el puesto ya no pide guarda (R19): no hay a quién mandar. Deja de decir que alguien va, y queda escrito.
      if p_event is not null and a.post_id is not null and not private.post_needs_guard(a.post_id)
         and not exists (select 1 from private.post_empty(a.post_id)) then
        update public.alerts x
           set attend_state = null, attend_how = null, attend_eta = null, attend_by = null, attend_name = null, attend_note = null, cover_state = null
         where x.id = v_id and x.cover_event = p_event;
        insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
        values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline',
                left(v_text || ' A esta hora el puesto ya no pide guarda: no hace falta mandar a nadie más. Queda para revisarla y cerrarla.', 600));
        continue;
      end if;
      -- Qué se dice del puesto: si va otra persona a tiempo, quién (un puesto de dos); si no, quién está ahí o que sigue solo.
      select o.* into w from private.post_on_way(v_site, v_post) o where p_event is not null and not o.late and o.event_id <> p_event order by o.deadline limit 1;
      v_gap := ' Mande a alguien o llame.';
      if p_event is not null then
        v_gap := case when w.event_id is not null then ' Sigue en camino ' || coalesce(w.name, 'otra persona') || '. Si al puesto le falta otro guarda, mande a alguien más.'
                      else ' ' || private.cover_gap_text(v_post) end;
      end if;
      update public.alerts x
         set attend_state = 'tarde', cover_failed = x.cover_failed or p_event is not null,
             attend_how = case when p_event is not null then 'cubre' else x.attend_how end,
             attend_by = v_who, attend_name = v_name, attend_eta = v_old, attend_note = coalesce(p_note, v_note),
             cover_event = coalesce(p_event, x.cover_event), cover_shift = coalesce(e.shift_id, x.cover_shift),
             cover_state = case when p_event is not null then 'tarde' else x.cover_state end,
             cover_by = case when p_event is not null then v_who else x.cover_by end, cover_name = case when p_event is not null then v_name else x.cover_name end
       where x.id = v_id;
      if v_counted then
        -- La misma promesa falla una sola vez: ya subió cuando pasó su hora. El motivo, que se sabe ahora, queda en el caso y suena.
        insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
        values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', left(v_text || v_gap, 600));
        perform private.alert_ring(v_id, left(v_title, 120), v_text || v_gap);
      else
        perform private.alert_climb(v_id, 'falla', v_text, left(v_title, 120), v_text || v_gap, p_now => case when p_event is not null then v_gap end);
      end if;
      -- Si a ese puesto va otra persona y va a tiempo, desde aquí vale su hora: ya sonó, y ahora la espera a ella.
      if w.event_id is not null then perform private.alert_commit_write(v_id, 'cubre', w.user_id, w.name, w.deadline, null, w.event_id, w.shift_id); end if;
    end loop;
    -- Dijo que cubría, no llegó, y ese puesto no tiene ninguna alerta, ni abierta ni cerrada con el problema vivo: nace la suya.
    if p_event is not null and cardinality(v_ids) = 0 and c.id is null then
      perform private.cover_failed_open(p_event, v_text);
    elsif c.id is not null then
      perform private.post_empty_check(v_post); -- vuelve ya, y dice por qué
    end if;
    return 'suena';
  end if;

  -- ---------------------------------------------------------------- Llegó: 15 minutos para resolver, una vez por paso
  if p_act = 'llego' then
    update public.alerts x
       set attend_state = 'en_sitio', attend_how = coalesce(x.attend_how, 'va'), attend_by = v_who, attend_name = v_name, attend_since = now(),
           attend_eta = case when x.attend_arrived_at >= x.step_since then x.attend_eta else now() + interval '15 minutes' end,
           attend_arrived_at = now()
     where x.id = p_alert;
    return 'callada';
  end if;

  -- ---------------------------------------------------------------- Una persona, con hora
  if p_event is not null then
    if p_prev is not null then
      select * into q from private.cover_promise(p_prev);
      v_old := q.till; v_first := q.name;
      v_ringing := not coalesce(q.valid, false);
      v_same := q.user_id = v_who;
    else
      v_ringing := true;
      -- Falló, avisó que no puede o pidió otra hora, y la vuelven a mandar: también es esperar otra vez a la misma.
      v_same := exists (select 1 from public.alerts x where (x.id = any(v_ids) or x.id = c.id) and x.attend_state = 'tarde' and x.attend_by = v_who);
    end if;
    if v_till is null then
      select greatest(e.happened_at, e.cover_from) + make_interval(mins => case when v_step = 3 then least(k.cover_arrival_minutes, 60) else k.cover_arrival_minutes end)
        into v_till from public.companies k where k.id = v_co;
    end if;
  else
    v_old := a.attend_eta;
    v_ringing := private.alert_hold(a) is null;
    v_same := a.attend_by = v_who and a.attend_state is not null;
    if v_ringing and a.attend_state is distinct from 'tarde' then v_same := false; end if;
  end if;
  v_moved := coalesce(v_moved, false);
  v_later := not v_ringing and v_till > v_old;
  v_decides := private.commit_can_wait(v_site, v_step, v_who);

  if p_act = 'llamada' then
    v_ans := 'callada';
  elsif v_ringing then
    v_ans := case when v_same and not v_decides then 'pedida' else 'callada' end;
  elsif v_later and v_moved then
    v_ans := 'suena';
  else
    v_ans := 'callada';
    v_moved := v_moved or v_later;
  end if;
  if v_ans = 'callada' and v_step = 3 and v_till > now() + interval '60 minutes' then
    raise exception 'La alerta ya está con la administración: lo más que puede esperar es una hora.' using errcode = '22023';
  end if;
  v_hm := private.hora(v_co, v_till);

  if p_event is not null then
    insert into public.shift_cover_eta as t (event_id, eta, moved_at, broken_at, broken_why, asked_eta, asked_note)
    values (p_event, case when v_ans <> 'callada' and p_prev = p_event then v_old else v_till end, case when v_moved then now() end,
            case when v_ans <> 'callada' then now() end,
            case when v_ans <> 'callada' then case when p_prev is null or p_prev = p_event or v_same then 'pide' else 'cambio' end end,
            case when v_ans <> 'callada' then v_till end, p_note)
    on conflict (event_id) do update
      set eta = case when v_ans = 'callada' then excluded.eta else t.eta end, set_at = now(), moved_at = coalesce(t.moved_at, excluded.moved_at),
          broken_at = case when v_ans = 'callada' then null else coalesce(t.broken_at, excluded.broken_at) end,
          broken_why = case when v_ans = 'callada' then null else coalesce(t.broken_why, excluded.broken_why) end,
          asked_eta = excluded.asked_eta, asked_note = coalesce(excluded.asked_note, t.asked_note);
  end if;

  -- Cerrada por una persona: callada hasta esa hora, o vuelve ya.
  if c.id is not null then
    update public.alerts set attend_moved = v_moved where id = c.id and attend_moved is distinct from v_moved;
    if v_ans = 'suena' then perform private.post_empty_check(v_post); end if;
    return v_ans;
  end if;

  foreach v_id in array v_ids loop
    if v_ans = 'callada' then
      select * into a from public.alerts where id = v_id;
      -- Ya va otra persona a tiempo y esta es una más (un puesto de dos): se sigue esperando a la primera.
      if p_event is not null and p_prev is null and a.attend_how = 'cubre' and a.cover_event is distinct from p_event and private.alert_hold(a) is not null then continue; end if;
      if p_act = 'llamada' and a.attend_called then
        -- Repetir la llamada que confirma sube un paso, y calla hasta la hora nueva.
        perform private.alert_climb(v_id, 'falla', v_name || ' volvió a confirmar por llamada, hasta las ' || v_hm || '.',
                                    '📞 Otra vez confirmada por llamada: ' || left(a.title, 60));
      end if;
      perform private.alert_commit_write(v_id, case p_act when 'llamada' then 'llamada' when 'cubre' then 'cubre' else 'va' end,
                                         v_who, v_name, v_till, p_note, p_event, e.shift_id);
      update public.alerts set attend_moved = v_moved, attend_called = attend_called or p_act = 'llamada' where id = v_id;
    elsif v_ans = 'pedida' then
      select * into a from public.alerts where id = v_id;
      insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
      values (a.company_id, a.id, a.site_id, null, 'Sistema', 'system', 'timeline',
              left(v_name || ' pide que lo esperen hasta las ' || v_hm || coalesce('. Motivo: ' || p_note, '') || '. La alerta ya está sonando: decide '
                   || case v_step when 3 then 'la administración' when 2 then 'monitoreo' else 'el supervisor' end || '.', 600));
    else
      update public.alerts x
         set attend_state = 'tarde', attend_by = v_who, attend_name = v_name, attend_note = p_note, attend_moved = true,
             attend_eta = case when p_event is not null and p_prev <> p_event then v_till else v_old end,
             attend_how = case when p_event is not null then 'cubre' else 'va' end, cover_event = coalesce(p_event, x.cover_event),
             cover_shift = coalesce(e.shift_id, x.cover_shift), cover_state = case when p_event is not null then 'tarde' else x.cover_state end,
             cover_by = case when p_event is not null then v_who else x.cover_by end, cover_name = case when p_event is not null then v_name else x.cover_name end
       where x.id = v_id;
      v_text := private.commit_ask_text(p_event, v_id, coalesce(v_first, v_name), v_name, v_old, v_till, p_note, v_by, v_place, false);
      v_ask := private.commit_ask_text(p_event, v_id, coalesce(v_first, v_name), v_name, v_old, v_till, p_note, v_by, v_place);
      perform private.alert_climb(v_id, 'falla', v_text, '🔴 ' || v_name || ' llega más tarde: decida', v_ask, p_now => substr(v_ask, length(v_text) + 1));
    end if;
  end loop;
  if v_ans = 'suena' and p_event is not null and cardinality(v_ids) = 0 then
    perform private.cover_failed_open(p_event, private.commit_ask_text(p_event, null, coalesce(v_first, v_name), v_name, v_old, v_till, p_note, v_by, v_place));
  end if;
  return v_ans;
end $$;

-- Pone a una persona con su hora en la alerta. cover_* queda como espejo para la app instalada.
create function private.alert_commit_write(p_alert uuid, p_how text, p_who uuid, p_name text, p_till timestamptz, p_note text, p_event uuid, p_shift uuid)
returns void language sql security definer set search_path = '' as $$
  update public.alerts x
     set attend_state = case when p_how = 'llamada' or p_how = 'va' and not private.attend_needs_presence(x) then 'tomada' else 'en_camino' end, attend_how = p_how, attend_by = p_who, attend_name = p_name,
         attend_eta = p_till, attend_since = now(), attend_note = p_note, attend_arrived_at = case when p_how = 'cubre' then null else x.attend_arrived_at end,
         cover_state = case when p_how = 'cubre' then 'en_camino' end, cover_event = case when p_how = 'cubre' then p_event end,
         cover_shift = case when p_how = 'cubre' then p_shift end, cover_by = case when p_how = 'cubre' then p_who end,
         cover_name = case when p_how = 'cubre' then p_name end, cover_eta = case when p_how = 'cubre' then p_till end,
         cover_since = case when p_how = 'cubre' then now() end
   where x.id = p_alert
$$;

-- Lo que lee quien decide. Con p_ask falso, solo lo que pasó: es lo que queda como motivo de que la tenga administración.
create function private.commit_ask_text(p_event uuid, p_alert uuid, p_first text, p_name text, p_old timestamptz, p_new timestamptz, p_note text, p_by text, p_place text,
                                        p_ask boolean default true)
returns text language sql stable security definer set search_path = '' as $$
  select case when p_first is not distinct from p_name
    then p_name || ' iba a llegar a las ' || private.hora(k.co, p_old) || ' y ahora dice que a las ' || private.hora(k.co, p_new)
         || coalesce('. Motivo: ' || p_note, '')
    else p_name || ' va a ' || p_place || ' en lugar de ' || p_first || ' y llega a las ' || private.hora(k.co, p_new) || ', más tarde que lo prometido ('
         || private.hora(k.co, p_old) || ')' || coalesce('. La mandó ' || p_by, '') || coalesce('. Motivo: ' || p_note, '') end
         || case when p_ask then '. Decida: esperar a ' || p_name || ' o mandar a otra persona.' else '.' end
    from (select coalesce((select company_id from public.shift_events where id = p_event), (select company_id from public.alerts where id = p_alert)) as co) k
$$;

-- Lo que lee quien quiso esperar otra vez a la misma persona sin que le toque decidirlo.
create function private.commit_decides_text(p_alert uuid, p_who uuid)
returns text language sql stable security definer set search_path = '' as $$
  select case when a.attend_moved then 'La hora ya se cambió una vez. ' else 'A la hora que había dicho no se cumplió. ' end
         || 'Ahora decide ' || case a.step when 3 then 'la administración' when 2 then 'monitoreo' else 'el supervisor' end
         || case when a.attend_by = p_who then ' si lo esperan o va otra persona.' else ' si la esperan. Usted puede mandar a otra persona.' end
    from public.alerts a where a.id = p_alert
$$;

create function private.cover_failed_open(p_event uuid, p_detail text)
returns void language sql security definer set search_path = '' as $$
  select private.alert_open(
    p_kind => 'quien_cubria_no_llego', p_company_id => e.company_id, p_site_id => e.site_id, p_post_id => private.shift_post(e.shift_id), p_guard_id => e.covered_by,
    p_related_guard_id => case when s.guard_id is distinct from e.covered_by then s.guard_id end, p_source => 'other',
    p_source_id => md5('coverlate|' || e.id::text)::uuid, p_severity => 'red', p_title => 'Dijo que cubría y no ha llegado',
    p_detail => p_detail, p_shift_id => e.shift_id)
    from public.shift_events e join public.shifts s on s.id = e.shift_id where e.id = p_event
$$;

-- ---------------------------------------------------------------- 6. De quién es el problema: al nacer, ¿viene de otra?
-- El turno de ese guarda en esa alerta.
create function private.alert_shift(a public.alerts)
returns uuid language sql stable security definer set search_path = '' as $$
  select coalesce(a.shift_id, case when a.guard_id is not null and a.site_id is not null then private.shift_for(a.guard_id, a.site_id, coalesce(a.created_at, now())) end)
$$;

-- Qué la terminó ya, quién va a cubrir ese puesto, o quién iba y no cumplió: lo dicen los hechos guardados. La misma respuesta para una alerta que nace y para una
-- que se reabre. p_from: la alerta de la que viene (la anterior del mismo problema, o ella misma antes de cerrarse; vacía si no viene de
-- ninguna). p_same: es ese mismo problema, sin resolver: la reabrieron, o una persona cerró la anterior con el puesto vacío.
-- Solo mira el envío si la anterior ya lo esperaba, o si es el mismo problema y esa ida lo resuelve. Un incidente, "Sin señales" o una ronda
-- no los resuelve quien va a cubrir el puesto: suenan.
create function private.alert_who_goes(a public.alerts, p_from public.alerts, p_same boolean)
returns public.alerts language plpgsql stable security definer set search_path = '' as $$
declare
  c record;  -- lo que ya la terminó
  w record;  -- quien va
  b record;  -- quien no cumplió
  v_waits boolean;
begin
  -- Lo que pasó desde que nació y la termina, aunque haya pasado con ella cerrada. Cada hecho lo juzga la misma función que cierra la abierta.
  -- Si pasó más de uno, la resolvió el mismo que en la abierta: el primero que la terminó. Quien solo llegó a cubrir, sin que faltara un guarda
  -- en ese turno, no deja falta por decidir: si después alguien recibe el puesto, fue ese ("firme").
  if p_same and a.attend_state is null then
    select q.* into c from (
      select e.id as event_id, e.shift_id, e.covered_by as user_id, e.covered_by_name as name, 'llegó a cubrir' as did, l.created_at as at,
             coalesce(s.notes, '') not like 'Cobertura:%' and s.guard_id is distinct from l.actor_id as firme
        from public.shift_events l
        join public.shift_events e on e.id = l.ref_id and e.event = 'covered'
        join public.shifts s on s.id = e.shift_id
       where l.event = 'cover_arrived' and l.site_id = a.site_id and l.created_at > a.created_at
         and private.shift_at_post(s.id, a.post_id) and private.cover_ends(a, a.post_id, s.guard_id)
      union all
      -- Un guarda relevó a quien cubría o venía a cubrir (private.cover_release).
      select null, null, l.actor_id, l.actor_name, 'relevó a ' || coalesce(e.covered_by_name, 'quien cubría'), l.created_at,
             coalesce(s.notes, '') not like 'Cobertura:%' and s.guard_id is distinct from e.covered_by
        from public.shift_events l
        join public.shift_events e on e.id = l.ref_id and e.event = 'covered' and e.cover_kind in ('supervisor', 'admin')
        join public.shifts s on s.id = e.shift_id
       where l.event = 'cover_ended' and l.actor_role = 'guard' and l.actor_id <> e.covered_by and l.site_id = a.site_id and l.created_at > a.created_at
         and private.shift_at_post(s.id, a.post_id) and private.cover_ends(a, a.post_id, s.guard_id)
      union all
      select null, null, h.actor_id, pr.full_name, case h.kind when 'delivery' then 'entregó el puesto' else 'recibió el puesto' end, h.created_at, true
        from public.post_handovers h join public.profiles pr on pr.id = h.actor_id
       where h.post_id = a.post_id and h.created_at > a.created_at and private.handover_ends(a, h)
      union all
      select null, null, pr.id, pr.full_name, 'inició turno', i.at, true
        from public.profiles pr
        cross join lateral (select v.created_at as at, coalesce(v.happened_at, v.created_at) as happened from public.shift_verifications v
                             where v.guard_id = pr.id and v.site_id = a.site_id and v.kind = 'shift_start' and v.created_at > a.created_at
                            union all
                            select h.created_at, coalesce(h.happened_at, h.created_at) from public.post_handovers h
                             where h.actor_id = pr.id and h.site_id = a.site_id and h.kind = 'reception' and h.created_at > a.created_at
                            union all
                            select m.arrived_at, m.arrived_at from public.arrival_marks m
                             where m.guard_id = pr.id and m.site_id = a.site_id and m.arrived_at > a.created_at) i
       where pr.id = a.guard_id and private.start_ends(a, pr.id, a.site_id, i.happened)
      union all
      -- "Falta un guarda": la cuenta de los que faltan la lleva private.post_short_tick; sin renglón, ya están todos.
      select null, null, g.guard_id, pr.full_name, 'completó el puesto', g.since, true
        from private.post_guards(a.post_id) g join public.profiles pr on pr.id = g.guard_id
       where a.kind = 'puesto_incompleto' and g.counts and not exists (select 1 from private.post_short x where x.post_id = a.post_id)
    ) q
    -- Dice que el puesto está vacío, vacío sigue y ninguna otra alerta abierta lo dice: lo de antes no la terminó. Suena.
     where not (private.case_post_empty(a) and exists (select 1 from private.post_empty(a.post_id) v where v.reason is not null)
                and not exists (select 1 from private.post_empty_cases(a.post_id) o where o.id <> a.id))
     order by q.firme desc, q.at, q.event_id nulls last limit 1;
    if c.user_id is not null then
      a.attend_state := 'cumplido'; a.attend_how := case when c.event_id is not null then 'cubre' end; a.attend_by := c.user_id; a.attend_name := c.name;
      a.attend_since := now(); a.attend_note := c.did;
      a.cover_state := 'cubierto'; a.cover_event := c.event_id; a.cover_shift := c.shift_id; a.cover_by := c.user_id; a.cover_name := c.name;
      return a;
    end if;
  end if;
  select o.*, s.guard_id into w from private.post_on_way(a.site_id, a.post_id) o join public.shifts s on s.id = o.shift_id order by o.late, o.deadline limit 1;
  -- Sin dato (un tipo sin su renglón) no es "sí": la alerta suena.
  v_waits := p_from.attend_how is not distinct from 'cubre'
          or coalesce(p_same and (private.case_needs_guard(p_from) or w.user_id is not null and private.cover_ends(p_from, p_from.post_id, w.guard_id)), false);
  -- La vez de correr la hora también queda en el envío: se pudo gastar cuando no había alerta, o con la anterior cerrada.
  if w.event_id is not null and (v_waits or private.cover_ends(a, a.post_id, w.guard_id)) then
    a.attend_moved := a.attend_moved or exists (select 1 from public.shift_cover_eta t where t.event_id = w.event_id and t.moved_at is not null);
  end if;
  if not v_waits or a.attend_state is not null then return a; end if;
  if w.event_id is not null and not w.late then
    a.attend_state := 'en_camino'; a.attend_how := 'cubre'; a.attend_by := w.user_id; a.attend_name := w.name; a.attend_eta := w.deadline;
    a.attend_since := now(); a.cover_state := 'en_camino'; a.cover_event := w.event_id; a.cover_shift := w.shift_id;
    a.cover_by := w.user_id; a.cover_name := w.name; a.cover_eta := w.deadline; a.cover_since := now();
  elsif p_same then
    select x.* into b from private.post_broken(a.site_id, a.post_id, p_from.created_at) x;
    if b.event_id is not null then
      a.attend_state := 'tarde'; a.attend_how := 'cubre'; a.attend_by := b.user_id; a.attend_name := b.name; a.attend_eta := b.till;
      a.cover_state := 'tarde'; a.cover_event := b.event_id; a.cover_by := b.user_id; a.cover_name := b.name;
      a.cover_shift := (select e.shift_id from public.shift_events e where e.id = b.event_id);
    end if;
  end if;
  return a;
end $$;

create function private.alert_problem()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_of text;
  v_shift uuid;
  v_hand uuid;      -- la que cerró una persona con el hecho vivo
  p public.alerts%rowtype;
  b record;
begin
  if new.source = 'panic' or new.severity not in ('red', 'orange') or new.cause_ended_at is not null then return new; end if;
  select k.problem_of into v_of from private.alert_kinds k where k.kind = new.kind;
  if v_of is null or v_of = 'alerta' then return new; end if;
  if new.guard_id is null and (v_of = 'guarda' or new.post_id is null) then
    -- No se sabe de quién es: empieza en su primer paso, y queda anotado.
    if v_of = 'guarda' then perform private.server_error('alert_problem', 'alerta del guarda sin guarda: ' || new.kind); end if;
    return new;
  end if;
  v_shift := private.alert_shift(new);
  if v_of = 'puesto' and new.post_id is null then new.shift_id := v_shift; end if;
  if v_of = 'puesto' and new.post_id is not null then v_hand := (private.post_closed_case(new.post_id, new.guard_id)).id;
  elsif v_of = 'guarda' then
    select x.id into v_hand from public.alerts x where x.id = new.related_alert_id and private.closed_by_person(x);
  end if;

  select x.* into p
    from public.alerts x
    join private.alert_kinds k on k.kind = x.kind and k.problem_of = v_of
    cross join lateral (select case when x.attend_state = 'cumplido' then x.attend_since
                                    when x.cause_ended_at is not null then x.cause_ended_at
                                    when x.case_state = 'closed' or x.reviewed_at is not null or x.resolved_at is not null
                                      then least(x.closed_at, x.reviewed_at, x.resolved_at) end as ended) q
   where x.company_id = new.company_id and x.site_id = new.site_id and x.id <> new.id and x.step is not null
     and x.created_at > now() - interval '30 days'
     and case when v_of = 'puesto' and x.post_id is not null and new.post_id is not null then x.post_id = new.post_id
              else x.guard_id = new.guard_id and private.alert_shift(x) is not distinct from v_shift end
     and (q.ended is null and x.severity in ('red', 'orange') or q.ended > now() - interval '30 minutes' or x.id = v_hand)
   -- Si una ya heredó de la otra, van iguales en paso y minutos: cuenta la última, que lleva lo que pasó después (la hora ya corrida, la llamada).
   order by x.step desc, x.step_since, x.created_at desc, x.id limit 1;

  if p.id is not null then
    new.step := p.step;
    new.step_since := coalesce(p.step_since, now());
    new.step_from := p.id;
    new.attend_moved := p.attend_moved;
    new.attend_called := p.attend_called;
    if p.step = 3 then
      new.case_state := 'escalated'; new.escalated_at := now(); new.escalated_name := 'Sistema'; new.escalated_auto := true;
    end if;
    if new.attend_state is null and p.id is distinct from v_hand and p.attend_how in ('va', 'llamada') and p.attend_eta > now()
       and p.attend_state in ('en_camino', 'tomada', 'en_sitio') and not private.case_needs_guard(new)
       and (v_of = 'guarda' or p.post_id is not distinct from new.post_id) then
      new.attend_state := p.attend_state; new.attend_how := p.attend_how; new.attend_by := p.attend_by; new.attend_name := p.attend_name;
      new.attend_eta := p.attend_eta; new.attend_since := p.attend_since; new.attend_note := p.attend_note; new.attend_arrived_at := p.attend_arrived_at;
    end if;
  end if;
  if v_of <> 'puesto' or new.post_id is null then return new; end if;

  new := private.alert_who_goes(new, p, coalesce(p.id = v_hand, false));
  -- Se rompió con la alerta ya cerrada: nadie lo ha oído. Sube un paso al volver.
  if p.id = v_hand and new.attend_state = 'tarde' then
    select m.broken_at, m.broken_why into b from private.cover_promise(new.cover_event) m;
    if b.broken_at > p.closed_at then
      new.step_since := '-infinity';
      new.cover_failed := b.broken_why in ('hora', 'no_puede', 'sin_poder');
    end if;
  end if;
  return new;
end $$;

create or replace function private.alert_notify()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.source <> 'panic' then perform private.alert_climb(new.id, 'nace'); end if;
  return new;
end $$;

-- Cambia el hecho o el color. Suena si empeoró: subió de color o el puesto quedó vacío.
create or replace function private.alert_fact(p_alert uuid, p_kind text, p_title text, p_detail text default null, p_severity text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  o public.alerts%rowtype;
  n public.alerts%rowtype;
begin
  if not exists (select 1 from private.alert_kinds k where k.kind = p_kind and not k.saved_only) then
    raise exception 'Una alerta tiene que decir qué hecho es, uno de private.alert_kinds. Dice: %', coalesce(p_kind, 'ninguno')
      using errcode = '23514';
  end if;
  select * into o from public.alerts where id = p_alert for no key update;
  update public.alerts
     set kind = p_kind, title = p_title, detail = coalesce(p_detail, detail), severity = coalesce(p_severity, severity)
   where id = p_alert returning * into n;
  -- Ese "voy" o esa llamada no eran para cubrir el puesto.
  if private.case_needs_guard(n) and not private.case_needs_guard(o) then perform private.alert_commit('suelta', p_alert); end if;
  if array_position(array['yellow', 'orange', 'red'], n.severity) > array_position(array['yellow', 'orange', 'red'], o.severity)
     or private.case_post_empty(n) and not private.case_post_empty(o) then
    perform private.alert_climb(p_alert, 'cambia', null, left(case n.severity when 'red' then '🔴 ' else '🟠 ' end || n.title, 120), left(n.detail, 300));
  end if;
end $$;

-- ---------------------------------------------------------------- 7. El reloj, uno solo
drop function private.alert_ladder_tick();
create function private.alert_ladder_tick()
returns integer language plpgsql security definer set search_path = '' as $$
declare
  r record;
  a public.alerts%rowtype;
  v_n int := 0;
begin
  -- Quien iba a un puesto y no llegó a su hora, o ya no puede ir. Haya o no una alerta.
  for r in
    select e.id, e.site_id, m.broken_why
      from public.shift_events e
      join public.shifts sh on sh.id = e.shift_id and not sh.cancelled and sh.ends_at > now()
      left join public.shift_cover_eta t on t.event_id = e.id
      cross join lateral private.cover_promise(e.id) m
     where e.event = 'covered' and e.needs_arrival and e.happened_at > now() - interval '24 hours'
       and not m.valid and (t.broken_at is null or t.broken_why in ('pide', 'cambio') and m.till <= now())
       and private.cover_open(e.id)
       and not exists (select 1 from public.shift_events x where x.event = 'cover_arrived' and x.ref_id = e.id)
     order by e.site_id, e.happened_at, e.id limit 100
  loop
    begin
      continue when not private.cover_lock(r.site_id, false);
      perform private.alert_commit(case when r.broken_why = 'sin_poder' then 'sin_poder' else 'vence' end, p_event => r.id);
      v_n := v_n + 1;
    exception when others then
      perform private.server_error('alert_ladder_tick', 'envío ' || r.id::text || ': ' || sqlerrm);
    end;
  end loop;

  for r in
    select x.id, x.site_id
      from public.alerts x
     where x.case_state <> 'closed' and x.resolved_at is null and x.reviewed_at is null and x.source <> 'panic'
       and x.severity in ('red', 'orange')
     order by x.site_id, x.created_at, x.id limit 1000
  loop
    begin
      select * into a from public.alerts x where x.id = r.id for no key update skip locked;
      continue when a.id is null or a.case_state = 'closed' or a.resolved_at is not null or a.reviewed_at is not null;
      -- Con la causa terminada nadie llega tarde: si el guarda no contesta y vuelve a contar, ahí vence.
      if a.attend_state in ('en_camino', 'tomada', 'en_sitio') and not private.alert_cause_over(a) then
        if a.attend_how = 'cubre' then
          -- El turno que iba a cubrir terminó o lo cancelaron.
          if a.attend_state = 'en_camino' and not exists (select 1 from private.post_on_way(a.site_id, a.post_id) o where o.event_id = a.cover_event)
             and not exists (select 1 from public.shift_events x where x.event = 'cover_arrived' and x.ref_id = a.cover_event) then
            continue when not private.cover_lock(a.site_id, false);
            perform private.alert_commit('sin_poder', p_event => a.cover_event, p_note => 'el turno que iba a cubrir terminó o lo cancelaron');
          end if;
        elsif a.attend_eta <= now() then
          perform private.alert_commit('vence', a.id);
          v_n := v_n + 1;
        elsif not exists (select 1 from public.profiles pr where pr.id = a.attend_by and pr.active) then
          perform private.alert_commit('sin_poder', a.id);
          v_n := v_n + 1;
        end if;
      end if;
      if private.alert_climb(a.id, 'tiempo') then v_n := v_n + 1; continue; end if;
      if private.alert_repeats(a.id) then perform private.alert_ring(a.id); v_n := v_n + 1; end if;
    exception when others then
      perform private.server_error('alert_ladder_tick', 'alerta ' || r.id::text || ': ' || sqlerrm);
    end;
  end loop;
  return v_n;
end $$;

-- ¿Le toca volver a sonar en su mismo paso? La roja que nadie lleva, cada pocos minutos; en administración, cualquiera cada hora.
-- Una fila de un solo paso avisa una vez.
create function private.alert_repeats(p_alert uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select g.last_ring_at <= now() - case when a.severity = 'red' then make_interval(mins => private.alarm_repeat_minutes()) else interval '60 minutes' end
                     from public.alerts a join private.alarm_rings g on g.subject_id = a.id
                    where a.id = p_alert and a.step is not null and (a.severity = 'red' or a.step = 3) and private.alert_hold(a) is null
                      and (select count(distinct p.grp) from private.alert_alarm_plan(a.id) p) > 1), false)
$$;

-- ---------------------------------------------------------------- 8. Los botones
-- A quién se le cuenta algo de esta alerta sin hacerla sonar (el guarda contestó): los del primer paso que puedan recibirlo.
create function private.alert_first_people(a public.alerts)
returns setof uuid language plpgsql stable security definer set search_path = '' as $$
declare v uuid[]; v_some uuid[];
begin
  for i in 1..3 loop
    v := private.step_people(a.company_id, a.site_id, i, a.guard_id);
    if exists (select 1 from unnest(v) u where private.can_hear(u)) then return query select unnest(v); return; end if;
    if v_some is null and cardinality(v) > 0 then v_some := v; end if;
  end loop;
  return query select unnest(v_some);
end $$;

drop function public.alert_respond(uuid, text, text, timestamptz);
-- "Entendido", "Lo llamo", "Envío apoyo", un texto y el "voy" de monitoreo: quedan escritos y callan el teléfono de quien los tocó
-- (private.alert_hold los lee del historial). "Voy en camino" y la llamada que confirma traen hora: los decide private.alert_commit.
create function public.alert_respond(p_alert_id uuid, p_kind text, p_note text default null, p_eta timestamptz default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_role text;
  v_who text;
  v_note text := left(private.norm_text(p_note), 300);
  v_label text;
  v_msg uuid;
  v_call boolean := p_kind in ('call_ok', 'call_no_data');
  v_max int;
  v_till timestamptz;
  v_ans text;
  v_hm text;
  v_guard text;
begin
  if p_kind not in ('ack', 'calling', 'help', 'on_way', 'text', 'call_ok', 'call_no_data') then
    raise exception 'respuesta inválida' using errcode = '22023';
  end if;
  if p_kind = 'text' and v_note is null then
    raise exception 'escribe la respuesta' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for no key update;
  if not found or not coalesce(
       private.is_admin_of(a.company_id)
       or private.supervisor_sees_alert(a)
       or private.monitor_company() = a.company_id, false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_role := public.alert_view_role(a);
  v_who := private.alert_role_label(v_role);
  -- Un botón rápido repetido por la misma persona en el mismo paso no dice nada nuevo; un mensaje escrito, sí.
  if p_kind in ('ack', 'calling', 'help') and exists (
       select 1 from public.alert_messages m
        where m.alert_id = a.id and m.author_id = v_uid and m.kind = p_kind and m.created_at >= coalesce(a.step_since, a.created_at)
          and m.body = coalesce(v_note, m.body) and (a.step is distinct from 3 or m.created_at > now() - interval '50 minutes')) then
    return jsonb_build_object('ok', true, 'already', true);
  end if;

  -- ---- ¿Trae hora? Se revisa antes de escribir nada ----
  if v_call then
    v_max := (private.alert_card_who(a) ->> 'call_max')::int; -- lo mismo con que la pantalla ofrece el botón
    if v_max is null then
      raise exception 'Esta alerta no se confirma por llamada.' using errcode = '22023';
    end if;
    if p_kind = 'call_no_data' and v_max <= 15 then
      raise exception 'El motivo "sin internet" solo vale en "Sin señales del guarda".' using errcode = '22023';
    end if;
    v_till := coalesce(p_eta, now() + make_interval(mins => least(15, v_max)));
    if v_till <= now() or v_till > now() + make_interval(mins => v_max + 1) then
      raise exception 'Elija cuánto esperar: hasta % minutos.', v_max using errcode = '22023';
    end if;
    v_till := least(v_till, now() + make_interval(mins => v_max));
    if v_note is null and (p_kind = 'call_no_data' or v_till > now() + interval '16 minutes') then
      raise exception 'Escriba qué le dijo el guarda y qué acordaron.' using errcode = '22023';
    end if;
  elsif p_kind = 'on_way' and v_role <> 'monitor' and a.source <> 'panic' and a.severity in ('red', 'orange')
        and a.resolved_at is null and a.case_state <> 'closed' then
    if private.case_needs_guard(a) then
      raise exception 'Este puesto está sin guarda. Toque "Voy a cubrir" o mande a alguien.' using errcode = '22023';
    end if;
    if a.site_id is not null and (select k.on_way from private.alert_kinds k where k.kind = a.kind) then
      select c.cover_arrival_minutes into v_max from public.companies c where c.id = a.company_id;
      if p_eta is not null and (p_eta < now() - interval '1 minute' or p_eta > now() + make_interval(mins => v_max)) then
        raise exception 'La hora estimada de llegada debe ser dentro de los próximos % minutos.', v_max using errcode = '22023';
      end if;
      -- Ya va, a tiempo, y vuelve a tocar sin decir otra hora: nada nuevo.
      if p_eta is null and a.attend_by = v_uid and a.attend_how = 'va' and private.alert_hold(a) is not null then
        if v_note is null or v_note is not distinct from a.attend_note then return jsonb_build_object('ok', true, 'already', true); end if;
        p_eta := a.attend_eta; -- solo agrega un comentario: su hora no cambia
      end if;
      if v_note is null and a.attend_by = v_uid and a.attend_how = 'va' and p_eta > a.attend_eta then
        raise exception 'Escriba por qué llega más tarde.' using errcode = '22023';
      end if;
      -- La app anterior no manda la hora: se le ponen los minutos del paso en que va.
      v_till := coalesce(p_eta, now() + make_interval(mins => least(v_max, coalesce(
        (select p.minutes from private.alert_alarm_plan(a.id) p where p.step = greatest(a.step, 1)), 60))));
    end if;
  end if;

  select full_name into v_name from public.profiles where id = v_uid;
  v_label := case p_kind when 'on_way' then 'Voy en camino' when 'calling' then 'Lo llamo ahora'
                         when 'help' then 'Envío apoyo' when 'text' then 'Mensaje'
                         when 'call_ok' then 'Hablé con él: está en el puesto'
                         when 'call_no_data' then 'Sin internet, confirmado por llamada' else 'Entendido' end;
  update public.alerts
     set response_kind = p_kind, response_by = v_uid, response_name = v_name,
         response_note = v_note, response_at = now()
   where id = a.id;
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, v_role, p_kind,
          case when v_call then v_label || coalesce(': ' || v_note, '') else coalesce(v_note, v_label) end)
  returning id into v_msg;
  -- quien responde ya leyó la conversación
  insert into public.alert_staff_reads (alert_id, user_id, read_at) values (a.id, v_uid, now())
  on conflict (alert_id, user_id) do update set read_at = now();
  if a.site_id is not null then
    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, v_name, v_who, 'respuesta',
            left(a.title || ' · ' || coalesce(v_note, v_label), 2000), now());
  end if;
  -- Al guarda solo si la alerta es suya (la reportó él o escribió en ella); un mensaje escrito le llega siempre.
  if a.guard_id is not null and a.guard_id <> v_uid and (p_kind = 'text' or private.guard_in_alert(a)) then
    perform private.push_enqueue(
      a.guard_id, a.company_id, 'alert_response',
      v_who || ': ' || case when p_kind = 'text' then left(v_note, 80) else v_label end,
      coalesce(v_name || ' · ', '') || a.title || case when p_kind <> 'text' then coalesce(' · ' || v_note, '') else '' end,
      'alert_resp:' || a.id::text || ':' || p_kind || ':' || case when p_kind = 'text' then v_msg::text else md5(coalesce(v_note, '')) end,
      jsonb_build_object('site_id', a.site_id, 'alert_id', a.id),
      interval '6 hours');
  end if;
  if v_till is null then
    return jsonb_build_object('ok', true, 'message', case when a.source = 'panic' or a.severity not in ('red', 'orange') or p_kind = 'text' then null
      when a.step = 3 then 'Su teléfono ya no suena por esta alerta durante una hora. Si nadie dice a qué hora la atiende, le vuelve a sonar.'
      else 'Su teléfono ya no suena por esta alerta. A los demás les sigue sonando hasta que alguien diga a qué hora la atiende.' end);
  end if;

  -- ---- Un compromiso con nombre y hora: lo único que la calla para todos ----
  v_ans := private.alert_commit(case when v_call then 'llamada' else 'va' end, a.id, p_who => v_uid, p_until => v_till, p_note => v_note, p_by => v_uid);
  if v_ans <> 'callada' then
    return jsonb_build_object('ok', true, 'answer', v_ans, 'message', private.commit_decides_text(a.id, v_uid));
  end if;
  v_hm := private.hora(a.company_id, v_till);
  if v_call then select p.full_name into v_guard from public.profiles p where p.id = a.guard_id; end if;
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline',
          case when v_call then coalesce(v_name, 'Alguien') || ' habló con ' || coalesce(v_guard, 'el guarda') || ': dice que está en el puesto'
                                || case when p_kind = 'call_no_data' then ', pero se quedó sin internet' else '' end || '. Se espera a su teléfono hasta las ' || v_hm || '.'
               when private.attend_needs_presence(a) then coalesce(v_name, 'Alguien') || ' va en camino · llega a las ' || v_hm || '.'
               else coalesce(v_name, 'Alguien') || ' se hizo cargo hasta las ' || v_hm || '.' end
          || ' Si a esa hora no se cumplió, vuelve a sonar' || private.alert_climbs_to(a.id) || '.');
  return jsonb_build_object('ok', true, 'answer', v_ans, 'until', v_till,
    'message', 'Queda a su nombre hasta las ' || v_hm || '. Si a esa hora no cumplió, vuelve a sonar' || private.alert_climbs_to(a.id) || '.');
end $$;
revoke all on function public.alert_respond(uuid, text, text, timestamptz) from public, anon;
grant execute on function public.alert_respond(uuid, text, text, timestamptz) to authenticated;

-- ---------------------------------------------------------------- 9. Los que ahora preguntan a las dueñas
CREATE OR REPLACE FUNCTION public.alert_arrive(p_alert_id uuid, p_lat double precision, p_lng double precision)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  s public.sites%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_role text;
  v_who text;
  v_dist real;
  v_radius int;
  v_deadline timestamptz;
  v_hm text;
begin
  select * into a from public.alerts where id = p_alert_id for no key update;
  v_role := public.alert_view_role(a);
  v_who := private.alert_role_label(v_role);
  v_hm := private.hora(a.company_id, now());
  -- Todo pánico, en un sitio o en ruta: la llegada tiene UNA dueña (private.panic_arrive_do): mide contra el sitio o la persona, anota la llegada en
  -- el pánico (el teléfono deja de mandar la posición y el caso no se reabre) y decide quién puede. Quien llega por
  -- aquí sin haber tocado "Voy en camino" queda como quien atiende solo si la llegada se acepta.
  if a.source = 'panic' then
    return private.panic_arrive_do(a.source_id, p_lat, p_lng, true);
  end if;
  if not found or a.site_id is null or not coalesce(
       private.is_admin_of(a.company_id)
       or (private.user_role() = 'supervisor' and private.sees_site(a.site_id)), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.resolved_at is not null or a.case_state = 'closed' then
    return jsonb_build_object('ok', false, 'message', 'Esta alerta ya está resuelta.');
  end if;
  if a.attend_how = 'cubre' then
    return jsonb_build_object('ok', false, 'message', 'Esta alerta se atiende con "Voy a cubrir": marque llegada desde ahí.');
  end if;
  if a.attend_state = 'en_sitio' and a.attend_by = v_uid then
    return jsonb_build_object('ok', true, 'already', true);
  end if;
  select * into s from public.sites where id = a.site_id;
  select full_name into v_name from public.profiles where id = v_uid;
  v_radius := coalesce(s.radius_m, 100);
  v_dist := private.photo_distance(p_lat, p_lng, s.lat, s.lng);
  if v_dist is null or v_dist > v_radius then
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (a.company_id, a.id, a.site_id, v_uid, v_name, v_role, 'timeline',
            case when v_dist is null then 'Intentó marcar "Llegué al sitio" sin GPS: no se aceptó.'
                 else 'Intentó marcar "Llegué al sitio" a ' || round(v_dist) || ' m del sitio (radio ' || v_radius || ' m): no se aceptó.' end);
    return jsonb_build_object('ok', false,
      'message', case when v_dist is null
        then 'No se pudo leer su ubicación. Active el GPS, salga a un lugar abierto e intente de nuevo.'
        else 'Está a ' || round(v_dist) || ' m del sitio. Debe estar a menos de ' || v_radius || ' m para marcar llegada.' end);
  end if;
  perform private.alert_commit('llego', a.id, p_who => v_uid, p_by => v_uid);
  update public.alerts
     set response_kind = coalesce(response_kind, 'on_way'), response_by = coalesce(response_by, v_uid),
         response_name = coalesce(response_name, v_name), response_at = coalesce(response_at, now())
   where id = a.id returning attend_eta into v_deadline;
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, v_role, 'timeline',
          coalesce(v_name, 'Alguien') || ' llegó al sitio a las ' || v_hm || ' (GPS a ' || round(v_dist) || ' m del punto). '
          || 'Debe resolver la alerta antes de las ' || private.hora(a.company_id, v_deadline) || '.');
  insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
  values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, v_name, v_who, 'respuesta',
          left(a.title || ' · Llegó al sitio a las ' || v_hm, 2000), now());
  -- Al guarda solo si la alerta es suya (la reportó él o escribió en ella); un mensaje escrito le llega siempre.
  if a.guard_id is not null and a.guard_id <> v_uid and private.guard_in_alert(a) then
    perform private.push_enqueue(a.guard_id, a.company_id, 'alert_response',
      v_who || ': ya llegó al sitio', coalesce(v_name || ' · ', '') || a.title,
      'alert_arrive:' || a.id::text || ':' || extract(epoch from now())::bigint::text,
      jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '6 hours');
  end if;
  return jsonb_build_object('ok', true, 'distance_m', round(v_dist), 'at', now());
end $function$;

CREATE OR REPLACE FUNCTION public.alert_reply(p_alert_id uuid, p_body text, p_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_body text := left(private.norm_text(p_body), 600);
  v_msg uuid := coalesce(p_id, gen_random_uuid());
  v_n int;
  u uuid;
  v_site text;
  v_closed boolean;
begin
  if v_body is null or v_body = '' then
    raise exception 'escribe la respuesta' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for no key update;
  if not found or a.guard_id is distinct from v_uid then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_closed := a.case_state = 'closed';
  if v_closed then
    v_body := left('Después del cierre: ' || v_body, 600);
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  insert into public.alert_messages (id, company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (v_msg, a.company_id, a.id, a.site_id, v_uid, v_name, 'guard', 'guard_reply', v_body)
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 then
    return jsonb_build_object('ok', true, 'closed', v_closed);
  end if;
  if not v_closed then
    update public.alerts set guard_reply_at = now() where id = a.id;
  end if;
  if a.site_id is not null then
    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, v_name, 'Guarda', 'respuesta',
            left(a.title || ' · ' || v_body, 2000), now());
  end if;
  begin
    select s.name into v_site from public.sites s where s.id = a.site_id;
    for u in select * from private.alert_first_people(a) loop
      perform private.push_enqueue(u, a.company_id, 'alert',
        '💬 ' || coalesce(v_name, 'El guarda') || ' (Guarda): ' || left(v_body, 80),
        coalesce(v_site || ' · ', '') || a.title || case when v_closed then ' (caso cerrado)' else '' end,
        'alert_reply:' || v_msg::text || ':' || u::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '6 hours');
    end loop;
  exception when others then
    raise warning 'alert_reply push: %', sqlerrm;
  end;
  return jsonb_build_object('ok', true, 'closed', v_closed);
end $function$;

CREATE OR REPLACE FUNCTION private.photo_request_guard_msg()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
begin
  if new.kind <> 'guard_reply' then return null; end if;
  begin
    select * into a from public.alerts where id = new.alert_id;
    if a.source = 'photo' and a.asked_by is not null
       and not exists (select 1 from private.alert_first_people(a) r where r = a.asked_by) then
      perform private.push_enqueue(a.asked_by, a.company_id, 'alert',
        '💬 ' || coalesce(new.author_name, 'El guarda') || ' (Guarda): ' || left(new.body, 80), a.title,
        'alert_reply:' || new.id::text || ':' || a.asked_by::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '6 hours');
    end if;
  exception when others then
    raise warning 'photo_request_guard_msg: %', sqlerrm;
  end;
  return null;
end $function$;

CREATE OR REPLACE FUNCTION private.photo_request_outcome()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_alert uuid;
  a public.alerts%rowtype;
  v_point text;
  v_guard_id uuid := coalesce(new.done_by, new.guard_id);
  v_guard text;
  v_site text;
  v_kind text;
  v_role text := 'guard';
  v_body text;
  v_title text;
  v_ptitle text;
  v_mins int;
  u uuid;
begin
  if new.kind <> 'request' or new.status not in ('done', 'cannot_leave', 'expired', 'cancelled') then
    return null;
  end if;
  begin
    v_alert := private.photo_request_alert(new.id);
    if v_alert is null then return null; end if;
    select * into a from public.alerts where id = v_alert;
    select name into v_point from public.photo_points where id = new.point_id;
    select full_name into v_guard from public.profiles where id = v_guard_id;
    select name into v_site from public.sites where id = new.site_id;
    v_mins := greatest(1, ceil(extract(epoch from new.expires_at - new.notify_at) / 60)::int);

    if new.status = 'done' then
      v_kind := 'photo_done';
      v_body := 'Foto enviada' || case when new.done_at > new.expires_at then ' (llegó tarde)' else '' end ||
                coalesce(' · novedad: ' || nullif(new.response_note, ''), '');
      v_ptitle := '📷 Foto recibida: ' || coalesce(v_point, 'punto');
    elsif new.status = 'cannot_leave' then
      v_kind := 'cannot_leave';
      v_body := 'No puedo tomar la foto: ' || coalesce(nullif(new.response_note, ''), 'sin motivo escrito');
      v_ptitle := '⚠ ' || coalesce(v_guard, 'El guarda') || ' no pudo tomar la foto';
    elsif new.status = 'expired' then
      v_kind := 'no_response'; v_role := 'system';
      v_body := 'Sin respuesta: el guarda no contestó en ' || v_mins || ' min';
      v_ptitle := '⏱ Sin respuesta del guarda: foto de ' || coalesce(v_point, 'punto');
    else
      v_kind := 'cancelled'; v_role := 'system';
      v_body := 'Solicitud cancelada';
    end if;

    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (new.company_id, v_alert, new.site_id,
            case when v_role = 'guard' then v_guard_id end,
            case when v_role = 'guard' then v_guard else 'Sistema' end, v_role, v_kind, left(v_body, 600));

    if new.status = 'done' then
      update public.alerts set guard_reply_at = now() where id = v_alert;
    elsif new.status = 'cannot_leave' then
      update public.alerts
         set guard_reply_at = now(),
             resolved_at = null, resolved_by = null, resolved_name = null, resolved_note = null
       where id = v_alert and case_state <> 'closed';
      if found then
        perform private.alert_fact(v_alert, 'foto_no_tomada', 'El guarda no pudo tomar la foto: ' || coalesce(v_point, 'punto'), p_severity => 'orange');
      end if;
    elsif new.status = 'expired' then
      update public.alerts
         set suggested_fault = 'photo_missing', review_pending = true
       where id = v_alert and case_state <> 'closed' and suggested_fault is null;
      if found then
        perform private.alert_fact(v_alert, 'foto_sin_respuesta', 'Solicitud de foto sin respuesta: ' || coalesce(v_point, 'punto'), p_severity => 'orange');
      end if;
    elsif a.case_state <> 'closed' then
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified', review_note = 'Solicitud cancelada'
       where id = v_alert;
    end if;

    -- A quien la pidió se le contesta; si nadie la pidió, a los del primer paso. Si no la pudo tomar o no respondió, la alerta ya
    -- le sonó a quien le toca (private.alert_fact): aquí solo falta quien la pidió, si no es uno de ellos.
    select * into a from public.alerts where id = v_alert;
    if v_ptitle is not null then
      for u in
        select x from (
          select a.asked_by as x
          union
          select r from private.alert_first_people(a) r where new.status = 'done' and a.asked_by is null
        ) q where x is not null
          and (new.status = 'done' or not exists (select 1 from private.alert_alarm_plan(a.id) p where p.step <= a.step and x = any(p.who)))
      loop
        perform private.push_enqueue(u, new.company_id, 'alert', left(v_ptitle, 120),
          coalesce(v_site || ' · ', '') || left(v_body, 160),
          'photo_out:' || new.id::text || ':' || new.status || ':' || u::text,
          jsonb_build_object('site_id', new.site_id, 'alert_id', v_alert), interval '12 hours');
      end loop;
    end if;
  exception when others then
    raise warning 'photo_request_outcome: %', sqlerrm;
  end;
  return null;
end $function$;

CREATE OR REPLACE FUNCTION private.patrol_missed_alert(p_round uuid, p_none boolean, p_zone text, p_line text, p_red boolean)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r public.patrol_rounds%rowtype;
  a public.alerts%rowtype;
  v_id uuid;
  v_n int;
  v_red boolean := coalesce(p_red, false);
  v_title text;
begin
  select * into r from public.patrol_rounds where id = p_round;
  if not found then return null; end if;
  select x.* into a from public.alerts x
   where x.source = 'round' and x.site_id = r.site_id and x.guard_id is not distinct from r.guard_id
     and x.case_state <> 'closed' and x.resolved_at is null
     and exists (select 1 from public.patrol_rounds pr where pr.alert_id = x.id and pr.post_id is not distinct from r.post_id)
   order by x.created_at desc limit 1
   for no key update;
  if a.id is null then
    select x.id into v_id from private.alert_open(
      p_kind => case when v_red then 'rondas_seguidas' when p_none then 'ronda_no_hecha' else 'ronda_incompleta' end,
      p_company_id => r.company_id, p_site_id => r.site_id, p_guard_id => r.guard_id, p_source => 'round', p_source_id => r.id,
      p_severity => case when v_red then 'red' else 'orange' end,
      p_title => case when v_red then 'Dos rondas seguidas sin hacer' when p_none then 'Ronda no hecha' else 'Ronda incompleta' end
              || coalesce(' · ' || p_zone, ''),
      p_detail => p_line) x;
    if v_id is null then
      select id into v_id from public.alerts where source = 'round' and source_id = r.id;
    end if;
    update public.patrol_rounds set alert_id = v_id where id = r.id;
    return v_id;
  end if;

  update public.patrol_rounds set alert_id = a.id where id = r.id;
  select count(*) into v_n from public.patrol_rounds where alert_id = a.id;
  v_red := v_red or a.severity = 'red';
  v_title := case when v_red then 'Rondas seguidas sin hacer (' else 'Rondas no hechas (' end || v_n || ')' || coalesce(' · ' || p_zone, '');
  perform private.alert_fact(a.id, case when v_red then 'rondas_seguidas' else 'rondas_no_hechas' end, v_title,
    left(coalesce(a.detail || ' | ', '') || p_line, 4000), case when v_red then 'red' end);
  -- Se sumó otra ronda: vuelve a sonarle a quien no la ha tomado. Si además pasó a roja, private.alert_fact ya la hizo sonar.
  if a.severity = 'red' or not v_red then
    perform private.alert_ring(a.id, case when v_red then '🔴 ' else '🟠 ' end || v_title, p_line);
  end if;
  return a.id;
end $function$;

CREATE OR REPLACE FUNCTION private.entry_alert_open(s sites, p profiles, p_source uuid, p_kind text, p_title text, p_detail text, p_photo text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_id uuid;
  v_guard boolean := p.role::text = 'guard';
  u uuid;
begin
  select x.id into v_id from private.alert_open(
    p_kind => p_kind, p_company_id => s.company_id, p_site_id => s.id, p_guard_id => case when v_guard then p.id end,
    p_source => 'other', p_source_id => p_source, p_severity => 'orange', p_title => p_title, p_detail => p_detail,
    p_photo_path => p_photo) x;
  -- Le toca decidir a la administración (su fila). Al supervisor del sitio solo se le cuenta que un guarda entró así.
  if v_id is null or not v_guard then return; end if;
  for u in select unnest(private.step_people(s.company_id, s.id, 1, p.id)) loop
    perform private.push_enqueue(u, s.company_id, 'alert', '🟠 ' || p_title, left(s.name || ' · ' || p_detail, 400),
      'alert:' || v_id::text || ':' || u::text, jsonb_build_object('site_id', s.id, 'alert_id', v_id), interval '6 hours');
  end loop;
end $function$;

CREATE OR REPLACE FUNCTION public.submit_incident_report(p_id uuid, p_site_id uuid, p_panic_id uuid, p_data jsonb, p_happened_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_site public.sites%rowtype;
  v_post uuid;
  v_what text := left(private.norm_text(p_data ->> 'what'), 2000);
  v_who text := left(private.norm_text(p_data ->> 'who'), 300);
  v_case text := left(private.norm_text(p_data ->> 'case_number'), 60);
  v_inj boolean := (p_data ->> 'injured')::boolean;
  v_shots boolean := (p_data ->> 'shots')::boolean;
  v_pol boolean := (p_data ->> 'police_came')::boolean;
  v_panic uuid := p_panic_id;
  v_body text;
  v_red boolean;
  v_case_row public.alerts%rowtype;  -- el caso al que pertenece este informe
  u uuid;
begin
  if p_id is null or jsonb_typeof(coalesce(p_data, 'null'::jsonb)) <> 'object' then
    raise exception 'datos inválidos' using errcode = '22023';
  end if;
  if exists (select 1 from public.incident_reports where id = p_id) then
    if not exists (select 1 from public.incident_reports where id = p_id and guard_id = v_uid) then
      raise exception 'no autorizado' using errcode = '42501';
    end if;
    return p_id;
  end if;
  if private.user_role() is distinct from 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select s.* into v_site from public.sites s
    join public.guard_sites gs on gs.site_id = s.id
   where s.id = p_site_id and s.active and gs.guard_id = v_uid and gs.active;
  if not found then
    raise exception 'guarda no asignado a este sitio' using errcode = '42501';
  end if;
  if v_what is null or length(v_what) < 3 then
    raise exception 'cuente qué pasó' using errcode = '22023';
  end if;
  if v_panic is not null and not exists (
       select 1 from public.panic_events pe where pe.id = v_panic and pe.sender_id = v_uid and pe.site_id = p_site_id) then
    v_panic := null;
  end if;
  if v_panic is not null then
    select * into v_case_row from public.alerts where source = 'panic' and source_id = v_panic;
  end if;
  -- Un solo número por incidente: sin pánico indicado, el informe va al pánico ABIERTO de este sitio
  -- (el del propio guarda primero), no a una tarjeta nueva.
  if v_case_row.id is null then
    select a.* into v_case_row from public.alerts a
     where a.site_id = p_site_id and a.source = 'panic' and a.case_state <> 'closed'
       and a.resolved_at is null and a.reviewed_at is null
       and a.created_at > now() - interval '24 hours'
     order by (a.guard_id = v_uid) desc nulls last, a.created_at desc
     limit 1;
    if v_case_row.id is not null and v_panic is null and exists (
         select 1 from public.panic_events pe
          where pe.id = v_case_row.source_id and pe.sender_id = v_uid
            and not exists (select 1 from public.incident_reports ir where ir.panic_event_id = pe.id)) then
      v_panic := v_case_row.source_id;  -- era su propio pánico sin informe: se le quita lo pendiente
    end if;
  end if;
  if v_case_row.id is null then
    -- Sin caso abierto: el pánico propio más reciente (12 h), aunque ya esté cerrado. Mismo número, sin reabrir.
    select a.* into v_case_row from public.alerts a
     where a.site_id = p_site_id and a.source = 'panic' and a.guard_id = v_uid
       and a.created_at > now() - interval '12 hours'
     order by a.created_at desc limit 1;
  end if;
  if v_panic is not null and exists (select 1 from public.incident_reports where panic_event_id = v_panic) then
    v_panic := null;  -- ya tenía informe: este queda como otro informe del mismo caso
  end if;
  select pe.post_id into v_post from public.panic_events pe where pe.id = v_panic;

  insert into public.incident_reports (id, company_id, site_id, post_id, guard_id, panic_event_id, what, injured, shots,
                                       who, police_came, case_number, happened_at, offline)
  values (p_id, v_site.company_id, p_site_id, v_post, v_uid, v_panic, v_what, v_inj, v_shots, v_who, v_pol, v_case,
          private.device_time(p_happened_at), private.is_offline(p_happened_at));

  v_body := left('Informe del guarda' || case when v_case_row.id is not null then coalesce(' (caso' || nullif(private.case_ref(v_case_row.case_no), '') || ')', '') else '' end
    || ': ' || v_what
    || case when v_inj then ' · HAY HERIDOS' when v_inj is false then ' · sin heridos' else '' end
    || case when v_shots then ' · hubo disparos o armas' else '' end
    || coalesce(' · Quién: ' || v_who, '')
    || case when v_pol then ' · llegó la PNC' when v_pol is false then ' · no llegó la PNC' else '' end
    || coalesce(' · Denuncia/caso: ' || v_case, ''), 2000);
  insert into public.site_log (id, company_id, site_id, post_id, author_id, category, body, happened_at, offline)
  values (gen_random_uuid(), v_site.company_id, p_site_id, v_post, v_uid, 'incidente', v_body,
          private.device_time(p_happened_at), private.is_offline(p_happened_at));

  v_red := coalesce(v_inj, false) or coalesce(v_shots, false);
  if v_case_row.id is not null then
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (v_case_row.company_id, v_case_row.id, p_site_id, v_uid,
            (select full_name from public.profiles where id = v_uid), 'guard', 'timeline', left(v_body, 600));
    if v_case_row.case_state <> 'closed' and v_case_row.resolved_at is null and v_case_row.reviewed_at is null then
      -- Caso abierto: el informe se adjunta aquí. Si trae heridos o armas, el MISMO caso sube a rojo.
      if v_red and v_case_row.severity <> 'red' then
        perform private.alert_fact(v_case_row.id, v_case_row.kind, v_case_row.title, p_severity => 'red');
      end if;
    elsif v_red then
      -- Caso ya cerrado: NO se reabre ni nace otro número (el historial es uno solo). Pero heridos o armas son
      -- información nueva y grave: se avisa de inmediato a quien atiende las alertas del sitio.
      begin
        for u in select * from private.alert_first_people(v_case_row) loop
          if u is distinct from v_uid then
            perform private.push_enqueue(
              u, v_site.company_id, 'alert',
              '🔴 Informe del guarda con heridos o armas',
              v_site.name || ' · caso' || private.case_ref(v_case_row.case_no) || ' (cerrado): ' || left(v_what, 200),
              'report:' || p_id::text || ':' || u::text,
              jsonb_build_object('site_id', p_site_id, 'alert_id', v_case_row.id),
              interval '6 hours');
          end if;
        end loop;
      exception when others then
        raise warning 'informe del guarda: %', sqlerrm;
      end;
    end if;
    return p_id;
  end if;
  perform private.alert_open(
    p_kind => 'informe_del_guarda', p_company_id => v_site.company_id, p_site_id => p_site_id, p_post_id => v_post,
    p_guard_id => v_uid, p_source => 'other', p_source_id => p_id, p_severity => case when v_red then 'red' else 'orange' end,
    p_title => case when v_red then 'Informe del guarda: heridos o armas' else 'Informe del guarda' end,
    p_detail => left(v_body, 500));
  return p_id;
end $function$;

create or replace function private.alert_state(a public.alerts)
returns text language sql immutable set search_path = '' as $$
  select case
    when a.case_state = 'closed' then 'caso_cerrado'
    when a.resolved_at is not null or a.reviewed_at is not null then 'resuelta'
    when a.attend_state in ('en_sitio', 'cumplido') then 'en_sitio'
    when a.attend_state in ('en_camino', 'tomada', 'a_distancia') then 'en_camino'
    else 'abierta'
  end
$$;

create or replace function private.alert_overdue(a public.alerts)
returns boolean language sql immutable set search_path = '' as $$
  select private.alert_state(a) = 'abierta' and a.attend_state is not distinct from 'tarde'
$$;

create or replace function private.alert_status(a public.alerts)
returns text language sql immutable set search_path = '' as $$
  select case
    when a.case_state = 'closed' then 'cerrada'
    when a.review_pending and a.resolved_at is not null and a.reviewed_at is null and a.case_state = 'open' then 'por_decidir'
    when a.reviewed_at is not null or a.resolved_at is not null then 'resuelta'
    when private.alert_cause_over(a) then 'volvio_sola'
    when a.attend_state in ('en_sitio', 'cumplido') then 'en_sitio'
    when a.attend_state = 'tarde' then 'tomada_vencida'
    -- En un pánico "Entendido" también se anota como tomada, y no es alguien que va.
    when a.attend_state in ('en_camino', 'a_distancia') or a.attend_state = 'tomada' and (a.source <> 'panic' or a.response_kind = 'on_way') then 'tomada'
    when a.source <> 'panic' and a.severity = 'yellow' then 'cuando_se_pueda'
    else 'nueva'
  end
$$;

create or replace function private.alert_group(a public.alerts)
returns text language sql immutable set search_path = '' as $$
  select case s.st
    when 'por_decidir' then 'por_decidir'
    when 'volvio_sola' then 'volvio_sola'
    when 'tomada' then 'en_curso'
    when 'en_sitio' then case when a.review_pending and a.attend_state = 'cumplido' then 'por_decidir' else 'en_curso' end
    when 'tomada_vencida' then 'actuar_ya'
    when 'nueva' then case when private.alert_owner(a) = 'admin' or a.severity <> 'orange' then 'actuar_ya' else 'hoy' end
    when 'cuando_se_pueda' then case when private.alert_owner(a) = 'admin' then 'actuar_ya' else 'cuando_se_pueda' end
  end
  from (select private.alert_status(a) as st) s
$$;

-- El color se calcula al mostrarla: amarillo mientras alguien la lleva. severity no se pinta. El pánico es rojo hasta que termina.
create or replace function private.alert_color(a public.alerts)
returns text language sql immutable set search_path = '' as $$
  select case private.alert_state(a)
    when 'caso_cerrado' then 'gray'
    when 'resuelta' then 'green'
    else case when a.source = 'panic' or private.alert_overdue(a) then 'red'
              when private.alert_state(a) in ('en_camino', 'en_sitio') then 'yellow' else a.severity end
  end
$$;

-- Por qué no puede cerrarla quien no es administrador: lo dice al rechazarla (public.case_close) y antes, en la pantalla.
create function private.case_admin_only_text(a public.alerts)
returns text language sql stable security definer set search_path = '' as $$
  select case when a.cover_failed then 'Quien iba a cubrir no llegó, así que esta alerta la cierra el administrador.'
                   || case when a.attend_state is distinct from 'cumplido' and (a.post_id is null or exists (select 1 from private.post_empty(a.post_id)))
                           then ' Usted puede mandar a otra persona.' else '' end
              else 'Este caso solo lo cierra el administrador.' end
$$;

-- Qué pasa si la cierran con el puesto todavía sin guarda. Vacío si no pasa nada.
create function private.alert_close_warning(a public.alerts)
returns text language sql stable security definer set search_path = '' as $$
  select case when w.event_id is not null
              then p.name || ' sigue sin guarda y ' || w.name || ' llega a las ' || private.hora(a.company_id, w.deadline)
                   || '. Si la cierra, se le sigue esperando: si a esa hora no llegó, le suena ' || replace('a ' || private.alert_next(a.id), 'a el ', 'al ') || '.'
              else 'El puesto sigue sin guarda. Si la cierra, vuelve a sonar a los ' || private.closed_alert_minutes(a.site_id) || ' minutos y le toca '
                   || replace('a ' || private.alert_next(a.id), 'a el ', 'al ') || '.' end
    from public.site_posts p
    left join lateral (select o.* from private.post_on_way(a.site_id, p.id) o where not o.late order by o.deadline limit 1) w on true
   where p.id = a.post_id and a.case_state <> 'closed' and a.source in ('relief', 'late_start') and private.case_post_empty(a)
     and exists (select 1 from private.post_empty(p.id))
$$;

-- Quién la lleva, hasta cuándo y qué puede hacer quien mira. Solo de las abiertas; el pánico lo dice su propio motor.
--   unattended: nadie la lleva, le suena a quien le toca. who: la persona; valid dice si todavía se le espera.
--   call_max: hasta cuántos minutos se puede esperar si se confirma por llamada; vacío, esta alerta no se confirma así.
--   wait: quien mira puede decidir esperarla; decides, quién puede si no. next: a quién le suena si no se cumple.
--   Resuelta o cerrada, nadie va en camino: no hay who.
--   passed: por qué la tiene la administración si la pasó el sistema. Cubierta: qué falta. Si no, lo que dejó escrito quien la pasó, que es
--   de esa hora; si nació ahí, viene de la anterior.
create function private.alert_card_who(a public.alerts)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('unattended', private.alert_unattended(a), 'step', a.step, 'next', private.alert_next(a.id),
      'admin_only', case when private.case_admin_only(a) then private.case_admin_only_text(a) end,
      'close_warning', private.alert_close_warning(a),
      'call_max', (select r.call_max_min from public.alert_rules r
                    where r.kind = private.alert_kind(a) and a.guard_id is not null and a.severity in ('red', 'orange') and a.resolved_at is null and a.case_state <> 'closed'))
    || case when a.case_state = 'escalated' and a.escalated_auto then jsonb_build_object('passed', case
        when a.attend_state = 'cumplido' then case when a.source in ('relief', 'late_start') then 'Puesto cubierto' else 'Lo urgente ya terminó' end || ': falta decidir si fue falta.'
        else coalesce((select nullif(e.note, '') from public.alert_case_events e where e.alert_id = a.id and e.kind = 'auto_escalated' order by e.created_at desc limit 1),
        case when a.step_from is not null then 'Viene de otra alerta del mismo problema, que ya tenía la administración.'
             else 'Pasó sola a administración: nadie la atendió a tiempo.' end) end) else '{}'::jsonb end
    || case when a.attend_by is null or a.attend_state is null or a.attend_state = 'cumplido' or not private.relief_case_open(a) then '{}'::jsonb else jsonb_build_object(
      'who', jsonb_build_object('id', a.attend_by, 'name', a.attend_name, 'how', a.attend_how, 'until', a.attend_eta, 'note', a.attend_note,
                                'moved', a.attend_moved, 'valid', a.attend_state <> 'tarde' and not private.alert_overdue(a),
                                'asked', t.asked_eta, 'asked_note', t.asked_note, 'mine', a.attend_by = (select auth.uid())),
      'wait', private.commit_can_wait(a.site_id, a.step, a.attend_by),
      'decides', private.commit_decides_text(a.id, (select auth.uid()))) end
    from (select 1) x left join public.shift_cover_eta t on t.event_id = a.cover_event and a.attend_how = 'cubre' and t.broken_at is not null
$$;
revoke all on function private.case_admin_only_text(public.alerts), private.alert_close_warning(public.alerts), private.alert_card_who(public.alerts)
  from public, anon, authenticated;
grant execute on function private.alert_card_who(public.alerts) to authenticated;

-- Lo que la pantalla necesita saber del hecho. Que no quede nadie en el sitio cambia a quién le suena y cuándo, no lo que se hace: la
-- app recibe "puesto_sin_guarda" en los dos, el único nombre que conoce la ya instalada.
create or replace function private.alert_kind_card(a public.alerts)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('kind', case a.kind when 'sitio_sin_guarda' then 'puesto_sin_guarda' else a.kind end,
    'needs_cover', a.site_id is not null and (a.source = 'late_start' or a.source = 'relief' and k.needs_guard),
    'phone_grant', k.phone_grant)
    from private.alert_kinds k where k.kind = a.kind
$$;

CREATE OR REPLACE FUNCTION public.alert_card(a alerts)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_motor boolean := private.new_alert_engine(a.company_id);
  v_closed boolean := a.case_state = 'closed';
  v_group text;
  v_post text;
  v_rings boolean;
begin
  if not v_closed then
    v_group := private.alert_group(a);
    if v_group is not null and a.post_id is not null and a.source in ('relief', 'late_start') then
      select private.alert_post_name(x.id) into v_post from public.alerts x where x.id = a.id;
    end if;
    -- Solo importa cuando ya subió: al supervisor y a monitoreo les sigue sonando, así que la siguen viendo roja. Un pánico
    -- sin atender nunca se les pone gris (su alarma la lleva panic_events).
    if v_motor and a.case_state = 'escalated' then
      v_rings := case when a.source = 'panic' then v_group = 'actuar_ya'
                      else private.alert_unattended(a) end;
    end if;
  end if;
  return jsonb_build_object(
    'group', case when v_motor then v_group end,
    'color', case when v_motor then private.alert_group_color(v_group, v_closed)
                  else case private.alert_color(a) when 'red' then 'rojo' when 'orange' then 'naranja' when 'yellow' then 'amarillo' when 'gray' then 'gris' else 'verde' end end,
    'post', v_post,
    'rings', coalesce(v_rings, false))
    || private.alert_kind_card(a)
    || case when v_closed or a.source = 'panic' then '{}'::jsonb else private.alert_card_who(a) end;
end $function$;

CREATE OR REPLACE FUNCTION public.case_escalate(p_alert_id uuid, p_note text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_role text;
  v_note text := left(private.norm_text(p_note), 300);
  v_site text;
  u uuid;
begin
  select * into a from public.alerts where id = p_alert_id for no key update;
  if not found or not private.case_can_act(a) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_role := public.alert_view_role(a);
  if v_role = 'admin' then
    raise exception 'tú eres el administrador: ciérralo con un resultado' using errcode = '22023';
  end if;
  if a.case_state <> 'open' then return; end if;
  select full_name into v_name from public.profiles where id = v_uid;
  perform private.alert_climb(a.id, 'persona', p_by => v_uid);
  insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                        actor_role, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, 'escalated', v_uid, v_name, v_role, v_note);
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, v_role, 'escalated',
          left('Pasó al administrador' || coalesce(' · ' || v_note, ''), 600));
  begin
    select s.name into v_site from public.sites s where s.id = a.site_id;
    for u in select p.id from public.profiles p
              where p.company_id = a.company_id and p.active and p.role = 'company_admin' loop
      perform private.push_enqueue(u, a.company_id, 'alert',
        'Caso pasado a ti: ' || a.title,
        coalesce(v_site || ' · ', '') || coalesce(v_name || ': ', '') || coalesce(v_note, 'sin nota'),
        'case_escalated:' || a.id::text || ':' || u::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '12 hours');
    end loop;
  exception when others then
    raise warning 'case_escalate push: %', sqlerrm;
  end;
end $function$;

-- El color de verdad de una alerta: antes se pintaba de amarillo mientras alguien la llevaba, y así quedaron guardadas las que se cerraron.
create function private.alert_true_color(a public.alerts)
returns text language sql stable security definer set search_path = '' as $$
  select case when a.severity = 'yellow' and (a.attend_orig_sev is not null or a.cover_event is not null or a.cover_state is not null)
              then coalesce(a.attend_orig_sev, (select r.level from public.alert_rules r where r.kind = private.alert_kind(a)), a.severity)
              else a.severity end
$$;
revoke all on function private.alert_true_color(public.alerts) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.case_reopen(p_alert_id uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_reason text := left(private.norm_text(p_reason), 300);
  v_site text;
  n public.alerts%rowtype;
begin
  -- El sitio antes que la alerta, como todo lo que mira quién va.
  perform private.cover_lock((select x.site_id from public.alerts x where x.id = p_alert_id and private.is_admin_of(x.company_id)));
  select * into a from public.alerts where id = p_alert_id for no key update;
  if not found or not private.is_admin_of(a.company_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.case_state <> 'closed' then
    raise exception 'el caso no está cerrado' using errcode = '22023';
  end if;
  if v_reason is null or length(v_reason) < 3 then
    raise exception 'escribe por qué lo reabres' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  update public.alerts
     set case_state = 'open', reopen_count = reopen_count + 1,
         case_outcome = null, fault_type = null, case_note = null,
         closed_at = null, closed_by = null, closed_name = null, closed_role = null,
         changed_at = null, changed_name = null, change_reason = null,
         resolved_at = null, resolved_by = null, resolved_name = null, resolved_note = null,
         reviewed_at = null, reviewed_by = null, review_outcome = null, review_note = null,
         -- El compromiso de antes se borra y el color es el suyo. Quién va a cubrir se mira abajo, en el envío.
         attend_state = null, attend_how = null, attend_by = null, attend_name = null, attend_eta = null, attend_note = null,
         cover_state = null, cover_event = null, cover_shift = null, cover_by = null, cover_name = null, cover_eta = null, cover_since = null,
         severity = private.alert_true_color(a), attend_orig_sev = null
   where id = a.id returning * into n;
  n := private.alert_who_goes(n, a, true);
  update public.alerts
     set attend_state = n.attend_state, attend_how = n.attend_how, attend_by = n.attend_by, attend_name = n.attend_name, attend_eta = n.attend_eta,
         attend_since = n.attend_since, attend_moved = n.attend_moved, cover_state = n.cover_state, cover_event = n.cover_event, cover_shift = n.cover_shift,
         cover_by = n.cover_by, cover_name = n.cover_name, cover_eta = n.cover_eta, cover_since = n.cover_since
   where id = n.id;
  perform private.alert_climb(a.id, 'reabre', p_by => v_uid);
  if n.attend_state = 'cumplido' then
    perform private.fault_to_decide(n.id, coalesce(n.attend_name, 'Un guarda') || ' ' || n.attend_note || '. Falta decidir si fue falta.', n.attend_name);
  end if;
  -- Si su guarda salió y volvió sin recibir otra vez, lo ve el mismo reloj que mira el puesto cada minuto. Se le pregunta ya, para que no suene
  -- en falso ese minuto.
  if private.case_post_empty(n) then perform private.post_empty_check(n.post_id); end if;
  if a.source = 'verification' then
    update public.shift_verifications set reviewed_by = null, reviewed_at = null, review_outcome = null
     where id = a.source_id;
  end if;
  insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                        actor_role, prev_outcome, prev_fault_type, affected_user, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, 'reopened', v_uid, v_name, 'admin',
          a.case_outcome, a.fault_type, a.closed_by, v_reason);
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, 'admin', 'reopened',
          left('Caso reabierto por Administración · ' || v_reason, 600));
  if a.closed_by is not null and a.closed_by <> v_uid then
    begin
      select s.name into v_site from public.sites s where s.id = a.site_id;
      perform private.push_enqueue(a.closed_by, a.company_id, 'alert',
        'El administrador reabrió un caso que cerraste',
        coalesce(v_site || ' · ', '') || a.title || ' · ' || v_reason,
        'case_reopened:' || a.id::text || ':' || extract(epoch from now())::bigint::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '12 hours');
    exception when others then
      raise warning 'case_reopen push: %', sqlerrm;
    end;
  end if;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (a.company_id, v_uid, 'alert_reopened', a.guard_id, a.source || ' · ' || a.id::text);
end $function$;

CREATE OR REPLACE FUNCTION private.case_admin_only(a alerts)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select (a.case_state = 'escalated' and not coalesce(a.escalated_auto, false)) or a.cover_failed or private.alert_cut_by_hand(a.id) or private.entry_alert(a)
$function$;

-- ---------------------------------------------------------------- 10. Quien va a cubrir
-- A quién tiene que llamar una persona: su supervisor, la administración o a nadie. El guarda ve en su teléfono los supervisores de
-- sus sitios (public.guard_context): si ninguno tiene teléfono anotado, no tiene a cuál llamar.
create function private.cover_off_who(p_user uuid)
returns text language sql stable security definer set search_path = '' as $$
  select case
    when p.role::text = 'guard' and exists (
      select 1 from public.guard_sites g
        join public.sites s on s.id = g.site_id and s.active
        join public.supervisor_sites ss on ss.site_id = g.site_id
        join public.profiles sp on sp.id = ss.supervisor_id and sp.active and sp.role::text = 'supervisor' and sp.phone is not null
       where g.guard_id = p.id and g.active) then 'su supervisor'
    when p.role::text in ('guard', 'supervisor') then 'la administración' end
    from public.profiles p where p.id = p_user
$$;

-- Qué se le dice a quien ya no va o ya no cubre. Sale de lo que quedó escrito del envío, así que el aviso y la tarjeta dicen lo mismo.
-- Vacío si sigue yendo, o si fue esa misma persona la que avisó.
create function private.cover_off_text(p_event uuid)
returns table (title text, body text, call text, off_at timestamptz)
language sql stable security definer rows 1 set search_path = '' as $$
  select case when k.arrived then '✋ Usted ya no cubre ' else '✋ Ya no vaya a ' end || k.place,
         case k.why
           when 'otro' then 'Ya no vaya a ' || k.place || ': va otra persona.' || case when w.who is null then coalesce(' Lo cambió ' || k.by_name || '.', '') else '' end
           -- Quien cubría ya estaba ahí cuando mandaron a otro (su llegada entró tarde): no recibió ni inició turno.
           when 'cubria' then 'Ya no vaya a ' || k.place || ': ya llegó ' || coalesce(k.by_name, 'otra persona') || '. Usted queda libre.'
           when 'llego' then case when k.arrived then coalesce(k.by_name, 'Otro guarda') || case when k.took then ' recibió ' else ' inició turno en ' end || k.place
                                  else 'Ya no vaya a ' || k.place || ': ' || coalesce(k.by_name, 'otro guarda') || case when k.took then ' recibió el puesto' else ' inició turno' end end
                             || ' a las ' || private.hora(k.company_id, coalesce(k.took_at, k.off_at)) || '. Usted queda libre.'
           when 'sitio' then case when k.arrived then 'Usted ya no cubre ' else 'Ya no vaya a ' end || k.place || ': usted ya no tiene asignado el sitio ' || k.site || '.'
           when 'apagado' then case when k.arrived then 'Usted ya no cubre ' else 'Ya no vaya a ' end || k.place || ': el sitio ' || k.site || ' fue desactivado.'
           else 'Ya no vaya a ' || k.place || ': el turno que iba a cubrir terminó o fue cancelado.' end
         || coalesce(' Llame a ' || w.who || ' para nuevas instrucciones.', ''),
         w.who, k.off_at
    from (
      select e.covered_by, e.company_id, st.name as site, coalesce(sp.name, st.name) as place,
             exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id) as arrived,
             coalesce(f.happened_at, n.happened_at, least(now(), sh.ends_at)) as off_at,
             coalesce(f.actor_name, n.actor_name) as by_name,
             -- La hora que se dice es la del toque de quien recibió, aunque su teléfono la haya enviado después.
             h.id is not null as took, coalesce(h.happened_at, h.created_at, v.happened_at, v.created_at) as took_at,
             case when f.id is not null and f.end_cause = 'sin_sitio' then 'sitio'
                  when f.id is not null and f.end_cause = 'sitio_apagado' then 'apagado'
                  when f.id is not null and f.actor_id is not distinct from e.covered_by then null
                  when f.id is not null and h.id is null and exists (select 1 from public.shift_events a where a.event = 'covered'
                                                                        and a.shift_id = e.shift_id and a.covered_by = f.actor_id) then 'cubria'
                  when f.id is not null then 'llego'
                  -- Ya había llegado y nadie terminó su cobertura: sigue cubriendo.
                  when exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id) then null
                  when n.id is not null then 'otro'
                  when sh.cancelled or sh.ends_at <= now() then 'turno' end as why
        from public.shift_events e
        join public.shifts sh on sh.id = e.shift_id
        join public.sites st on st.id = e.site_id
        left join public.site_posts sp on sp.id = private.shift_post(e.shift_id)
        left join lateral (select x.* from public.shift_events x where x.event = 'cover_ended' and x.ref_id = e.id limit 1) f on true
        left join lateral (select x.* from public.post_handovers x where x.post_id = private.shift_post(e.shift_id) and x.actor_id = f.actor_id
                              and x.kind = 'reception' and x.created_at <= f.happened_at order by x.created_at desc limit 1) h on true
        left join lateral (select x.* from public.shift_verifications x where x.site_id = e.site_id and x.guard_id = f.actor_id
                              and x.created_at <= f.happened_at order by x.created_at desc limit 1) v on h.id is null
        left join lateral (select x.* from public.shift_events x where x.event = 'covered' and x.shift_id = e.shift_id and x.happened_at > e.happened_at
                            order by x.happened_at limit 1) n on true
       where e.id = p_event and e.event = 'covered') k
    cross join lateral (select private.cover_off_who(k.covered_by) as who) w
   where k.why is not null
$$;

-- El aviso a quien ya no va o ya no cubre.
create function private.cover_off_notify(p_event uuid)
returns void language sql security definer set search_path = '' as $$
  select private.push_enqueue(e.covered_by, e.company_id, 'alert', left(t.title, 120), t.body, 'cover_off:' || e.id::text,
                              jsonb_build_object('site_id', e.site_id, 'shift_id', e.shift_id), interval '12 hours')
    from public.shift_events e cross join lateral private.cover_off_text(e.id) t where e.id = p_event
$$;

-- La tarjeta "Ya no vaya": hasta que la cierre, lo manden a otro puesto, reciba uno o pasen 12 horas.
create function public.my_cover_off()
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('event_id', e.id, 'title', t.title, 'body', t.body, 'call', t.call, 'at', t.off_at)
    from (select x.* from public.shift_events x
           where x.event = 'covered' and x.covered_by = (select auth.uid()) and x.happened_at > now() - interval '36 hours'
           order by x.happened_at desc, x.id limit 1) e
    cross join lateral private.cover_off_text(e.id) t
   where t.off_at > now() - interval '12 hours'
     and not exists (select 1 from public.shift_cover_eta c where c.event_id = e.id and c.off_closed_at is not null)
     and not exists (select 1 from public.post_handovers h where h.actor_id = e.covered_by and h.kind = 'reception' and h.created_at >= t.off_at)
$$;

create function public.my_cover_off_close(p_event uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.shift_events e where e.id = p_event and e.event = 'covered' and e.covered_by = (select auth.uid())) then
    raise exception 'Ese aviso no es suyo.' using errcode = '42501';
  end if;
  perform private.cover_lock((select e.site_id from public.shift_events e where e.id = p_event));
  insert into public.shift_cover_eta as c (event_id, off_closed_at) values (p_event, now())
  on conflict (event_id) do update set off_closed_at = coalesce(c.off_closed_at, excluded.off_closed_at);
end $$;

-- ¿La hora de este envío ya se corrió una vez? Se anota en el envío y en la alerta del puesto, abierta o cerrada por una persona.
create function private.cover_moved(p_event uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.shift_cover_eta t where t.event_id = p_event and t.moved_at is not null)
      or exists (select 1 from public.shift_events e join public.shifts s on s.id = e.shift_id
                  cross join lateral (select private.shift_post(e.shift_id) as post) q
                  join public.alerts a on a.id in (select private.cover_alerts(e.site_id, q.post, s.guard_id)
                                                   union all select (private.post_closed_case(q.post)).id)
                 where e.id = p_event and a.attend_moved)
      or exists (select 1 from public.alerts a where a.cover_event = p_event and a.case_state <> 'closed' and a.attend_moved)
$$;

-- Anota en la alerta y en la bitácora quién va, y le pregunta a private.alert_commit si esa hora se acepta callada o suena.
-- [p_prev]: el envío al que reemplaza; el mismo, si solo cambia su hora. Contesta lo de alert_commit; vacío si no se pudo anotar.
create function private.cover_link(p_ev uuid, p_shift uuid, p_eta timestamptz, p_note text, p_prev uuid default null)
returns text language plpgsql security definer set search_path = '' as $$
declare
  ev public.shift_events%rowtype;
  sh public.shifts%rowtype;
  v_uid uuid := (select auth.uid());
  v_actor text;
  v_role text;
  v_same boolean := p_prev is not distinct from p_ev;
  v_ans text;
  v_hm text;
  v_text text;
  v_post uuid;
  v_ids uuid[];
  r record;
begin
  select * into ev from public.shift_events where id = p_ev;
  select * into sh from public.shifts where id = p_shift;
  if ev.id is null or sh.id is null then return null; end if;
  v_role := private.acting_role(sh.site_id);
  v_post := private.shift_post(p_shift);
  v_ans := private.alert_commit('cubre', p_event => p_ev, p_until => p_eta, p_note => p_note, p_by => v_uid, p_prev => p_prev);
  select full_name into v_actor from public.profiles where id = v_uid;
  v_hm := private.hora(sh.company_id, coalesce(p_eta, (select m.till from private.cover_promise(p_ev) m)));
  v_text := case when v_same and v_ans = 'callada' then 'Cambió la hora: ' || coalesce(ev.covered_by_name, 'quien cubre') || ' llega a las ' || v_hm || '.'
                 when v_same then coalesce(ev.covered_by_name, 'Quien cubre') || ' pide llegar a las ' || v_hm || '.'
                 else coalesce(ev.covered_by_name, 'Alguien') || ' va en camino a cubrir el puesto · llega a las ' || v_hm || '.' end;
  v_ids := array(select private.cover_alerts(sh.site_id, v_post, sh.guard_id));
  -- Cerrada por una persona con el puesto vacío: también queda escrito ahí.
  if cardinality(v_ids) = 0 and v_post is not null then v_ids := array_remove(array[(private.post_closed_case(v_post)).id], null); end if;
  for r in
    update public.alerts a
       set response_kind = 'on_way', response_by = v_uid, response_name = v_actor, response_note = null, response_at = now()
     where a.id = any(v_ids)
    returning a.id, a.company_id, a.site_id, a.post_id, a.title
  loop
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, v_uid, v_actor, v_role, 'on_way', left(v_text || coalesce(' Motivo: ' || p_note, ''), 600));
    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), r.company_id, r.site_id, r.post_id, v_uid, v_actor, private.alert_role_label(v_role), 'respuesta',
            left(r.title || ' · ' || v_text, 2000), now());
  end loop;
  return v_ans;
exception when others then
  -- Mandar a alguien no se deshace porque no se pudo anotar en la alerta: queda sonando. Cambiar la hora es solo esto: ahí sí se dice.
  if v_same or sqlstate in ('22023', '40001', '40P01', '55P03') then raise; end if;
  perform private.server_error('cover_link', sqlerrm);
  return null;
end $$;

-- "Me atraso": quien va a cubrir pide otra hora. [p_id] es el del teléfono: repetirlo no hace nada.
create function public.cover_delay(p_id uuid, p_shift uuid, p_eta timestamptz, p_note text, p_happened_at timestamptz default null, p_clock jsonb default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  e public.shift_events%rowtype;
  t record;
  v_note text := left(btrim(coalesce(p_note, '')), 200);
  v_mins int;
  v_tap timestamptz;
  v_till timestamptz;
  v_ans text;
  v_who text := private.cover_off_who(v_uid);
  v_next text;
begin
  v_tap := case when p_happened_at is null then clock_timestamp() else (select x.at from private.entry_at(p_happened_at, p_clock) x) end;
  -- El mismo envío del que habla el aviso, con la misma regla de "No puedo llegar".
  e := private.cover_at_tap(v_uid, p_shift, v_tap);
  if e.id is null then
    raise exception 'Usted no va en camino a cubrir este turno.' using errcode = '42501';
  end if;
  if length(v_note) < 3 then
    raise exception 'Diga por qué se atrasa (mínimo 3 letras).' using errcode = '22023';
  end if;
  perform private.cover_lock(e.site_id);
  if exists (select 1 from public.shift_cover_eta c where c.event_id = e.id and p_id = any(c.delay_ids)) then
    return jsonb_build_object('ok', true, 'already', true);
  end if;
  if exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id) then
    return jsonb_build_object('ok', true, 'answer', 'llego', 'message', 'Usted ya marcó su llegada: no hace falta avisar.');
  end if;
  if not private.cover_open(e.id) then
    select * into t from private.cover_off_text(e.id);
    return jsonb_build_object('ok', true, 'answer', 'ya_no_va', 'message', coalesce(t.body, 'Usted ya había avisado que no puede llegar.'));
  end if;
  select c.cover_arrival_minutes into v_mins from public.companies c where c.id = e.company_id;
  select m.till into v_till from private.cover_promise(e.id) m;
  if p_eta is null or p_eta <= v_till then
    raise exception 'Elija una hora después de las %, que es la que ya tiene.', private.hora(e.company_id, v_till) using errcode = '22023';
  end if;
  if p_eta > v_tap + make_interval(mins => v_mins + 1) then
    raise exception 'La hora de llegada debe ser dentro de los próximos % minutos.', v_mins using errcode = '22023';
  end if;
  v_ans := private.cover_link(e.id, e.shift_id, p_eta, v_note, e.id);
  update public.shift_cover_eta set delay_ids = delay_ids || p_id where event_id = e.id;
  v_next := private.cover_decides(e.id);
  return jsonb_build_object('ok', true, 'answer', v_ans, 'until', case when v_ans = 'callada' then p_eta else v_till end,
    'message', case v_ans
      when 'callada' then 'Listo: ahora lo esperan a las ' || private.hora(e.company_id, p_eta) || '.'
      when 'suena' then 'La hora ya se había cambiado una vez. Se avisó a ' || v_next || ', que decide si lo esperan o va otra persona.' || coalesce(' Llame a ' || v_who || '.', '')
      else 'Su aviso llegó cuando la alerta ya había sonado. Le van a decir si lo esperan o si va otra persona.' || coalesce(' Llame a ' || v_who || '.', '') end);
end $$;

-- De cuál de sus envíos a este turno habla un aviso del teléfono: el que estaba vigente cuando lo tocó. Un aviso guardado sin señal
-- puede entrar después de que lo cambiaron y lo volvieron a mandar, y no debe tocar ese envío nuevo. Si ninguno es anterior, el primero.
create function private.cover_at_tap(p_user uuid, p_shift uuid, p_tap timestamptz)
returns public.shift_events language sql stable security definer set search_path = '' as $$
  select x from public.shift_events x
   where x.event = 'covered' and x.shift_id = p_shift and x.covered_by = p_user
   order by (x.happened_at <= p_tap) desc, case when x.happened_at <= p_tap then x.happened_at end desc, x.happened_at asc
   limit 1
$$;

-- Quién decide ahora sobre este envío: el paso en que está la alerta de su puesto; sin alerta, el supervisor.
create function private.cover_decides(p_event uuid)
returns text language sql stable security definer set search_path = '' as $$
  select case coalesce((select max(a.step) from public.shift_events e join public.shifts s on s.id = e.shift_id
                          join public.alerts a on a.id in (select private.cover_alerts(e.site_id, private.shift_post(e.shift_id), s.guard_id))
                         where e.id = p_event), 1)
           when 3 then 'la administración' when 2 then 'monitoreo' else 'el supervisor' end
$$;

-- A quién le sonaría si pide otra hora con la vez ya usada: el paso que sigue.
create function private.cover_next(p_event uuid)
returns text language sql stable security definer set search_path = '' as $$
  select coalesce((select private.alert_next(a.id) from public.shift_events e join public.shifts s on s.id = e.shift_id
                     join public.alerts a on a.id in (select private.cover_alerts(e.site_id, private.shift_post(e.shift_id), s.guard_id))
                    where e.id = p_event order by a.step desc nulls last, a.id limit 1),
                  (select private.alert_next((private.post_closed_case(private.shift_post(e.shift_id))).id) from public.shift_events e where e.id = p_event),
                  'el supervisor')
$$;

-- Si que alguien cubra ese puesto, en el turno de ese guarda, resuelve esta alerta. La única que lo dice.
create function private.cover_ends(a public.alerts, p_post uuid, p_guard uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select (a.source in ('relief', 'late_start') or a.kind = 'quien_cubria_no_llego')
     and (private.case_needs_guard(a)
            and (a.post_id = p_post
                 or a.post_id is null and (select count(*) from public.site_posts sp where sp.site_id = a.site_id and sp.active) <= 1)
          or a.source = 'late_start' and a.guard_id = p_guard and (a.post_id is null or a.post_id is not distinct from p_post))
$$;

CREATE OR REPLACE FUNCTION private.cover_alerts(p_site uuid, p_post uuid, p_guard uuid)
 RETURNS SETOF uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER ROWS 2
 SET search_path TO ''
AS $function$
  select a.id from public.alerts a
   where a.site_id = p_site and a.resolved_at is null and a.case_state <> 'closed'
     and a.attend_state is distinct from 'cumplido' and private.cover_ends(a, p_post, p_guard)
$function$;

CREATE OR REPLACE FUNCTION private.shift_cover_do(p_shift uuid, p_covered_by uuid, p_from timestamp with time zone, p_note text, p_self_ok boolean, p_eta timestamp with time zone DEFAULT NULL::timestamp with time zone, p_replace boolean DEFAULT false)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  sh public.shifts%rowtype;
  v_site public.sites%rowtype;
  v_actor text;
  v_role text;
  v_who uuid := coalesce(p_covered_by, v_uid);
  v_who_name text;
  v_kind text;
  v_from timestamptz;
  v_note text := left(btrim(coalesce(p_note, '')), 300);
  v_gname text;
  v_text text;
  v_ev uuid;
  v_mins int;
  v_prev uuid;
  v_no text;
  v_sender text;
  v_at timestamptz;
  o record;
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  v_sender := private.cover_sender(v_site.id);
  if sh.id is null or v_site.id is null or v_sender is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_role := private.acting_role(v_site.id);
  -- Todo lo que cambia quién va a un puesto de este sitio pasa de uno en uno (mandar, cambiar, "No puedo llegar", la
  -- tarjeta de relevo): si dos tocan casi a la vez, el segundo espera a que el primero termine y decide con lo que ve.
  -- La hora de la cobertura se toma DESPUÉS de esperar: now() es la hora en que empezó la petición y, si mientras esperaba
  -- entró un "No puedo llegar" o un cambio, la cobertura quedaría anotada antes que ellos y nacería anulada.
  perform private.cover_lock(v_site.id);
  v_at := clock_timestamp();
  -- Con el candado en la mano se vuelve a mirar el sitio: si lo apagaron mientras esta petición esperaba, ya no se manda a
  -- nadie (antes solo se miraba al entrar, y la persona quedaba en camino a un sitio apagado). Vale para todas las puertas.
  if not exists (select 1 from public.sites s where s.id = v_site.id and s.active) then
    raise exception 'Ese sitio está apagado: ya no se manda a nadie a cubrirlo. Si necesita guarda ahí, encienda el sitio primero.' using errcode = '22023';
  end if;
  if v_sender = 'monitor' and (p_covered_by is null or p_covered_by = v_uid) then
    raise exception 'Monitoreo no cubre en persona: elija a un guarda.' using errcode = '22023';
  end if;
  if length(v_note) < 3 then
    raise exception 'Escriba el motivo (mínimo 3 letras).' using errcode = '22023';
  end if;
  -- ¿Se puede cubrir este turno? Lo dice su dueña, igual para una cobertura nueva que para quien cambia su hora.
  v_no := private.shift_cover_refusal(p_shift);
  if v_no is not null then
    raise exception '%', v_no using errcode = '22023';
  end if;
  v_from := coalesce(p_from, v_at);
  if v_from < sh.starts_at or v_from > sh.ends_at then
    raise exception 'La hora desde la que cubre debe estar dentro del turno.' using errcode = '22023';
  end if;
  if v_from > now() + interval '15 minutes' then
    raise exception 'La hora desde la que cubre no puede ser del futuro.' using errcode = '22023';
  end if;

  select full_name into v_actor from public.profiles where id = v_uid;
  if p_covered_by is null and not exists (select 1 from public.profiles x where x.id = v_uid and x.company_id is not null) then
    raise exception 'El súper administrador no cubre turnos en persona: elija a un guarda.' using errcode = '22023';
  end if;
  select full_name into v_who_name from public.profiles where id = v_who and active;
  if v_who_name is null then
    raise exception 'Esa persona no está activa.' using errcode = '22023';
  end if;
  select full_name into v_gname from public.profiles where id = sh.guard_id;
  -- ¿Es la misma persona que ya va por este turno? Entonces solo cambia su hora: vale también en un turno de cobertura, que va a su nombre.
  select e.id into v_prev from public.shift_events e
   where e.event = 'covered' and e.shift_id = p_shift and e.needs_arrival and e.covered_by = v_who
     and not exists (select 1 from public.shift_events e2 where e2.event in ('covered', 'cover_ended') and e2.shift_id = p_shift and e2.happened_at > e.happened_at)
     and not exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id)
   order by e.happened_at desc limit 1;
  if p_covered_by is null or p_covered_by = v_uid then
    v_kind := case when v_role = 'supervisor' then 'supervisor' else 'admin' end;
  else
    if p_covered_by = sh.guard_id and not p_self_ok and v_prev is null then
      raise exception 'Ese es el guarda del turno. Elija a quien lo cubre.' using errcode = '22023';
    end if;
    if not exists (select 1 from public.profiles p
                    where p.id = p_covered_by and p.active and p.role::text = 'guard' and p.company_id = v_site.company_id) then
      raise exception 'Solo un guarda de la empresa puede cubrir.' using errcode = '22023';
    end if;
    v_kind := 'guard';
  end if;

  select cover_arrival_minutes into v_mins from public.companies where id = v_site.company_id;
  if p_eta is not null and (p_eta < now() - interval '1 minute' or p_eta > now() + make_interval(mins => v_mins)) then
    raise exception 'La hora estimada de llegada debe ser dentro de los próximos % minutos.', v_mins using errcode = '22023';
  end if;
  if v_prev is not null then
    if private.cover_link(v_prev, p_shift, p_eta, v_note, v_prev) = 'callada' and v_who is distinct from v_uid then
      perform private.push_enqueue(v_who, v_site.company_id, 'alert', left('🚗 Lo esperan en ' || v_site.name, 120),
        'Lo esperan hasta las ' || private.hora(v_site.company_id, (select m.till from private.cover_promise(v_prev) m)) || '.',
        'cover_wait:' || v_prev::text || ':' || (select extract(epoch from m.till)::bigint from private.cover_promise(v_prev) m)::text,
        jsonb_build_object('site_id', v_site.id, 'shift_id', p_shift), interval '12 hours');
    end if;
    return;
  end if;

  -- ¿Ya va alguien en camino a ese puesto? Sin [p_replace] no se le pasa por encima; el código CV001 le dice a la
  -- pantalla que pregunte "¿Quiere reemplazarlo?" (hint = 'replace') o que solo informe quién va (hint = 'no').
  if exists (select 1 from private.post_on_way(v_site.id, private.shift_post(p_shift)) w where w.user_id = v_who) then
    raise exception '% ya va en camino a ese puesto.', coalesce(v_who_name, 'Esa persona') using errcode = '22023';
  end if;
  -- A quién le quita el lugar: a quien ya va por este mismo turno (un turno, una cobertura) o, con el cupo del puesto
  -- lleno, a quien diga la dueña. Mientras quede cupo (R6) y este turno esté libre, a nadie: van los dos.
  select * into o from private.cover_to_replace(v_site.id, private.shift_post(p_shift), p_shift);
  if o.event_id is not null then
    if not o.late and not private.cover_can_replace(v_site.id, o.sent_by, o.sent_role) then
      raise exception '% ya va en camino a cubrir este puesto%. Solo el supervisor del sitio o la administración pueden cambiarlo.',
        coalesce(o.name, 'Alguien'), coalesce(' (lo mandó ' || o.sent_name || ')', '')
        using errcode = 'CV001', hint = 'no';
    end if;
    if not o.late and not coalesce(p_replace, false) then
      raise exception '% ya va en camino a cubrir este puesto.', coalesce(o.name, 'Alguien')
        using errcode = 'CV001', hint = 'replace';
    end if;
    -- Reemplazo confirmado (o quien iba ya no llegó a su hora). Se hace SIEMPRE en el turno que cubría quien iba: ahí la
    -- cobertura nueva deja sin efecto a la anterior y quien llegó sin señal ANTES del cambio conserva el puesto
    -- (private.cover_was_first, R18).
    if o.shift_id <> p_shift then
      perform private.shift_cover_do(o.shift_id, p_covered_by, null, p_note, true, p_eta, true);
      return;
    end if;
    -- Un turno de cobertura creado al vuelo va a nombre de quien cubre: pasa a quien va ahora.
    begin
      update public.shifts set guard_id = v_who
       where id = p_shift and coalesce(notes, '') like 'Cobertura:%' and guard_id is distinct from v_who;
    exception when exclusion_violation then
      raise exception 'Esa persona ya tiene un turno a esa hora. Elija otra persona o termine su turno actual.' using errcode = '22023';
    end;
    v_text := coalesce(o.name, 'Quien iba') || ' ya no va a cubrir ' || v_site.name || ': ' || coalesce(v_actor, 'la administración')
              || ' mandó a ' || v_who_name || '. Motivo: ' || v_note;
    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), v_site.company_id, v_site.id, private.shift_post(p_shift), v_uid, v_actor,
            private.alert_role_label(v_role), 'relevo', left(v_text, 2000), now());
    insert into public.audit_log (company_id, actor, action, target_user, detail)
    values (v_site.company_id, v_uid, 'shift_cover_stood_down', o.user_id, v_site.name || ' · ' || v_text);
    -- Si había dicho "Voy a cubrir yo" en la tarjeta de relevo, ese tramo ya no es suyo.
    update public.shift_coverages set ended_at = greatest(now(), started_at)
     where site_id = v_site.id and covering_id = o.user_id and kind = 'supervisor' and ended_at is null
       and post_id is not distinct from private.shift_post(p_shift);
  end if;

  v_ev := private.shift_apply(p_shift, 'covered', 'manual', v_at, v_uid, v_note, null, null, null, null, v_actor, v_role,
                              null, null, v_who, v_who_name, v_from, v_kind);
  select cover_arrival_minutes into v_mins from public.companies where id = v_site.company_id;
  perform private.cover_link(v_ev, p_shift, p_eta, v_note, o.event_id);
  if o.event_id is not null then perform private.cover_off_notify(o.event_id); end if;

  v_text := 'Cubierto por ' || coalesce(v_who_name, 'otra persona') || ' desde las '
            || private.hora(v_site.company_id, v_from);
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_site.company_id, v_uid, 'shift_covered', sh.guard_id,
          v_site.name || ' · turno de ' || coalesce(v_gname, '?') || ' · ' || v_text || ' · en camino · ' || v_note);

  -- A quien mandan se le dice a dónde y hasta qué hora lo esperan. Los demás lo ven en la alerta.
  if v_who is distinct from v_uid then
    perform private.push_enqueue(v_who, v_site.company_id, 'alert', left('🚗 Usted va a cubrir ' || v_site.name, 120),
      coalesce(v_actor, 'La administración') || ' lo mandó a cubrir ' || coalesce((select sp.name from public.site_posts sp where sp.id = private.shift_post(p_shift)), v_site.name)
        || '. Lo esperan a las ' || private.hora(v_site.company_id, (select m.till from private.cover_promise(v_ev) m)) || '. Su llegada se marca sola al entrar al sitio.',
      'cover_mark:' || v_ev::text || ':' || v_who::text, jsonb_build_object('site_id', v_site.id, 'shift_id', p_shift), interval '12 hours');
  end if;

  -- Cuando manda monitoreo o la administración, el supervisor del sitio se entera con una notificación normal, sin
  -- alarma: quién lo mandó, a quién, a qué puesto y a qué hora llega (Isaac, 23 dic 2026). Antes solo lo veía si abría
  -- la alerta. Los supervisores del sitio salen de private.step_people.
  if v_role is distinct from 'supervisor' then
    perform private.push_enqueue(u.id, v_site.company_id, 'alert',
      '🚗 ' || coalesce(v_who_name, 'Alguien') || ' va a cubrir ' || v_site.name,
      coalesce(v_actor, 'La administración') || ' (' || private.alert_role_label(v_role) || ') '
        || case when v_who = v_uid then 'va a cubrir ' else 'mandó a ' || coalesce(v_who_name, 'alguien') || ' a cubrir ' end
        || coalesce((select sp.name from public.site_posts sp where sp.id = private.shift_post(p_shift)), v_site.name)
        || case when p_eta is not null then '. Llega a las ' || private.hora(v_site.company_id, p_eta) || '.'
                else '. Tiene ' || v_mins || ' min para llegar.' end,
      'cover_sent:' || v_ev::text || ':' || u.id::text,
      jsonb_build_object('site_id', v_site.id, 'shift_id', p_shift), interval '12 hours')
    from unnest(private.step_people(v_site.company_id, v_site.id, 1, v_who)) u(id) where u.id is distinct from v_uid;
  end if;
end $function$;

CREATE OR REPLACE FUNCTION public.cover_cant_arrive(p_shift uuid, p_reason text, p_note text DEFAULT NULL::text, p_happened_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_clock jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  e public.shift_events%rowtype;
  v_name text;
  v_role text;
  v_note text := left(nullif(btrim(coalesce(p_note, '')), ''), 200);
  v_why text;
  v_site public.sites%rowtype;
  v_text text;
  v_at timestamptz;
  -- La hora del toque, con la única regla para la hora que manda un teléfono (private.entry_at: su reloj puede estar mal).
  -- Sin hora, es ahora mismo.
  v_tap timestamptz := case when p_happened_at is null then clock_timestamp()
                            else (select t.at from private.entry_at(p_happened_at, p_clock) t) end;
begin
  e := private.cover_at_tap(v_uid, p_shift, v_tap);
  if e.id is null then
    raise exception 'Usted no va en camino a cubrir este turno.' using errcode = '42501';
  end if;
  v_role := private.acting_role(e.site_id);
  if exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id) then
    raise exception 'Usted ya marcó su llegada. Para dejar el puesto use "Me voy".' using errcode = '22023';
  end if;
  -- Ya no iba (lo dijo antes, o lo cambiaron por otra persona): no hay nada que avisar.
  if not private.cover_open(e.id) then
    return jsonb_build_object('ok', true, 'already', true);
  end if;
  v_why := case p_reason when 'averia' then 'Accidente o avería' when 'emergencia' then 'Emergencia' when 'otro' then v_note end;
  if v_why is null or length(v_why) < 3 then
    raise exception 'Diga por qué no puede llegar (mínimo 3 letras).' using errcode = '22023';
  end if;
  if p_reason <> 'otro' and v_note is not null then v_why := v_why || ' · ' || v_note; end if;
  select full_name into v_name from public.profiles where id = v_uid;
  select * into v_site from public.sites where id = e.site_id;
  v_at := greatest(v_tap, e.happened_at);
  v_text := coalesce(v_name, 'Quien iba a cubrir') || ' avisó a las ' || private.hora(e.company_id, v_at)
            || ' que no puede llegar a cubrir ' || v_site.name || ': ' || v_why;
  -- Mismo candado que cubrir: si en ese instante lo están reemplazando, uno de los dos espera y ve lo que hizo el otro.
  perform private.cover_lock(e.site_id);
  if not private.cover_stand_down(e.id, v_text, 'app', v_at, v_uid, v_name, v_role) then
    return jsonb_build_object('ok', true, 'already', true);
  end if;
  -- A quién le suena y si sube lo decide la dueña del compromiso; el motivo queda en el caso.
  perform private.alert_commit('no_puede', p_event => e.id, p_note => v_why, p_by => v_uid);
  -- Si otra persona ya llegó y el caso está "Cubierto, por decidir", no suena nada, pero el aviso queda escrito en el caso:
  -- la administración ve ahí cómo se resolvió.
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  select a.company_id, a.id, a.site_id, v_uid, v_name, v_role, 'timeline', left(v_text, 600)
    from public.alerts a
   where a.site_id = e.site_id and a.source in ('relief', 'late_start') and a.attend_state = 'cumplido'
     and a.resolved_at is null and a.case_state <> 'closed'
     and a.post_id is not distinct from private.shift_post(e.shift_id);
  -- Quien lo mandó se entera siempre, aunque esa alerta no le suene (monitoreo, administración) o ya esté cerrada.
  if e.actor_id is distinct from v_uid
     and not exists (select 1 from public.alerts a cross join lateral private.alert_alarm_plan(a.id) p
                      where a.id in (select private.cover_alerts(e.site_id, private.shift_post(e.shift_id), (select s.guard_id from public.shifts s where s.id = e.shift_id)))
                        and p.step <= a.step and e.actor_id = any(p.who) and private.alert_hold(a, e.actor_id) is null) then
    perform private.push_enqueue(e.actor_id, e.company_id, 'alert',
      '🔴 ' || coalesce(v_name, 'Quien iba') || ' no puede llegar a ' || v_site.name,
      v_why || '. Si al puesto le sigue faltando guarda, mande a otra persona.',
      'cover_cant:' || e.id::text, jsonb_build_object('site_id', e.site_id, 'shift_id', e.shift_id), interval '12 hours');
  end if;
  return jsonb_build_object('ok', true);
end $function$;

CREATE OR REPLACE FUNCTION private.cover_end_without_site(p_site uuid, p_user uuid, p_why text, p_site_off boolean)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_actor text;
  v_role text;
  v_site text;
  v_company uuid;
  x record;
  l record;
  v_text text;
  v_place text;
  v_left timestamptz;
  v_n int := 0;
begin
  select name, company_id into v_site, v_company from public.sites where id = p_site;
  select full_name into v_actor from public.profiles where id = v_uid;
  v_actor := coalesce(v_actor, 'Sistema');
  v_role := case when v_uid is null then 'system' else private.acting_role(p_site) end;
  for x in
    select e.id as event_id, e.shift_id, e.covered_by as user_id,
           coalesce(e.covered_by_name, pr.full_name, 'Quien iba') as name,
           case pr.role::text when 'supervisor' then 'supervisor' when 'guard' then 'guard' else 'admin' end as role,
           (select a.happened_at from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id limit 1) as arrived_at,
           private.shift_post(sh.id) as post_id, sh.ends_at, sh.cancelled
      from public.shift_events e
      join public.shifts sh on sh.id = e.shift_id and sh.ends_at > now() - interval '12 hours'
      left join public.profiles pr on pr.id = e.covered_by
     where e.event = 'covered' and e.site_id = p_site and (p_user is null or e.covered_by = p_user)
       and private.cover_open(e.id)
     order by e.happened_at, e.id
  loop
    v_place := coalesce((select sp.name from public.site_posts sp where sp.id = x.post_id), v_site);
    if x.arrived_at is null then
      continue when x.cancelled or x.ends_at <= now();  -- ya no iba a ningún lado
      v_text := x.name || ' ya no va a cubrir ' || v_place || ': ' || p_why || ' antes de que llegara. Se le avisó que ya no vaya y queda libre.';
      continue when not private.cover_stand_down(x.event_id, v_text, 'manual', clock_timestamp(), v_uid, v_actor, v_role, case when p_site_off then 'sitio_apagado' else 'sin_sitio' end);
    else
      -- Solo la cobertura que todavía podía contar en el puesto (quien después recibió el puesto ya lo tuvo por su acta).
      select c.left_at into v_left from private.post_cover(x.post_id) c where c.event_id = x.event_id;
      continue when not found;
      v_left := greatest(coalesce(v_left, clock_timestamp()), x.arrived_at);
      v_text := x.name || ' dejó de cubrir ' || v_place || ' a las ' || private.hora(v_company, v_left) || ' sin haber recibido el puesto, y '
                || p_why || ': su cobertura terminó. Se le avisó que queda libre.';
      -- Quien dejó de cubrir es la persona, a la hora en que salió; quién le quitó el sitio queda aparte, en el registro.
      continue when not private.cover_stand_down(x.event_id, v_text, 'manual', v_left, x.user_id, x.name, x.role, case when p_site_off then 'sitio_apagado' else 'sin_sitio' end);
      insert into public.audit_log (company_id, actor, action, target_user, detail)
      values (v_company, v_uid, 'shift_cover_ended_without_site', x.user_id, v_site || ' · ' || v_text);
    end if;
    v_n := v_n + 1;
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', left(v_text, 600)
      from public.alerts a where a.cover_event = x.event_id;
    -- Con el sitio apagado, "Dijo que cubría y no ha llegado" deja de aplicar: ya no hay puesto que cubrir. Encendido, el puesto sigue
    -- pidiendo a alguien y esa alerta sigue.
    for l in
      update public.alerts a
         set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema', resolved_note = left(v_text, 300)
       where p_site_off and a.shift_id = x.shift_id and a.kind = 'quien_cubria_no_llego' and a.resolved_at is null
      returning a.id, a.company_id, a.site_id
    loop
      insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
      values (l.company_id, l.id, l.site_id, null, 'Sistema', 'system', 'resolved', left('Caso resuelto · ' || v_text, 600));
    end loop;
    continue when x.ends_at <= now();  -- el turno que cubría ya terminó: no hay a quién avisar ni puesto que pida guarda por esto
    perform private.cover_off_notify(x.event_id);
    -- El puesto vuelve a pedir guarda (si el sitio sigue encendido). No se decide aquí: lo hace la dueña de cada caso.
    if not p_site_off and x.arrived_at is null then
      perform private.alert_commit('sin_poder', p_event => x.event_id, p_note => p_why, p_by => v_uid);
    elsif not p_site_off then
      perform private.post_empty_check(x.post_id);
    end if;
  end loop;
  return v_n;
end $function$;

CREATE OR REPLACE FUNCTION private.cover_release(p_guard uuid, p_site uuid, p_ref uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record;
  l record;
  x record;
  v_site_name text;
  v_post_name text;
  v_gname text;
  -- La hora que se dice es la del hecho (la del toque), no la de cuando entró el aviso: una recepción sin señal entra tarde.
  v_at timestamptz := coalesce((select coalesce(h.happened_at, h.created_at) from public.post_handovers h where h.id = p_ref),
                               (select coalesce(v.happened_at, v.created_at) from public.shift_verifications v where v.id = p_ref),
                               now());
  v_hm text := private.hora((select s.company_id from public.sites s where s.id = p_site), v_at);
  v_n int := 0;
  v_absent uuid;
  v_aname text;
  v_text text;
  v_ev uuid;
  -- El puesto que tiene: el que acaba de recibir (p_ref es la recepción) o el que ya tenía (p_ref es el inicio de turno).
  v_post uuid := coalesce((select h.post_id from public.post_handovers h where h.id = p_ref),
                          (select sp.id from public.site_posts sp cross join lateral private.post_guards(sp.id) g
                            where sp.site_id = p_site and sp.active and g.guard_id = p_guard and g.counts limit 1));
  v_inside boolean := exists (select 1 from public.shift_verifications v where v.id = p_ref and v.within_perimeter);
  v_did text := coalesce(' recibió ' || (select sp.name from public.site_posts sp where sp.id = v_post), ' inició turno') || ' a las ';
begin
  select full_name into v_gname from public.profiles where id = p_guard and role::text = 'guard';
  if v_gname is null then return 0; end if;
  -- Sin puestos no hay qué recibir: lo único que prueba que llegó es iniciar turno dentro del sitio. Con puesto, el hecho es que lo
  -- tiene; que falte la ubicación tiene su propio aviso y no deja de contar a nadie.
  if v_post is null and (not v_inside or exists (select 1 from public.site_posts sp where sp.site_id = p_site and sp.active)) then return 0; end if;
  for r in
    select e.id as ev, e.company_id, e.shift_id, e.covered_by, e.covered_by_name, e.cover_from, e.cover_kind,
           e.needs_arrival, sh.guard_id as shift_guard, sh.notes, st.name as site_name,
           ar.happened_at as arrived_at
      from public.shift_events e
      join public.shifts sh on sh.id = e.shift_id and sh.ends_at > now() - interval '12 hours'
      join public.sites st on st.id = e.site_id
      left join lateral (select a.happened_at from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id limit 1) ar on true
     where e.event = 'covered' and e.site_id = p_site and e.cover_kind in ('supervisor', 'admin')
       and e.covered_by is distinct from p_guard
       and (private.shift_post(e.shift_id) is null or private.shift_post(e.shift_id) = v_post)
       and private.cover_open(e.id)
       and private.cover_relieved_by(e.id, p_guard, v_post)
       -- Un puesto de dos pide dos: mientras falte alguien, quien cubre o viene a cubrir sigue haciendo falta (Isaac, 23 dic).
       -- En un sitio sin puestos no hay cupo que contar.
       and (v_post is null or exists (select 1 from private.cover_excess(p_site, v_post) o where o.event_id = e.id))
  loop
    v_text := coalesce(r.covered_by_name, 'Quien cubría') || ' cubrió'
              || case when r.arrived_at is not null
                      then ' (llegó al sitio a las ' || private.hora((select s.company_id from public.sites s where s.id = p_site), r.arrived_at) || ')'
                      else ' (iba en camino, no había marcado llegada)' end
              || '. ' || v_gname || v_did || v_hm || case when v_inside then ' con GPS dentro del sitio' else '' end || ': la cobertura terminó sola.';
    insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, actor_id, actor_name,
                                     actor_role, reason, ref_id, source_id)
    values (r.company_id, p_site, r.shift_id, r.shift_guard, 'cover_ended', 'app', clock_timestamp(), p_guard, v_gname, 'guard',
            left(v_text, 500), r.ev, r.ev)
    on conflict do nothing
    returning id into v_ev;
    if v_ev is null then continue; end if;
    v_n := v_n + 1;

    -- El turno de cobertura creado al vuelo ya cumplió: sin esto saldría "sin llegada" del supervisor.
    update public.shifts set cancelled = true
     where id = r.shift_id and coalesce(notes, '') like 'Cobertura:%';

    v_absent := case when coalesce(r.notes, '') not like 'Cobertura:%' and r.shift_guard is distinct from r.covered_by
                     then r.shift_guard end;
    select full_name into v_aname from public.profiles where id = v_absent;

    -- Si el supervisor iba en camino y nunca llegó, la alerta pasa al administrador igual que al llegar.
    for l in
      update public.alerts a
         set guard_id = coalesce(v_absent, a.guard_id),
             suggested_fault = case when v_absent is not null then 'absent' else a.suggested_fault end,
             review_pending = case when v_absent is not null then true else a.review_pending end
       where a.cover_event = r.ev and a.source in ('relief', 'late_start') and a.attend_state is distinct from 'cumplido' and a.resolved_at is null
         and a.case_state <> 'closed'
      returning a.id, a.company_id, a.site_id
    loop
      perform private.alert_commit('cubierto', l.id, p_who => p_guard, p_note => v_gname);
      perform private.alert_climb(l.id, 'decidir', 'Puesto cubierto por el guarda: pasó al administrador para decidir.');
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (l.company_id, l.id, l.site_id, 'Sistema', 'system', 'escalated',
              'Puesto cubierto por el guarda' || case when v_aname is not null
                then ': falta decidir si la ausencia de ' || v_aname || ' fue falta o justificada.' else '.' end);
    end loop;

    -- En el caso queda todo: hora del guarda y cierre de la cobertura (la llegada del supervisor ya está en su línea de tiempo).
    for l in select a.id, a.company_id, a.site_id from public.alerts a
              where a.cover_event = r.ev and a.case_state <> 'closed'
    loop
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (l.company_id, l.id, l.site_id, 'Sistema', 'system', 'timeline', v_text);
    end loop;

    -- "Dijo que cubría y no ha llegado": ya no aplica, el guarda está en el puesto.
    for l in
      update public.alerts a
         set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema',
             resolved_note = v_gname || v_did || v_hm
       where a.shift_id = r.shift_id and a.kind = 'quien_cubria_no_llego' and a.resolved_at is null
      returning a.id, a.company_id, a.site_id
    loop
      insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
      values (l.company_id, l.id, l.site_id, null, 'Sistema', 'system', 'resolved',
              'Caso resuelto · ' || v_gname || v_did || v_hm);
    end loop;

    insert into public.audit_log (company_id, actor, action, target_user, detail)
    values (r.company_id, p_guard, 'shift_cover_ended', r.covered_by,
            r.site_name || ' · la cobertura de ' || coalesce(r.covered_by_name, '?') || ' terminó: ' || v_gname || v_did || v_hm);

    perform private.cover_off_notify(r.ev);
  end loop;

  -- Guardas que mandaron a cubrir este puesto: si esta recepción los releva (la misma pregunta que arriba) y ya no caben
  -- (private.cover_excess), quedan libres y se les avisa. Al que va en camino, "Ya no vaya"; al que ya llegó y no había
  -- recibido, "el puesto ya tiene guarda". Antes solo se liberaba a supervisores y administradores (Isaac, 23 dic 2026).
  if v_post is not null then
    select st.name, sp.name into v_site_name, v_post_name
      from public.site_posts sp join public.sites st on st.id = sp.site_id where sp.id = v_post;
    for x in
      select o.event_id, o.shift_id, o.user_id, o.name, o.arrived_at, e.company_id
        from private.cover_excess(p_site, v_post) o
        join public.shift_events e on e.id = o.event_id
       where e.cover_kind = 'guard' and o.user_id is distinct from p_guard
         and private.cover_relieved_by(o.event_id, p_guard, v_post)
    loop
      v_text := case when x.arrived_at is null
                  then coalesce(x.name, 'Quien iba') || ' ya no va a cubrir ' || coalesce(v_post_name, v_site_name) || ': '
                       || v_gname || ' recibió el puesto a las ' || v_hm || ', antes de que llegara. Se le avisó que ya no vaya y queda libre.'
                  else coalesce(x.name, 'Quien cubría') || ' ya no cubre ' || coalesce(v_post_name, v_site_name) || ': '
                       || v_gname || ' recibió el puesto a las ' || v_hm || '. ' || coalesce(x.name, 'Quien cubría')
                       || ' había llegado a las ' || private.hora(x.company_id, x.arrived_at)
                       || ' y no había recibido el puesto. Se le avisó que queda libre.' end;
      continue when not private.cover_stand_down(x.event_id, v_text, 'app', clock_timestamp(), p_guard, v_gname, 'guard');
      v_n := v_n + 1;
      -- Quien lo mandó lo ve en el caso, esté abierto o ya cerrado.
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', left(v_text, 600)
        from public.alerts a where a.cover_event = x.event_id;
      -- Si ya le había salido "no ha llegado", deja de aplicar: ya no tiene que ir.
      for l in
        update public.alerts a
           set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema',
               resolved_note = v_gname || ' recibió el puesto a las ' || v_hm
         where a.shift_id = x.shift_id and a.kind = 'quien_cubria_no_llego' and a.resolved_at is null
        returning a.id, a.company_id, a.site_id
      loop
        insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
        values (l.company_id, l.id, l.site_id, null, 'Sistema', 'system', 'resolved',
                'Caso resuelto · ' || v_gname || ' recibió el puesto a las ' || v_hm);
      end loop;
      perform private.cover_off_notify(x.event_id);
    end loop;
  end if;
  return v_n;
end $function$;

CREATE OR REPLACE FUNCTION private.cover_arrived_apply(p_arrival uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  n public.shift_events%rowtype;
  r record;
  sh public.shifts%rowtype;
  v_hm text;
  v_absent uuid;
  v_aname text;
  u uuid;
begin
  select * into n from public.shift_events e where e.id = p_arrival and e.event = 'cover_arrived';
  if n.id is null then return; end if;
  v_hm := private.hora(n.company_id, coalesce(n.happened_at, now()));
  select * into sh from public.shifts where id = n.shift_id;
  -- Un turno de cobertura creado al vuelo no tiene guarda ausente que juzgar.
  v_absent := case when sh.id is not null and coalesce(sh.notes, '') not like 'Cobertura:%'
                        and sh.guard_id is distinct from n.actor_id then sh.guard_id end;
  select full_name into v_aname from public.profiles where id = v_absent;
  for r in
    update public.alerts a
       set guard_id = coalesce(v_absent, a.guard_id),
           suggested_fault = case when v_absent is not null then 'absent' else a.suggested_fault end,
           review_pending = case when v_absent is not null then true else a.review_pending end
     where a.cover_event = n.ref_id and a.source in ('relief', 'late_start') and a.attend_state is distinct from 'cumplido' and a.resolved_at is null
       and a.case_state <> 'closed'
    returning a.id, a.company_id, a.site_id, a.post_id, a.title, a.cover_name, a.guard_id
  loop
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, 'Sistema', 'system', 'timeline',
            'Cubierto: ' || coalesce(r.cover_name, 'quien cubría') || ' llegó al sitio a las ' || v_hm
            || case when n.via = 'qr' then ' (escaneó el QR de la entrada)' when n.via = 'manual' then ' (lo marcó en la app, sin GPS)' else ' (GPS dentro del sitio)' end || '. La emergencia está resuelta.');
    perform private.alert_commit('cubierto', r.id, p_who => n.actor_id, p_note => r.cover_name);
    perform private.alert_climb(r.id, 'decidir', 'Puesto cubierto: pasó al administrador para decidir.');
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, 'Sistema', 'system', 'escalated',
            'Puesto cubierto, por decidir' || case when v_aname is not null
              then ': falta decidir si la ausencia de ' || v_aname || ' fue falta o justificada.'
              else '. El administrador cierra el caso con su resultado.' end);
    insert into public.site_log (id, company_id, site_id, post_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), r.company_id, r.site_id, r.post_id, 'Sistema', 'Sistema', 'respuesta',
            left(r.title || ' · Cubierto: ' || coalesce(r.cover_name, '?') || ' llegó a las ' || v_hm, 2000), now());
    -- Solo el administrador debe decidir: aviso a su teléfono. Monitoreo ve el cambio en pantalla.
    for u in select p.id from public.profiles p
              where p.company_id = r.company_id and p.active and p.role::text = 'company_admin' loop
      perform private.push_enqueue(u, r.company_id, 'alert', left('📋 Puesto cubierto, falta por decidir', 120),
        r.title || ' · ' || coalesce(v_aname, 'el guarda') || ': decida si fue falta o justificada.',
        'cover_decide:' || r.id::text || ':' || u::text,
        jsonb_build_object('site_id', r.site_id, 'alert_id', r.id), interval '12 hours');
    end loop;
  end loop;
  -- Lo que ese puesto tenía abierto sin estar ligado a esta cobertura (la roja nació después del aviso) también termina.
  perform private.cover_fills_post(n.ref_id);
  return;
exception when others then
  perform private.server_error('cover_arrived_apply', sqlerrm);
  return;
end $function$;

CREATE OR REPLACE FUNCTION private.cover_keep(p_mine uuid, p_other uuid, p_at timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  m public.shift_events%rowtype;
  o public.shift_events%rowtype;
  v_site text;
  v_text text;
  v_id uuid;
  u uuid;
begin
  select * into m from public.shift_events where id = p_mine;
  -- Esto también cambia quién va: mismo candado y mismo orden que mandar a alguien.
  perform private.cover_lock(m.site_id);
  select * into o from public.shift_events where id = p_other;
  select name into v_site from public.sites where id = m.site_id;
  -- Un turno de cobertura creado al vuelo va a nombre de quien cubre: si al cambiarlo pasó al otro, vuelve a quien se queda.
  -- Si mientras tanto le dieron otro turno a esa hora, el de cobertura queda como está: quién cubre lo dicen los eventos.
  -- Mira si tiene otro turno DESPUÉS de esperar su vez para escribir turnos: así ve el que el panel le estaba guardando en
  -- ese instante, y no choca con él.
  perform private.shift_write_lock(m.company_id);
  update public.shifts t set guard_id = m.covered_by
   where t.id = m.shift_id and coalesce(t.notes, '') like 'Cobertura:%' and t.guard_id is distinct from m.covered_by
     and not exists (select 1 from public.shifts z where z.guard_id = m.covered_by and not z.cancelled and z.id <> t.id
                      and tstzrange(z.starts_at, z.ends_at) && tstzrange(t.starts_at, t.ends_at));
  v_text := coalesce(m.covered_by_name, 'Quien cubría') || ' ya estaba en el puesto desde las ' || private.hora(m.company_id, p_at)
            || ' (su aviso entró tarde por falta de señal): ' || coalesce(o.covered_by_name, 'quien iba en camino') || ' ya no tiene que ir.';
  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, actor_id, actor_name, actor_role, reason, ref_id, source_id)
  values (o.company_id, o.site_id, o.shift_id, o.guard_id, 'cover_ended', 'app', clock_timestamp(), m.covered_by, m.covered_by_name, m.cover_kind, left(v_text, 500), o.id, o.id);
  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, actor_id, actor_name, actor_role, reason,
                                   covered_by, covered_by_name, cover_from, cover_kind)
  values (m.company_id, m.site_id, m.shift_id, m.guard_id, 'covered', 'app', clock_timestamp(), m.covered_by, m.covered_by_name, m.cover_kind, left(v_text, 500),
          m.covered_by, m.covered_by_name, m.cover_from, m.cover_kind)
  returning id into v_id;
  perform private.alert_commit('cubre', p_event => v_id, p_until => clock_timestamp(), p_note => left(v_text, 500), p_prev => o.id);
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  select k.company_id, k.id, k.site_id, 'Sistema', 'system', 'timeline', v_text
    from public.alerts k where k.cover_event = v_id and k.case_state <> 'closed';
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (m.company_id, m.covered_by, 'shift_cover_ended', o.covered_by, v_site || ' · ' || v_text);
  perform private.cover_off_notify(o.id);
  -- A quien lo mandó, si fue otra persona.
  for u in select o.actor_id where o.actor_id is not null and o.actor_id not in (m.covered_by, o.covered_by) loop
    perform private.push_enqueue(u, o.company_id, 'alert', '✅ ' || coalesce(m.covered_by_name, 'Quien cubría') || ' ya está en ' || v_site, v_text,
      'cover_kept:' || o.id::text || ':' || u::text, jsonb_build_object('site_id', o.site_id, 'shift_id', o.shift_id), interval '12 hours');
  end loop;
  return v_id;
end $function$;

CREATE OR REPLACE FUNCTION private.cover_fills_post(p_event uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  c record;
begin
  select e.covered_by_name as who, e.covered_by as by_id, private.shift_post(e.shift_id) as post into c
    from public.shift_events e where e.id = p_event;
  if c.post is null then return; end if;
  perform private.alert_old_settle(x.id) from public.alerts x where x.post_id = c.post;  -- Hasta la 20261226071300: la llegada la pudo escribir un texto viejo.
  for a in
    select x.* from public.alerts x
     where x.post_id = c.post and x.source in ('relief', 'late_start') and private.relief_case_open(x)
       and x.attend_state is distinct from 'cumplido' and private.case_needs_guard(x)
     order by x.created_at, x.id for no key update of x
  loop
    perform private.post_case_filled(a, private.case_admin_closed(a.id, a.source, a.source_id, a.guard_id) is not null,
      'Lo cubre ' || coalesce(c.who, 'el supervisor') || ', que está en el sitio.',
      'Resuelta: lo cubre ' || coalesce(c.who, 'el supervisor') || ', que está en el sitio.', c.who, c.by_id);
  end loop;
end $function$;

CREATE OR REPLACE FUNCTION public.site_cover_open(p_site uuid, p_covered_by uuid, p_until timestamp with time zone, p_note text, p_eta timestamp with time zone DEFAULT NULL::timestamp with time zone, p_post uuid DEFAULT NULL::uuid, p_replace boolean DEFAULT false)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_who uuid := coalesce(p_covered_by, v_uid);
  v_site public.sites%rowtype;
  v_until timestamptz := coalesce(p_until, now() + interval '8 hours');
  v_id uuid;
  v_post uuid := p_post;
begin
  select * into v_site from public.sites where id = p_site and active;
  if v_site.id is null or private.cover_sender(p_site) is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if v_until <= now() + interval '15 minutes' or v_until > now() + interval '24 hours' then
    raise exception 'La hora hasta la que cubre debe ser entre 15 minutos y 24 horas desde ahora.' using errcode = '22023';
  end if;
  -- Una web o un APK anterior no dice el puesto: vale el único del sitio, o el único que está pidiendo guarda.
  if v_post is null then
    select (array_agg(sp.id))[1] into v_post from public.site_posts sp where sp.site_id = p_site and sp.active having count(*) = 1;
  end if;
  if v_post is null then
    select (array_agg(distinct a.post_id))[1] into v_post from public.alerts a
     where a.site_id = p_site and a.source in ('relief', 'late_start') and private.relief_case_open(a)
       and a.attend_state is distinct from 'cumplido' and private.case_needs_guard(a)
    having count(distinct a.post_id) = 1;
  end if;
  -- Si mandar a esta persona le quita el lugar a quien ya iba, la cobertura va en el turno de quien iba (no se abre otro):
  -- private.shift_cover_do pide ahí la confirmación y hace el cambio.
  perform private.cover_lock(p_site);
  -- También el turno para escribir turnos, antes de tocar alertas: aquí abajo se alarga o se crea uno.
  perform private.shift_write_lock(v_site.company_id);
  select o.shift_id into v_id from private.cover_to_replace(p_site, v_post) o where o.user_id is distinct from v_who;
  if v_id is not null then
    perform private.shift_cover_do(v_id, p_covered_by, null, p_note, true, p_eta, p_replace);
    -- La hora "hasta" que se pidió vale también en un cambio: el turno de cobertura de quien iba se alarga hasta ahí.
    -- (Si quien iba cubría el turno de un guarda, la cobertura es de ese turno y termina con él: la lista lo dice antes
    -- de guardar, [covers_until], y si se acaba sin que nadie llegue la alerta vuelve a sonar.)
    begin
      update public.shifts t set ends_at = v_until
       where t.id = v_id and coalesce(t.notes, '') like 'Cobertura:%' and t.ends_at < v_until;
    exception when exclusion_violation then
      raise exception 'Esa persona ya tiene un turno antes de esa hora. Elija una hora más temprana u otra persona.' using errcode = '22023';
    end;
    return v_id;
  end if;
  begin
    insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at, grace_minutes, notes, created_by)
    values (v_site.company_id, p_site, v_post, v_who, now(), v_until, 10,
            'Cobertura: el sitio estaba sin guarda y sin turno cargado.', v_uid)
    returning id into v_id;
  exception when exclusion_violation then
    raise exception 'Esa persona ya tiene un turno a esa hora. Elija otra persona o termine su turno actual.' using errcode = '22023';
  end;
  perform private.shift_cover_do(v_id, p_covered_by, now(), p_note, true, p_eta, p_replace);
  return v_id;
end $function$;

CREATE OR REPLACE FUNCTION private.guard_covering(p_guard uuid, p_site uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select jsonb_build_object('shift_id', sh.id, 'site_id', sh.site_id, 'site_name', st.name,
                            'for_name', case when sh.guard_id = e.covered_by then null else p.full_name end,
                            'since', e.cover_from, 'ends_at', sh.ends_at,
                            'needs_arrival', e.needs_arrival,
                            'arrived_at', (select a.happened_at from public.shift_events a
                                            where a.event = 'cover_arrived' and a.ref_id = e.id limit 1),
                            'deadline', private.cover_deadline(e.id, e.happened_at, e.cover_from, c.cover_arrival_minutes),
                            'moved', private.cover_moved(e.id), 'next', private.cover_next(e.id), 'max_minutes', c.cover_arrival_minutes)
    from public.shift_events e
    join public.shifts sh on sh.id = e.shift_id and not coalesce(sh.cancelled, false)
    join public.sites st on st.id = sh.site_id
    join public.companies c on c.id = sh.company_id
    left join public.profiles p on p.id = sh.guard_id
   where e.event = 'covered' and e.covered_by = p_guard
     and (p_site is null or sh.site_id = p_site)
     and sh.ends_at > now() and (e.needs_arrival or now() >= e.cover_from)
     and not exists (select 1 from public.shift_events e2
                      where e2.event in ('covered', 'cover_ended') and e2.shift_id = e.shift_id and e2.happened_at > e.happened_at)
   order by e.cover_from desc
   limit 1
$function$;

CREATE OR REPLACE FUNCTION public.my_cover_pending()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(jsonb_build_object(
           'shift_id', sh.id, 'site_id', sh.site_id, 'site_name', st.name,
           'for_name', case when sh.guard_id = e.covered_by then null else p.full_name end,
           'marked_at', e.happened_at, 'from', e.cover_from, 'ends_at', sh.ends_at,
           'deadline', private.cover_deadline(e.id, e.happened_at, e.cover_from, c.cover_arrival_minutes),
                            'moved', private.cover_moved(e.id), 'next', private.cover_next(e.id), 'max_minutes', c.cover_arrival_minutes)
         order by e.happened_at), '[]'::jsonb)
    from private.cover_on_way((select auth.uid())) w
    join public.shift_events e on e.id = w.event_id
    join public.shifts sh on sh.id = w.shift_id
    join public.sites st on st.id = sh.site_id
    join public.companies c on c.id = sh.company_id
    left join public.profiles p on p.id = sh.guard_id
$function$;

-- Ya no decide quién no llegó ni a quién le suena (private.alert_ladder_tick). Le queda avisarle a quien iba a un turno que terminó o
-- cancelaron.
create or replace function private.cover_arrival_tick()
returns integer language plpgsql security definer set search_path = '' as $$
declare
  r record;
  v_n int := 0;
begin
  for r in
    select e.id, e.site_id
      from public.shift_events e
      join public.shifts sh on sh.id = e.shift_id and (sh.cancelled or sh.ends_at <= now())
     where e.event = 'covered' and e.needs_arrival and e.happened_at > now() - interval '24 hours'
       and not exists (select 1 from public.shift_events ar where ar.event = 'cover_arrived' and ar.ref_id = e.id)
       -- Se le avisa una sola vez: el que ya tiene su aviso no se vuelve a mirar cada minuto.
       and not exists (select 1 from public.push_outbox o where o.dedupe_key = 'cover_off:' || e.id::text)
       and private.cover_open(e.id)
  loop
    begin
      perform private.cover_off_notify(r.id);
      v_n := v_n + 1;
    exception when others then
      perform private.server_error('cover_arrival_tick', 'aviso de sitio ' || r.site_id::text || ': ' || sqlerrm);
    end;
  end loop;
  return v_n;
end $$;

-- Quien va a un puesto, para la ventana de mandar a alguien. moved y next: si la hora ya se cambió y a quién le sonaría otro cambio.
create or replace function private.post_on_way_json(p_site uuid, p_post uuid, p_shift uuid default null) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('user_id', o.user_id, 'name', o.name, 'eta', o.eta, 'sent_name', o.sent_name,
                            'mine', o.user_id = (select auth.uid()),
                            'can_replace', private.cover_can_replace(p_site, o.sent_by, o.sent_role),
                            'until', o.deadline, 'moved', private.cover_moved(o.event_id), 'shift_id', o.shift_id, 'next', private.cover_next(o.event_id))
    from private.cover_to_replace(p_site, p_post, p_shift) o
   where not o.late
$$;

-- ---------------------------------------------------------------- 11. Las señales del teléfono
-- ¿Ese resultado del teléfono va directo a administración? Lo dice la fila del tipo.
create function private.alert_goes_straight(p_alert uuid, p_verdict text)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select p_verdict = any(r.straight_to_admin) from public.alerts a join public.alert_rules r on r.kind = private.alert_kind(a) where a.id = p_alert), false)
$$;

CREATE OR REPLACE FUNCTION private.alert_return_case(p_alert uuid, p_return uuid, p_verdict text, p_note text, p_push text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  update public.alert_returns set verdict = p_verdict, verdict_note = p_note, settled_at = now() where id = p_return;
  perform private.alert_cause_thaw(p_alert);
  if private.alert_goes_straight(p_alert, p_verdict) then
    perform private.alert_climb(p_alert, 'directo', p_note, p_push || (select left(a.title, 70) from public.alerts a where a.id = p_alert),
                                'Revísela y ciérrela con resultado.');
    return;
  end if;
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'note', left(p_note, 600) from public.alerts a where a.id = p_alert;
  perform private.alert_ring(p_alert, p_push || (select left(a.title, 70) from public.alerts a where a.id = p_alert), 'Revísela y ciérrela con resultado.');
end $function$;

CREATE OR REPLACE FUNCTION private.alert_return_settle(p_alert uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  r public.alert_returns%rowtype;
  b record;
  v_span text;
  v_phone text;
  v_said text;
  v_n int;
  v_orange int;
  v_case uuid;
  v_case_no text;
  v_check text;
  v_rep text;
begin
  select * into a from public.alerts where id = p_alert for no key update;
  if a.id is null or a.reviewed_at is not null or a.resolved_at is not null or a.case_state = 'closed' then
    return null;
  end if;
  -- Sin regreso anotado (la dueña, private.alert_cause_end, no dijo que la causa terminó) no hay nada que decidir.
  select * into r from public.alert_returns where alert_id = p_alert and superseded_at is null for update;
  if r.id is null or r.settled_at is not null then return r.verdict; end if;
  v_span := private.return_span(a.company_id, r.kind, r.from_at, r.to_at);

  -- Las que no llevan pregunta: se cierran solas al terminar la causa, como siempre.
  if r.kind <> 'sin_senales' then
    perform private.alert_return_close(a.id, r.id, 'sin_pregunta', 'Resuelta sola: ' || v_span || '.');
    return 'sin_pregunta';
  end if;

  -- El dato del teléfono: el primer latido desde que volvió que traiga el motivo del corte.
  if r.phone_at is null then
    select x.* into b from public.guard_beats x
     where x.guard_id = r.guard_id and x.power is not null
       and x.received_at >= r.to_at - interval '10 seconds' and x.received_at < r.to_at + interval '30 minutes'
     order by (x.power ? 'reason') desc, x.received_at
     limit 1;
    if found then
      update public.alert_returns
         set can_ask = true,
             phone_reason = b.power ->> 'reason',
             phone_from = (b.power ->> 'from')::timestamptz,
             phone_to = (b.power ->> 'to')::timestamptz,
             phone_battery = coalesce((b.power ->> 'battery')::int, b.battery_pct),
             phone_fails = (b.power ->> 'fails')::int,
             phone_model = b.phone_model, phone_android = b.android, phone_build = b.app_build,
             phone_at = case when b.power ? 'reason' then b.received_at end
       where id = r.id
      returning * into r;
    elsif not r.can_ask and exists (select 1 from public.guard_beats x
                                     where x.guard_id = r.guard_id and x.power is not null and x.received_at > now() - interval '30 days') then
      -- Su app sí sabe mandar el dato y esta vez no llegó: no se trata como app anterior. Se le pregunta igual.
      update public.alert_returns set can_ask = true where id = r.id returning * into r;
    end if;
  end if;
  v_phone := case when r.phone_reason is not null
                  then ' El teléfono registró: ' || private.return_label(r.phone_reason)
                       || coalesce(', de ' || private.hora(a.company_id, r.phone_from) || ' a '
                                   || private.hora(a.company_id, coalesce(r.phone_to, r.to_at)), '')
                       || coalesce(', batería ' || r.phone_battery || ' %', '') || '.'
                  else ' Sin dato del teléfono.' end;

  -- App anterior (no manda su dato): no se le puede preguntar. Se cierra sola cuando reporta con regularidad.
  if not r.can_ask then
    select orange_s into v_orange from private.presence_rule('silent', a.site_id);
    if private.beats_steady(r.guard_id, v_orange) then
      perform private.alert_return_close(a.id, r.id, 'sin_pregunta',
        'Resuelta sola: ' || v_span || '. El teléfono volvió a reportar con regularidad.');
      return 'sin_pregunta';
    end if;
    return null;
  end if;

  -- Se le pregunta al guarda (una vez).
  if r.asked_at is null then
    update public.alert_returns
       set asked_at = now(), ask_until = now() + make_interval(mins => private.return_answer_minutes())
     where id = r.id;
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'note',
            'El teléfono volvió a reportar: ' || v_span || '.' || v_phone || ' Se le preguntó al guarda qué pasó; tiene '
            || private.return_answer_minutes() || ' minutos para responder.');
    begin
      perform private.push_enqueue(r.guard_id, a.company_id, 'que_paso', '¿Qué pasó con el teléfono?',
        'Estuvo ' || v_span || '. Abra la app y responda.',
        'que_paso:' || r.id::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id),
        make_interval(mins => private.return_answer_minutes()));
    exception when others then
      perform private.server_error('alert_return_settle', sqlerrm);
    end;
    return null;
  end if;

  -- No ha respondido.
  if r.guard_answered_at is null then
    if r.thawed_at is not null or now() < r.ask_until then return null; end if;
    -- Venció el plazo: que el teléfono vuelva no prueba que el guarda esté bien. La escalera sigue y suena a quien toca.
    update public.alert_returns set thawed_at = now() where id = r.id;
    perform private.alert_cause_thaw(a.id);
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'note',
            'El guarda no responde: el teléfono volvió a las ' || private.hora(a.company_id, r.to_at)
            || ', pero no contestó qué pasó en ' || private.return_answer_minutes() || ' minutos. Llámelo.');
    if private.alert_cut_by_hand(a.id) and private.alert_goes_straight(a.id, 'a_mano') then
      -- Lo cortaron a mano y nadie explica por qué: no espera los minutos ni lo puede cerrar el supervisor.
      perform private.alert_climb(a.id, 'directo',
        'A mano: durante el turno alguien apagó el teléfono o le cortó el internet, y el guarda no contestó qué pasó. Decida si es falta.',
        '⚠ Cortado a mano, el guarda no responde: ' || left(a.title, 70), 'Revísela y ciérrela con resultado.');
    else
      perform private.alert_ring(a.id, '⚠ El guarda no responde: ' || left(a.title, 60),
        'El teléfono volvió, pero el guarda no contestó qué pasó en ' || private.return_answer_minutes() || ' min. Llámelo.');
    end if;
    return null;
  end if;

  -- Respondió: se compara con el teléfono y se mira si se repite.
  v_said := ' El guarda dijo: ' || private.return_label(r.guard_reason)
            || coalesce(' ("' || nullif(trim(r.guard_note), '') || '")', '') || '.';
  v_check := private.return_check(r.guard_reason, r.phone_reason, r.phone_battery, r.from_at, r.to_at, r.phone_from, r.phone_to);
  -- El teléfono se cortó a mano en un regreso anterior de esta misma alerta: que este último coincida no lo borra.
  if v_check = 'coincide' and private.alert_cut_by_hand(a.id) then v_check := 'a_mano'; end if;
  -- Cuántos cortes van en los últimos días. Cuentan todos los que terminaron, también los de una alerta que siguió abierta
  -- y volvió a pasar (superseded con resultado); no el que volvió a cortarse antes de tener resultado: es el mismo.
  select count(*) into v_n from public.alert_returns x
   where x.guard_id = r.guard_id and x.kind = 'sin_senales' and (x.superseded_at is null or x.settled_at is not null)
     and x.to_at > now() - make_interval(days => private.return_repeat_days());
  update public.alert_returns set repeat_n = v_n where id = r.id;
  v_rep := v_n || ' veces sin señal en ' || private.return_repeat_days() || ' días con este guarda.';
  if v_check <> 'coincide' then
    perform private.alert_return_case(a.id, r.id, v_check,
      case when v_check = 'a_mano'
           then 'A mano: durante el turno alguien apagó el teléfono o le cortó el internet. Decida si es falta.'
           when v_check = 'revisar' and r.guard_reason = 'otro'
           then 'Revisar: el guarda dio otro motivo.'
           when v_check = 'revisar'
           then 'Revisar: lo que dijo el guarda no coincide con lo que registró el teléfono, o no explica todo el corte.'
           else 'Sin comprobar: el teléfono no confirma lo que dijo el guarda. Queda para revisar.' end
      || ' Estuvo ' || v_span || '.' || v_said || v_phone
      || case when v_n >= private.return_repeat_count() then ' Además se repite: ' || v_rep else '' end,
      case v_check when 'revisar' then '⚠ Revisar (no coincide): ' when 'a_mano' then '⚠ Cortado a mano: ' else '⚠ Revisar (sin comprobar): ' end);
    return v_check;
  end if;
  -- Se repite: siempre queda en un caso. Si el caso "se repite" de este guarda sigue abierto, se suma a él.
  if v_n >= private.return_repeat_count() then
    select x.alert_id, private.case_ref(c.case_no) into v_case, v_case_no
      from public.alert_returns x join public.alerts c on c.id = x.alert_id
     where x.guard_id = r.guard_id and x.verdict = 'repetido' and x.alert_id <> a.id
       and c.company_id = a.company_id and c.case_state <> 'closed' and c.reviewed_at is null
     order by x.settled_at desc limit 1;
    v_said := v_span || '.' || v_said || v_phone;
    if v_case is not null then
      perform private.alert_return_join(v_case, 'Se repitió otra vez: ' || v_rep || ' Esta vez estuvo ' || v_said);
      perform private.alert_return_close(a.id, r.id, 'repetido',
        'Se sumó al caso' || v_case_no || ' "se repite", que sigue abierto. Estuvo ' || v_said, v_case);
    else
      perform private.alert_return_case(a.id, r.id, 'repetido',
        'Se repite: ' || v_rep || ' Esta vez estuvo ' || v_said || ' Revise si es el teléfono, la cobertura del sitio o el guarda.',
        '⚠ Se repite (' || v_n || ' en ' || private.return_repeat_days() || ' días): ');
    end if;
    return 'repetido';
  end if;
  perform private.alert_return_close(a.id, r.id, 'coincide', 'Resuelta sola: ' || v_span || '.' || v_said || v_phone || ' Coincide.');
  return 'coincide';
end $function$;

CREATE OR REPLACE FUNCTION private.presence_check(p_guard uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  g record;
  k text;
  v_duty jsonb;
  v_since timestamptz;
  v_start timestamptz;
  v_rule record;
  v_kind text;  -- el hecho que cuida cada vuelta
  v_sil record;
  v_sec numeric;
  v_sev text;
  v_id uuid;
  v_sname text;
  v_detail text;
  v_hm text;
  v_n int := 0;
  v_on boolean;
  v_live boolean;
  v_prev record;
  v_sid uuid;
  v_skip boolean;
  v_open uuid;
  v_off boolean;
  v_rel uuid;
  v_al record;
  v_from timestamptz;
  v_back boolean;
  v_same boolean;
  v_ended boolean;
begin
  for g in
    select gp.*, pr.full_name
      from public.guard_presence gp
      join public.profiles pr on pr.id = gp.guard_id and pr.active
     where gp.guard_id = p_guard and gp.last_beat_at > now() - interval '12 hours'
  loop
    -- ¿Sigue de turno en ese sitio? (recibió el puesto y no lo entregó; una recepción vieja no cuenta)
    v_duty := private.guard_duty_now(g.guard_id);
    v_on := v_duty is not null and not coalesce((v_duty ->> 'stale')::boolean, false)
            and (v_duty ->> 'site_id')::uuid = g.site_id;
    v_since := case when v_on then (v_duty ->> 'since')::timestamptz end;
    -- Lo que se sabía antes de recibir el puesto no cuenta: se mide desde que entró de turno. GPS y perímetro
    -- solo valen mientras llegan latidos; cuando dejan de llegar lo dice "sin señales".
    select * into v_sil from private.presence_rule('silent', g.site_id);
    v_live := v_on and g.last_beat_at >= v_since
              and g.last_beat_at >= now() - make_interval(secs => least(600, v_sil.orange_s));

    select s.name into v_sname from public.sites s where s.id = g.site_id;

    -- Despertar: al 80 % del tiempo de "sin señales" del sitio (con 6 min, a los ~4,8; con 10 min, a los 8) el servidor manda
    -- un aviso de datos (alta prioridad, sin ruido) que obliga al teléfono a mandar un latido ya. Uno por silencio
    -- (la clave lleva la hora del último latido). Si responde, nunca hay alerta; si no, la alerta salta a su tiempo.
    -- Con menos de 4 minutos no hay despertar: no daría tiempo a que el teléfono responda antes de la alerta.
    if v_on and v_sil.enabled and v_sil.orange_s >= 240
       and now() - greatest(g.last_beat_at, v_since) >= make_interval(secs => v_sil.orange_s * 0.8) then
      begin
        perform private.push_enqueue(g.guard_id, g.company_id, 'wake', 'Despertar', '',
          'wake:' || g.guard_id::text || ':' || extract(epoch from greatest(g.last_beat_at, v_since))::bigint::text,
          jsonb_build_object('site_id', g.site_id), interval '5 minutes');
      exception when others then
        raise warning 'presence_check wake: %', sqlerrm;
      end;
    end if;
    foreach k in array array['gps', 'outside', 'silent'] loop
      select * into v_rule from private.presence_rule(k, g.site_id);
      v_kind := case k when 'gps' then 'sin_ubicacion' when 'outside' then 'fuera_del_puesto' else 'sin_senales' end;
      v_start := case k
        when 'gps' then case when v_live and g.no_gps_since is not null then greatest(g.no_gps_since, v_since) end
        when 'outside' then case when v_live and g.outside_since is not null then greatest(g.outside_since, v_since) end
        else case when v_on and now() - greatest(g.last_beat_at, v_since) >= make_interval(secs => v_rule.orange_s)
                  then greatest(g.last_beat_at, v_since) end end;

      v_off := not v_rule.enabled;
      if v_off then v_start := null; end if; -- apagada para este sitio: se cierra la abierta y no se abre otra
      if v_start is null then
        if v_off or not v_on or (k <> 'silent' and not v_live) then
          -- Apagada para el sitio, el guarda ya no está de turno, o dejaron de llegar latidos (GPS y perímetro solo
          -- valen con latidos; lo que sigue lo dice "sin señales"). No es "la causa terminó": se cierra con su nota.
          update public.alerts
             set reviewed_at = now(), review_outcome = 'justified',
                 review_note = case when v_off then 'Esta alerta fue apagada para este sitio por el administrador.'
                                    when v_on then 'Dejaron de llegar reportes del teléfono: lo sigue la alerta de sin señales.'
                                    else 'La condición terminó o el guarda ya no está de turno.' end
           where source = 'presence' and guard_id = g.guard_id and kind = v_kind
             and reviewed_at is null and resolved_at is null and case_state <> 'closed'
             -- Entregar el puesto no borra la pregunta sin contestar ni lo que quedó para que lo revise una persona.
             and (v_off or not private.alert_return_holds(id));
          continue;
        end if;
        -- La causa terminó con el guarda de turno (volvió la señal, reactivó la ubicación, regresó al perímetro).
        -- UNA dueña lo anota (private.alert_cause_end) y desde ahí la escalera queda congelada; qué sigue (preguntar
        -- al guarda, cerrar sola o pasar a caso) lo decide private.alert_return_settle.
        for v_al in
          select a.id, a.created_at from public.alerts a
           where a.source = 'presence' and a.guard_id = g.guard_id and a.kind = v_kind
             and a.reviewed_at is null and a.resolved_at is null and a.case_state <> 'closed'
        loop
          v_from := case when k = 'silent'
            then greatest(coalesce((select max(b.received_at) from public.guard_beats b
                                     where b.guard_id = g.guard_id and b.received_at < v_al.created_at
                                       and b.received_at > v_al.created_at - interval '12 hours'), v_since), v_since)
            else v_al.created_at - make_interval(secs => v_rule.orange_s) end;
          perform private.alert_cause_end(v_al.id, v_from, case when k = 'silent' then g.last_beat_at else now() end);
          perform private.alert_return_settle(v_al.id);
        end loop;
        continue;
      end if;

      v_sec := extract(epoch from (now() - v_start));
      if v_sec < v_rule.orange_s then continue; end if;
      -- Su puesto ya cuenta como vacío: lo dice la roja "Puesto sin guarda" (R19), que es del puesto. Un solo caso, no dos.
      if k = 'outside' and (exists (select 1 from private.post_empty((v_duty ->> 'post_id')::uuid))
                            or (private.post_empty_case((v_duty ->> 'post_id')::uuid)).id is not null) then continue; end if;
      v_sev := case when v_sec >= v_rule.red_s then 'red' else 'orange' end;
      v_hm := private.hora(g.company_id, v_start);
      v_detail := coalesce(v_sname, 'Sitio') || ': ' || coalesce(g.full_name, 'El guarda') || case k
        when 'gps' then ' tiene el GPS apagado o quitó el permiso de ubicación desde las ' || v_hm || '.'
        when 'outside' then ' está fuera del perímetro del sitio desde las ' || v_hm || ' (a ' || coalesce(round(g.distance_m)::text, '?') || ' m).'
        else ' · sin reporte desde las ' || v_hm
             || coalesce(' · última batería ' || g.battery_pct::text || '%', '')
             || case when g.lat is not null and g.lng is not null
                     then ' · última ubicación guardada (ver ubicación en la alerta)'
                     else ' · sin ubicación conocida' end
             || '. No se sabe la causa: llame al guarda.' end;

      v_id := null;
      v_sid := md5('presence|' || k || '|' || g.guard_id::text || '|' || extract(epoch from v_start)::bigint::text)::uuid;
      v_skip := false;
      v_open := null;
      -- Lo último que pasó con esta condición en este turno. Una alerta CERRADA nunca tapa la condición para siempre:
      --  * la cerró una PERSONA (justificada o falta) mientras SEGUÍA pasando: vale private.closed_alert_minutes(sitio).
      --    Dentro de ese plazo no vuelve; al vencer, si la condición sigue, sale una alerta nueva, ligada, una vez por
      --    vencimiento. Los latidos sueltos no cuentan como volver; con una falta, reportar con regularidad sí.
      --  * la cerró una persona cuando la causa YA había terminado: fue sobre algo pasado. No tapa nada: lo que pase
      --    ahora es otra alerta y sale a su tiempo normal.
      --  * la cerró el sistema: no es una decisión de nadie; si la condición sigue o vuelve, sale otra.
      v_rel := null;
      select a.id, a.source_id, a.reviewed_at, a.resolved_at, a.case_state, a.case_outcome, a.related_alert_id,
             coalesce(a.closed_at, a.reviewed_at, a.resolved_at) as closed_when,
             private.closed_by_person(a) as by_person into v_prev
        from public.alerts a
       where a.source = 'presence' and a.guard_id = g.guard_id and a.kind = v_kind and a.created_at >= v_since
       order by a.created_at desc, (a.case_state <> 'closed') desc, coalesce(a.closed_at, a.reviewed_at) desc nulls first limit 1;
      if found then
        if v_prev.reviewed_at is null and v_prev.resolved_at is null and v_prev.case_state <> 'closed'
           and private.alert_cause_ended(v_prev.id, interval '30 minutes') then
          -- Sigue abierta porque falta que alguien la decida, pero el teléfono volvió hace rato: lo de ahora es otra cosa.
          null;
        elsif v_prev.reviewed_at is null and v_prev.resolved_at is null and v_prev.case_state <> 'closed' then
          -- Sigue abierta: es esa (un episodio = una sola alerta, aunque lleguen latidos sueltos).
          v_sid := v_prev.source_id;
          v_open := v_prev.id;
          -- Un corte a mano que se supo después de cerrar también viene ligado, pero no nació por vencer un plazo.
          if not private.alert_cut_by_hand(v_open) then v_rel := v_prev.related_alert_id; end if;
        else
          -- Si al cerrarla la causa ya había terminado (el teléfono ya había vuelto), lo de ahora es otra cosa.
          v_ended := private.alert_cause_ended(v_prev.id, interval '0');
          v_same := not v_ended
                    and (v_start <= v_prev.closed_when
                         or (k = 'silent' and (select count(*) from public.guard_beats b
                                                where b.guard_id = g.guard_id and b.received_at > v_prev.closed_when) < 3));
          if v_prev.by_person and not v_ended and (v_same or v_prev.case_outcome = 'justified') then
            if now() < v_prev.closed_when + make_interval(mins => private.closed_alert_minutes(g.site_id)) then
              v_skip := true;
            else
              v_rel := v_prev.id;
            end if;
          end if;
          -- Mismo inicio que la cerrada: sin esto la nueva chocaría con la vieja y no nacería.
          if v_same or v_rel is not null then
            v_sid := md5(v_sid::text || '|j|' || extract(epoch from v_prev.closed_when)::bigint::text)::uuid;
          end if;
        end if;
      end if;
      if v_rel is not null then v_detail := coalesce(private.closed_alert_note(v_rel), '') || v_detail; end if;
      if v_skip then
        continue;
      end if;
      if v_open is not null then
        -- La causa volvió con la alerta todavía abierta (las tres: sin señales, fuera del puesto y sin ubicación):
        -- se reactiva, la tenga quien la tenga (cuándo suena lo decide alert_cause_resume).
        v_back := private.alert_cause_resume(v_open);
        -- Misma alerta abierta: solo se actualiza el texto (no es una alerta nueva, no avisa). Fuera del puesto y sin
        -- ubicación, solo al volver a pasar: los metros cambian con cada latido.
        if v_back or k = 'silent' then
          update public.alerts a set detail = v_detail
           where a.id = v_open and a.detail is distinct from v_detail;
        end if;
      else
        select x.id into v_id from private.alert_open(
          p_kind => v_kind, p_company_id => g.company_id, p_site_id => g.site_id, p_guard_id => g.guard_id,
          p_source => 'presence', p_source_id => v_sid, p_severity => v_sev, p_title => v_rule.title, p_detail => v_detail,
          p_related_alert_id => v_rel) x;
      end if;
      if v_id is not null then
        v_n := v_n + 1;
      elsif v_sev = 'red' then
        -- Misma alerta: sube de naranja a roja (una sola vez); private.alert_fact avisa.
        select a.id into v_id from public.alerts a
         where a.source = 'presence' and a.source_id = v_sid
           and a.severity = 'orange' and a.reviewed_at is null and a.resolved_at is null and a.case_state <> 'closed';
        if v_id is not null then perform private.alert_fact(v_id, v_kind, v_rule.title, v_detail, 'red'); end if;
      end if;
    end loop;
  end loop;
  return v_n;
end $function$;

CREATE OR REPLACE FUNCTION private.fault_to_decide(p_alert uuid, p_note text, p_by text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.alerts%rowtype;
begin
  update public.alerts x
     set suggested_fault = coalesce(x.suggested_fault, 'off_site'), review_pending = true,
         resolved_at = case when x.case_state = 'escalated' then null else now() end,
         resolved_name = case when x.case_state = 'escalated' then null else 'Sistema' end,
         resolved_note = case when x.case_state = 'escalated' then null else p_note end
   where x.id = p_alert and private.relief_case_open(x)
     and not (x.review_pending and x.attend_state is not distinct from 'cumplido')
  returning * into a;
  if a.id is null then return; end if;
  if a.case_state = 'escalated' then perform private.alert_commit('cubierto', a.id, p_note => p_by); end if;
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, 'Sistema', 'system', case when a.case_state = 'escalated' then 'timeline' else 'resolved' end,
          case when a.case_state = 'escalated' then p_note else 'Caso resuelto · ' || p_note end);
end $function$;

CREATE OR REPLACE FUNCTION private.outside_to_case(p_guard uuid, p_site uuid, p_case uuid, p_note text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.alerts%rowtype;
begin
  for a in select x.* from public.alerts x
            where x.source = 'presence' and x.guard_id = p_guard and x.site_id = p_site and private.alert_kind(x) = 'fuera_del_puesto' and private.relief_case_open(x)
              and not (x.review_pending and x.attend_state is not distinct from 'cumplido')
            for no key update of x
  loop
    if a.case_state = 'escalated' then
      perform private.fault_to_decide(a.id, p_note || ' Falta decidir si fue falta.', null);
    else
      update public.alerts set reviewed_at = now(), review_outcome = 'justified', review_note = left(p_note, 300) where id = a.id;
    end if;
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    select c.company_id, c.id, c.site_id, 'Sistema', 'system', 'timeline', left(a.title || ' · ' || coalesce(a.detail, ''), 600)
      from public.alerts c where c.id = p_case;
  end loop;
end $function$;

CREATE OR REPLACE FUNCTION public.alert_contacts(p_alert_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
begin
  select * into a from public.alerts where id = p_alert_id;
  if not found or not private.case_can_act(a) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'cover', case when a.attend_how = 'cubre' and private.relief_case_open(a) or a.attend_state = 'cumplido' and a.source <> 'presence' then (
      select jsonb_build_object('id', a.attend_by, 'name', coalesce(a.attend_name, p.full_name), 'phone', p.phone,
                                'state', case a.attend_state when 'cumplido' then 'cubierto' when 'tarde' then 'tarde' else 'en_camino' end,
                                'eta', a.attend_eta, 'since', a.attend_since,
                                'arrived_at', (select ar.happened_at from public.shift_events ar
                                                where ar.event = 'cover_arrived' and ar.ref_id = a.cover_event limit 1))
        from (select 1) x left join public.profiles p on p.id = a.attend_by) end,
    'guard', (select jsonb_build_object('id', p.id, 'name', p.full_name, 'phone', p.phone)
                from public.profiles p where p.id = a.guard_id),
    'due', coalesce((
      select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.full_name, 'phone', p.phone,
                                          'shift_id', sh.id, 'starts_at', sh.starts_at, 'state', st.state,
                                          -- ¿Se ofrece "Cubrir turno" junto a este guarda? Lo dice la dueña, no la pantalla.
                                          'can_cover', private.shift_cover_refusal(sh.id) is null)
                       order by sh.starts_at)
        from public.shifts sh
        join public.profiles p on p.id = sh.guard_id and p.active
        cross join lateral (select private.shift_state(sh.id) ->> 'state' as state) st
       where sh.site_id = a.site_id and not sh.cancelled
         and sh.starts_at <= now() + interval '30 minutes' and sh.ends_at > now()
         and st.state in ('esperando', 'sin_llegada', 'ausente')), '[]'::jsonb),
    'supervisors', coalesce((
      select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.full_name, 'phone', p.phone,
                                          'last_activity_at', private.supervisor_last_activity(p.id))
                       order by p.full_name)
        from public.supervisor_sites ss
        join public.profiles p on p.id = ss.supervisor_id and p.active
       where ss.site_id = a.site_id), '[]'::jsonb));
end $function$;

CREATE OR REPLACE FUNCTION private.relief_coverage_notify()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_guard uuid;
  v_key text := 'relief:' || coalesce(new.shift_id, new.id)::text;
begin
  -- "El relevo no llegó" le suena a quien le toca por su alerta. Aquí, solo lo que se le dice al guarda.
  if tg_op = 'INSERT' and new.kind = 'supervisor' then
    select c.guard_id into v_guard from private.relief_check(new.post_id) c;
    perform private.push_enqueue(v_guard, new.company_id, 'relief_decision', 'Su supervisor viene a cubrir',
      'Espere a que llegue y entréguele el puesto.', v_key || ':supervisor',
      jsonb_build_object('site_id', new.site_id, 'post_id', new.post_id), interval '2 hours');
  elsif tg_op = 'UPDATE' and new.kind = 'stayed' and old.decided_by is null and new.decided_by is not null
        and new.ended_at is null then
    perform private.push_enqueue(new.covering_id, new.company_id, 'relief_decision', 'Siga en el puesto',
      'Su supervisor le pide quedarse hasta que llegue el relevo.', v_key || ':stay',
      jsonb_build_object('site_id', new.site_id, 'post_id', new.post_id), interval '2 hours');
  end if;
  return null;
end $function$;

CREATE OR REPLACE FUNCTION private.supervisor_idle_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record;
  v_id uuid;
  v_open public.alerts%rowtype;
  v_n int := 0;
  v_last timestamptz;
  v_hm text;
  ua record;
  v_site uuid;
  v_sites text;
  v_detail text;
  v_rc int;
begin
  for r in
    select p.id, p.full_name, p.company_id, c.supervisor_idle_minutes as lim
      from public.profiles p join public.companies c on c.id = p.company_id
     where p.role::text = 'supervisor' and p.active
  loop
    v_last := private.supervisor_last_activity(r.id);
    if private.supervisor_sites_on_duty(r.id) > 0
       and coalesce(v_last, '-infinity'::timestamptz) < now() - make_interval(mins => r.lim) then
      v_hm := case when v_last is null then null else private.hora(r.company_id, v_last) end;
      -- El motivo: el aviso más viejo de sus sitios que nadie atendió.
      select a.id, a.case_no, a.title, a.site_id, s.name as site_name into ua
        from public.alerts a
        left join public.sites s on s.id = a.site_id
       where a.company_id = r.company_id and a.case_state in ('open', 'escalated')
         and a.resolved_at is null and a.reviewed_at is null and a.first_response_at is null
         and a.severity in ('red', 'orange') and a.source <> 'panic' and a.site_id is not null
         and a.kind not in ('supervisor_sin_actividad', 'quien_cubria_no_llego')
         and exists (select 1 from public.supervisor_sites ss where ss.supervisor_id = r.id and ss.site_id = a.site_id)
       order by a.created_at limit 1;
      select ss.site_id, string_agg(distinct st.name, ', ') into v_site, v_sites
        from public.supervisor_sites ss
        join public.sites st on st.id = ss.site_id and st.active
        join public.shifts sh on sh.site_id = ss.site_id and not sh.cancelled and sh.starts_at <= now() and sh.ends_at > now()
       where ss.supervisor_id = r.id
       group by ss.site_id order by min(sh.starts_at) limit 1;
      -- Texto en cristiano. El aviso al teléfono ya antepone el nombre del sitio, así que el sitio solo se repite
      -- cuando son varios.
      v_detail := coalesce(r.full_name, 'El supervisor') ||
                  case when v_last is null then ' no ha abierto la app en todo el turno'
                       else ' lleva ' || greatest(1, floor(extract(epoch from (now() - v_last)) / 60))::int ||
                            ' min sin abrir la app (última vez a las ' || v_hm || ')' end ||
                  ' mientras hay guardas en turno' ||
                  case when v_sites like '%,%' then ' en ' || v_sites else '' end ||
                  '. Límite de la empresa: ' || r.lim || ' min.' ||
                  case when ua.id is not null
                       then ' No atendió la alerta' || private.case_ref(ua.case_no) || ' ' || ua.title ||
                            case when ua.site_name is not null then ' en ' || ua.site_name else '' end || '.'
                       else '' end;

      select * into v_open from public.alerts a
       where a.company_id = r.company_id and a.source = 'other' and a.related_guard_id = r.id
         and a.kind = 'supervisor_sin_actividad' and a.reviewed_at is null and a.case_state <> 'closed'
       order by a.created_at limit 1;

      if v_open.id is not null then
        -- Mismo hecho: se suma a su línea de tiempo, no se abre otro número.
        -- Solo se escribe si el sitio o el enlace al aviso sin atender cambian de verdad.
        update public.alerts
           set site_id = coalesce(site_id, ua.site_id, v_site),
               related_alert_id = coalesce(related_alert_id, ua.id),
               detail = case when related_alert_id is null and ua.id is not null then v_detail else detail end
         where id = v_open.id
           and ((site_id is null and coalesce(ua.site_id, v_site) is not null)
                or (related_alert_id is null and ua.id is not null));
        update public.alerts
           set repeat_count = repeat_count + 1, last_repeat_at = now()
         where id = v_open.id and coalesce(last_repeat_at, created_at) <= now() - make_interval(mins => r.lim)
        returning repeat_count into v_rc;
        if v_rc is not null then
          insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
          values (r.company_id, v_open.id, coalesce(v_open.site_id, ua.site_id, v_site), 'Sistema', 'system', 'timeline',
                  'Se repitió (' || v_rc || ' ' || case when v_rc = 1 then 'vez' else 'veces' end || '): sigue sin actividad' ||
                  case when v_hm is null then '.' else ' desde las ' || v_hm || '.' end);
        end if;
      else
        v_id := null;
        select x.id into v_id from private.alert_open(
          p_kind => 'supervisor_sin_actividad', p_company_id => r.company_id, p_site_id => coalesce(ua.site_id, v_site),
          p_source => 'other',
          p_source_id => md5('supidle|' || r.id::text || '|' ||
                    coalesce(v_last::text, to_char(now() at time zone private.photo_tz(), 'YYYY-MM-DD')))::uuid,
          p_severity => 'orange', p_title => 'Supervisor sin actividad: ' || coalesce(r.full_name, 'supervisor'),
          p_detail => v_detail, p_related_guard_id => r.id, p_related_alert_id => ua.id) x;
        if v_id is not null then
          v_n := v_n + 1;
        end if;
      end if;
    else
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = 'El supervisor volvió a estar activo o ya no hay guardas de turno.'
       where company_id = r.company_id and source = 'other' and related_guard_id = r.id
         and kind = 'supervisor_sin_actividad' and reviewed_at is null and case_state <> 'closed';
    end if;
  end loop;
  return v_n;
end $function$;

CREATE OR REPLACE FUNCTION private.shift_location_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v record;
  b record;
  v_n int := 0;
  v_at timestamptz;
  v_name text;
  v_sname text;
  v_hm text;
  v_id uuid;
  v_kind text;
  v_title text;
  v_detail text;
  v_in boolean;
  v_out boolean;
  v_red int;               -- el tiempo rojo de "Guarda sin ubicación" en ese sitio, en segundos
begin
  for v in select * from public.shift_verifications where location_state = 'pending' and created_at > now() - interval '2 days' loop
    v_at := coalesce(v.happened_at, v.created_at);
    select g.full_name, s.name into v_name, v_sname
      from public.profiles g, public.sites s where g.id = v.guard_id and s.id = v.site_id;
    select * into b from public.guard_beats x
     where x.guard_id = v.guard_id and x.site_id = v.site_id and x.happened_at >= v_at and x.inside_site is not null
       and (x.inside_site or not private.site_without_gps(v.site_id) or (select l.enabled from private.presence_rule('outside', v.site_id) l))
     order by x.happened_at limit 1;
    v_in := found and b.inside_site;
    v_out := found and not b.inside_site;
    select l.red_s into v_red from private.presence_rule('gps', v.site_id) l;
    if v_in then
      v_hm := private.hora(v.company_id, b.happened_at);
      update public.shift_verifications set location_state = 'confirmed', within_perimeter = true where id = v.id;
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = 'Confirmado solo: la primera ubicación del guarda (' || v_hm || ') está dentro del perímetro.'
       where source = 'verification' and source_id = v.id and reviewed_at is null;
      v_n := v_n + 1;
    elsif v_out then
      v_hm := private.hora(v.company_id, b.happened_at);
      update public.shift_verifications set location_state = 'outside' where id = v.id;
      v_kind := 'inicio_fuera_del_sitio';
      v_title := 'Inicio de turno fuera del perímetro';
      v_detail := coalesce(v_sname, 'Sitio') || ': ' || coalesce(v_name, 'El guarda') || ' inició turno con selfie y sin GPS; su primera ubicación (' || v_hm
              || ') quedó a ' || coalesce(round(b.distance_m)::text, '?') || ' m, fuera del perímetro.';
      v_n := v_n + 1;
    -- El administrador apagó esa alerta en este sitio: que no haya ubicación es lo normal, no una falta.
    elsif now() - v_at >= make_interval(secs => v_red) and not private.site_without_gps(v.site_id) then
      update public.shift_verifications set location_state = 'timeout' where id = v.id;
      v_kind := 'inicio_sin_ubicacion';
      v_title := 'Inicio de turno sin ubicación (' || round(v_red / 60.0) || ' min)';
      v_detail := coalesce(v_sname, 'Sitio') || ': ' || coalesce(v_name, 'El guarda') || ' inició turno con selfie y sin GPS, y en ' || round(v_red / 60.0) || ' minutos '
              || 'no mandó ninguna ubicación. No se sabe si está en el puesto.';
      v_n := v_n + 1;
    else
      continue;
    end if;
    continue when v_in;
    -- Es el mismo hecho, que empeoró: la naranja cambia de color y sigue en su paso. Si ya no está abierta, nace la roja.
    select a.id into v_id from public.alerts a where a.source = 'verification' and a.source_id = v.id and private.relief_case_open(a);
    if v_id is not null then
      perform private.alert_fact(v_id, v_kind, v_title, v_detail, 'red');
    else
      perform private.alert_open(
        p_kind => v_kind, p_company_id => v.company_id, p_site_id => v.site_id, p_guard_id => v.guard_id, p_source => 'verification',
        p_source_id => md5(v.id::text || case v_kind when 'inicio_fuera_del_sitio' then '|fuera' else '|sinubicacion' end)::uuid,
        p_severity => 'red', p_title => v_title, p_detail => v_detail, p_photo_path => v.photo_path);
    end if;
  end loop;
  return v_n;
end $function$;

CREATE OR REPLACE FUNCTION private.alert_one_case()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  m public.alerts%rowtype;
  v_takes boolean;
begin
  if new.site_id is null or new.source not in ('late_start', 'relief')
     or new.kind = 'puesto_incompleto' then
    return new;
  end if;
  if exists (select 1 from public.alert_merged x where x.source = new.source and x.source_id = new.source_id) then
    return null;                       -- ya agregada a su caso en una vuelta anterior
  end if;
  if exists (select 1 from public.alerts x where x.source = new.source and x.source_id = new.source_id) then
    return new;                        -- la misma alerta de siempre (el insert la ignora)
  end if;
  select * into m from public.alerts a
   where a.site_id = new.site_id and a.source in ('late_start', 'relief')
     and a.resolved_at is null and a.reviewed_at is null and a.case_state <> 'closed'
     and a.created_at > now() - interval '12 hours'
     and (a.post_id = new.post_id
          or ((a.post_id is null or new.post_id is null) and a.source = new.source and a.guard_id = new.guard_id))
     and a.attend_state is distinct from 'cumplido'
     and a.kind <> 'puesto_incompleto'
     and ((new.kind <> 'puesto_no_entregado' and a.kind <> 'puesto_no_entregado')
          or a.guard_id is not distinct from new.guard_id)
   -- Lo que dice que el puesto está solo va al caso que ya lo dice: una sola roja por puesto. Lo demás, al caso de ese guarda.
   -- Toma el caso: si alguien lo está cerrando, espera y aquí ya no aparece, y el aviso nace solo. Juntado a un caso cerrado se perdería.
   order by (private.case_post_empty(new) and private.case_post_empty(a)) desc, (a.guard_id is not distinct from new.guard_id) desc, a.created_at limit 1
     for no key update;
  if not found then
    return new;
  end if;
  -- "Puesto sin guarda" manda sobre cualquier otra cosa que diga el caso: el título siempre dice lo que pasa ahora.
  v_takes := new.severity = 'red' and (m.severity <> 'red' or private.case_post_empty(new) and not private.case_post_empty(m));
  begin
    insert into public.alert_merged (source, source_id, case_alert, title) values (new.source, new.source_id, m.id, new.title);
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (m.company_id, m.id, m.site_id, 'Sistema', 'system', 'timeline',
            -- Si el caso toma el aviso nuevo, en su historial queda lo que decía antes; si no, queda el aviso nuevo.
            left(case when v_takes then 'Antes decía: ' || m.title || coalesce(' · ' || m.detail, '')
                      else new.title || coalesce(' · ' || new.detail, '') end, 600));
    if v_takes then
      perform private.alert_fact(m.id, new.kind, new.title, new.detail, 'red');
    end if;
  exception when others then
    perform private.server_error('alert_one_case', sqlerrm);
    return new;
  end;
  return null;
end $function$;

-- Si que este guarda haya iniciado turno a esa hora termina esta alerta. La única que lo dice: la leen quien la termina
-- (private.late_start_close) y quien la reabre. "No" es que es la suya, pero su puesto sigue vacío: falta que alguien lo reciba. Sin
-- respuesta (null), no es la suya.
create function private.start_ends(a public.alerts, p_guard uuid, p_site uuid, p_at timestamptz)
returns boolean language sql stable security definer set search_path = '' as $$
  select a.post_id is null or not private.case_post_empty(a) or exists (select 1 from private.post_guards(a.post_id) g where g.counts)
   where a.source = 'late_start' and a.guard_id = p_guard and a.site_id = p_site and a.created_at > p_at - interval '24 hours'
     -- Un inicio sin señal entra tarde: vale si la alerta es la que private.start_tick abrió por ese turno.
     and (a.created_at <= p_at or a.source_id in (select md5(private.shift_for(p_guard, p_site, p_at)::text || k)::uuid from unnest(array['|late', '|30']) k))
$$;

CREATE OR REPLACE FUNCTION private.late_start_close(p_guard uuid, p_site uuid, p_at timestamp with time zone)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record;
  v_n int := 0;
  v_note text := 'El guarda inició turno a las ' || private.hora((select s.company_id from public.sites s where s.id = p_site), p_at);
begin
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', v_note || '. Su puesto sigue sin nadie que lo haya recibido.'
    from public.alerts a
   where a.guard_id = p_guard and a.site_id = p_site and a.resolved_at is null and a.case_state <> 'closed'
     and private.start_ends(a, p_guard, p_site, p_at) is false
     and not exists (select 1 from public.alert_messages m where m.alert_id = a.id and m.body like 'El guarda inició turno a las %');
  for r in
    update public.alerts a
       set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema', resolved_note = v_note
     where a.guard_id = p_guard and a.site_id = p_site and a.resolved_at is null and private.start_ends(a, p_guard, p_site, p_at)
    returning a.id, a.company_id, a.site_id
  loop
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, null, 'Sistema', 'system', 'resolved', 'Caso resuelto · ' || v_note);
    v_n := v_n + 1;
  end loop;
  return v_n;
end $function$;

-- Si esta entrega o recepción termina esta alerta. La única que lo dice: la leen quien la termina (private.shift_end_close) y quien la reabre.
create function private.handover_ends(a public.alerts, p_h public.post_handovers)
returns boolean language sql stable security definer set search_path = '' as $$
  select a.source in ('relief', 'late_start') and a.post_id = p_h.post_id and p_h.kind in ('reception', 'delivery')
     and case when p_h.kind = 'reception' and private.case_post_empty(a) then true
                -- El anterior sigue en el puesto: el relevo es otra persona, no él mismo recibiendo otra vez.
                when p_h.kind = 'reception' and private.case_needs_guard(a) then coalesce(private.post_held_since(p_h.actor_id, p_h.post_id) >= p_h.created_at, true)
                when a.source <> 'relief' or a.kind <> 'puesto_no_entregado' and not private.case_post_empty(a) then false
                else exists (
                  select 1 from public.post_handovers h
                    cross join lateral (values (md5(h.id::text || '|noentrego')::uuid), (md5(h.id::text || '|left')::uuid),
                                               (md5(h.id::text || '|left2')::uuid)) k(key)
                   where h.post_id = p_h.post_id and h.kind = 'reception' and h.created_at > now() - interval '15 days'
                     and (h.actor_id = p_h.actor_id) = (p_h.kind = 'delivery')
                     and (a.source_id = k.key
                          or exists (select 1 from public.alert_merged g
                                      where g.case_alert = a.id and g.source = 'relief' and g.source_id = k.key))) end
$$;

CREATE OR REPLACE FUNCTION private.shift_end_close()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  v_who text;
  v_admin boolean;
begin
  if new.kind not in ('reception', 'delivery') then return null; end if;
  select coalesce(full_name, 'otro guarda') into v_who from public.profiles where id = new.actor_id;
  for a in
    select x.* from public.alerts x
     where x.post_id = new.post_id and private.relief_case_open(x)
       and private.handover_ends(x, new)
     order by x.created_at, x.id
     for no key update of x
  loop
    v_admin := private.case_admin_closed(a.id, a.source, a.source_id, a.guard_id) is not null;
    if new.kind = 'delivery' and v_admin then
      -- Su entrega llegó tarde (estaba sin señal): el puesto sigue sin nadie y la falta la decide el administrador.
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline',
              v_who || ' registró la entrega del puesto después de que la administración cerró su turno. El puesto sigue sin guarda.');
    elsif new.kind = 'reception' and a.source = 'relief' and not a.review_pending and not v_admin and private.case_post_empty(a) and exists (
            select 1 from (select l.kind, l.created_at, l.happened_at from public.post_handovers l
                            where l.post_id = new.post_id and l.kind in ('reception', 'delivery') and l.id <> new.id and l.created_at <= new.created_at
                            order by l.created_at desc, l.id desc limit 1) d
             where d.kind = 'delivery' and a.created_at >= d.created_at
               and coalesce(new.happened_at, new.created_at) <= coalesce(d.happened_at, d.created_at) + interval '5 minutes')
          and not private.case_missing_guard(a, new.actor_id) then
      -- Recibió a tiempo, pero su aviso entró tarde (estaba sin señal): el relevo fue a tiempo y no hay falta que decidir,
      -- aunque el caso ya lo tuviera el administrador. La hora ya viene comprobada (private.entry_at); si no se pudo comprobar, es la de llegada.
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = 'Resuelta: ' || v_who || ' recibió el puesto a las ' || private.hora(a.company_id, coalesce(new.happened_at, new.created_at))
                           || ', pero su teléfono no tenía señal y el aviso entró tarde. El relevo fue a tiempo: no hay falta que decidir.'
       where id = a.id;
    elsif new.kind = 'reception' then
      perform private.post_case_filled(a, v_admin, 'Llegó el relevo (' || v_who || '): el puesto ya tiene guarda.', 'Resuelta: llegó el relevo.', v_who, new.actor_id);
    elsif private.case_post_empty(a) and exists (select 1 from private.post_empty(new.post_id)) then
      -- Entregó un puesto que ya estaba solo: sigue solo. La roja no se apaga ni nace otra (R19, un solo caso).
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', v_who || ' registró la entrega del puesto. Sigue sin guarda.');
    else
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified', review_note = 'Resuelta: el guarda entregó el puesto.'
       where id = a.id;
    end if;
    -- El aviso de los 30 min de un turno que ya está en este caso ("El puesto sigue sin guarda") no abre otro.
    if new.kind = 'reception' then
      insert into public.alert_merged (source, source_id, case_alert, title)
      select 'late_start', md5(sh.id::text || '|30')::uuid, a.id, 'El puesto sigue sin guarda (30 min)'
        from public.shifts sh
       where sh.site_id = new.site_id and sh.starts_at > now() - interval '24 hours' and sh.starts_at <= now()
         and ((a.source = 'late_start' and a.source_id = md5(sh.id::text || '|late')::uuid)
              or exists (select 1 from public.alert_merged g
                          where g.case_alert = a.id and g.source = 'late_start' and g.source_id = md5(sh.id::text || '|late')::uuid))
      on conflict do nothing;
    end if;
  end loop;
  return null;
end $function$;

-- ---------------------------------------------------------------- 12. El puesto vacío
-- ¿No queda ningún guarda en el sitio?
create function private.site_unguarded(p_site uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select not exists (select 1 from public.site_posts sp cross join lateral private.post_guards(sp.id) g
                      where sp.site_id = p_site and sp.active and g.counts)
$$;

-- Lo que lee quien recibe la que vuelve: por qué vuelve y quién la había cerrado.
create function private.post_return_text(c public.alerts)
returns text language sql stable security definer set search_path = '' as $$
  select case
    when b.event_id is null then k.place || ' sigue sin guarda y nadie va en camino. ' || k.closer || ' cerró esta alerta a las ' || k.at || '. Mande a alguien.'
    when b.broken_at <= c.closed_at then
      k.place || ' sigue sin guarda. ' || case when b.asked_eta is not null and b.broken_why in ('pide', 'cambio')
        then b.name || ' pidió llegar a las ' || private.hora(c.company_id, b.asked_eta) || ' y nadie ha decidido. ' || k.closer || ' cerró esta alerta a las ' || k.at
             || '. Decida: esperar a ' || b.name || ' o mandar a otra persona.'
        else k.closer || ' cerró esta alerta a las ' || k.at || ' y nadie va en camino. Mande a alguien.' end
    when b.broken_why = 'hora' then b.name || ' iba a llegar a ' || k.place || ' a las ' || private.hora(c.company_id, b.till) || ' y no llegó. ' || k.had || ' Mande a alguien o llame.'
    when b.broken_why = 'no_puede' then b.name || ' avisó que no puede llegar a ' || k.place || '. Motivo: ' || coalesce(b.note, 'no lo dijo') || '. ' || k.had || ' Mande a alguien.'
    when b.broken_why = 'sin_poder' then b.name || ' ya no puede ir a ' || k.place || ': ' || coalesce(b.note, 'su cuenta está desactivada') || '. ' || k.had || ' Mande a alguien.'
    else private.commit_ask_text(b.event_id, null, coalesce(w.name, b.name), b.name, coalesce(w.till, b.till), b.asked_eta, b.note, b.by_name, k.place) || ' ' || k.had end
    from (select coalesce((select sp.name from public.site_posts sp where sp.id = c.post_id), 'El puesto') as place,
                 coalesce(c.closed_name, 'Una persona') as closer, private.hora(c.company_id, c.closed_at) as at,
                 coalesce(c.closed_name, 'Una persona') || ' había cerrado esta alerta a las ' || private.hora(c.company_id, c.closed_at) || '.' as had) k
    left join lateral (select x.*, e.actor_name as by_name, e.shift_id, e.happened_at from private.post_broken(c.site_id, c.post_id, c.created_at) x
                         join public.shift_events e on e.id = x.event_id) b on true
    -- Al que reemplazó, si fue un cambio: su nombre y la hora que había prometido.
    left join lateral (select p.name, p.till from public.shift_events e cross join lateral private.cover_promise(e.id) p
                        where b.broken_why = 'cambio' and e.event = 'covered' and e.shift_id = b.shift_id and e.happened_at < b.happened_at
                        order by e.happened_at desc limit 1) w on true
$$;

create or replace function private.post_empty_check(p_post uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  e record;
  c public.alerts%rowtype;
  v_closed public.alerts%rowtype;  -- la que cerró una persona con el problema vivo
  v_just public.alerts%rowtype;
  b record;
  p record;
  v_rel uuid;
  v_key uuid;
  v_kind text;
  v_detail text;
  v_new boolean;
begin
  select * into e from private.post_empty(p_post);
  c := private.post_empty_case(p_post);
  if e.reason is null then
    if c.id is not null then perform private.post_guard_back(p_post, c); end if;
    return false;
  end if;
  select sp.id, sp.site_id, st.company_id into p from public.site_posts sp join public.sites st on st.id = sp.site_id
   where sp.id = p_post;
  if not found then return false; end if;
  v_kind := case when private.site_unguarded(p.site_id) then 'sitio_sin_guarda' else 'puesto_sin_guarda' end;
  if c.id is not null then
    perform private.outside_to_case(g.guard_id, c.site_id, c.id, 'Su puesto quedó sin guarda: sigue en el caso "Puesto sin guarda".')
       from private.post_guards(p_post) g where g.reception_id is not null and not g.counts;
    -- Ya tiene su alerta: si suena, a quién y si alguien la lleva lo deciden sus dueñas. Aquí solo si cambió cuántos quedan en el sitio.
    if c.kind <> v_kind and 'sitio_sin_guarda' in (c.kind, v_kind) then
      perform private.alert_fact(c.id, v_kind, 'Puesto sin guarda', e.detail || case when v_kind = 'sitio_sin_guarda' then ' No queda ningún guarda en el sitio.' else '' end);
    end if;
    return false;
  end if;
  if e.reason = 'gone' then v_just := private.outside_justified(e.guard_id, p_post, e.since); end if;
  if e.alert_at > now()
     -- El supervisor justificó esta misma salida ("hace una ronda por la calle"): vale el plazo del sitio, igual que si cerrara la roja.
     or e.reason = 'gone' and v_just.closed_at + make_interval(mins => private.closed_alert_minutes(v_just.site_id)) > now() then
    return false;
  end if;

  -- El candado de submit_handover y duty_end. Si alguien está recibiendo ahora mismo, se mira en la próxima vuelta.
  if not private.posts_lock(array[p_post], false) then return false; end if;
  select * into e from private.post_empty(p_post);
  if e.reason is null then return false; end if;
  v_detail := e.detail || case when v_kind = 'sitio_sin_guarda' then ' No queda ningún guarda en el sitio.' else '' end;

  v_closed := private.post_closed_case(p_post, e.guard_id);
  if exists (select 1 from private.post_on_way(p.site_id, p_post) o where not o.late)
     -- Alguien va a tiempo y este puesto ya tuvo su alerta: la cerrada lo espera a él, y una abierta ya lo dice. Sin ninguna de las dos, el
     -- puesto quedó vacío antes de que llegara quien iba: ese hecho es nuevo y suena, porque quien va cuenta al llegar (R17).
     and (v_closed.id is not null
          or exists (select 1 from public.alerts a where a.post_id = p_post and a.source in ('relief', 'late_start') and private.relief_case_open(a)
                        and a.attend_how = 'cubre' and private.alert_hold(a) is not null)) then
    return false;
  end if;
  -- Quien iba no cumplió y todavía no está escrito: lo escribe private.alert_commit, sube el paso y vuelve a llamar aquí.
  if v_closed.id is not null and exists (select 1 from private.post_on_way(p.site_id, p_post) o left join public.shift_cover_eta t on t.event_id = o.event_id
                                          where o.late and t.broken_at is null) then
    return false;
  end if;
  if v_closed.id is not null then
    -- Cerrarla vale los minutos del sitio, salvo que después quien iba no haya cumplido: entonces vuelve ya.
    select * into b from private.post_broken(p.site_id, p_post, v_closed.closed_at);
    if b.event_id is null and now() < v_closed.closed_at + make_interval(mins => private.closed_alert_minutes(p.site_id)) then return false; end if;
    v_detail := private.post_return_text(v_closed);
    v_rel := v_closed.id;
  end if;
  v_rel := coalesce(v_rel, v_just.id);
  -- La misma ausencia ya tuvo su alerta y esa terminó, o el guarda volvió y se fue otra vez con el caso abierto: la siguiente lleva otra
  -- llave, una por cada vez. Con el caso abierto, alert_one_case la suma a él.
  v_key := e.key;
  loop
    c := private.relief_case(v_key);
    exit when c.id is null;
    v_key := md5(v_key::text || '|' || c.id::text || '|' || coalesce(extract(epoch from coalesce(c.closed_at, c.reviewed_at, c.resolved_at))::bigint::text, ''))::uuid;
  end loop;

  perform private.alert_open(
    p_kind => v_kind, p_company_id => p.company_id, p_site_id => p.site_id, p_post_id => p_post,
    p_guard_id => case when e.reason <> 'cover' then e.guard_id end, p_source => 'relief', p_source_id => v_key,
    p_severity => 'red', p_title => 'Puesto sin guarda',
    p_detail => case when v_closed.id is null then coalesce(private.closed_alert_note(v_rel), '') else '' end || v_detail,
    p_related_alert_id => v_rel);
  v_new := found;
  c := private.relief_case(v_key);  -- la nueva, o el caso abierto del puesto al que se sumó (alert_one_case)
  if c.id is null then return false; end if;
  if not v_new and v_rel is not null then
    update public.alerts set related_alert_id = v_rel where id = c.id and id <> v_rel and related_alert_id is null;
  end if;
  perform private.outside_to_case(g.guard_id, c.site_id, c.id, 'Su puesto quedó sin guarda: sigue en el caso "Puesto sin guarda".')
     from private.post_guards(p_post) g where g.reception_id is not null and not g.counts;
  return true;
end $$;

CREATE OR REPLACE FUNCTION private.post_case_filled(a alerts, p_fault boolean, p_what text, p_note text, p_who text, p_by uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  -- Ya la tenía el administrador, solo él la cierra (como cuando quien iba a cubrir no llegó) o falta alguien que no llegó: deja de sonar,
  -- pero lo decide él (R15, R19). Si no, se cierra sola.
  if a.source = 'late_start' or a.review_pending or p_fault or a.case_state = 'escalated' or private.case_admin_only(a) or private.case_missing_guard(a, p_by) then
    perform private.fault_to_decide(a.id, p_what || ' Falta decidir si fue falta.', p_who);
    -- El puesto ya lo tiene otro: a quien iba no se le espera más, y queda escrito quién lo tiene de verdad.
    if a.attend_state is distinct from 'cumplido' and (a.attend_state is not null or a.case_state = 'escalated') then
      perform private.alert_commit('cubierto', a.id, p_who => p_by, p_note => p_who);
    end if;
  else
    update public.alerts set reviewed_at = now(), review_outcome = 'justified', review_note = p_note where id = a.id;
  end if;
end $function$;

-- Las alertas abiertas que ya dicen que ese puesto está solo. La que ya terminó y solo espera la decisión de la falta no cuenta.
CREATE FUNCTION private.post_empty_cases(p_post uuid)
 RETURNS SETOF alerts
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select a.* from public.alerts a
   where a.post_id = p_post and a.case_state <> 'closed' and a.reviewed_at is null and a.resolved_at is null
     and a.source in ('relief', 'late_start') and a.attend_state is distinct from 'cumplido' and private.case_post_empty(a)
$function$;

CREATE OR REPLACE FUNCTION private.post_empty_case(p_post uuid)
 RETURNS alerts
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select a from private.post_empty_cases(p_post) a order by a.created_at, a.id limit 1
$function$;

CREATE OR REPLACE FUNCTION private.post_guard_back(p_post uuid, a alerts)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  g record;
  v_now record;  -- lo que pasa ahora: hecho, título y color
  v_name text;
  v_post text;
  v_end timestamptz;  -- la hora a la que debía llegar el relevo
begin
  -- Alguien va en camino: no suena, y él sigue decidiendo.
  if a.attend_how = 'cubre' and exists (select 1 from private.post_on_way(a.site_id, p_post) o where not o.late) then return; end if;
  -- Volvió quien cubría.
  perform private.cover_fills_post(k.event_id) from private.post_cover(p_post) k where k.left_at is null;
  if found then return; end if;
  -- Dentro del sitio y reportando después de la alerta. Si había callado, con regularidad: un latido suelto no es volver.
  select x.guard_id, x.ends_at into g
    from private.post_guards(p_post) x
    join public.guard_presence gp on gp.guard_id = x.guard_id and gp.site_id = a.site_id
   where x.reception_id is not null and x.counts and x.gone_since is null and gp.inside_site and gp.last_beat_at >= a.created_at
     and (a.detail like '%está fuera del sitio desde%'
          or private.beats_steady(x.guard_id, (select l.orange_s from private.presence_rule('silent', a.site_id) l)))
   order by x.since desc limit 1;
  if g.guard_id is null then return; end if;
  select coalesce(full_name, 'El guarda') into v_name from public.profiles where id = g.guard_id;
  select c.ends_at into v_end from private.relief_check(p_post) c;
  if a.source = 'late_start' and a.guard_id is distinct from g.guard_id then
    select coalesce(max(sh.starts_at), v_end) into v_end from public.shifts sh
     where sh.guard_id = a.guard_id and sh.site_id = a.site_id and not sh.cancelled and sh.starts_at <= now() and sh.ends_at > now();
  end if;
  if v_end <= now() then
    -- Volvió el de antes, pero el relevo sigue sin llegar: el caso sigue abierto y dice eso. Se escribe una sola vez, porque desde aquí
    -- ya no dice que el puesto está solo; si se va otra vez, private.post_empty_check lo vuelve a poner en rojo.
    select sp.name into v_post from public.site_posts sp where sp.id = p_post;
    select t.kind, t.title, t.sev into v_now from (values
        (1, a.source = 'late_start' and v_end <= now() - interval '30 minutes',
            'relevo_sigue_sin_llegar', left('El relevo no llegó (30 min): ' || v_name || ' sigue en el puesto', 200), 'red'),
        (2, a.source = 'relief' and v_end <= now() - interval '60 minutes'
            and exists (select 1 from public.shift_coverages k where k.post_id = p_post and k.ended_at is null and k.decided_by is null),
            'relevo_sin_decision', 'El relevo no llegó (1 hora sin decisión)', 'red'),
        (3, true, 'relevo_no_llego', 'El relevo no llegó', 'orange')) t(ord, applies, kind, title, sev) where t.applies order by t.ord limit 1;
    perform private.alert_fact(a.id, v_now.kind, v_now.title,
      v_post || ': el relevo debía llegar a las ' || private.hora(a.company_id, v_end) || '. ' || v_name || ' volvió y sigue en el puesto.', v_now.sev);
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', v_name || ' volvió al sitio. El relevo sigue sin llegar.');
  else
    perform private.post_case_filled(a, private.case_admin_closed(a.id, a.source, a.source_id, a.guard_id) is not null,
      v_name || ' volvió al sitio: el puesto ya tiene guarda.', 'Resuelta: ' || v_name || ' volvió al sitio.', v_name, g.guard_id);
  end if;
end $function$;

CREATE OR REPLACE FUNCTION private.duty_end(p_reception uuid, p_reason text, p_actor uuid, p_at timestamp with time zone, p_note text, p_log text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  h public.post_handovers%rowtype;
  v_post text;
  v_name text;
  v_shift uuid;
  v_empty boolean;
  v_title text;
  v_kind text := 'puesto_sin_guarda';
  v_key uuid;
  v_detail text;
  v_new boolean := false;
  c public.alerts%rowtype;
begin
  select * into h from public.post_handovers where id = p_reception and kind = 'reception';
  if not found then return null; end if;
  -- El mismo candado que toma submit_handover: una entrega o un relevo al mismo tiempo pasa antes o después, no a la vez.
  perform private.posts_lock(array[h.post_id]);
  select name into v_post from public.site_posts where id = h.post_id;
  -- ¿Sigue siendo su último movimiento en el sitio? Si ya entregó, cambió de puesto o volvió a recibir, no hay nada que cerrar.
  if exists (select 1 from public.post_handovers x
              where x.site_id = h.site_id and x.actor_id = h.actor_id and x.kind in ('reception', 'delivery')
                and (x.created_at, x.id) > (h.created_at, h.id)) then
    return null;
  end if;
  insert into public.post_holder_ends (company_id, site_id, post_id, reception_id, guard_id, reason, by_guard_id, ended_at, note)
  values (h.company_id, h.site_id, h.post_id, h.id, h.actor_id, p_reason, p_actor, p_at, p_note)
  on conflict (reception_id) do nothing;
  if not found then return null; end if;

  select coalesce(full_name, 'El guarda') into v_name from public.profiles where id = h.actor_id;
  insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
  values (gen_random_uuid(), h.company_id, h.site_id, h.post_id, null, 'Sistema', null, 'relevo',
          v_name || ' dejó ' || v_post || ': ' || p_log || '.', p_at);

  -- El turno que se cierra es el último que empezó mientras tenía el puesto (aunque ya haya pasado su hora de fin);
  -- si no hay ninguno, el que toca por la hora. No es una entrega del guarda: va como 'manual', con quién y por qué.
  select sh.id into v_shift from public.shifts sh
   where sh.guard_id = h.actor_id and sh.site_id = h.site_id and not coalesce(sh.cancelled, false)
     and sh.starts_at <= p_at and sh.ends_at > h.created_at
   order by sh.starts_at desc limit 1;
  v_shift := coalesce(v_shift, private.shift_for(h.actor_id, h.site_id, p_at, interval '4 hours'));
  perform private.shift_apply(v_shift, 'delivered', 'manual', p_at, p_actor, p_note, null,
                              md5(h.id::text || '|' || p_reason)::uuid, h.actor_id, h.site_id);

  -- Si se había quedado porque no llegó el relevo, ese tramo termina aquí (igual que al entregar).
  update public.shift_coverages set ended_at = greatest(p_at, started_at)
   where post_id = h.post_id and ended_at is null and covering_id = h.actor_id and kind = 'stayed';

  -- Siempre queda UN caso donde el administrador decide si fue falta:
  --   puesto sin nadie     → roja "Puesto sin guarda" YA, con la llave del fin de turno ('|left'): no se duplica. Al llegar el
  --                          relevo deja de sonar y, si lo cerró el administrador, queda "por decidir" (shift_end_close);
  --   queda otro guarda    → solo la falta, "por decidir" (duty_fault_case), y solo si lo cerró el administrador.
  v_empty := not exists (select 1 from private.post_guards(h.post_id) g where g.counts);
  if not v_empty then
    if p_reason <> 'admin_closed' then return jsonb_build_object('empty', false); end if;
    return jsonb_build_object('empty', false, 'alert', private.duty_fault_case(h.id));
  end if;
  v_title := 'Puesto sin guarda';
  if private.site_unguarded(h.site_id) then v_kind := 'sitio_sin_guarda'; end if;
  v_detail := v_post || ': ' || v_name || ' ya no tiene el puesto. ' || p_note || '. Nadie tiene el puesto. '
              || case when v_kind = 'sitio_sin_guarda' then 'No queda ningún guarda en el sitio. ' else '' end || 'Confirme quién cubre.';

  v_key := md5(h.id::text || '|left')::uuid;
  -- El puesto ya puede tener su roja (se fue antes de que lo cerraran): es ese caso. Lo toma antes de juntarle nada, y lo vuelve a leer:
  -- si alguien lo cerró mientras esperaba, abajo nace otra.
  c := private.post_empty_case(h.post_id);
  if c.id is null then c := private.relief_case(v_key); end if;
  if c.id is not null then
    select * into c from public.alerts x where x.id = c.id for no key update;
    insert into public.alert_merged (source, source_id, case_alert, title)
    select 'relief', v_key, c.id, v_title where not (c.source = 'relief' and c.source_id = v_key) on conflict do nothing;
  end if;
  if c.id is not null and not private.relief_case_open(c) then
    -- Una persona ya cerró ese caso. La falta ya se decidió, pero un puesto solo no se queda sin alerta: nace otra.
    v_key := md5(h.id::text || '|left2')::uuid;
    c := null;
  end if;
  if c.id is null then
    v_new := true;
    perform private.alert_open(
      p_kind => v_kind, p_company_id => h.company_id, p_site_id => h.site_id, p_post_id => h.post_id,
      p_guard_id => h.actor_id, p_source => 'relief', p_source_id => v_key, p_severity => 'red', p_title => v_title,
      p_detail => v_detail);
    c := private.relief_case(v_key);
  end if;

  if c.source = 'relief' and c.source_id = v_key and v_new then
    null;  -- nació aquí, con su título, su texto y su primer aviso
  else
    -- Es un caso que ya estaba abierto (el mismo, o uno al que alert_one_case lo juntó: "El relevo no llegó", "El guarda no
    -- ha iniciado su turno"…). Lo que decía ya no es verdad: toma el título y el texto de ahora y lo anterior queda en su historial.
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (c.company_id, c.id, c.site_id, 'Sistema', 'system', 'timeline', left(v_name || ': ' || p_note, 600));
    if c.detail is distinct from v_detail then  -- si alert_one_case ya lo cambió, ya quedó escrito allá
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (c.company_id, c.id, c.site_id, 'Sistema', 'system', 'timeline', left('Antes decía: ' || c.title || coalesce(' · ' || c.detail, ''), 600));
    end if;
    if c.post_id is null then update public.alerts set post_id = h.post_id where id = c.id; end if;
    -- Está solo otra vez: es rojo. Si empeoró, suena; si alguien ya va en camino, lo sigue esperando (private.alert_fact).
    perform private.alert_fact(c.id, v_kind, v_title, v_detail, 'red');
    -- El caso era de OTRO guarda (el que no llegó): la falta de este se decide en el suyo, no a nombre del otro.
    if p_reason = 'admin_closed' and c.guard_id is distinct from h.actor_id then perform private.duty_fault_case(h.id); end if;
  end if;
  select * into c from public.alerts where id = c.id;
  return jsonb_build_object('empty', true, 'alert', case when private.alert_unattended(c) then 'red' else 'open' end);
end $function$;

CREATE OR REPLACE FUNCTION public.sites_attention()
 RETURNS TABLE(site_id uuid, unanswered integer, oldest_minutes integer, escalated integer, open_cases integer, held integer)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select x.site_id, sum(x.unanswered)::int, max(x.oldest_minutes)::int, sum(x.escalated)::int, sum(x.open_cases)::int, sum(x.held)::int
  from (
    -- Regla de hoy (interruptor apagado)
    select a.site_id,
           count(*) filter (where private.alert_unattended(a)
                              and a.created_at > now() - interval '48 hours') as unanswered,
           coalesce(floor(extract(epoch from now() - min(a.created_at) filter (
             where private.alert_unattended(a)
               and a.created_at > now() - interval '48 hours')) / 60), 0) as oldest_minutes,
           count(*) filter (where a.escalated_auto and private.alert_unattended(a)
                              and a.created_at > now() - interval '48 hours') as escalated,
           count(*) as open_cases,
           count(*) filter (where a.case_state = 'escalated') as held
      from public.alerts a
     where a.site_id is not null and a.case_state in ('open', 'escalated')
       and a.reviewed_at is null
       and a.created_at > now() - interval '7 days'
       and not private.new_alert_engine(a.company_id)
     group by a.site_id
    union all
    -- Motor nuevo (interruptor encendido): el mismo estado único que usan las demás pantallas
    select a.site_id,
           count(*) filter (where g in ('actuar_ya', 'hoy') and a.case_state <> 'escalated'),
           coalesce(floor(extract(epoch from now() - min(a.created_at) filter (
             where g in ('actuar_ya', 'hoy') and a.case_state <> 'escalated')) / 60), 0),
           count(*) filter (where g in ('actuar_ya', 'hoy') and a.case_state = 'escalated'),
           count(*) filter (where g is not null),
           count(*) filter (where a.case_state = 'escalated' and g is not null)
      from public.alerts a
     cross join lateral (select private.alert_group(a) as g) s
     where a.site_id is not null and a.case_state <> 'closed'
       and private.new_alert_engine(a.company_id)
     group by a.site_id
  ) x
  group by x.site_id
$function$;

CREATE OR REPLACE FUNCTION public.supervisors_status(p_company uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  -- Operador de monitoreo y administrador de empresa: su empresa. Solo el súper admin (sin empresa) usa la elegida.
  v_company uuid := coalesce(private.monitor_company(), (select p.company_id from public.profiles p where p.id = v_uid), p_company);
  v_limit int;
begin
  if v_company is null or not coalesce(private.is_admin_of(v_company) or private.monitor_company() = v_company, false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select supervisor_idle_minutes into v_limit from public.companies where id = v_company;
  return jsonb_build_object('limit_minutes', v_limit, 'supervisors', coalesce((
    select jsonb_agg(x order by (x ->> 'idle')::boolean desc, (x ->> 'unanswered')::int desc, x ->> 'name')
    from (
      select jsonb_build_object(
        'id', p.id, 'name', p.full_name,
        'sites', coalesce((select jsonb_agg(st.name order by st.name) from public.supervisor_sites ss
                            join public.sites st on st.id = ss.site_id and st.active
                           where ss.supervisor_id = p.id), '[]'::jsonb),
        'on_duty_sites', private.supervisor_sites_on_duty(p.id),
        'last_activity_at', private.supervisor_last_activity(p.id),
        'idle_minutes', case when private.supervisor_last_activity(p.id) is null then null
                             else floor(extract(epoch from now() - private.supervisor_last_activity(p.id)) / 60)::int end,
        'idle', private.supervisor_sites_on_duty(p.id) > 0
                and coalesce(private.supervisor_last_activity(p.id), '-infinity'::timestamptz) < now() - make_interval(mins => v_limit),
        'unanswered', (select count(*) from public.alerts a
                        where a.company_id = v_company and a.case_state in ('open', 'escalated')
                          and private.alert_unattended(a) and a.site_id is not null
                          and exists (select 1 from public.supervisor_sites ss where ss.supervisor_id = p.id and ss.site_id = a.site_id))::int
      ) as x
      from public.profiles p
     where p.company_id = v_company and p.role::text = 'supervisor' and p.active
    ) q), '[]'::jsonb));
end $function$;

CREATE OR REPLACE FUNCTION public.supervisor_overview()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_role text := private.user_role()::text;
  v_co uuid := coalesce(private.user_company(), private.monitor_company());
  v_out jsonb;
begin
  if v_role is null or v_role not in ('supervisor', 'company_admin', 'super_admin', 'monitoreo') then
    raise exception 'no autorizado' using errcode = '42501';
  end if;

  select coalesce(jsonb_agg(x order by x ->> 'name'), '[]'::jsonb) into v_out
  from (
    select jsonb_build_object(
      'id', s.id,
      'name', s.name,
      'mine', q.quien = 'manager',
      'status', s.status,
      'active', s.active,
      'review_note', s.review_note,
      'address', s.address,
      'visitor_control', s.visitor_control,
      -- Último que recibió cada puesto activo y no lo ha entregado (15 días).
      'on_duty', private.site_on_duty(s.id),
      'posts', (select count(*) from public.site_posts sp where sp.site_id = s.id and sp.active),
      'next_shift', (
        select jsonb_build_object('name', p.full_name, 'starts_at', sh.starts_at, 'phone', p.phone)
          from public.shifts sh
          left join public.profiles p on p.id = sh.guard_id
         where sh.site_id = s.id and not coalesce(sh.cancelled, false)
           and sh.starts_at > now() and sh.starts_at < now() + interval '24 hours'
         order by sh.starts_at limit 1),
      -- Motor nuevo encendido en la empresa: el número sale de la función única (mismo número en todas las pantallas).
      'pending_alerts', case when private.new_alert_engine(s.company_id) then (
        select coalesce(sum(c.numero), 0) from private.alert_counts(s.company_id, r.papel, (select auth.uid()), s.id) c)
      else (
        select count(*) from public.alerts a
         where a.site_id = s.id and private.alert_color(a) in ('red', 'orange')
           and a.reviewed_at is null and a.case_state <> 'escalated'
           and (case when a.guard_id is not null then a.case_state = 'open' and not (a.review_pending and a.resolved_at is not null)
                     else (a.response_kind is null or a.response_kind = 'text'
                           or (a.guard_reply_at is not null and (a.response_at is null or a.guard_reply_at > a.response_at))) end)
           and a.created_at > now() - interval '7 days') end,
      'pending_red', case when private.new_alert_engine(s.company_id) then (
        select coalesce(sum(c.numero_rojo), 0) from private.alert_counts(s.company_id, r.papel, (select auth.uid()), s.id) c)
      else (
        select count(*) from public.alerts a
         where a.site_id = s.id and private.alert_color(a) = 'red'
           and a.reviewed_at is null and a.case_state <> 'escalated'
           and (case when a.guard_id is not null then a.case_state = 'open' and not (a.review_pending and a.resolved_at is not null)
                     else (a.response_kind is null or a.response_kind = 'text'
                           or (a.guard_reply_at is not null and (a.response_at is null or a.guard_reply_at > a.response_at))) end)
           and a.created_at > now() - interval '7 days') end,
      'missing_emergency', nullif(concat_ws(' y ',
         case when not exists (select 1 from public.site_emergency_numbers n where n.site_id = s.id and n.active and n.kind = 'police') then 'Policía' end,
         case when not exists (select 1 from public.site_emergency_numbers n where n.site_id = s.id and n.active and n.kind = 'fire') then 'Bomberos' end), ''),
      'punctuality', private.site_punctuality(s.id),
      'photo_24h', (
        select jsonb_build_object(
                 'done', count(*) filter (where t.status = 'done'),
                 'missed', count(*) filter (where t.status in ('expired', 'cannot_leave') and t.reviewed_at is null
                                  and coalesce((select ps.enabled from public.photo_settings ps where ps.site_id = s.id), false)),
                 'enabled', coalesce((select ps.enabled from public.photo_settings ps where ps.site_id = s.id), false))
          from public.photo_tasks t
         where t.site_id = s.id and t.notify_at > now() - interval '24 hours' and t.notify_at <= now()),
      'inside', case when s.visitor_control and q.quien = 'manager' then (
        select count(*) from public.access_entries e
         where e.site_id = s.id and e.exited_at is null and e.entered_at > now() - interval '24 hours') end
    ) as x
    from public.sites s
    -- Una sola pregunta por sitio (el "offset 0" evita que se repita en cada dato que la usa).
    cross join lateral (select private.site_role(s.id) as quien offset 0) q
    -- Con qué papel se cuentan sus alertas, en las palabras de private.alert_counts.
    cross join lateral (select case when q.quien = 'monitor' then 'monitoreo' when v_role = 'supervisor' then 'supervisor' else 'admin' end as papel) r
    where (v_role = 'super_admin' or s.company_id = v_co)
      and (q.quien = 'manager' or (q.quien = 'monitor' and s.active and s.status = 'approved'))
  ) t;
  return v_out;
end $function$;

CREATE OR REPLACE FUNCTION public.alert_catalog()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_role text := private.user_role()::text;
begin
  if v_role is null or v_role not in ('company_admin', 'super_admin') then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
             'kind', r.kind, 'label', r.label, 'level', r.level, 'enabled', r.enabled, 'can_disable', r.can_disable,
             'alarm', r.alarm, 'timer_label', r.timer_label, 'today_min', r.today_min,
             'floor_min', r.floor_min, 'super_floor_min', r.super_floor_min, 'max_min', r.max_min,
             'steps', (select coalesce(jsonb_agg(jsonb_build_object('step', s.step, 'audience', s.audience, 'minutes', s.minutes,
                                                                    'parallel', s.parallel, 'floor_min', s.floor_min, 'super_floor_min', s.super_floor_min, 'max_min', s.max_min)
                                                 order by s.step), '[]'::jsonb)
                         from public.alert_alarm_steps s where r.alarm and s.kind = private.alert_row(r.kind, r.level)))
           order by r.sort, r.kind), '[]'::jsonb)
      from public.alert_rules r where r.kind not in ('otro', 'roja', 'naranja'));
end $function$;

CREATE OR REPLACE FUNCTION public.set_alert_escalation(p_minutes integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  raise exception 'Ahora los tiempos se cambian en cada sitio: abra la ficha del sitio, "A quién le suena y cuándo".' using errcode = '22023';
end $function$;

CREATE OR REPLACE FUNCTION private.monitor_gap_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  c record;
  g public.monitor_gaps%rowtype;
  u uuid;
  n int := 0;
begin
  for c in select id, name from public.companies where active and monitoring_required and private.module_on(id, 'monitoreo') loop
    begin
      select * into g from public.monitor_gaps where company_id = c.id and ended_at is null;
      if exists (select 1 from private.monitor_on_duty(c.id)) then
        if found then
          update public.monitor_gaps set ended_at = now() where id = g.id;
          insert into public.monitor_events (company_id, kind, detail)
          values (c.id, 'gap_closed', round(extract(epoch from now() - g.started_at) / 60)::text || ' min');
          update public.alerts
             set reviewed_at = now(), review_outcome = 'justified',
                 review_note = 'Ya hay monitoreo de turno (estuvo ' || round(extract(epoch from now() - g.started_at) / 60) || ' min sin nadie).'
           where company_id = c.id and source = 'other' and source_id = g.id and reviewed_at is null and case_state <> 'closed';
        end if;
      else
        if not found then
          insert into public.monitor_gaps (company_id) values (c.id);
          insert into public.monitor_events (company_id, kind) values (c.id, 'gap_open');
          n := n + 1;
        else
          if g.warned_at is null and g.started_at < now() - interval '2 minutes' then
            update public.monitor_gaps set warned_at = now() where id = g.id;
            for u in select id from public.profiles
                      where company_id = c.id and role = 'monitoreo' and active loop
              perform private.push_enqueue(u, c.id, 'monitor_gap', '¿Sigue ahí, monitoreo?',
                'No hay nadie de turno en monitoreo. Inicie turno o confirme su presencia.',
                'gap_warn:' || g.id::text || ':' || u::text, jsonb_build_object('gap_id', g.id), interval '30 minutes');
            end loop;
          end if;
          if g.alerted_at is null and g.started_at < now() - interval '5 minutes' then
            update public.monitor_gaps set alerted_at = now() where id = g.id;
            -- Naranja y sin sitio: un solo aviso a los administradores (su fila en public.alert_alarm_steps)
            perform private.alert_open(
              p_kind => 'sin_monitoreo', p_company_id => c.id, p_source => 'other', p_source_id => g.id, p_severity => 'orange',
              p_title => 'Sin monitoreo',
              p_detail => 'Nadie está de turno en monitoreo desde hace más de 5 minutos. Los pánicos van a supervisores y administración.',
              p_repeat_fails => true);
          end if;
        end if;
      end if;
    exception when others then
      raise warning 'monitor_gap_tick %: %', c.id, sqlerrm;
    end;
  end loop;
  return n;
end $function$;


-- ¿Se puede mandar a alguien a este puesto? También cuando una persona cerró su alerta y el puesto sigue vacío: cerrarla no pone a nadie ahí,
-- y hasta que vuelva a sonar lo que toca es justamente mandar a alguien.
CREATE OR REPLACE FUNCTION private.cover_allowed(p_site uuid, p_post uuid, p_guard uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (select 1 from private.cover_alerts(p_site, p_post, p_guard))
      or exists (select 1 from public.alerts a where a.site_id = p_site and a.source = 'relief' and private.relief_case_open(a)
                    and (a.post_id = p_post and a.kind = 'puesto_incompleto' or p_post is null and private.case_needs_guard(a)))
      or exists (select 1 from public.shift_coverages c where c.post_id = p_post and c.ended_at is null)
      or exists (select 1 from private.post_cover(p_post))
      or private.post_needs_guard(p_post) and (private.post_closed_case(p_post)).id is not null
$function$;

-- ---------------------------------------------------------------- 13. Los minutos de un sitio
-- ¿A quién le suena y a los cuántos minutos, en este sitio? Una línea por tipo: lo que lee la ficha del sitio.
-- wait_* es lo que tiene cada uno antes de que suba; at_*, el minuto en que le suena, contado desde que nace.
create function public.site_alert_steps(p_site uuid)
returns table (kind text, label text, color text, own boolean, changeable boolean, source text, first_who text,
               wait_supervisor int, wait_monitoreo int, at_monitoreo int, at_admin int,
               def_supervisor int, def_monitoreo int, min_supervisor int, max_supervisor int, min_monitoreo int, max_monitoreo int)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform private.timing_site_company(p_site);
  return query
  with k as (
    select r.kind, r.label, r.sort, case r.level when 'red' then 'roja' else 'naranja' end as color,
           private.alert_row(r.kind, r.level) as fila, private.alert_row(r.kind, r.level) = r.kind as own
      from public.alert_rules r where r.alarm and r.kind not in ('panic', 'otro')
  ), s as (
    select k.*, count(*) filter (where not a.parallel) > 1 as changeable, min(a.step) as first_step, string_agg(a.audience, ',' order by a.step) filter (where a.parallel) as same_time,
           max(a.minutes) filter (where a.step = 1) as d1, max(a.minutes) filter (where a.step = 2) as d2,
           ceil(max(a.floor_min) filter (where a.step = 1))::int as f1, floor(max(a.max_min) filter (where a.step = 1))::int as x1,
           ceil(max(a.floor_min) filter (where a.step = 2))::int as f2, floor(max(a.max_min) filter (where a.step = 2))::int as x2
      from k join public.alert_alarm_steps a on a.kind = k.fila
     group by k.kind, k.label, k.sort, k.color, k.fila, k.own
  ), t as (
    select s.*, o.m1 as o1, o.m2 as o2, c.m1 as c1, c.m2 as c2
      from s
      left join lateral (select max(z.minutes) filter (where z.step = 1) as m1, max(z.minutes) filter (where z.step = 2) as m2
                           from public.site_alert_timing z where z.site_id = p_site and z.kind = s.kind) o on true
      left join lateral (select max(z.minutes) filter (where z.step = 1) as m1, max(z.minutes) filter (where z.step = 2) as m2
                           from public.site_alert_timing z where z.site_id = p_site and z.kind = s.fila and not s.own) c on true
  )
  select t.kind, t.label, t.color, t.own, t.changeable,
         case when t.o1 is not null then 'tipo' when t.c1 is not null then 'color' else 'fabrica' end,
         concat_ws(',', (array['supervisor', 'monitoreo', 'admin'])[t.first_step], t.same_time),
         w.a, w.b, w.a, w.a + w.b, t.d1, t.d2, t.f1, t.x1, t.f2, t.x2
    from t cross join lateral (select coalesce(t.o1, t.c1, t.d1) as a, coalesce(t.o2, t.c2, t.d2) as b) w
   order by t.sort, t.kind;
end $$;

-- La única que cambia los minutos de un sitio. Sin minutos, vuelve a los de fábrica.
create function public.set_site_alert_steps(p_site uuid, p_kind text, p_supervisor int, p_monitoreo int)
returns text language plpgsql security definer set search_path = '' as $$
declare
  v_co uuid := private.timing_site_company(p_site);
  o record;
  n record;
begin
  if p_kind = 'panic' then
    raise exception 'Los tiempos del pánico son fijos: suena de inmediato al supervisor y a monitoreo.' using errcode = '22023';
  end if;
  select * into o from public.site_alert_steps(p_site) s where s.kind = p_kind;
  if not found then raise exception 'Ese tipo de alerta no existe o no suena.' using errcode = '22023'; end if;
  if not o.changeable then
    raise exception '"%" avisa una sola vez: no tiene minutos que cambiar.', o.label using errcode = '22023';
  end if;
  if (p_supervisor is null) <> (p_monitoreo is null) then
    raise exception 'Escriba los dos tiempos: los del supervisor y los de monitoreo.' using errcode = '22023';
  end if;
  if p_supervisor is null then
    delete from public.site_alert_timing t where t.site_id = p_site and t.kind = p_kind;
  else
    if p_supervisor not between o.min_supervisor and o.max_supervisor then
      raise exception 'El supervisor debe tener entre % y % minutos antes de que suba.', o.min_supervisor, o.max_supervisor using errcode = '22023';
    end if;
    if p_monitoreo not between o.min_monitoreo and o.max_monitoreo then
      raise exception 'Monitoreo debe tener entre % y % minutos antes de que suba.', o.min_monitoreo, o.max_monitoreo using errcode = '22023';
    end if;
    insert into public.site_alert_timing (site_id, kind, step, minutes) values (p_site, p_kind, 1, p_supervisor), (p_site, p_kind, 2, p_monitoreo)
    on conflict (site_id, kind, step) do update set minutes = excluded.minutes;
  end if;
  select * into n from public.site_alert_steps(p_site) s where s.kind = p_kind;
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_co, (select auth.uid()), 'site_alert_steps',
          p_kind || ' sitio ' || p_site::text || ': ' || o.wait_supervisor || '/' || o.wait_monitoreo || ' -> ' || n.wait_supervisor || '/' || n.wait_monitoreo
          || ' min' || case when p_supervisor is null then ' (de fábrica)' else '' end);
  return n.label || ': suena al supervisor de inmediato, a monitoreo a los ' || n.at_monitoreo || ' min y a la administración a los ' || n.at_admin || '.';
end $$;

-- ---------------------------------------------------------------- 14. Un solo reloj
do $$
declare r record;
begin
  for r in select * from (values ('alarm-repeat', null, null), ('attend-tick', null, null), ('case-escalate', null, null),
                                 ('alert-ladder', '* * * * *', 'select private.alert_old_settle(); select private.alert_ladder_tick()')) j(name, every, cmd) loop
    if exists (select 1 from cron.job where jobname = r.name) then perform cron.unschedule(r.name); end if;
    if r.cmd is not null then perform cron.schedule(r.name, r.every, r.cmd); end if;
  end loop;
end $$;

-- ---------------------------------------------------------------- 15. Lo viejo, hasta la migración 3
-- Una acción que se quedó esperando mientras esto se publica termina con su texto viejo. Lo que ese texto llama sigue existiendo y le
-- contesta con la regla nueva; lo que ese texto escribe lo pone al día la tarea de
-- la escalera, antes de decidir a quién le suena. La 3 espera a que terminen todas y lo borra.

-- A quién avisaba: ahora, el supervisor del sitio; y a quien esta misma acción ya le avisó, no se le repite.
create or replace function private.alert_recipients(p_company uuid, p_site uuid)
returns setof uuid language sql stable security definer set search_path = '' as $$
  select u from unnest(private.step_people(p_company, p_site, 1)) u
   where not exists (select 1 from public.push_outbox o where o.user_id = u and o.created_at = now())
$$;
create or replace function private.alert_ring_audience(p_alert uuid)
returns setof uuid language sql stable security definer set search_path = '' as $$
  select distinct u from public.alerts a cross join lateral private.alert_alarm_plan(a.id) p cross join lateral unnest(p.who) u
   where a.id = p_alert and p.step <= a.step
$$;
-- Subía por su cuenta: sube la dueña.
create or replace function private.alert_auto_escalate(p_alert uuid, p_note text, p_push_title text, p_push_body text)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  perform private.alert_climb(p_alert, 'tiempo');
  return true;
end $$;
-- Pasaba al administrador la que nadie podía oír: ya la hizo sonar la dueña al nacer.
create or replace function private.alert_escalate_unreachable(p_alert uuid)
returns boolean language sql stable security definer set search_path = '' as $$ select false $$;
-- El texto viejo de la foto, después de cambiar el hecho (que ahora ya hace sonar la alerta), le avisa además a quien la pidió. Si a esa
-- persona ya le sonó por esta misma acción, ese segundo aviso no sale. Lo demás de esta función, el pánico incluido, queda igual.
create or replace function private.push_enqueue(p_user uuid, p_company uuid, p_kind text, p_title text, p_body text, p_key text,
                                                p_data jsonb default '{}'::jsonb, p_ttl interval default interval '30 minutes')
returns void language sql security definer set search_path = '' as $$
  insert into public.push_outbox (user_id, company_id, kind, title, body, data, dedupe_key, expires_at, subject_id)
  select p_user, p_company, p_kind, left(p_title, 120), left(coalesce(p_body, ''), 400),
         coalesce(p_data, '{}'::jsonb), p_key, now() + p_ttl,
         case when s.id ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then s.id::uuid end
    from (select coalesce(p_data ->> 'alert_id', p_data ->> 'event_id') as id) s
   where p_user is not null
     and not (p_key like 'photo_out:%' and exists (select 1 from public.push_outbox o where o.user_id = p_user and o.created_at = now()
                                                     and o.subject_id::text = s.id and o.data ? 'ring'))
  on conflict (dedupe_key) do nothing
$$;
-- "Va a cubrir" y "queda libre" a administración y monitoreo: ya no se mandan. Queda el aviso a la persona de la que se habla, y a quien va
-- se le dice como ahora, a dónde y hasta qué hora lo esperan.
create or replace function private.cover_notify(p_event uuid, p_company uuid, p_kind text, p_title text, p_body text, p_site uuid, p_shift uuid,
                                                p_skip uuid default null, p_also uuid default null)
returns void language sql security definer set search_path = '' as $$
  select private.push_enqueue(p_also, p_company, 'alert',
           left(case p_kind when 'mark' then '🚗 Usted va a cubrir ' || (select s.name from public.sites s where s.id = p_site) else p_title end, 120),
           case p_kind when 'mark' then 'Lo mandaron a cubrir ' || coalesce((select sp.name from public.site_posts sp where sp.id = private.shift_post(p_shift)), 'el sitio')
                                        || '. Lo esperan a las ' || private.hora(p_company, (select m.till from private.cover_promise(p_event) m))
                                        || '. Su llegada se marca sola al entrar al sitio.' else p_body end,
           'cover_' || p_kind || ':' || p_event::text || ':' || p_also::text, jsonb_build_object('site_id', p_site, 'shift_id', p_shift), interval '12 hours')
$$;
-- Quien iba deja de ir: lo decide la dueña de la promesa. Sin nota solo ponía al día lo que se muestra, y eso ya lo hace el reloj.
create or replace function private.cover_alert_sync(p_site uuid, p_post uuid, p_note text default null, p_title text default null, p_actor uuid default null,
                                                    p_actor_name text default null, p_actor_role text default null)
returns integer language plpgsql security definer set search_path = '' as $$
declare v_ev uuid;
begin
  if p_note is null then return 0; end if;
  select e.id into v_ev from public.shift_events e
    join public.shift_events n on n.event = 'cover_ended' and n.ref_id = e.id
   where e.site_id = p_site and e.event = 'covered' and private.shift_post(e.shift_id) is not distinct from p_post
   order by n.created_at desc, n.id desc limit 1;
  return case when private.alert_commit(case when (select e.covered_by from public.shift_events e where e.id = v_ev) = p_actor then 'no_puede' else 'sin_poder' end,
                                        p_event => v_ev, p_note => regexp_replace(p_note, '^.*? que no puede llegar a cubrir .*?: ', ''), p_by => p_actor) = 'suena'
              then 1 else 0 end;
end $$;
create or replace function private.cover_link(p_ev uuid, p_shift uuid, p_eta timestamptz, p_note text, p_same boolean)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform private.cover_link(p_ev, p_shift, p_eta, p_note, case when p_same then p_ev end);
end $$;

-- ¿Una alerta abierta quedó como la escalera la puede dejar? No mira qué cambió ni quién escribió: solo cómo está.
create function private.alert_settled(a public.alerts)
returns boolean language sql stable security definer set search_path = '' as $$
  select a.source = 'panic' or a.case_state = 'closed' or a.resolved_at is not null or a.reviewed_at is not null or (
    -- Su color es el suyo, no el amarillo de antes.
    a.attend_orig_sev is null and a.severity = private.alert_true_color(a)
    -- Quien se comprometió dice cómo y hasta cuándo.
    and (a.attend_state is null or a.attend_state not in ('en_camino', 'tomada', 'en_sitio', 'tarde') or a.attend_how is not null and a.attend_eta is not null)
    -- La promesa de cubrir es la misma en las columnas de ahora, en las de la app anterior y en el envío.
    and case when a.attend_state = 'cumplido' then a.cover_state is null or a.cover_state = 'cubierto' or a.source = 'presence'
             when a.attend_state is null or a.attend_how is distinct from 'cubre' then a.cover_state is null
             else a.cover_state is not null and a.cover_state <> 'cubierto' and a.cover_by is not distinct from a.attend_by
                  and (a.attend_state = 'en_sitio' or a.cover_state = a.attend_state)
                  and exists (select 1 from public.shift_events e where e.id = a.cover_event and e.event = 'covered' and e.covered_by is not distinct from a.attend_by)
                  and (a.attend_state <> 'en_camino' or (select m.till from private.cover_promise(a.cover_event) m) is not distinct from a.attend_eta) end
    -- Con administración va en el último paso, y en el último paso está con administración si su fila tiene más de uno. La que pasó sola lo dice.
    and case when a.case_state = 'escalated' then a.step is not distinct from 3 and (a.escalated_auto or a.escalated_by is not null or a.escalated_name is distinct from 'Sistema')
             else a.step is distinct from 3 or (select count(distinct q.grp) from private.alert_alarm_plan(a.id) q) <= 1 end)
$$;

-- Deja como la escalera las deja las abiertas que no lo están. Una acción que se quedó esperando mientras esto se publica termina con su
-- texto viejo, y escribe como antes. La llaman tres: esta migración al final, la primera parte de la tarea de la escalera en cada vuelta, y la 3, cuando ya no queda ningún texto viejo. La 4 la borra.
-- No abre, no cierra, no hace sonar, y no toca un pánico ni una cerrada. Quién va lo dice el envío, no las columnas.
create function private.alert_old_settle(p_alert uuid default null, p_wait boolean default false)
returns integer language plpgsql security definer set search_path = '' as $$
declare
  a public.alerts%rowtype;
  w record;
  m record;
  v_id uuid;
  v_ev uuid;
  v_state text;
  v_n int := 0;
begin
  for v_id in select x.id from public.alerts x
               where (p_alert is null or x.id = p_alert) and x.source <> 'panic' and x.case_state <> 'closed' and x.resolved_at is null and x.reviewed_at is null
                 and not private.alert_settled(x)
               order by x.created_at, x.id loop
    begin
      if p_wait then select * into a from public.alerts x where x.id = v_id for no key update;
      else select * into a from public.alerts x where x.id = v_id for no key update skip locked; end if;
      continue when a.id is null or private.alert_settled(a);

      a.severity := private.alert_true_color(a); a.attend_orig_sev := null;
      if a.cover_state = 'cubierto' and a.attend_state is distinct from 'cumplido' then
        a.attend_state := 'cumplido'; a.attend_how := 'cubre'; a.attend_by := a.cover_by; a.attend_name := a.cover_name;
        a.attend_since := coalesce(a.cover_since, a.attend_since, now());
      elsif a.attend_state is distinct from 'cumplido' and (a.cover_state is not null or a.attend_how = 'cubre') then
        -- Primero quien va a tiempo, y entre ellos el que ya estaba anotado; si nadie va, lo que pasó con el anotado.
        select o.* into w from private.post_on_way(a.site_id, a.post_id) o where not o.late order by (o.event_id is not distinct from a.cover_event) desc limit 1;
        v_ev := coalesce(w.event_id, a.cover_event);
        select q.* into m from private.cover_promise(v_ev) q;
        v_state := case when w.event_id is not null then 'en_camino'
                        when exists (select 1 from public.shift_events x where x.event = 'cover_arrived' and x.ref_id = v_ev) and private.cover_open(v_ev) then 'cumplido'
                        when m.event_id is not null and not m.valid and (a.cover_state = 'tarde' or a.attend_state = 'tarde' or private.cover_open(v_ev)) then 'tarde' end;
        if v_state is null then
          a.attend_state := null; a.attend_how := null; a.attend_by := null; a.attend_name := null; a.attend_eta := null; a.attend_note := null;
          a.cover_state := null;
        else
          a.attend_since := case when a.attend_by is not distinct from m.user_id and a.attend_state = v_state then a.attend_since else coalesce(a.cover_since, now()) end;
          a.attend_state := v_state; a.attend_how := 'cubre'; a.attend_by := m.user_id; a.attend_name := m.name; a.attend_eta := m.till; a.attend_note := m.note;
          a.cover_state := case v_state when 'cumplido' then 'cubierto' else v_state end;
          a.cover_event := v_ev; a.cover_by := m.user_id; a.cover_name := m.name;
          a.cover_shift := (select e.shift_id from public.shift_events e where e.id = v_ev);
          a.cover_eta := m.till; a.cover_failed := a.cover_failed or v_state = 'tarde';
        end if;
      elsif a.attend_state in ('en_camino', 'tomada', 'en_sitio', 'tarde') then
        a.attend_how := coalesce(a.attend_how, 'va'); a.attend_eta := coalesce(a.attend_eta, now() + interval '15 minutes');
      end if;
      if a.case_state = 'escalated' then
        if a.step is distinct from 3 then a.step := 3; a.step_since := coalesce(a.escalated_at, now()); end if;
        a.escalated_auto := a.escalated_auto or a.escalated_by is null and a.escalated_name = 'Sistema';
      elsif a.case_state = 'open' and a.step = 3 and (select count(distinct q.grp) from private.alert_alarm_plan(a.id) q) > 1 then
        a.case_state := 'escalated'; a.escalated_at := coalesce(a.step_since, now()); a.escalated_name := 'Sistema'; a.escalated_auto := true;
      end if;
      update public.alerts x
         set severity = a.severity, attend_orig_sev = null, attend_state = a.attend_state, attend_how = a.attend_how, attend_by = a.attend_by,
             attend_name = a.attend_name, attend_eta = a.attend_eta, attend_since = a.attend_since, attend_note = a.attend_note, cover_failed = a.cover_failed,
             cover_state = a.cover_state, cover_event = a.cover_event, cover_shift = a.cover_shift, cover_by = a.cover_by, cover_name = a.cover_name,
             cover_eta = a.cover_eta, step = a.step, step_since = a.step_since, case_state = a.case_state, escalated_at = a.escalated_at,
             escalated_name = a.escalated_name, escalated_auto = a.escalated_auto
       where x.id = a.id returning x.* into a;
      v_n := v_n + 1;
      if not private.alert_settled(a) and not exists (select 1 from public.app_errors x where x.area = 'alert_old_settle' and x.message like '%' || a.id::text) then
        perform private.server_error('alert_old_settle', 'no quedó como la escalera la puede dejar: ' || a.id::text);
      end if;
    exception when others then
      if not exists (select 1 from public.app_errors x where x.area = 'alert_old_settle' and x.message like '%' || v_id::text) then
        perform private.server_error('alert_old_settle', left(sqlerrm, 300) || ' · ' || v_id::text);
      end if;
    end;
  end loop;
  return v_n;
end $$;
revoke all on function private.alert_settled(public.alerts) from public, anon, authenticated;
revoke all on function private.alert_old_settle(uuid, boolean) from public, anon, authenticated;

-- ---------------------------------------------------------------- 16. Al publicar
-- Una empresa con otro tiempo: sus sitios lo conservan (la mitad en las rojas, como hoy), dentro del mínimo y el máximo.
create function pg_temp.sitios_con_su_tiempo() returns void language plpgsql as $$
begin
  insert into public.site_alert_timing (site_id, kind, step, minutes)
  select s.id, k.kind, a.step, case a.step when 1 then least(a.max_min, greatest(a.floor_min, case k.kind when 'roja' then ceil(c.alert_escalation_minutes / 2.0)
                                                                                                         else c.alert_escalation_minutes end))::int
                                           else a.minutes end
    from public.companies c join public.sites s on s.company_id = c.id
    cross join (values ('roja'), ('naranja')) k(kind)
    join public.alert_alarm_steps a on a.kind = k.kind and a.step in (1, 2)
   where c.alert_escalation_minutes <> 15;
  insert into public.audit_log (company_id, action, detail)
  select c.id, 'site_alert_steps', 'Los tiempos de alertas pasan a cada sitio. Tenía ' || c.alert_escalation_minutes || ' min para el supervisor: sus '
         || (select count(*) from public.sites s where s.company_id = c.id) || ' sitios lo conservan.'
    from public.companies c where c.alert_escalation_minutes <> 15;
end $$;

-- Las abiertas: recuperan su color, quien las llevaba sigue con su hora y cada una queda en el paso que le toca. Sin avisar otra vez.
create function pg_temp.abiertas_en_su_paso() returns void language plpgsql as $$
declare
  a public.alerts%rowtype;
  p record;
  v_step int;
  v_since timestamptz;
  v_until timestamptz;
  v_mins int;
  v_groups int;
begin
  for a in select * from public.alerts x where x.source <> 'panic' and x.case_state <> 'closed' and x.resolved_at is null and x.reviewed_at is null
            order by x.created_at, x.id for no key update loop
    continue when a.severity not in ('red', 'orange') or a.step is not null;

    select count(distinct q.grp) into v_groups from private.alert_alarm_plan(a.id) q;
    v_step := null;
    if a.case_state = 'escalated' then
      v_step := 3; v_since := coalesce(a.escalated_at, a.created_at);
    else
      -- Los minutos corren desde que nació y hasta que alguien la tomó.
      v_since := a.created_at;
      v_until := case when a.attend_state in ('en_camino', 'tomada', 'en_sitio', 'cumplido') then coalesce(a.attend_since, now()) else now() end;
      for p in select q.grp, max(q.minutes) as minutes from private.alert_alarm_plan(a.id) q where q.hears group by q.grp order by q.grp loop
        exit when v_step is not null and (v_mins is null or v_since + make_interval(mins => v_mins) > v_until);
        if v_step is not null then v_since := v_since + make_interval(mins => v_mins); end if;
        v_step := p.grp; v_mins := p.minutes;
      end loop;
    end if;
    -- Si nadie puede oír, la toma el reloj cuando alguien se conecte.
    continue when v_step is null;
    update public.alerts x set step = v_step, step_since = v_since where x.id = a.id;
    if v_step = 3 and v_groups > 1 and a.case_state = 'open' then
      update public.alerts x set case_state = 'escalated', escalated_at = now(), escalated_name = 'Sistema', escalated_auto = true where x.id = a.id;
      insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role, note)
      values (a.company_id, a.id, a.site_id, a.guard_id, 'auto_escalated', 'Sistema', 'system', 'Pasó sola a administración: nadie la atendió a tiempo.');
    end if;
  end loop;
end $$;

select pg_temp.sitios_con_su_tiempo();

-- ---------------------------------------------------------------- 17. Quién puede llamar a cada una
-- public.alert_card y public.sites_attention corren con el permiso de quien mira: solo contesta si esa alerta suena.
grant execute on function private.alert_unattended(public.alerts) to authenticated;
do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'private' and p.proname in (
              'step_people', 'alert_first_people', 'alert_row', 'alert_alarm_plan', 'alert_next', 'alert_climbs_to', 'alert_hold', 'alert_climb', 'alert_nobody', 'cover_promise',
              'post_closed_case', 'post_broken', 'step_of', 'alert_commit', 'alert_commit_write', 'commit_ask_text', 'commit_can_wait', 'commit_decides_text',
              'cover_failed_open', 'alert_shift', 'alert_problem', 'alert_who_goes', 'cover_ends', 'handover_ends', 'start_ends', 'shift_at_post', 'post_empty_cases', 'alert_ladder_tick', 'alert_repeats', 'alert_goes_straight', 'site_unguarded',
              'post_return_text', 'cover_off_who', 'cover_off_text', 'cover_off_notify', 'cover_moved', 'cover_at_tap',
              'cover_decides', 'cover_next', 'cover_link', 'alert_cause_ended') loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
  end loop;
  for f in select unnest(array['public.site_alert_steps(uuid)', 'public.set_site_alert_steps(uuid, text, int, int)', 'public.my_cover_off()',
                               'public.my_cover_off_close(uuid)']::regprocedure[])
           union select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = 'cover_delay' loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end $$;

-- ---------------------------------------------------------------- Tocar una alerta no choca con quien guarda algo en ella
-- Pruebas: supabase/tests/dos_conexiones/abrir_caso_a_la_vez.sh (C301, C302,
-- C307 y C308), supabase/tests/numero_de_caso.sql (C303, C304) y supabase/tests/una_regla_un_dueno.sql (C305, C309).
--
-- Causa: quien guarda una nota, un evento o una lectura de una alerta protege su llave mientras termina. La alerta se tomaba en el
-- modo que espera por la llave aunque nadie se la cambia, por dos puertas:
--   1. "for update" en 25 funciones;
--   2. el índice del número de caso, que cubría también las alertas sin número: así el número era parte de la llave.
-- Si quien guardaba la nota volvía a tocar la alerta, las dos acciones se esperaban una a la otra y la base cortaba a una.
-- Corrección: la alerta se toma en el modo de los puestos y los sitios, "for no key update", y el índice cubre solo las que tienen
-- número. Dos acciones que toman la misma alerta se siguen esperando igual que antes.
--
-- De las 25, 15 ya se rehicieron arriba o se borraron. En las 10 que siguen cambia esa frase y nada más; en public.case_close, además, los dos
-- mensajes de quién puede cerrarla. El texto viejo y el nuevo conviven: entre ellos se esperan igual que hoy.

create or replace function private.alarm_repeat_tick() returns integer
language plpgsql security definer set search_path to '' as $$
declare
  r record;
  v_n int := 0;
begin
  for r in
    select a.id
      from public.alerts a
      left join private.alarm_rings g on g.subject_id = a.id
     where a.case_state <> 'closed' and a.resolved_at is null -- solo para no recorrer el historial; la regla es la de abajo
       and private.alarm_repeats(a)
       and coalesce(g.last_ring_at, a.created_at) <= now() - make_interval(mins => private.alarm_repeat_minutes())
     order by a.created_at
     limit 200
     for no key update of a skip locked
  loop
    begin
      -- Si el escalón se quedó sin nadie que reciba, sube: subir ya avisa, no se suena dos veces en la misma vuelta.
      if not private.alert_escalate_unreachable(r.id) then
        perform private.alert_ring(r.id);
      end if;
      v_n := v_n + 1;
    exception when others then
      perform private.server_error('alarm_repeat_tick', sqlerrm);
    end;
  end loop;
  return v_n;
end $$;

create or replace function private.alert_cause_end(p_alert uuid, p_from timestamptz, p_to timestamptz) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  a public.alerts%rowtype;
  v_kind text;
  v_from timestamptz;
  v_site text;
  v_name text;
begin
  select * into a from public.alerts where id = p_alert for no key update;
  if a.id is null or a.cause_ended_at is not null or a.reviewed_at is not null or a.resolved_at is not null
     or a.case_state = 'closed' or p_to is null then
    return false;
  end if;
  v_kind := private.alert_kind(a);
  v_from := least(coalesce(p_from, a.created_at), p_to);
  select s.name into v_site from public.sites s where s.id = a.site_id;
  select p.full_name into v_name from public.profiles p where p.id = a.guard_id;
  update public.alerts
     set cause_from = v_from, cause_ended_at = p_to, cause_hold = not private.alert_needs_person(p_alert),
         detail = coalesce(v_site, 'Sitio') || ': ' || coalesce(v_name, 'El guarda') || ' · '
                  || private.return_span(a.company_id, v_kind, v_from, p_to) || ' · volvió sola.'
   where id = p_alert;
  insert into public.alert_returns (alert_id, company_id, site_id, guard_id, kind, from_at, to_at)
  values (a.id, a.company_id, a.site_id, a.guard_id, v_kind, v_from, p_to);
  return true;
end $$;


create or replace function private.attend_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record;
  u uuid;
  v_n int := 0;
  v_site text;
  v_body text;
  v_hm text;
  v_title text;
begin
  for r in
    select a.id, a.company_id, a.site_id, a.guard_id, a.title, a.attend_state, a.attend_name, a.attend_eta,
           a.attend_since, a.attend_arrived_at, a.case_state
      from public.alerts a
     where a.attend_state in ('en_camino', 'tomada', 'en_sitio') and a.attend_eta <= now()
       and a.resolved_at is null and a.case_state <> 'closed'
       and a.cover_state is distinct from 'cubierto' -- el puesto ya tiene quien lo cubra: solo falta decidir
       and not private.alert_cause_over(a) -- la causa terminó: el plazo de quien la tomó no la sube
       and a.created_at > now() - interval '48 hours'
     order by a.attend_eta
     limit 100
     for no key update of a skip locked
  loop
    v_hm := private.hora(r.company_id, r.attend_eta);
    v_body := case r.attend_state
      when 'en_camino' then 'Vuelve a rojo: ' || coalesce(r.attend_name, 'quien iba') || ' dijo que llegaba a las ' || v_hm
                            || ' y no marcó "Llegué al sitio". Pasó al administrador y a monitoreo.'
      when 'en_sitio' then 'Vuelve a rojo: ' || coalesce(r.attend_name, 'quien llegó') || ' llegó al sitio y la alerta sigue sin resolverse a las '
                           || v_hm || '. Pasó al administrador y a monitoreo.'
      else 'Vuelve a rojo: ' || coalesce(r.attend_name, 'quien la tomó') || ' la tomó y nadie la resolvió antes de las '
           || v_hm || '. Pasó al administrador y a monitoreo.' end;
    update public.alerts
       set severity = 'red', attend_state = 'tarde', attend_orig_sev = null,
           case_state = 'escalated', escalated_at = now(), escalated_name = 'Sistema', escalated_auto = true
     where id = r.id;
    insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role, note)
    values (r.company_id, r.id, r.site_id, r.guard_id, 'auto_escalated', 'Sistema', 'system', v_body);
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, 'Sistema', 'system', 'escalated', v_body);
    if r.site_id is not null then
      insert into public.site_log (id, company_id, site_id, author_name, author_label, category, body, happened_at)
      values (gen_random_uuid(), r.company_id, r.site_id, 'Sistema', 'Sistema', 'respuesta',
              left(r.title || ' · ' || v_body, 2000), now());
    end if;
    begin
      select s.name into v_site from public.sites s where s.id = r.site_id;
      v_title := '🔴 Vuelve a rojo: ' || left(r.title, 70);
      for u in select p.id from public.profiles p
                where p.company_id = r.company_id and p.active and p.role::text in ('company_admin', 'monitoreo') loop
        perform private.push_enqueue(u, r.company_id, 'alert', v_title,
          coalesce(v_site || ' · ', '') || v_body,
          'attend_late:' || r.id::text || ':' || u::text || ':' || extract(epoch from r.attend_since)::bigint::text,
          jsonb_build_object('site_id', r.site_id, 'alert_id', r.id), interval '12 hours');
      end loop;
    exception when others then
      raise warning 'attend_tick push: %', sqlerrm;
    end;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $function$;

create or replace function private.case_escalate_tick()
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  r record;
  v_n int := 0;
begin
  for r in
    select a.id,
           case when a.severity = 'red' then greatest(5, ceil(c.alert_escalation_minutes / 2.0)::int)
                else c.alert_escalation_minutes end as mins,
           exists (select 1 from public.supervisor_sites ss
                    join public.profiles p on p.id = ss.supervisor_id and p.active
                   where ss.site_id = a.site_id) as has_sup
      from public.alerts a
      join public.companies c on c.id = a.company_id
     where a.case_state = 'open' and a.resolved_at is null and a.first_response_at is null
       and a.severity in ('red', 'orange') and a.source <> 'panic'
       and a.kind <> 'supervisor_sin_actividad' and not private.alert_once(a)
       and not private.alert_cause_over(a) -- la causa terminó: la escalera está congelada
       and a.created_at > now() - interval '12 hours'
       and greatest(a.created_at, coalesce((select max(m.created_at) from public.alert_messages m
                                             where m.alert_id = a.id and m.author_role = 'guard'), a.created_at))
           <= now() - make_interval(mins => case when a.severity = 'red'
                                                 then greatest(5, ceil(c.alert_escalation_minutes / 2.0)::int)
                                                 else c.alert_escalation_minutes end)
     order by a.created_at
     limit 100
     for no key update of a skip locked
  loop
    if private.alert_auto_escalate(r.id,
         case when r.has_sup
              then 'Supervisor sin responder: nadie atendió en ' || r.mins || ' minutos. Pasó al administrador y a monitoreo.'
              else 'Sin supervisor asignado a este sitio y nadie atendió en ' || r.mins || ' minutos. Pasó al administrador y a monitoreo.' end,
         '⏱ Supervisor sin responder (' || r.mins || ' min): ',
         case when r.has_sup then 'El supervisor no la atendió. Atiéndela tú.' else 'Sitio sin supervisor. Atiéndela tú.' end) then
      v_n := v_n + 1;
    end if;
  end loop;
  return v_n;
end $$;



;

create or replace function private.entry_scan_add(p_id uuid, p_user uuid, p_site uuid, p_shift uuid, p_what text, p_mode text, p_at timestamp with time zone, p_photo text, p_entry jsonb, p_tap timestamp with time zone, p_sure boolean, p_late text default NULL::text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  s public.sites%rowtype;
  p public.profiles%rowtype;
  v_dist real;
  v_fix timestamptz;
  v_far real;
  v_did text;
  v_text text;
  v_open uuid;
  v_n int;
begin
  select * into s from public.sites where id = p_site;
  select * into p from public.profiles where id = p_user;
  select l.dist, l.fix_at into v_dist, v_fix from private.entry_last(p_site, p_entry, p_at, p_tap) l;
  insert into private.site_entry_scans (id, company_id, site_id, user_id, shift_id, what, mode, happened_at, photo_path, distance_m, fix_at, clock_bad, late)
  values (p_id, s.company_id, p_site, p_user, p_shift, p_what, p_mode, p_at, p_photo, v_dist, v_fix, not p_sure, p_late)
  on conflict (id) do nothing;
  if not found then return; end if;
  v_did := coalesce(p.full_name, 'Alguien') || case p_what when 'cover' then ' llegó a cubrir' else ' inició turno' end || ' a las ' || private.hora(s.company_id, p_at);

  if p_mode <> 'qr' then
    v_text := v_did || case p_mode when 'old_app' then ' con una versión de la app que no sabe escanear el QR de la entrada: pídale actualizarla.'
                else ' y no pudo leer el QR de la entrada' || case when p_photo is null then ' (la cámara no abrió: no hay foto).' else ' (tomó una foto de la entrada).' end end
              || ' Teléfono: ' || private.entry_place_text(v_dist, v_fix, p_at) || '. ' || case when p_late is null then 'La llegada vale; revise' else 'Su aviso entró cuando ' || p_late || '. Revise' end || ' que el QR esté puesto y se lea.';
    -- Un QR dañado es un solo problema del sitio: mientras la alerta siga abierta, las llegadas se suman a ella.
    select a.id into v_open from public.alerts a
     where a.site_id = p_site and a.source = 'other' and a.kind = 'llego_sin_qr' and a.case_state <> 'closed'
       and a.reviewed_at is null and a.resolved_at is null order by a.created_at limit 1 for no key update;
    if v_open is not null then
      update public.alerts set repeat_count = repeat_count + 1, last_repeat_at = now() where id = v_open;
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (s.company_id, v_open, p_site, 'Sistema', 'system', 'timeline', left('Otra vez: ' || v_text
                || case when p_photo is not null then ' La foto está en la ficha del sitio, en "QR de la entrada".' else '' end, 600));
    else
      perform private.entry_alert_open(s, p, md5('entry_no_qr|' || p_id::text)::uuid, 'llego_sin_qr', 'Llegó sin leer el QR', v_text, p_photo);
    end if;
  end if;

  -- ¿Pudo llegar? Lo que falta desde el borde del sitio, descontando 100 m de error (o el que diga el teléfono), a más de 80 km/h no se recorre.
  v_far := v_dist - s.radius_m - greatest(coalesce((p_entry -> 'last' ->> 'acc')::real, 0), 100);
  if v_far > 0 and v_far / greatest(extract(epoch from p_at - v_fix), 1) > 80 / 3.6 then
    perform private.entry_alert_open(s, p, md5('entry_far|' || p_id::text)::uuid, 'llegada_no_cuadra', 'La llegada no cuadra',
      v_did || ' en la entrada, pero su teléfono dice: ' || private.entry_place_text(v_dist, v_fix, p_at)
        || '. Desde ahí no pudo llegar a tiempo. Revise si estuvo en el sitio; si alguien tiene una foto del QR, cámbielo.', p_photo);
  end if;
end $$;


create or replace function private.panic_finish(p_id uuid, p_step text default 'todo', p_wait boolean default true)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  t private.panic_todo%rowtype;
  e public.panic_events%rowtype;
  a public.alerts%rowtype;
  v_no integer;
  v_err text;
  v_numbered boolean;
begin
  -- Si otra llamada lo está terminando en este momento, no se hace dos veces.
  select * into t from private.panic_todo where event_id = p_id for update skip locked;
  if not found then
    return not exists (select 1 from private.panic_todo where event_id = p_id);
  end if;
  select * into e from public.panic_events where id = p_id;

  if p_step in ('todo', 'avisos') then
    -- Atendido o cerrado: ya no hay a quién hacerle sonar la primera ola.
    if e.closed_at is null and e.attended_at is null then
      if e.push_sent_at is null then
        -- La cadena nunca sonó (falló al guardar). También lo reintenta panic_admin_tick: se toma la fila del pánico
        -- y se vuelve a mirar, para que no suene dos veces si los dos relojes coinciden.
        begin
          select * into e from public.panic_events where id = p_id for update;
          if e.push_sent_at is null and e.closed_at is null and e.attended_at is null then
            perform private.panic_ring(p_id, 'first');
          end if;
        exception when others then
          v_err := 'aviso a la cadena: ' || sqlerrm;
        end;
      end if;
      if t.peers_at is null and v_err is null then
        begin
          perform private.panic_ring(p_id, 'peers');
          -- Calcular a quién le suena tarda. Si mientras tanto alguien lo atendió o lo cerró, esa sirena llegaría
          -- después del aviso de "ya lo atienden": se deshace solo este paso y se da por hecho.
          if exists (select 1 from public.panic_events x
                      where x.id = p_id and (x.attended_at is not null or x.closed_at is not null)) then
            raise exception 'ya atendido' using errcode = 'PA001';
          end if;
          t.peers_at := now();
        exception
          when sqlstate 'PA001' then
            t.peers_at := now();
          when others then
            v_err := 'aviso a los compañeros: ' || sqlerrm;
        end;
      end if;
    else
      t.peers_at := coalesce(t.peers_at, now());
    end if;
  end if;

  select * into a from public.alerts where source = 'panic' and source_id = p_id;
  v_numbered := not found or a.case_no is not null or not private.alert_born_case(a);
  if p_step in ('todo', 'numero') and not v_numbered then
    -- Orden fijo para no cruzarse con nadie: primero la numeración (lo único por lo que aquí se puede esperar, y solo
    -- con p_wait) y después la alerta, que NUNCA se espera: si alguien la tiene tomada (la está atendiendo o pasando
    -- al administrador, y puede estar esperando la numeración), se deja para la vuelta siguiente. El bloque se deshace
    -- entero si el número no se usa, para no gastar uno ni retener la numeración.
    begin
      v_no := private.next_case_no(a.company_id, p_wait);
      if v_no is null then
        raise exception 'la numeración está ocupada' using errcode = 'PA002';
      end if;
      select * into a from public.alerts where id = a.id for no key update skip locked;
      if not found then
        raise exception 'la alerta está ocupada' using errcode = 'PA002';
      elsif a.case_no is not null then
        raise exception 'ya tiene número' using errcode = 'PA003';
      end if;
      update public.alerts set case_no = v_no where id = a.id;
      v_numbered := true;
    exception
      when sqlstate 'PA003' then
        v_numbered := true;
      when others then
        v_err := coalesce(v_err, 'número de caso: ' || sqlerrm);
    end;
  end if;

  if t.peers_at is not null and v_numbered and v_err is null then
    delete from private.panic_todo where event_id = p_id;
    return true;
  end if;
  if v_err is null then
    -- Solo se pidió una parte y salió bien: se anota y la otra parte queda para su turno.
    update private.panic_todo set peers_at = t.peers_at where event_id = p_id;
    return false;
  end if;
  update private.panic_todo
     set peers_at = t.peers_at, tries = tries + 1, last_try_at = now(), last_error = left(v_err, 300)
   where event_id = p_id;
  -- Un pánico a medias no se queda callado: pasado un minuto aparece en la lista de fallos del servidor.
  if t.created_at < now() - interval '1 minute' then
    perform private.server_error('panico_a_medias', 'Un pánico lleva más de un minuto sin terminar de registrarse: ' || v_err);
  end if;
  return false;
end $$;





create or replace function public.alert_contact_guard(p_alert_id uuid, p_guard uuid)
returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_by text;
begin
  select * into a from public.alerts where id = p_alert_id for no key update;
  if not found or not private.case_can_act(a) or a.case_state = 'closed' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.guard_id is not distinct from p_guard then return; end if;
  select full_name into v_name from public.profiles
   where id = p_guard and company_id = a.company_id and role::text = 'guard' and active;
  if v_name is null then
    raise exception 'guarda inválido' using errcode = '22023';
  end if;
  select full_name into v_by from public.profiles where id = v_uid;
  update public.alerts set related_guard_id = coalesce(guard_id, related_guard_id), guard_id = p_guard where id = a.id;
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_by, public.alert_view_role(a), 'contact_guard',
          'Se abrió la conversación con ' || v_name || ' (debía llegar al relevo)');
end $$;



create or replace function public.case_change(p_alert_id uuid, p_outcome text, p_fault_type text,
                                               p_note text, p_reason text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_ft text := p_fault_type;
  v_note text := left(private.norm_text(p_note), 300);
  v_reason text := left(private.norm_text(p_reason), 300);
  v_from text;
  v_to text;
begin
  if p_outcome is null or p_outcome not in ('justified', 'fault') then
    raise exception 'elige el resultado' using errcode = '22023';
  end if;
  if p_outcome = 'fault' and (v_ft is null or v_ft not in
       ('late', 'unauthorized_break', 'photo_missing', 'round_missed', 'off_site', 'absent', 'other')) then
    raise exception 'elige el tipo de falta' using errcode = '22023';
  end if;
  if p_outcome = 'justified' then v_ft := null; end if;
  if v_reason is null or length(v_reason) < 3 then
    raise exception 'escribe por qué cambias el resultado' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for no key update;
  if not found or not private.is_admin_of(a.company_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.case_state <> 'closed' then
    raise exception 'el caso no está cerrado' using errcode = '22023';
  end if;
  if p_outcome = 'fault' and a.guard_id is null then
    raise exception 'esta alerta no es de un guarda' using errcode = '22023';
  end if;
  if a.case_outcome = p_outcome and a.fault_type is not distinct from v_ft then
    raise exception 'el resultado es el mismo' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  v_from := case when a.case_outcome = 'fault' then 'Falta: ' || private.fault_label(a.fault_type) else 'Justificada' end;
  v_to := case when p_outcome = 'fault' then 'Falta: ' || private.fault_label(v_ft) else 'Justificada' end;
  update public.alerts
     set case_outcome = p_outcome, fault_type = v_ft, case_note = coalesce(v_note, a.case_note),
         changed_at = now(), changed_name = v_name, change_reason = v_reason,
         review_outcome = case when p_outcome = 'fault' then 'action_required' else 'justified' end,
         review_note = coalesce(v_note, a.case_note)
   where id = a.id;
  if a.source = 'verification' then
    update public.shift_verifications
       set review_outcome = case when p_outcome = 'fault' then 'action_required' else 'justified' end
     where id = a.source_id;
  end if;
  insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                        actor_role, outcome, fault_type, prev_outcome, prev_fault_type, affected_user, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, 'changed', v_uid, v_name, 'admin',
          p_outcome, v_ft, a.case_outcome, a.fault_type, a.closed_by, v_reason);
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, 'admin', 'changed',
          left('Resultado corregido por Administración: ' || v_from || ' → ' || v_to || ' · ' || v_reason, 600));
  if a.guard_id is not null and (p_outcome = 'fault' or a.case_outcome = 'fault') then
    begin
      perform private.push_enqueue(a.guard_id, a.company_id, 'alert_response',
        case when p_outcome = 'fault' then 'Se registró una falta en tu historial' else 'Se anuló una falta de tu historial' end,
        a.title || ' · ' || v_to || ' · ' || v_reason,
        'case_changed:' || a.id::text || ':' || extract(epoch from now())::bigint::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '12 hours');
    exception when others then
      raise warning 'case_change push: %', sqlerrm;
    end;
  end if;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (a.company_id, v_uid, 'alert_outcome_changed', a.guard_id, v_from || ' → ' || v_to || ' · ' || a.id::text);
end $$;

create or replace function public.case_close(p_alert_id uuid, p_outcome text, p_fault_type text DEFAULT NULL::text, p_note text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_role text;
  v_who text;
  v_note text := left(private.norm_text(p_note), 300);
  v_ft text := p_fault_type;
  v_text text;
  v_site text;
begin
  if p_outcome is null or p_outcome not in ('justified', 'fault') then
    raise exception 'elige el resultado: justificada o falta del guarda' using errcode = '22023';
  end if;
  if p_outcome = 'fault' and (v_ft is null or v_ft not in
       ('late', 'unauthorized_break', 'photo_missing', 'round_missed', 'off_site', 'absent', 'other')) then
    raise exception 'elige el tipo de falta' using errcode = '22023';
  end if;
  if p_outcome = 'justified' then v_ft := null; end if;
  if v_note is null or length(v_note) < 3 then
    raise exception 'escribe una nota: por qué se cierra así' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for no key update;
  if not found or not private.case_can_act(a) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_role := public.alert_view_role(a);
  v_who := private.alert_role_label(v_role);
  if a.case_state = 'closed' then
    raise exception 'el caso ya está cerrado' using errcode = '22023';
  end if;
  if private.case_admin_only(a) and not private.is_admin_of(a.company_id) then
    raise exception '%', private.case_admin_only_text(a) using errcode = '42501';
  end if;
  if p_outcome = 'fault' and a.guard_id is null then
    raise exception 'esta alerta no es de un guarda: no se le puede registrar una falta' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  v_text := case when p_outcome = 'fault' then 'Falta del guarda: ' || private.fault_label(v_ft) else 'Justificada' end;

  update public.alerts
     set case_state = 'closed', case_outcome = p_outcome, fault_type = v_ft, case_note = v_note,
         closed_at = now(), closed_by = v_uid, closed_name = v_name, closed_role = v_role,
         review_pending = false,
         resolved_at = now(), resolved_by = v_uid, resolved_name = v_name, resolved_note = v_note,
         reviewed_at = now(), reviewed_by = v_uid, review_note = v_note,
         review_outcome = case when p_outcome = 'fault' then 'action_required' else 'justified' end
   where id = a.id;
  if a.source = 'verification' then
    update public.shift_verifications
       set reviewed_by = v_uid, reviewed_at = now(),
           review_outcome = case when p_outcome = 'fault' then 'action_required' else 'justified' end
     where id = a.source_id;
  end if;
  insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                        actor_role, outcome, fault_type, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, 'closed', v_uid, v_name, v_role, p_outcome, v_ft, v_note);
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, v_role, 'resolved',
          left('Caso cerrado · ' || v_text || ' · ' || v_note, 600));
  if a.site_id is not null then
    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category,
                                 body, happened_at)
    values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, v_name, v_who, 'respuesta',
            left(a.title || ' · RESUELTA: ' || v_text || ' · ' || v_note, 2000), now());
  end if;
  -- Al guarda solo le llega el cierre que lo afecta: una FALTA en su historial (Isaac 2026-12-18). Un cierre
  -- justificado no le pide nada; la consecuencia, si la hay, le llega aparte ("Tienes una consecuencia por firmar").
  if a.guard_id is not null and a.guard_id <> v_uid and p_outcome = 'fault' then
    begin
      select s.name into v_site from public.sites s where s.id = a.site_id;
      perform private.push_enqueue(
        a.guard_id, a.company_id, 'alert_response',
        'Se registró una falta en tu historial',
        a.title || coalesce(' · ' || v_site, '') || ' · cerrado por ' || v_who || ' · ' || v_text || ' · ' || v_note,
        'case_closed:' || a.id::text || ':' || extract(epoch from now())::bigint::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '12 hours');
    exception when others then
      raise warning 'case_close push: %', sqlerrm;
    end;
  end if;
end $function$;

create or replace function public.case_consequence_answer(p_alert_id uuid, p_action text, p_comment text DEFAULT NULL::text, p_id uuid DEFAULT NULL::uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  c public.case_consequences%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_comment text := left(private.norm_text(p_comment), 600);
  v_site text;
  u uuid;
begin
  if p_action is null or p_action not in ('sign', 'disagree') then
    raise exception 'acción no válida' using errcode = '22023';
  end if;
  if p_action = 'disagree' and (v_comment is null or length(v_comment) < 3) then
    raise exception 'escribe tu versión: por qué no estás de acuerdo' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for no key update;
  if not found or a.guard_id is distinct from v_uid then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into c from public.case_consequences where alert_id = a.id for update;
  if not found or c.state in ('void', 'no_action') then
    raise exception 'esta consecuencia ya no está vigente' using errcode = '22023';
  end if;
  -- Idempotente (la cola del teléfono puede repetir el envío).
  if (p_action = 'sign' and c.state = 'signed')
     or (p_action = 'disagree' and c.state = 'disagreed' and c.guard_comment is not distinct from v_comment) then
    return;
  end if;
  if c.state = 'signed' then
    raise exception 'ya firmaste esta consecuencia' using errcode = '22023';
  end if;
  if p_action = 'disagree' and private.fault_replies_left(a.id, v_uid) = 0 then
    raise exception 'ya dio su versión 3 veces en esta falta (es el máximo)' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;

  update public.case_consequences
     set state = case when p_action = 'sign' then 'signed' else 'disagreed' end,
         guard_comment = case when p_action = 'disagree' then v_comment end,
         answered_at = now()
   where id = c.id;
  insert into public.case_consequence_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                              actor_role, consequence_kind, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, case when p_action = 'sign' then 'signed' else 'disagreed' end,
          v_uid, v_name, 'guard', c.kind, v_comment);
  if p_action = 'disagree' then
    insert into public.alert_messages (id, company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (coalesce(p_id, gen_random_uuid()), a.company_id, a.id, a.site_id, v_uid, v_name, 'guard', 'fault_reply',
            left('No estoy de acuerdo con la consecuencia: ' || v_comment, 600))
    on conflict (id) do nothing;
  end if;
  begin
    select s.name into v_site from public.sites s where s.id = a.site_id;
    for u in select * from private.fault_reply_recipients(a.id) loop
      perform private.push_enqueue(u, a.company_id, 'alert',
        case when p_action = 'sign' then 'El guarda firmó una consecuencia' else 'El guarda no está de acuerdo con una consecuencia' end,
        coalesce(v_site || ' · ', '') || coalesce('Caso' || nullif(private.case_ref(a.case_no), ''), a.title) || ' · ' || coalesce(v_name, ''),
        'case_consequence_answer:' || c.id::text || ':' || p_action || ':' || u::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '24 hours');
    end loop;
  exception when others then
    raise warning 'case_consequence_answer push: %', sqlerrm;
  end;
end $function$;

create or replace function public.case_consequence_set(p_alert_id uuid, p_kind text, p_note text, p_damage_description text DEFAULT NULL::text, p_damage_amount numeric DEFAULT NULL::numeric, p_missing_minutes integer DEFAULT NULL::integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  c public.case_consequences%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_role text;
  v_note text := left(private.norm_text(p_note), 400);
  v_desc text := left(private.norm_text(p_damage_description), 300);
  v_state text;
  v_exists boolean;
  v_site text;
begin
  if p_kind is null or p_kind not in ('none', 'verbal', 'written', 'damage', 'other') then
    raise exception 'elige la consecuencia' using errcode = '22023';
  end if;
  if v_note is null or length(v_note) < 3 then
    raise exception 'escribe una nota: por qué esta consecuencia' using errcode = '22023';
  end if;
  if p_kind = 'damage' and (v_desc is null or length(v_desc) < 3 or p_damage_amount is null) then
    raise exception 'daño a equipo: describe el equipo y escribe el monto estimado' using errcode = '22023';
  end if;
  if p_damage_amount is not null and (p_damage_amount < 0 or p_damage_amount > 9999999) then
    raise exception 'el monto no es válido' using errcode = '22023';
  end if;
  if p_missing_minutes is not null and (p_missing_minutes < 0 or p_missing_minutes > 100000) then
    raise exception 'los minutos no son válidos' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for no key update;
  if not found or a.guard_id is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_role := public.alert_view_role(a);
  if not (private.is_admin_of(a.company_id)
          or (private.user_role() = 'supervisor' and a.site_id is not null and private.sees_site(a.site_id))) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.case_state <> 'closed' or a.case_outcome is distinct from 'fault' then
    raise exception 'solo se registra consecuencia en un caso cerrado como falta del guarda' using errcode = '22023';
  end if;
  select * into c from public.case_consequences where alert_id = a.id for update;
  v_exists := found;
  -- Una consecuencia vigente solo la cambia el administrador (el supervisor decide la primera).
  if v_exists and c.state <> 'void' and not private.is_admin_of(a.company_id) then
    raise exception 'esta consecuencia ya fue decidida: solo el administrador la cambia' using errcode = '42501';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  v_state := case when p_kind = 'none' then 'no_action' else 'notified' end;

  if v_exists then
    update public.case_consequences
       set kind = p_kind, note = v_note,
           damage_description = case when p_kind = 'damage' then v_desc end,
           damage_amount = case when p_kind = 'damage' then p_damage_amount end,
           missing_minutes = p_missing_minutes,
           state = v_state, guard_comment = null, answered_at = null,
           decided_by = v_uid, decided_name = v_name, decided_role = v_role, decided_at = now(),
           notified_at = case when p_kind = 'none' then null else now() end,
           guard_id = a.guard_id, site_id = a.site_id, version = version + 1
     where id = c.id;
  else
    insert into public.case_consequences (alert_id, company_id, site_id, guard_id, kind, note, damage_description,
                                          damage_amount, missing_minutes, state, decided_by, decided_name,
                                          decided_role, notified_at)
    values (a.id, a.company_id, a.site_id, a.guard_id, p_kind, v_note,
            case when p_kind = 'damage' then v_desc end,
            case when p_kind = 'damage' then p_damage_amount end,
            p_missing_minutes, v_state, v_uid, v_name, v_role,
            case when p_kind = 'none' then null else now() end);
  end if;

  insert into public.case_consequence_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                              actor_role, consequence_kind, damage_description, damage_amount,
                                              missing_minutes, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, case when v_exists and c.state <> 'void' then 'changed' else 'decided' end,
          v_uid, v_name, v_role, p_kind,
          case when p_kind = 'damage' then v_desc end, case when p_kind = 'damage' then p_damage_amount end,
          p_missing_minutes, v_note);

  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, v_role, 'consequence',
          left('Consecuencia: ' || private.consequence_label(p_kind) || ' · ' || v_note, 600));

  if p_kind <> 'none' and a.guard_id <> v_uid then
    begin
      select s.name into v_site from public.sites s where s.id = a.site_id;
      perform private.push_enqueue(
        a.guard_id, a.company_id, 'alert_response',
        'Tienes una consecuencia por firmar',
        coalesce('Caso' || nullif(private.case_ref(a.case_no), ''), a.title) || ' · ' || private.consequence_label(p_kind) || ' · ' || v_note,
        'case_consequence:' || a.id::text || ':' || extract(epoch from now())::bigint::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '24 hours');
    exception when others then
      raise warning 'case_consequence_set push: %', sqlerrm;
    end;
  end if;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (a.company_id, v_uid, 'case_consequence', a.guard_id, 'caso' || coalesce(nullif(private.case_ref(a.case_no), ''), ' sin número todavía') || ' · ' || p_kind);
end $function$;



create or replace function public.fault_reply(p_alert_id uuid, p_body text, p_id uuid default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_body text := left(private.norm_text(p_body), 600);
  v_msg uuid := coalesce(p_id, gen_random_uuid());
  v_n int;
  v_site text;
  u uuid;
begin
  if v_body is null or length(v_body) < 3 then
    raise exception 'escribe tu versión' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for no key update;
  if not found or a.guard_id is distinct from v_uid then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if not exists (select 1 from public.alert_case_events e where e.alert_id = a.id and e.outcome = 'fault') then
    raise exception 'este caso no tiene una falta registrada' using errcode = '22023';
  end if;
  -- La cola del teléfono puede repetir el envío: el mismo mensaje no cuenta dos veces.
  if exists (select 1 from public.alert_messages m where m.id = v_msg) then return; end if;
  if private.fault_replies_left(a.id, v_uid) = 0 then
    raise exception 'ya dio su versión 3 veces en esta falta (es el máximo)' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  insert into public.alert_messages (id, company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (v_msg, a.company_id, a.id, a.site_id, v_uid, v_name, 'guard', 'fault_reply', v_body)
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 then return; end if;
  begin
    select s.name into v_site from public.sites s where s.id = a.site_id;
    for u in select * from private.fault_reply_recipients(a.id) loop
      perform private.push_enqueue(u, a.company_id, 'alert',
        'El guarda dio su versión de una falta: ' || a.title,
        coalesce(v_site || ' · ', '') || coalesce(v_name || ': ', '') || left(v_body, 120),
        'fault_reply:' || v_msg::text || ':' || u::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '24 hours');
    end loop;
  exception when others then
    raise warning 'fault_reply push: %', sqlerrm;
  end;
end $$;

create or replace function public.phone_grant_decide(p_alert uuid, p_mode text, p_uses integer default 1, p_note text default NULL::text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_who text;
  v_ph uuid;
  v_msg text;
  v_note text := left(private.norm_text(p_note), 120);
begin
  select * into a from public.alerts where id = p_alert for no key update;
  if not found or not coalesce(private.is_admin_of(a.company_id), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.guard_id is null or not (private.alert_kind_card(a) ->> 'phone_grant')::boolean
     or coalesce(a.detail, '') not like '%teléfono no registrado%' then
    raise exception 'esta alerta no es de un teléfono no registrado' using errcode = '22023';
  end if;
  if a.case_state = 'closed' then
    raise exception 'el caso ya está cerrado' using errcode = '22023';
  end if;
  if p_mode not in ('uses', 'permanent', 'reject') then
    raise exception 'opción inválida' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = a.guard_id;
  select full_name into v_who from public.profiles where id = v_uid;
  v_name := coalesce(v_name, 'el guarda');

  if p_mode = 'uses' then
    if p_uses is null or p_uses < 1 or p_uses > 5 then
      raise exception 'elige de 1 a 5 veces' using errcode = '22023';
    end if;
    insert into public.phone_grants (company_id, guard_id, uses_total, uses_left, granted_by, alert_id)
    values (a.company_id, a.guard_id, p_uses, p_uses, v_uid, a.id);
    v_msg := 'Teléfono aprobado para ' || v_name || ': ' || p_uses || (case when p_uses = 1 then ' sola vez' else ' veces' end)
             || ' (vence en 48 h)';
    insert into public.audit_log (company_id, actor, action, detail)
    values (a.company_id, v_uid, 'phone_grant_uses', a.guard_id::text || ':' || p_uses::text || ':alert ' || a.id::text);
  elsif p_mode = 'permanent' then
    select f.id into v_ph from public.company_phones f
     where f.company_id = a.company_id and f.requested_by = a.guard_id and f.status = 'pending'
     order by f.requested_at desc limit 1;
    if v_ph is null then
      raise exception 'este guarda aún no pidió registrar su teléfono: pídale que toque "Pedir registro" o use una cantidad de veces'
        using errcode = '22023';
    end if;
    update public.company_phones set status = 'approved', decided_by = v_uid, decided_at = now() where id = v_ph;
    v_msg := 'Teléfono de ' || v_name || ' aprobado para siempre';
    insert into public.audit_log (company_id, actor, action, detail)
    values (a.company_id, v_uid, 'phone_approved', v_ph::text || ':alert ' || a.id::text);
  else
    update public.company_phones set status = 'revoked', decided_by = v_uid, decided_at = now()
     where company_id = a.company_id and requested_by = a.guard_id and status = 'pending';
    v_msg := 'Teléfono de ' || v_name || ' rechazado';
    insert into public.audit_log (company_id, actor, action, detail)
    values (a.company_id, v_uid, 'phone_grant_rejected', a.guard_id::text || ':alert ' || a.id::text);
  end if;

  v_msg := v_msg || ' por ' || coalesce(v_who, 'administración') || coalesce(' · ' || v_note, '');
  perform public.case_close(a.id, 'justified', null, v_msg);
  return jsonb_build_object('ok', true, 'message', v_msg);
end $$;

-- ---------------------------------------------------------------- 18. Las abiertas, al final y lo menos posible
-- Con la tabla tomada nadie escribe en ella hasta guardar: ningún texto viejo cambia una alerta entre que se pone en su paso y que esto vale.
-- Leer sigue abierto. Lo que esté esperando escribe después, y lo pone al día la tarea de la escalera.
do $$
declare
  v_antes text := current_setting('lock_timeout');
begin
  -- Menos del segundo que la base tarda en ver un choque: si alguien tiene una y pide otra, quien cede es la publicación.
  perform set_config('lock_timeout', '800ms', true);
  for i in 1..10 loop
    begin
      lock table public.alerts in share row exclusive mode;
      perform set_config('lock_timeout', v_antes, true);
      return;
    exception when lock_not_available then
      raise notice 'Las tablas de alertas están ocupadas: intento % de 10', i;
    end;
    if i < 10 then perform pg_sleep(3); end if;
  end loop;
  raise exception 'Las tablas de alertas siguieron ocupadas después de 10 intentos: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;
create trigger trg_alert_problem before insert on public.alerts for each row execute function private.alert_problem();
select private.alert_old_settle(p_wait => true);
select pg_temp.abiertas_en_su_paso();
