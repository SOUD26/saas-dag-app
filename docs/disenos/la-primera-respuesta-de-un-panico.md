# Diseño: atender un pánico cuenta como primera respuesta

Personas de ejemplo: Beto (guarda que pide auxilio), Ana (supervisora), Carlos (monitoreo), Julia (administradora). Sale de las pruebas del 1 de enero (punto 4, la parte de la base).

## Causa raíz

**Lo que pasa.** Ana toca "VOY EN CAMINO", el caso lo dice, y Expedientes sigue en "Sin atender", aunque se recargue. Si Ana escribe después, sale ella, pero con la hora del mensaje y no con la hora en que salió.

**Por qué (base).** La primera respuesta la escribe solo `private.alert_first_response`, y la adivina: mira quién firma cada renglón del caso. En las demás alertas quien atiende firma con su papel. En un pánico, `public.attend_panic` escribe el renglón a nombre del sistema, a propósito, porque si no le saldría al guarda como mensaje sin leer. El que atiende se pierde.

**De lo mismo sale:** pasa igual si Ana marca "Llegué" sin haber tocado antes "VOY EN CAMINO", y si Carlos lo atiende a distancia. La ficha del supervisor no entra en esto: deja fuera los pánicos a propósito (`public.supervisor_file`), y así sigue.

**En cuántos lugares se decidía:** en 1, que no se enteraba de un pánico atendido. Sigue en 1: cambia que ahora se le dice quién respondió, no lo adivina.

## Función dueña de la regla

- Quién respondió primero y a qué hora: `private.alert_answered`

## Cómo decide

`private.alert_answered(alerta, quién, nombre, papel, hora)` tiene una sola regla: **vale la respuesta más temprana, sin importar en qué orden se sepan.** Si no hay ninguna, la escribe; si la que hay es de después, la reemplaza; si es de antes, no toca nada. Nunca cuenta la de quien pidió ese auxilio (`private.panic_sent_by`, como hoy). La llaman tres, y nadie más escribe esas columnas:

- `private.alert_first_response`, con cada renglón firmado por una persona, como hoy.
- `public.attend_panic`, con quien atiende y su papel (`public.alert_view_role`, el mismo con que firman las demás respuestas). "Llegué" sin "VOY" pasa por ahí.
- La migración, una vez, por los pánicos de antes.

El renglón del caso sigue a nombre del sistema: el guarda no gana mensajes sin leer.

**Los pánicos de antes.** La persona y la hora constan en `public.audit_log` (`panic_attended`). La migración recorre esas filas y llama a la dueña con cada una; no tiene regla propia. El papel no consta ahí: sale de la cuenta de esa persona, porque en un pánico siempre se actúa con el papel de la cuenta, también quien cubre monitoreo (`public.alert_view_role` ya lo dice así), y el papel de una cuenta no se cambia nunca. Si la persona o la alerta no existen, se salta y queda "Sin atender".

**Completarlos no hace ruido:** no crea renglones en el caso, avisos ni números. Los disparadores de `public.alerts` miran otras columnas, y C8 lo comprueba contando antes y después.

## Qué se borra

- La escritura de la primera respuesta dentro de `private.alert_first_response`: pasa a la dueña.

## Qué más cambia

- `private.alert_first_response` y `public.attend_panic`: llaman a la dueña. Nada más de ellas.
- `public.alerts`: solo esas cuatro columnas de los pánicos de antes, una vez y por la dueña.
- `supabase/tests/una_regla_un_dueno.sql`: nadie más escribe `first_response_at`.
- `supabase/tests/hecho_antes_y_despues.sql`: los pánicos atendidos ahora traen primera respuesta.
- `supabase/tests/dos_conexiones/comun/candados_lista.txt`: nombra la función nueva.
- `docs/alertas-y-panico.md`.

**No cambia** a quién le suena, cuándo vuelve a sonar, quién atiende ni quién cierra: los relojes que miran la primera respuesta no miran los pánicos. Sin cambios en la app: la pantalla ya sabe leerlo.

## Mensajes

| Quién | Dónde | Hoy | Queda |
|---|---|---|---|
| Julia, Ana, Carlos | Expedientes, pánico atendido | "Sin atender" | "Atendida en 2 min por Supervisor Ana" |
| Beto | | nada nuevo | nada nuevo |

## Casos

Todos en `supabase/tests/la_primera_respuesta_de_un_panico.sql`. C1, C2, C3, C6, C7 y C8 fallan con el código de hoy.

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Ana toca "VOY EN CAMINO": la primera respuesta es de Ana, supervisora, a esa hora | `supabase/tests/la_primera_respuesta_de_un_panico.sql` |
| C2 | Carlos lo atiende a distancia: es de Carlos, monitoreo | `supabase/tests/la_primera_respuesta_de_un_panico.sql` |
| C3 | Ana marca "Llegué" sin tocar "VOY" antes: es de Ana. Si la llegada no se acepta, sigue sin atender | `supabase/tests/la_primera_respuesta_de_un_panico.sql` |
| C4 | Vuelve a sonar a los 10 minutos y lo toma Carlos: la primera sigue siendo de Ana | `supabase/tests/la_primera_respuesta_de_un_panico.sql` |
| C5 | Beto escribe en su propio caso: no cuenta | `supabase/tests/la_primera_respuesta_de_un_panico.sql` |
| C6 | Ana escribe primero y Carlos atiende después: es de Ana, a la hora del mensaje. Al revés (Carlos atiende y Ana escribe), de Carlos | `supabase/tests/la_primera_respuesta_de_un_panico.sql` |
| C7 | Expedientes (`public.case_files`) lo trae con persona, papel y hora. La ficha de Ana no cambia: sigue sin contar pánicos | `supabase/tests/la_primera_respuesta_de_un_panico.sql` |
| C8 | A la dueña le llega una respuesta de antes de la que ya hay: gana la de antes. Una de después: no cambia nada. La de quien pidió auxilio: no cuenta. Y ninguna crea renglones, avisos ni números de caso | `supabase/tests/la_primera_respuesta_de_un_panico.sql` |
| C9 | Beto no tiene mensajes sin leer porque Ana atendió | `supabase/tests/la_primera_respuesta_de_un_panico.sql` |
| C11 | Pedro, compañero, toca "VOY" y nadie más atiende: sigue "Sin atender" | `supabase/tests/la_primera_respuesta_de_un_panico.sql` |
| C10 | Una alerta que no es pánico: la primera respuesta sale igual que hoy | `supabase/tests/la_primera_respuesta_de_un_panico.sql` |

## Reglas que toca

- **Regla base 24:** quien pide auxilio no atiende su propio pánico (C5). No cambia.

## Decidido por Claude

- Completar los pánicos de antes con lo que ya consta en la auditoría. No cambia quién puede, a quién le suena ni quién responde.
