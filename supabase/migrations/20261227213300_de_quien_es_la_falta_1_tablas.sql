-- Parte 1 de 3 (después: 20261227213700 y 20261227213900). De quién es la falta en un caso de puesto: lo que se agrega a las tablas.
-- Diseño: docs/disenos/de-quien-es-la-falta.md. Pruebas: supabase/tests/de_quien_es_la_falta.sql.
--
-- Causa: alerts.guard_id decía de quién habla la alerta, con quién se conversa y además quién faltó. Nace con el último que tuvo el puesto, y al
-- cerrar ese cargaba con la falta de otro. Aquí la persona de la falta pasa a tener su propio dato, y se guarda quién tenía cada turno.
-- Todo se agrega vacío: las funciones de antes no lo miran y siguen sirviendo igual.

-- El turno lo cambia de manos quien lo edita y quien manda a cubrir: el disparador lo anota venga de donde venga.
create table public.shift_guard_changes (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null,
  site_id uuid not null,
  shift_id uuid not null,
  old_guard_id uuid not null,
  new_guard_id uuid not null,
  changed_by uuid,
  changed_at timestamptz not null default now()
);
create index shift_guard_changes_shift_idx on public.shift_guard_changes (shift_id, changed_at);
create index shift_guard_changes_old_idx on public.shift_guard_changes (old_guard_id, changed_at);
create index shift_guard_changes_company_idx on public.shift_guard_changes (company_id);
comment on table public.shift_guard_changes is 'Cada vez que un turno pasó de un guarda a otro: quién lo tenía, quién lo tiene, quién lo cambió y a qué hora. Solo se agrega. De quién era un turno a una hora lo dice private.shift_guard_at.';
alter table public.shift_guard_changes enable row level security;
revoke all on public.shift_guard_changes from public, anon, authenticated;
grant select on public.shift_guard_changes to authenticated;
create policy shift_guard_changes_select on public.shift_guard_changes for select to authenticated
  using ((select private.user_role()) = 'super_admin' or company_id = (select private.my_admin_company()));
create trigger trg_shift_guard_changes_fixed before update or delete on public.shift_guard_changes
  for each row execute function private.no_edit_log();

create function private.shift_guard_change() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.shift_guard_changes (company_id, site_id, shift_id, old_guard_id, new_guard_id, changed_by)
  values (new.company_id, new.site_id, new.id, old.guard_id, new.guard_id, (select auth.uid()));
  return null;
end $$;
revoke all on function private.shift_guard_change() from public, anon, authenticated;

-- Con gente adentro: se espera 2 segundos por la primera tabla y las otras se toman solo si están libres. Si no se puede, se sueltan, se dejan
-- 3 segundos para que entre lo que estaba esperando y se intenta otra vez. La de alertas va al final. Antes de tenerlas todas no se cambia
-- ninguna: un pánico lee la de tipos (private.alert_kinds), y si esa quedara tomada durante los intentos, esperaría lo que duren.
do $$
declare
  v_antes text := current_setting('lock_timeout');
begin
  perform set_config('lock_timeout', '2s', true);
  for i in 1..10 loop
    begin
      lock table public.sites in share row exclusive mode;
      lock table public.shifts, public.shift_verifications, public.companies, public.profiles in share row exclusive mode nowait;
      lock table private.alert_kinds, public.alert_messages, public.alerts in access exclusive mode nowait;
      perform set_config('lock_timeout', v_antes, true);
      return;
    exception when lock_not_available then
      raise notice 'La tabla de alertas, mensajes o turnos está ocupada: intento % de 10', i;
    end;
    if i < 10 then perform pg_sleep(3); end if;
  end loop;
  raise exception 'La tabla de alertas, mensajes o turnos siguió ocupada después de 10 intentos: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;

