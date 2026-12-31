# Diseño: el SOS nunca queda tapado y las llamadas salen sin repetir

Personas de ejemplo: Beto (guarda), Ana (supervisora), Julia (administradora).

## Causa raíz

**1. "Preparar este teléfono" reemplaza la app en vez de ponerse encima.** `PushGate` (`lib/push/push.dart`) vuelve a mirar los permisos en cada regreso a la app. Si falta uno obligatorio, `build` devuelve su propia pantalla y quita `widget.child` del árbol. No distingue entre "este teléfono nunca se preparó" y "estaba listo y Android le quitó un permiso". De ahí sale todo esto, con el turno abierto:

| Lo que pasa | Por qué |
|---|---|
| Beto se queda sin SOS | El botón vive en la pantalla que se quitó, y `PanicContext.drop` borra con qué enviarlo |
| Beto no puede seguir ni llamar a Ana | "Continuar de todos modos" solo sale si lo obligatorio está completo; queda "Cerrar sesión" |
| El teléfono deja de avisar que Beto sigue ahí | `GuardHome.dispose` llama a `NativeAlarm.dutyStop()` y vacía la configuración del latido |
| A Ana se le quita la pantalla roja de la app | En supervisor, administrador y monitoreo `PanicHost` va por dentro de la puerta |

La ubicación ya tenía su excepción (`_gpsCleared`: "una vez completo, quitar el permiso después se avisa en la app, no aquí"). Los demás permisos no. Es la misma regla escrita para un solo permiso.

`TermsGate` ya lo hace bien: deja la app viva debajo, pone su página encima y lleva el SOS arriba.

**2. Los números de la pantalla de emergencia se suman sin compararse.** `EmergencyCallsPage` pinta la policía del país, el supervisor, los del sitio y los del país, uno tras otro. Si el sitio tiene anotado el 110, sale dos veces. Nadie decide cuáles van primero: salen hasta 8 botones iguales.

**3. El mismo párrafo se repite debajo de cada botón que calla.** `PanicScreens.hushes` da el texto completo para "SOLO CALLAR", "VER CASO Y MÁS OPCIONES" y "LLAMÉ Y ES FALSA ALARMA".

## Función dueña de la regla

- `lib/push/phone_setup.dart`
- `lib/panic/emergency_calls.dart`
- `lib/panic/panic_screens.dart`

## Cómo decide

- **`phone_setup.dart` (nuevo): qué se ve según los permisos.** Una función sin pantalla recibe el estado de cada permiso, el rol, y si este teléfono ya se preparó alguna vez con esta persona. Contesta una de tres cosas:

| Respuesta | Cuándo | Qué se ve |
|---|---|---|
| Lista | No falta nada, o lo que falta se puede saltar y se saltó | La app |
| Aviso | Ya se había preparado y falta algo obligatorio | La app completa, con una franja fija arriba |
| Preparar | Nunca se preparó, o la persona pidió abrir la preparación | La página de preparación, encima de la app |

- "Ya se había preparado" se guarda en el teléfono por persona, la primera vez que lo obligatorio queda completo. Sobrevive a cerrar la app. No sobrevive a desinstalarla.
- Qué es obligatorio la primera vez **no cambia**.
- La puerta **nunca quita la app del árbol**. La página va encima, como en `TermsGate`. Debajo siguen vivos el turno, el latido y el SOS.
- `PanicHost` pasa a ir por fuera de la puerta: un pánico que entra mientras Ana prepara su teléfono se ve encima.
- La página lleva arriba el mismo botón de SOS (`PanicButton`) para quien ya tiene SOS: guarda, supervisor y administrador. Monitoreo no tiene SOS y no lo gana aquí. Al guarda le sale además "Llamar a mi supervisor", con el teléfono que ya usa el pánico (`PanicContext.guardInfo`). Si no se conoce, los números de emergencia del país.
- Quien abrió la preparación desde adentro ("Preparar ahora") tiene "Volver".
- La franja dice qué falta con palabras de la calle y trae ARREGLAR, que abre el ajuste de ese permiso. Si faltan varios, primero el más grave para oír un pánico: notificaciones, batería, pantalla completa, mostrar encima, inicio automático. La ubicación del guarda no sale aquí: ya la avisa su pantalla. La del administrador sí, con el texto de hoy.
- Lo que el servidor sabe de un teléfono con algo faltante no cambia: viaja en cada latido y lo decide `private.guard_perms_missing`.
- Lo que hoy frena "Iniciar turno" o el registro del teléfono no cambia (`ensureAlarmReady`, `phone_request`).
- **`emergency_calls.dart`: qué números salen y en qué orden.** Una función junta los del país, el supervisor y los del sitio:
  - Botones grandes: Policía, Bomberos y Mi supervisor. Policía y Bomberos son los del país, porque son gratis aun sin saldo.
  - El resto queda detrás de "Más números", a un toque.
  - Dos escritos distinto pero iguales al marcar son uno solo: se comparan los dígitos, y con 8 o más basta con que uno termine en el otro ("+502 5555 0000" y "5555-0000"). Se queda el que va primero.
  - Un país sin número de bomberos no enseña un botón vacío.
