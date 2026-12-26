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
- **Dueño único:** `lib/widgets/load_state.dart`. Ninguna pantalla escribe su propia franja, su propia frase ni su propio "no hay".
  - `LoadState`: si el dato es bueno y de qué hora. Cada pantalla o tarjeta que lee del servidor tiene el suyo.
  - `LoadGate` (página) y `LoadGate.card` (tarjeta, ventana, lista): **la forma normal de usarlo**. Cargando, "No se pudo actualizar", o los datos con la franja encima si no se pudieron renovar.
  - `StaleStrip`, `FirstLoad`: la franja sola y la primera carga, para pantallas que ya tienen su armazón.
  - `LoadScope` + `AllGood`, `EmptyState`, `NoneText`, `countText`: "todo bien", "no hay" y el cero solo se escriben si el dato es bueno. Una ventana o página nueva se abre fuera del `LoadScope`: `showAppSheet` se lo lleva solo; con `showDialog`, `showModalBottomSheet` o una página hay que ponerlo.
  - `EditLock`: lo que se edita y se guarda entero (ajustes, puntos) queda apagado mientras el dato no sea bueno.
  - `loadPart`: una parte que puede fallar sola; `or(último)` conserva lo que ya se sabía.
- **Un fallo parcial no borra lo ya visto:** el documento vencido, la consecuencia firmada o la alerta conocida siguen a la vista, y la franja dice qué parte falló y de qué hora es (`AdminData.staleNotes`).
- **Prohibido:** convertir un fallo en lista vacía (`catch` u `onError` que devuelve `[]`). Si una parte puede faltar, se dice cuál (`AdminPart`, `loadSiteBoard().complete`).
- **Sitios:** el nivel `SiteLevel.unknown` ("Sin actualizar", gris) reemplaza al verde cuando no se pudo confirmar. Rojo, naranja y amarillo conocidos se mantienen. Las tarjetas y la ficha usan el mismo cargador, `loadSiteBoard()`.
- **Editar:** lo que no cargó no se edita: el formulario no aparece y no hay botón Guardar. Guardar una lista vacía por fallo borraría guardas, supervisores o números que sí existen. **Lo que se guarda como lista entera** (sitios de un supervisor, de un cliente o de un guarda) **se lee del servidor al abrir la ventana**, nunca de los datos del Panel: con una lista vieja se quitaría lo que otra persona acaba de asignar.
- **Pruebas:** `test/fallo_de_carga_test.dart`, `test/fallo_de_carga_guardar_encima_test.dart` y `test/fallo_de_carga_ataques_test.dart` (una pantalla nueva que lee del servidor se agrega a `screens` o a `outage`). `test/fallo_de_carga_guardiana_test.dart` lee el código de toda la app y falla si una pantalla escribe su propio aviso, su propio "no hay", se traga un fallo (también devolviendo `null` o `false`), abre una ventana sin `LoadScope`, guarda una lista entera sin leerla o lee sin `LoadState`; las excepciones van ahí, por archivo y con su motivo.
- La app del guarda y la garita no entran aquí: trabajan sin señal con su cola (`docs/estabilidad.md`). Tampoco el pánico, la entrada a la app ni los términos. **Condominios (`lib/screens/condo/`) está pendiente**, en su propio PR: la guardiana lleva la cuenta.
- **Un fallo dentro de una ventana se dice dentro de la ventana.** `toast()` sale en la pantalla de fondo: con una ventana u hoja abierta queda tapado y la persona no sabe por qué no se guardó. La ventana de cubrir (`showCoverDialog`) muestra el motivo en `CoverSaveError`, fijo encima de los botones. No se dibujan avisos por encima de toda la app: taparían el SOS de la barra de abajo (el pánico nunca se bloquea). Prueba: `test/voy_a_cubrir_desde_la_alerta_test.dart` (incluye mantener el SOS con un aviso largo en pantalla). Las demás ventanas que aún avisan con `toast()` quedan pendientes.
- **"Voy a cubrir" desde la alerta:** lo decide `alertOffersCover` (`lib/screens/sites/alert_cover.dart`) y sale igual en la conversación y en la hoja de la tarjeta del sitio, tenga o no guarda la alerta (la roja que nace cuando quien cubría toca "Me voy" no tiene guarda). El texto de la hoja lo da `alertPostHint` según `cover_state` (sin nadie, en camino, cubierto, no llegó). Prueba: `test/voy_a_cubrir_desde_la_alerta_test.dart`.

## En qué orden sale una lista (2026-12-25)
- **Dueña única:** `lib/util/orden.dart`. Ninguna consulta llama a `.order(`: la librería ordena de mayor a menor si no se le dice el sentido, al revés que SQL, y así las listas salían volteadas y cada guardado las volteaba en la base. Se elige una de sus cuatro formas y se agrega la fila a `supabase/tests/orden_de_las_listas.sql`; `test/orden_de_listas_test.dart` falla si no. Diseño y casos: `docs/disenos/orden-de-las-listas.md`.
