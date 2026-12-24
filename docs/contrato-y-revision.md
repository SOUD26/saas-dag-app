# Contrato primero, revisor independiente y pruebas de coherencia (Isaac, 2026-12-19)

**Por qué:** las fallas del 19/12 nacieron de reglas repetidas en varios PR (3 reglas distintas para "quién tiene el puesto", un cuaderno del sitio compartido por todos los roles sin pensar en lo que ve el guarda, la hora armada en ~36 funciones) y de probar solo en una empresa limpia. Cada PR resolvía su pedazo y todo salía verde.

## 1. Contrato primero: una regla, un lugar
- Toda regla de negocio (quién tiene el puesto, cuándo hay alarma, qué ve cada rol, cómo se arma la hora) vive en UNA función SQL (o un solo helper en `lib/`) y está descrita en el contrato de su módulo. El resto del código la llama; no la copia.
- Antes de escribir una regla: buscarla. `grep -rn "<palabra clave>" supabase/migrations lib` y reutilizar la que exista. Si hay varias, no se agrega otra: se dice en el PR cuál es la dueña y, si hace falta unificar, va en un PR aparte.
- Prohibido duplicar una regla en pantalla y en SQL, o en dos funciones. Una tabla compartida por varios roles (p. ej. `site_log`) se escribe y se lee pensando en lo que ve CADA rol, incluido el guarda.
- Si el módulo aún no tiene contrato, el PR que toca alertas, turnos, relojes o pánico NO sigue: se detiene y avisa al coordinador (2026-12-21). Para otros módulos basta declararlo en el cuerpo ("sin contrato: regla X vive en función Y") y avisar. Contratos por módulo: turnos y alertas primero.

## 2. Revisor independiente (obligatorio)
Aplica a **todo PR, salvo los que solo tocan pruebas o documentos**: también a los de pantallas y a los del CI.
1. Cuándo: antes de pasar el PR de borrador a listo. El hilo que construye lo pide al coordinador (no se revisa a sí mismo).
2. Quién: otro Claude en Opus (decisión de Isaac, 2026-12-20) que no participó; quien construye nunca se revisa a sí mismo. Recibe SOLO el PR (diff) y el contrato del módulo; no recibe la explicación del hilo, para no heredar sus supuestos.
3. Lista fija que responde:
   - ¿Esta regla ya existe en otra parte (SQL o `lib/`)?
   - ¿Quién más lee o escribe estas tablas y qué verá cada rol (admin, supervisor, guarda, monitoreo, cliente, condómino)?
   - ¿Qué pasa con datos viejos, con interruptores apagados (como en Seguridad Guatemala) y con una empresa nueva?
   - ¿Contradice el contrato?
   - Si el PR reescribe funciones SQL: leer el informe "Funciones SQL reescritas" del chequeo `barrera` (o correr `python3 ci/barrera/funciones_reescritas.py origin/app-login`) y comprobar, función por función, que cada trozo quitado o cambiado es a propósito y que el motivo escrito en la migración (`-- barrera: quita líneas de …`) es cierto. Un motivo falso o vago es NO PASA.
   - Leer en la descripción las secciones "Reglas del contrato que toca y su prueba" y "Supuestos y decidido por Claude" contra el contrato completo, y abrir cada enlace de "Isaac lo vio". `barrera` solo comprueba que existan y que cada punto lleve su marca; que sean verdad y estén completas lo decide el revisor. Un punto marcado "no cambia quién puede, a quién le suena ni quién responde" que sí lo cambia = NO PASA. Lo mismo con "Causa raíz", "Función dueña de la regla" y "Qué se borró": el revisor busca en `supabase/migrations` y `lib` si la regla se decide también en otro lugar; una copia que quedó o una condición agregada fuera de la dueña = NO PASA.
4. Resultado: **"pasa"** o una lista de fallas. Sin "pasa" por escrito en el PR, no se fusiona. Con fallas, se corrigen y se pide nueva revisión.

## 3. Pruebas de coherencia
- "Pruebas de coherencia" = pruebas que comparan lo que ve cada rol con la verdad de la base, con datos como los de Seguridad Guatemala (interruptores apagados, datos viejos). Se construyen en un hilo aparte.
- Todo PR que cambie lo que ve un rol debe dejarlas en verde y, si agrega una vista o regla nueva, agregar su caso. Mientras no existan, el PR lo dice textualmente ("pruebas de coherencia: aún no existen") y cumple el punto 2.

## 4. "Persona vigente" está escrita en cuatro funciones (2026-12-19)
- La condición "persona activa y, si tiene empresa, empresa activa" vive hoy en `private.user_role`, `private.user_company`, `private.user_client` y `private.sees_site` (esta última lee el perfil directo por velocidad, PR 166).
- Quien agregue una condición nueva (p. ej. otra columna que suspenda a la persona) debe ponerla en las cuatro y sumar su caso a `supabase/tests/permiso_del_sitio_una_lectura.sql`: esa prueba compara `sees_site` con las otras tres, pero solo con los casos que tiene escritos.
- Pendiente (PR aparte): una sola función "mi perfil vigente" que usen las cuatro.
- **2026-12-23:** "persona vigente" también está en `private.my_sites` (la misma regla de `sees_site`, para todos los sitios de una vez). Quien cambie `sees_site` cambia `my_sites` en la misma migración; `supabase/tests/permisos_una_vez_por_consulta.sql` las compara persona por persona y falla si se separan. Lo mismo `private.supervises_guard` con `private.my_supervised_guards`.