- **`panic_screens.dart`: qué hace un botón que calla.** El texto completo sale una vez, debajo de "SOLO CALLAR". Los otros dos llevan uno corto: "También calla solo este teléfono; no atiende el pánico."

## Qué se borra

- `lib/push/push.dart`: `_allOk`, `_requiredOk`, `_gpsCleared` y `NoLocationNotice`. Decidían lo mismo en cuatro lugares.

## Qué más cambia

- `lib/auth/auth_gate.dart`: `PanicHost` por fuera de la puerta.
- `lib/panic/panic.dart`: usa el texto corto donde toca.
- `docs/mapa-de-pantallas.md` y `docs/alertas-y-panico.md`: lo que ve cada rol.
- Sin migración, sin función de servidor y sin cambio en Android nativo.

## Lo que queda fuera

- "Fue real y se atendió" al cerrar un pánico. Hoy un pánico real y una falsa alarma se guardan iguales; hace falta un resultado nuevo en la base. Va en su propio diseño.
- El paso "Inicio automático" del Huawei, que abre una pantalla donde esa opción no está. Ya está anotado aparte.

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Beto está de turno y Android vuelve a restringir la batería: al volver a la app sigue en su pantalla, con SOS y la franja "batería" | `test/sos_nunca_tapado_test.dart` |
| C2 | En C1 la app no se desarma: su pantalla no se cierra ni se crea otra vez, así que el servicio de turno no se detiene | `test/sos_nunca_tapado_test.dart` |
| C3 | Lo mismo si pierde notificaciones, pantalla completa, mostrar encima o inicio automático, uno por uno | `test/sos_nunca_tapado_test.dart` |
| C4 | Beto cierra la app y la abre otra vez con el permiso perdido: entra, con la franja | `test/sos_nunca_tapado_test.dart` |
| C5 | Teléfono nuevo con algo obligatorio sin dar: sale la preparación, con SOS y "Llamar a mi supervisor", y no hay "Continuar" | `test/sos_nunca_tapado_test.dart` |
| C6 | En C5 no se conoce el teléfono de Ana: salen los números de emergencia del país | `test/sos_nunca_tapado_test.dart` |
| C7 | En C5 el SOS sale de verdad: la pantalla de Beto está armada debajo y lo envía | `test/sos_nunca_tapado_test.dart` |
| C8 | Otra persona entra en ese mismo teléfono: "ya se había preparado" no le vale, se mira para ella | `test/sos_nunca_tapado_test.dart` |
| C9 | Beto arregla el permiso y vuelve: la franja se quita sola | `test/sos_nunca_tapado_test.dart` |
| C10 | Faltan dos: la franja dice el más grave y, al arreglarlo, el otro | `test/sos_nunca_tapado_test.dart` |
| C11 | Ana prepara su teléfono y entra un pánico: la pantalla roja sale encima de la preparación | `test/sos_nunca_tapado_test.dart` |
| C12 | Julia no da la ubicación: entra con su aviso de hoy | `test/sos_nunca_tapado_test.dart` |
| C13 | Monitoreo en la preparación: sin botón de SOS, como en el resto de su app | `test/sos_nunca_tapado_test.dart` |
| C14 | Beto toca "Preparar ahora" desde adentro: sale la preparación con "Volver", y volver no lo saca del turno | `test/sos_nunca_tapado_test.dart` |
| C15 | Falta solo lo que se puede saltar: "Continuar de todos modos" sale igual que hoy | `test/sos_nunca_tapado_test.dart` |
| C16 | El sitio tiene anotado el 110: sale una sola vez | `test/llamadas_sin_repetir_test.dart` |
| C17 | Salen tres botones grandes y el resto al tocar "Más números"; no se pierde ninguno | `test/llamadas_sin_repetir_test.dart` |
| C18 | El supervisor es también un contacto del sitio, escrito con +502: sale una vez, como supervisor | `test/llamadas_sin_repetir_test.dart` |
| C19 | Sin supervisor conocido: Policía y Bomberos, sin botón vacío | `test/llamadas_sin_repetir_test.dart` |
| C20 | País con un solo número (Costa Rica, 911): un botón, sin repetirlo como bomberos | `test/llamadas_sin_repetir_test.dart` |
| C21 | Dos números cortos distintos que terminan igual no se juntan | `test/llamadas_sin_repetir_test.dart` |
| C22 | Pánico cerrado: Policía y supervisor, como hoy | `test/llamadas_sin_repetir_test.dart` |
| C23 | Pantalla roja: el párrafo de callar sale una vez, y los otros botones que callan llevan el texto corto | `test/atender_avisa_antes_test.dart` |
| C24 | La preparación, la franja y la pantalla de emergencia se leen a 360 px con letra grande | `test/sos_nunca_tapado_test.dart` |
