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
- Latido, presencia, ubicación, turnos, alertas y pánico: nada cambia.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | La tabla de ensayo queda en `private` con las mismas filas y ya no existe en `public` | `supabase/tests/saneamiento_restos.sql` |
| C2 | Un usuario de la app (admin, supervisor, guarda, sin sesión) no puede leer ni escribir la tabla archivada | `supabase/tests/saneamiento_restos.sql` |
| C3 | La columna `born_after_min` no existe y el catálogo de alertas del administrador responde con los mismos datos | `supabase/tests/saneamiento_restos.sql` |
| C4 | Una alerta nueva nace y sube de paso igual que antes | `supabase/tests/saneamiento_restos.sql` |
