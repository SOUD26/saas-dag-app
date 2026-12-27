-- Saneamiento de la base, paso 1: restos sin lector (docs/disenos/saneamiento-paso-1.md). No cambia ninguna función.
-- 1. La tabla de ensayo de la escalera (su reloj está apagado y nadie la lee) se guarda fuera de la app, con todas sus filas.
--    Para devolverla: alter table private.alert_ladder_shadow set schema public;
-- 2. alert_rules sí está viva (la leen las alertas al nacer y al subir, y la tarjeta de cada alerta; pedir auxilio no la lee): se toma al final, con candado completo.
-- Cada una espera 2 segundos como mucho. Si está ocupada se suelta y se reintenta, para que nada se quede formado detrás de la
-- publicación.
do $$
declare
  v_antes text := current_setting('lock_timeout');
  v_paso text;
begin
  foreach v_paso in array array[
    'alter table public.alert_ladder_shadow set schema private',
    'lock table public.alert_rules in access exclusive mode'
  ] loop
    for i in 1..10 loop
      begin
        perform set_config('lock_timeout', '2s', true);
        execute v_paso;
        exit;
      exception when lock_not_available then
        if i = 10 then
          raise exception 'La tabla siguió ocupada después de 10 intentos (%): no se cambió nada. Vuelva a publicar.', v_paso using errcode = '55P03';
        end if;
        raise notice 'Tabla ocupada, intento % de 10: %', i, v_paso;
      end;
      perform pg_sleep(3);
    end loop;
  end loop;
  perform set_config('lock_timeout', v_antes, true);
end $$;

-- born_after_min no movía ningún reloj: ninguna función, pantalla ni prueba la leía. Sus valores están en las migraciones.
alter table public.alert_rules drop column born_after_min;
