# Diseño: un SMS del pánico que dio error no se cuenta como enviado

Personas de ejemplo: Beto (guarda que pide auxilio), Ana (supervisora), Julia (administradora).

## Causa raíz

**Android contesta tres cosas distintas y el teléfono guarda dos.** Por cada mensaje dice "salió", "no hay línea" o "dio error"; si calla, no se sabe. `PanicSmsReceiver` sí separa el error (`SmsState.FAIL`), pero `PanicLaneRule.tally` lo suma en el mismo grupo que "la red no contestó": los dos entran en `sent`.

Visto en la prueba real del 25 de diciembre: tres números, dos confirmados y uno con error. El caso decía "enviado a 3, confirmado a 2". Ana y Julia leyeron que a los tres les había salido.

De esa misma suma salen otras dos:
- **Todos dan error y no hay internet:** la pantalla de Beto dice "MENSAJE SIN CONFIRMAR", como si la red se hubiera tardado.
- **El consejo del caso se equivoca:** "Puede que sí les haya llegado", cuando lo que hubo fue un error.

En cuántos lugares se decide: en uno, `PanicLaneRule.tally`. Sigue en uno. La base y las pantallas repiten lo que ese lugar cuenta y no tienen dónde poner el error.

## Función dueña de la regla

- `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicLaneRule.kt`
- `private.panic_sms_note`

## Cómo decide

- **Grupo nuevo, "con error"** (`Tally.failed`). Un número está en un solo grupo. "Enviado" vuelve a ser: la red lo confirmó o no ha contestado.
- **Un error no es definitivo.** Si después llega el "sí" de cualquier intento, pasa a confirmado, como hoy (`smsAnswered`). Por eso el texto dice "puede que no le haya llegado" y nunca "no llegó".
- **No se repite solo.** Igual que hoy: se repite únicamente por falta de línea. Tras un error no se sabe si salió, y repetir podría mandarlo dos veces.
- **Ya hay algo que contar** (`Tally.telling`) también con puros errores. Si todos fallan, se dice.
- **El orden de la cuenta** (`rev`) no cambia: ya le daba al error un paso propio.
- **La base guarda ese grupo aparte:** `private.panic_sms_note` sigue siendo la única que escribe la cuenta.
- **Un APK anterior** no manda el dato: queda sin saberse (nulo), y su cuenta se lee como hoy. No se corrige hacia atrás lo ya guardado.

## Qué se borra

- La suma de "dio error" dentro de "enviado" en `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicLaneRule.kt`.
- La firma de 9 datos de `private.panic_sms_note`: queda una sola, con el dato nuevo.

## Qué más cambia

- `public.panic_events`: columna `sms_failed`, vacía y no obligatoria. `panic_events_sms_check` la acepta y la suma: una cuenta de puros errores es válida.
- `public.panic_lane_sms` y `public.panic_sms_report`: un dato más, `p_failed`, opcional. Se borra la firma de hoy y se crea la nueva en la misma transacción; los APK instalados llaman por nombre y sin ese dato, así que siguen sirviendo. Los permisos quedan iguales.
- Teléfono: `PanicLaneStore.kt` y `PanicLaneWork.kt` pasan el dato.
- App: `lib/panic/panic_lane.dart` (`PanicProgress`, `panicSmsCount`), `lib/screens/sites/case_rings.dart` y `lib/screens/sites/case_panel.dart`.
- `test/fixtures/panico_sms_palabras.txt`: se regenera con el grupo nuevo. La leen las dos pruebas que vigilan que el teléfono y la app digan lo mismo.
- `docs/alertas-y-panico.md`: "La cuenta de los SMS".

**No cambia:** a quién se le manda, cuándo, a quién le suena, quién atiende ni quién cierra.

**Publicar con gente adentro:** `panic_events` se toma con un plazo corto y se reintenta: un SOS nunca se forma detrás sin límite. La restricción entra sin revisar lo viejo y se valida aparte. Una llamada que empezó antes termina con la función vieja o encuentra la nueva. Primero la migración y después el APK; si un APK nuevo encuentra la base vieja, recibe error y lo reintenta sin frenar el pánico ni el SMS.

## Mensajes por rol

**Quien pidió SOS**
- Con uno en error: "Mensaje de texto: enviado a 2, confirmado a 2, 1 con error."
- Ya lo recibió el sistema: lo mismo, dentro de "PÁNICO RECIBIDO". No cambia el título: la alarma ya salió.
- Ya lo recibió el sistema y todos dieron error: "Mensaje de texto: 3 con error." Sin "enviado a 0".
- Sin internet, el título sale de esta tabla, de arriba hacia abajo:

