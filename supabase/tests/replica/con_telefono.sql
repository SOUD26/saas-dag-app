-- Para las pruebas que miran a quién le suena: cada supervisor, monitorista y administrador que se crea tiene la app abierta.
-- Una alerta empieza en el primer paso que tenga a alguien que pueda oír (docs/disenos/una-alerta-no-se-calla-gratis.md): sin
-- teléfono no le suena a nadie. Se usa con \ir replica/con_telefono.sql y se deshace con la prueba.
begin;
create function pg_temp.con_telefono() returns trigger language plpgsql security definer as $f$
begin
  if new.role::text in ('supervisor', 'monitoreo', 'company_admin') and new.company_id is not null
     and not exists (select 1 from public.device_tokens d where d.user_id = new.id) then
    insert into auth.sessions (id, user_id) values (md5('app|' || new.id)::uuid, new.id) on conflict do nothing;
    insert into public.device_tokens (user_id, company_id, token, session_id) values (new.id, new.company_id, 'app-' || new.id, md5('app|' || new.id)::uuid);
  end if;
  return new;
end $f$;
create trigger zz_con_telefono after insert or update of role, company_id on public.profiles for each row execute function pg_temp.con_telefono();

-- Pasan p_min minutos para una alerta: su nacimiento, su paso, la hora prometida, lo escrito en el caso y la última vez que sonó.
create function pg_temp.pasa(p_alert uuid, p_min int) returns void language plpgsql security definer as $f$
declare d interval := make_interval(mins => p_min);
begin
  update public.alerts set created_at = created_at - d, step_since = step_since - d, attend_eta = attend_eta - d, attend_since = attend_since - d,
         attend_arrived_at = attend_arrived_at - d, cause_from = cause_from - d, cause_ended_at = cause_ended_at - d, escalated_at = escalated_at - d
   where id = p_alert;
  update public.alert_messages set created_at = created_at - d where alert_id = p_alert;
  update private.alarm_rings set last_ring_at = last_ring_at - d where subject_id = p_alert;
end $f$;
-- Nadie la atiende hasta que llega a administración: se cumplen los minutos de cada paso y pasa el reloj.
create function pg_temp.nadie_atiende(p_alert uuid) returns void language plpgsql security definer as $f$
begin
  for i in 1..3 loop
    perform pg_temp.pasa(p_alert, 61);
    perform private.alert_ladder_tick();
  end loop;
end $f$;
