-- Una sola escalera para todas las alertas, 1 de 4: solo agrega. Todo sigue sonando con la regla de antes.
-- Diseño: docs/disenos/una-alerta-no-se-calla-gratis.md ("Publicar con gente adentro"). Las que siguen: 20261226070900 decide con lo
-- nuevo y 20261226071300 borra lo viejo.
-- Nada de esto lo usa ni lo nota el texto viejo: columnas vacías o con su valor de fábrica, valores permitidos de más, y un índice que cuida
-- lo mismo.

-- ---------------------------------------------------------------- Las tablas, juntas y lo menos posible
-- Todas en el mismo intento, y las alertas al final: si se tomaran primero, quien tenga ocupada otra dejaría cerradas las alertas, y con
-- ellas el pánico.
do $$
declare
  v_antes text := current_setting('lock_timeout');
begin
  -- Menos del segundo que la base tarda en ver un choque: si alguien tiene una y pide otra, quien cede es la publicación.
  perform set_config('lock_timeout', '800ms', true);
  for i in 1..10 loop
    begin
      lock table public.shift_events, public.shift_cover_eta, public.alert_rules, private.alert_kinds in access exclusive mode;
      lock table public.alerts in access exclusive mode;
      perform set_config('lock_timeout', v_antes, true);
      return;
    exception when lock_not_available then
      raise notice 'Las tablas de alertas están ocupadas: intento % de 10', i;
    end;
    if i < 10 then perform pg_sleep(3); end if;
  end loop;
  raise exception 'Las tablas de alertas siguieron ocupadas después de 10 intentos: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;

-- ---------------------------------------------------------------- Los tipos y los hechos
alter table public.alert_rules
  add column call_max_min int check (call_max_min between 1 and 60),
  add column straight_to_admin text[] not null default '{}';
comment on column public.alert_rules.call_max_min is 'Hasta cuántos minutos vale una llamada que confirma. Vacío: en este tipo no se confirma por llamada.';
comment on column public.alert_rules.straight_to_admin is 'Resultados del teléfono que pasan directo a administración.';

alter table private.alert_kinds add column problem_of text check (problem_of in ('guarda', 'puesto', 'alerta'));
update private.alert_kinds set problem_of = case
  when kind in ('sin_senales', 'sin_ubicacion', 'fuera_del_puesto', 'vieja_presencia') then 'guarda'
  when kind in ('puesto_sin_guarda', 'puesto_sigue_sin_guarda', 'relevo_no_llego', 'relevo_sin_decision',
                'relevo_sigue_sin_llegar', 'no_inicio_turno', 'puesto_no_entregado', 'puesto_incompleto', 'quien_cubria_no_llego',
                'viejo_relevo', 'viejo_inicio') then 'puesto'
  else 'alerta' end;
alter table private.alert_kinds alter column problem_of set not null;
comment on column private.alert_kinds.problem_of is 'De quién es el problema: ese guarda en ese turno, ese puesto, o la alerta misma. Sin valor de fábrica: un hecho nuevo tiene que decirlo.';

-- ---------------------------------------------------------------- La alerta
alter table public.alerts
  add column step smallint check (step in (1, 2, 3)),
  add column step_since timestamptz,
  add column step_from uuid references public.alerts (id) on delete set null,
  add column attend_how text check (attend_how in ('va', 'cubre', 'llamada')),
  add column attend_note text,
  add column attend_moved boolean not null default false,
  add column attend_called boolean not null default false,
  add column cover_failed boolean not null default false;
alter table public.alerts drop constraint alerts_attend_state_check;
alter table public.alerts add constraint alerts_attend_state_check
  check (attend_state in ('en_camino', 'tomada', 'a_distancia', 'en_sitio', 'tarde', 'cumplido'));
create index alerts_step_from_idx on public.alerts (step_from) where step_from is not null;

-- ---------------------------------------------------------------- El envío a cubrir
-- Lo que prometió quien va y qué pasó con esa promesa. Solo la escribe private.alert_commit (off_closed_at, la tarjeta "Ya no vaya").
alter table public.shift_cover_eta
  alter column eta drop not null,
  add column moved_at timestamptz,     -- la hora ya se corrió una vez en este problema
  add column broken_at timestamptz,    -- desde cuándo esta promesa ya no vale
  add column broken_why text check (broken_why in ('hora', 'no_puede', 'sin_poder', 'pide', 'cambio')),
  add column asked_eta timestamptz,    -- la hora que pidió y nadie ha decidido
  add column asked_note text,
  add column off_closed_at timestamptz,
  add column delay_ids uuid[] not null default '{}';  -- los "Me atraso" ya recibidos: uno repetido no cuenta dos veces
alter table public.alerts drop constraint alerts_response_kind_check;
alter table public.alerts add constraint alerts_response_kind_check
  check (response_kind in ('ack', 'calling', 'help', 'on_way', 'text', 'call_ok', 'call_no_data'));

-- Por qué terminó una cobertura: le quitaron el sitio o el sitio se apagó. Cada caso tiene su mensaje.
alter table public.shift_events drop constraint shift_events_end_cause_check;
alter table public.shift_events add constraint shift_events_end_cause_check check (end_cause in ('sin_sitio', 'sitio_apagado'));

-- ---------------------------------------------------------------- El índice del número
-- Se quita y se vuelve a hacer con la tabla tomada: nunca falta.
drop index public.alerts_case_no_uidx;
create unique index alerts_case_no_uidx on public.alerts (company_id, case_no) where case_no is not null;
comment on index public.alerts_case_no_uidx is
  'Dos casos de una empresa no llevan el mismo número. Solo cubre las alertas con número: si cubriera todas, el número sería parte de la llave y ponerlo chocaría con quien guarda una nota en la alerta.';