| Qué pasó con los mensajes | Título |
|---|---|
| Alguno confirmado | "MENSAJE ENVIADO", como hoy |
| Alguno está saliendo | "ENVIANDO POR MENSAJE…", como hoy |
| Alguno sin respuesta, o no se sabe si salió | "MENSAJE SIN CONFIRMAR", como hoy |
| Ninguno de los anteriores y al menos uno dio error, haya o no otros sin línea | "MENSAJE CON ERROR" |
| Ninguno salió por falta de línea, sin errores | "SIN SEÑAL: NO HA SALIDO", como hoy |

- Texto de "MENSAJE CON ERROR", todos con error: "Por internet todavía no llega. Mensaje de texto: 3 con error (puede ser falta de saldo). Puede que no haya salido. Se sigue intentando por internet. Llame ahora."
- El mismo, mezclado: "Por internet todavía no llega. Mensaje de texto: falta 1, 2 con error (puede ser falta de saldo). Puede que no haya salido. Se sigue intentando por internet. Llame ahora."

Android no distingue la falta de saldo: contesta "error" a secas. Por eso dice "puede ser" y nunca lo afirma.

**Notificación con la app cerrada:** "Pánico recibido a las 9:05 PM. Mensaje de texto: enviado a 2, confirmado a 2, 1 con error."

**Supervisor, monitoreo y administrador, en el caso:** "Mensaje de texto del teléfono (cuenta: 9:05 PM): enviado a 2, confirmado a 2, 1 con error. A 1 de los 3 le dio error y puede que no le haya llegado. El teléfono no dice a cuál: llame a quien no haya respondido."
- Si todos dieron error: "A los 3 les dio error y puede que no les haya llegado: llámelos."
- Si además falta alguno, primero sale el consejo de hoy sobre los que faltan y después este.

## Lo que queda fuera

El nombre de la persona a la que le falló, y los dos avisos a quien pidió SOS (se cerró su caso; la ayuda no marcó llegada). Isaac ya dijo que sí a esos avisos. Van en su propio diseño, después de este: tocan otras dueñas.

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Dos confirmados y uno con error: "enviado a 2, confirmado a 2, 1 con error". Nunca "enviado a 3" | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicLaneRuleTest.kt` |
| C2 | El error fue falso y después llega el "sí": pasa a confirmado y el error desaparece de la cuenta | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicLaneSmsTest.kt` |
| C3 | La red no contesta: sigue siendo "enviado, sin confirmar". No se dice error | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicLaneRuleTest.kt` |
| C4 | Tras un error no se manda otra vez | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicLaneSmsTest.kt` |
| C5 | Primero sin línea y al repetir da error: pasa de "falta" a "con error" y ya no se repite | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicLaneRuleTest.kt` |
| C6 | Todos con error: ya hay algo que contar, el teléfono se lo dice a la notificación y al caso | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/PanicLaneRuleTest.kt` |
| C7 | Todos con error y sin internet: "MENSAJE CON ERROR", nombra la posible falta de saldo sin afirmarla y manda a llamar | `test/panico_carril_propio_test.dart` |
| C8 | Uno con error y el sistema ya lo recibió: el título sigue siendo "PÁNICO RECIBIDO" y la cuenta dice el error | `test/panico_carril_propio_test.dart` |
| C9 | El teléfono y la app dicen lo mismo en todas las combinaciones | `test/panico_sms_palabras_test.dart` |
| C10 | El caso dice "1 con error", que es 1 de 3, que no se sabe cuál, y a quién llamar; con todos en error, que llame a los 3 | `test/panico_carril_propio_test.dart` |
| C11 | La base guarda el error aparte del enviado | `supabase/tests/panico_carril_propio.sql` |
| C12 | Una cuenta de puros errores se acepta; una vacía se rechaza, y un número negativo también | `supabase/tests/panico_carril_propio.sql` |
| C13 | Un APK anterior llama sin el dato: se guarda como hoy y el error queda sin saberse | `supabase/tests/panico_carril_propio.sql` |
| C14 | Una cuenta vieja que llega tarde no pisa el error de una más nueva | `supabase/tests/panico_carril_propio.sql` |
| C15 | Nadie anota la cuenta del pánico de otro, con llave o con sesión | `supabase/tests/panico_carril_propio.sql` |
| C16 | Un pánico viejo, sin el dato: el caso se lee como hoy | `test/panico_carril_propio_test.dart` |
| C17 | Sin internet, uno con error y otro sin línea: "MENSAJE CON ERROR", y la cuenta dice los dos | `test/panico_carril_propio_test.dart` |
| C18 | Cada fila de la tabla de títulos da el suyo, también cuando se mezclan | `test/panico_carril_propio_test.dart` |
| C19 | El sistema ya lo recibió y todos dieron error: "3 con error", sin "enviado a 0" | `test/panico_sms_palabras_test.dart` |