alter table private.alert_kinds add column own_case boolean not null default false;
comment on column private.alert_kinds.own_case is 'Este hecho lleva siempre su propio caso: ni se junta a otro ni recibe otros (private.alert_one_case).';
update private.alert_kinds set own_case = true where kind = 'puesto_incompleto';
insert into private.alert_kinds (kind, rule, post_empty, needs_guard, phone_grant, on_way, saved_only, title, born_case, problem_of, own_case) values
  ('ausencia_por_decidir', 'puesto_no_entregado', false, false, false, true, false, 'No llegó a su turno', false, 'puesto', true),
  ('no_recibio_puesto', 'puesto_no_entregado', false, false, false, true, false, 'Inició turno y no recibió el puesto', false, 'puesto', true),
  ('entrego_sin_relevo', 'puesto_no_entregado', false, false, false, true, false, 'Entregó antes de hora y sin relevo', false, 'puesto', true),
  ('salida_por_decidir', 'puesto_no_entregado', false, false, false, true, false, 'No entregó el puesto', false, 'puesto', true);

alter table public.shift_guard_changes
  add constraint shift_guard_changes_company_id_fkey foreign key (company_id) references public.companies(id) on delete cascade,
  add constraint shift_guard_changes_site_id_fkey foreign key (site_id) references public.sites(id) on delete cascade,
  add constraint shift_guard_changes_shift_id_fkey foreign key (shift_id) references public.shifts(id) on delete cascade,
  add constraint shift_guard_changes_old_guard_id_fkey foreign key (old_guard_id) references public.profiles(id) on delete cascade,
  add constraint shift_guard_changes_new_guard_id_fkey foreign key (new_guard_id) references public.profiles(id) on delete cascade,
  add constraint shift_guard_changes_changed_by_fkey foreign key (changed_by) references public.profiles(id) on delete set null;
-- Antes que la foto del turno (trg_shift_row_snapshot_upd): la foto ya tiene que salir con el cambio.
create trigger trg_shift_guard_change after update of guard_id on public.shifts
  for each row when (old.guard_id is distinct from new.guard_id) execute function private.shift_guard_change();

-- La llegada se anota antes de cerrar "no ha iniciado su turno": al cerrarlo se pregunta quién faltó, y la respuesta sale de la llegada.
-- Los disparadores de una tabla corren por orden de nombre.
alter trigger trg_late_start_close on public.shift_verifications rename to trg_shift_late_start_close;

alter table public.alerts
  add column fault_guard_id uuid constraint alerts_fault_guard_id_fkey references public.profiles(id) on delete set null,
  add column fault_shift_id uuid constraint alerts_fault_shift_id_fkey references public.shifts(id) on delete set null,
  drop constraint alerts_fault_type_check,
  drop constraint alerts_suggested_fault_check,
  add constraint alerts_fault_type_check check (fault_type in ('late', 'unauthorized_break', 'photo_missing', 'round_missed', 'off_site', 'absent', 'not_received', 'other')),
  add constraint alerts_suggested_fault_check check (suggested_fault in ('late', 'unauthorized_break', 'photo_missing', 'round_missed', 'off_site', 'absent', 'not_received', 'other'));
comment on column public.alerts.guard_id is 'De quién habla el caso y con quién se conversa. Quién faltó es fault_guard_id.';
comment on column public.alerts.fault_guard_id is 'De quién es la falta, o la posible falta. La dice private.case_faults; la escriben private.case_faults_write, public.case_close y public.case_change.';
comment on column public.alerts.fault_shift_id is 'El turno por el que se propone la falta. Vacío si la falta es por dejar el puesto.';
-- Lo que recorre private.case_faults_tick cada minuto.
create index alerts_faults_open on public.alerts (created_at)
  where source in ('relief', 'late_start') and case_state <> 'closed' and reviewed_at is null and (resolved_at is null or review_pending);
create index alerts_fault_shift_idx on public.alerts (fault_shift_id) where fault_shift_id is not null;

alter table public.alert_messages
  add column fault_guard_id uuid constraint alert_messages_fault_guard_id_fkey references public.profiles(id) on delete set null;
comment on column public.alert_messages.fault_guard_id is 'De la falta de quién habla este mensaje. Vacío: es conversación. Lo escribe private.fault_message y lo filtra public.guard_alert_threads.';
