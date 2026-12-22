# Pantallas, diseño y horas

> Cuándo leer: Leer al crear o cambiar cualquier pantalla (Flutter), texto en filas, pruebas de diseño o cualquier hora mostrada.
> Texto movido tal cual desde `CLAUDE.md` (sin resumir). Índice: `CLAUDE.md`.

## Diseño de pantallas: texto en filas (2026-12-12, error repetido)
- **Todo `Text` dentro de un `Row` va en `Expanded`/`Flexible`** (o con ancho definido). Sin eso, un texto largo desborda o, peor, queda con ancho casi cero y se parte letra por letra (pasó en «Tiempos de alertas», PR 77).
- **El tema da a `FilledButton` y `OutlinedButton` ancho mínimo infinito** (`Size.fromHeight(52)`): dentro de un `Row` o `Wrap` hay que ponerles `style: ButtonStyle(minimumSize: ...Size(0, 44))` o envolverlos en `Expanded`; si no, se comen todo el ancho y dejan sin espacio al texto de al lado.
- **Toda pantalla nueva o cambiada lleva prueba de diseño** (`test/support/layout_check.dart`, ejemplo `test/alert_timings_layout_test.dart`): la pinta a 360 px (teléfono) y 1280 px (escritorio) en cada estado (normal, con cambio sin guardar, apagado, listas largas) y falla si hay desborde o un texto más angosto que su palabra más larga. Para probarla sin servidor, el widget acepta datos de prueba (`@visibleForTesting`).
- "Hecho" en pantallas = captura real en web **y** en teléfono, mirando también el estado con botones activos (no solo el estado inicial).

## Horas en pantalla (2026-12-13)
- **Toda hora que se muestra pasa por `lib/util/clock.dart`** (`timeOf`, `fmtDayTime`, `fmtFullDateTime`, `fmtTimeText`, `Clock.hm`): la empresa elige 12 h o 24 h (`companies.time_format`, por defecto 12 h). Prohibido armar una hora a mano con `padLeft`.
- Lo que se GUARDA va siempre en 24 h ("07:05", `Clock.store`); el formato solo cambia cómo se ve. El SMS de pánico se queda en 24 h a propósito.
- **Textos que arma el servidor (2026-12-19):** toda hora que escribe una función SQL (detalle de alertas, mensajes, push, bitácora) sale de `private.hora(empresa, momento)`: formato de la empresa y fecha `DD/MM` delante si no es de hoy. El formato vive solo en `private.hora_formato`. Prohibido `to_char(... 'HH24:MI')` en una función; la prueba `supabase/tests/una_sola_regla_de_hora.sql` falla si aparece. Si un texto se lee después con un patrón (como hace `presence_check`), el patrón debe aceptar los dos formatos y la fecha.

## Llaves de las tarjetas en listas (2026-12-19)
- **Dos hijos vecinos de una lista (`ListView`, `AdminPage`) nunca llevan la misma `key`.** En el Panel del administrador seis tarjetas usaban `ValueKey(d.companyId)`; al recargar y aparecer o quitarse una tarjeta de arriba, Flutter las confundía y una quedaba sin dibujar ("Null check operator used on a null value" + "RenderBox was not laid out", 170 de los fallos de diciembre). Usar `cardKey('nombre', companyId)` de `admin_ui.dart`. `AdminPage` lo comprueba con un `assert` y `test/panel_card_keys_test.dart` lo cubre.

## Si no se pudo cargar, se dice; nunca es "todo bien" (2026-12-22, causa C8 de la auditoría)
- **Regla:** cuando una carga falla, la pantalla muestra **"No se pudo actualizar"**, la hora del último dato bueno y el botón **Reintentar**. Lo que ya se veía se conserva (una alerta conocida no desaparece), pero ninguna tarjeta queda en verde ni dice "todo en orden", "nada pendiente" o "0". Un cero sin confirmar se escribe "—".
- **Dueño único:** `lib/widgets/load_state.dart`. `LoadState` (dato bueno y su hora), `StaleStrip` / `StaleStrip.card` (la franja), `FirstLoad` (primera carga de una página), `LoadScope` + `AllGood` (las frases de "todo bien": solo se pintan si el dato es bueno), `countText` (el cero). Ninguna pantalla escribe su propia franja ni su propia frase.
- **Prohibido:** convertir un fallo en lista vacía (`catch` u `onError` que devuelve `[]`). Si una parte puede faltar, se dice cuál (`AdminPart`, `loadSiteBoard().complete`).
- **Sitios:** el nivel `SiteLevel.unknown` ("Sin actualizar", gris) reemplaza al verde cuando no se pudo confirmar. Rojo, naranja y amarillo conocidos se mantienen. Las tarjetas y la ficha usan el mismo cargador, `loadSiteBoard()`.
- **Editar:** lo que no cargó no se edita. Guardar una lista vacía por fallo borraría guardas, supervisores o números que sí existen.
- Prueba: `test/fallo_de_carga_test.dart` (una pantalla nueva que lee del servidor se agrega a su lista `screens`; también busca frases de "todo bien" escritas por fuera).
- La app del guarda no entra aquí: trabaja sin señal con su cola (`docs/estabilidad.md`).
