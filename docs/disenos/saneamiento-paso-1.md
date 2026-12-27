# Diseño: saneamiento de la base, paso 1 (quitar restos sin lector)

## Causa raíz
Dos restos de cambios anteriores quedaron a la vista y parecen vivos. `public.alert_ladder_shadow` era el ensayo de la escalera de
alertas: su reloj se apagó (`docs/estabilidad.md`) y ninguna función, vista, política, pantalla ni función de servidor la lee.
`public.alert_rules.born_after_min` parece un tiempo configurable y no mueve ningún reloj: nadie la lee. Capa: SQL. No necesita
APK nuevo ni función de servidor.

## Función dueña de la regla
Ninguna: no hay regla de negocio; se archiva una tabla sin uso y se quita una columna sin lector.

## Qué se borra
- La columna `public.alert_rules.born_after_min` (con su restricción y su valor por defecto). Recuperación: sus valores están
  escritos en las migraciones que los pusieron; volver a crearla es otra migración que repite esos valores.

## Qué más cambia
- `public.alert_ladder_shadow` pasa a `private.alert_ladder_shadow` (`alter table ... set schema private`). No se borra ni una fila.
  Recuperación: `alter table private.alert_ladder_shadow set schema public`.
- `ci/anonimizar-reglas.tsv` y `supabase/tests/hecho_antes_y_despues.sql` pasan a nombrarla en `private`.
- `docs/estabilidad.md`: se actualiza la línea que la describe.

## Qué NO entra en este paso
- `public.companies.alert_escalation_minutes`: la app anterior al PR 226 todavía la pide al abrir la ficha de la empresa. Sale
  cuando la versión mínima deje fuera esos APK.
- Las funciones que solo contestan "Actualiza la app": por la misma razón.
- Latido, presencia, ubicación y turnos no cambian. De alertas y pánico cambia una tabla (`alert_rules` pierde una columna sin
  lector) y se muda otra; su comportamiento no cambia.

## Cómo se publica, con gente adentro (contrato y revisión, §10)
Una sola migración. Sirve a la vez al texto viejo y al nuevo porque no cambia ninguna función y ninguna lee lo que se quita.
1. Primero la tabla de ensayo cambia de esquema. Solo se toma esa tabla, que nadie usa; no toma `public.alerts`. También espera
   2 segundos como mucho y reintenta igual que en el paso 2: si alguien la tuviera ocupada, la publicación no se cae.
2. Al final se toma `public.alert_rules`, que sí está viva (`private.alert_alarm_plan`, `alert_true_color`, `alert_counts` y
   otras la leen). Se espera 2 segundos como mucho; si está ocupada se suelta, se dejan 3 segundos y se reintenta, hasta 10
   veces (el bloque de `20261227012300_contorno_del_sitio.sql`). Nunca se forma sin límite. Si no entra, no se cambia nada.
3. Con la tabla tomada solo se quita la columna.

Lo que ya empezó: si ya leyó `alert_rules`, la publicación espera a que termine; si aún no la leyó, la lee después sin una
columna que ninguna función nombra. No hay orden con la app: ni la web ni el APK leen nada de esto.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | La tabla de ensayo queda en `private` con las mismas filas y ya no existe en `public` | `supabase/tests/saneamiento_restos.sql` |
| C2 | Un usuario de la app (admin, supervisor, guarda, sin sesión) no puede leer ni escribir la tabla archivada | `supabase/tests/saneamiento_restos.sql` |
| C3 | La columna `born_after_min` no existe y el catálogo de alertas del administrador responde con los mismos datos | `supabase/tests/saneamiento_restos.sql` |
| C4 | Alertas, historial, avisos al teléfono y respuestas de las funciones quedan iguales a antes del cambio | `supabase/tests/hecho_antes_y_despues.sql` |
| C5 | Con `alert_rules` ocupada mientras se publica, el pánico y las alertas entran sin formarse detrás (ningún pánico ni alerta espera más de 3 segundos) y la migración entra después | `supabase/tests/dos_conexiones/publicar_con_gente_adentro.sh` |
