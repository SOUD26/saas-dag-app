-- Saneamiento de la base, paso 1: restos sin lector (docs/disenos/saneamiento-paso-1.md). No cambia ninguna función.

-- La tabla de ensayo de la escalera (su reloj está apagado y nadie la lee) se guarda fuera de la app, con todas sus filas.
-- Para devolverla: alter table private.alert_ladder_shadow set schema public;
set local lock_timeout = '2s';
alter table public.alert_ladder_shadow set schema private;
set local lock_timeout = default;

-- alert_rules sí está viva (la leen las alertas y el pánico): se toma al final, con candado completo, esperando 2 segundos
-- como mucho. Si está ocupada se suelta y se reintenta, para que nada se quede formado detrás de la publicación.
do $$
declare
  v_antes text := current_setting('lock_timeout');
begin
  perform set_config('lock_timeout', '2s', true);
  for i in 1..10 loop
    begin
      lock table public.alert_rules in access exclusive mode;
      perform set_config('lock_timeout', v_antes, true);
      return;
    exception when lock_not_available then
      raise notice 'La tabla de reglas de alerta está ocupada: intento % de 10', i;
    end;
    if i < 10 then perform pg_sleep(3); end if;
  end loop;
  raise exception 'La tabla de reglas de alerta siguió ocupada después de 10 intentos: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;

-- born_after_min no movía ningún reloj: ninguna función, pantalla ni prueba la leía. Sus valores están en las migraciones.
alter table public.alert_rules drop column born_after_min;