## 5. Cada requisito nombra su botón, su pantalla, su rol y su prueba (Isaac, 2026-12-21)
Un requisito de contrato (R14, R15...) no se acepta si no dice: (a) el botón o hecho que lo dispara, (b) la pantalla donde se ve, (c) qué rol la ve y (d) su prueba de punta a punta. Sin esas cuatro cosas queda "borrador" y nadie lo construye. Lo que toca vida (pánico, avisos, alertas, turnos, cola del guarda) solo está "hecho" cuando se vio en el **móvil real** en Seguridad Guatemala con el rol real; lo que es solo web, en la web con ese rol.

## 6. Cada evento con su ciclo completo
Todo contrato de alertas, turnos o relojes lleva, por evento, una tabla: **quién lo abre / quién lo cierra (y qué lo apaga si nadie lo cierra) / a quién le llega de verdad (con acuse de entrega, no "se encoló") / qué pasa si falta teléfono, señal o permiso**. Cada fila tiene su prueba, incluidas la de cierre y la de "nadie alcanzable". El revisor usa la tabla como lista de chequeo. Motivo: lo que más tumbó PR (162, 175, 182, 184) fue algo que se abre y no se cierra, o un aviso que se da por entregado sin estarlo.

## 7. Una regla, un dueño, y que no dependa solo de buscar a mano
El contrato lista, por regla, la única función dueña y todo lo que debe llamarla. Lo reemplazado (p. ej. `post_occupants`, `post_holders`, horas formateadas a mano) se anota como prohibido. **Hecho (PR 186):** `supabase/tests/una_regla_un_dueno.sql` falla si una función nueva reescribe el titular del puesto (`post_occupants`/`post_holders`, dueña `private.post_guards`), inserta en `push_outbox` (dueña `private.push_enqueue`) o escribe el título "Sin señales" (dueña `private.presence_limits`), o nombra las columnas de "la causa terminó" (dueñas `private.alert_cause_*`). Las listas de excepciones están en la propia prueba y solo se achican; una excepción nueva se escribe ahí, a la vista del revisor. Para sumar otra regla vigilada: agregar su patrón y su dueña a esa prueba. El revisor sigue mirando lo que la prueba no alcanza (reglas escritas en `lib/`).

## 8. Pruebas que fallan primero y publicación a medias
- Todo PR de alertas, turnos o relojes trae una prueba que reproduce el caso exacto de la falla y que **falla con el código anterior**; el PR muestra el rojo y luego el verde. Corre también con la copia de datos reales de staging (guardas fantasma, casos viejos, sin turnos programados).
- Todo PR con migración y función de servidor declara el orden de publicación y funciona con la versión anterior del otro lado ("una función nueva tiene que funcionar con la base de antes"). El revisor lo comprueba.
- En cambios de CI, el revisor dice qué pasos NO corren en el PR.

## 9. Diseño aprobado antes de programar (Isaac, 2026-12-24)
Motivo: el PR 225 dio siete vueltas de revisión, cuatro por la misma causa, porque el revisor veía el trabajo ya hecho. Vale para todo PR que cambie una regla de la base, alertas, pánico o turnos.

**Pasos**
1. El constructor copia `docs/disenos/PLANTILLA.md` a `docs/disenos/<tema>.md`, lo llena y sube **solo eso** (el repo es público: sin datos reales). Abre el PR en borrador.
2. Pide al coordinador un revisor independiente, que lee el diseño y el contrato completo. Si lo aprueba, comenta en el PR un renglón exacto: `Diseño: PASA docs/disenos/<tema>.md <huella>`. La huella sale de `git rev-parse HEAD:docs/disenos/<tema>.md`. Si no, escribe la lista de lo que falta.
3. El constructor pone en la descripción la sección "Diseño aprobado" con la ruta y el enlace al comentario, y recién entonces programa.
4. Si al programar aparece algo que el diseño no dice, se detiene, cambia el diseño y pide otra aprobación. La descripción conserva el enlace de la primera y agrega la nueva.
5. El revisor del PR terminado (punto 2) compara el código con el diseño. No repite la discusión del diseño.

**Qué comprueba `barrera` sola** (`ci/barrera/diseno_aprobado.py`): que el diseño exista y traiga causa, dueña, qué se borra y casos; que cada caso lleve su número y ese número aparezca en la prueba que nombra; que toda función, política, restricción, disparador o índice único que tocan las migraciones esté nombrado en el diseño, y que lo que dice borrar se toque; que el comentario exista, sea de alguien con permiso en el repo y apruebe ese texto exacto (una letra distinta pide otra aprobación); y que la primera aprobación sea anterior al primer commit que toca la regla.

**Qué NO puede ver, y el revisor del PR tiene que comprobar siempre** (si falla uno, NO PASA):
- Que quien aprobó no sea quien construyó: todos los hilos escriben en GitHub con la misma cuenta.
- Que el diseño sea bueno y no falten casos, y que cada prueba compruebe de verdad el caso que nombra.
- Que las horas de los commits no estén cambiadas.
- Que un PR que solo toca la app, el servidor o el teléfono y dice "Ninguna" no cambie una regla. Tampoco se ve sola una condición agregada dentro de una función que el diseño sí nombra, ni un objeto creado con nombre armado al vuelo.
- Una regla en las carpetas de la app que el chequeo deja fuera (`APP_FUERA`: tema, piezas de pantalla, legal, actualización, condominio, garita y súper admin).

Los PR 224, 225 y 226 ya estaban programados: necesitan el diseño aprobado igual, pero no se les mira el orden. Esa lista no crece.
