# Contrato primero, revisor independiente y pruebas de coherencia (Isaac, 2026-12-19)

**Por qué:** las fallas del 19/12 nacieron de reglas repetidas en varios PR (3 reglas distintas para "quién tiene el puesto", un cuaderno del sitio compartido por todos los roles sin pensar en lo que ve el guarda, la hora armada en ~36 funciones) y de probar solo en una empresa limpia. Cada PR resolvía su pedazo y todo salía verde.

## 1. Contrato primero: una regla, un lugar
- **Seguridad ya tiene contratos:** se empieza por `reglas-base.md` y sigue el del módulo (turnos, rondas o alertas). Dónde están: `CLAUDE.md`, "Reglas de Seguridad". Constructor y revisor los leen completos.
- Toda regla de negocio (quién tiene el puesto, cuándo hay alarma, qué ve cada rol, cómo se arma la hora) vive en UNA función SQL (o un solo helper en `lib/`) y está descrita en el contrato de su módulo. El resto del código la llama; no la copia.
- Antes de escribir una regla: buscarla. `grep -rn "<palabra clave>" supabase/migrations lib` y reutilizar la que exista. Si hay varias, no se agrega otra: se dice en el PR cuál es la dueña y, si hace falta unificar, va en un PR aparte.
- Prohibido duplicar una regla en pantalla y en SQL, o en dos funciones. Una tabla compartida por varios roles (p. ej. `site_log`) se escribe y se lee pensando en lo que ve CADA rol, incluido el guarda.
- Si el módulo aún no tiene contrato, el PR que toca alertas, turnos, relojes o pánico NO sigue: se detiene y avisa al coordinador (2026-12-21). Para otros módulos basta declararlo en el cuerpo ("sin contrato: regla X vive en función Y") y avisar.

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
El contrato lista, por regla, la única función dueña y todo lo que debe llamarla. Lo reemplazado (p. ej. volver a leer las actas para saber quién está, horas formateadas a mano) se anota como prohibido. **Hecho (PR 186):** `supabase/tests/una_regla_un_dueno.sql` falla si una función nueva vuelve a deducir quién está en un puesto o dónde está quien ya cubre (dueñas `private.post_people` y `private.cover_place`), inserta en `push_outbox` (dueña `private.push_enqueue`) o escribe el título "Sin señales" (dueña `private.presence_limits`), o nombra las columnas de "la causa terminó" (dueñas `private.alert_cause_*`). Las listas de excepciones están en la propia prueba y solo se achican; una excepción nueva se escribe ahí, a la vista del revisor. Para sumar otra regla vigilada: agregar su patrón y su dueña a esa prueba. El revisor sigue mirando lo que la prueba no alcanza (reglas escritas en `lib/`).

## 8. Pruebas que fallan primero y publicación a medias
- Todo PR de alertas, turnos o relojes trae una prueba que reproduce el caso exacto de la falla y que **falla con el código anterior**; el PR muestra el rojo y luego el verde. Corre también con la copia de datos reales de staging (guardas fantasma, casos viejos, sin turnos programados).
- Todo PR con migración y función de servidor declara el orden de publicación y funciona con la versión anterior del otro lado ("una función nueva tiene que funcionar con la base de antes"). El revisor lo comprueba.
- En cambios de CI, el revisor dice qué pasos NO corren en el PR.

## 9. Diseño aprobado antes de programar (Isaac, 2026-12-24)
Motivo: el PR 225 dio siete vueltas de revisión, cuatro por la misma causa, porque el revisor veía el trabajo ya hecho. El diseño de este candado está en `docs/disenos/candado-del-diseno.md`.

**A qué PR se le pide:** a todo el que toque `supabase/`, `android/` o `lib/`. Quedan libres solo las pruebas, los documentos, `lib/theme.dart` y el PR **sin migración** cuya "Función dueña" es solo "Ninguna: motivo" (textos, aspecto). Una migración siempre lo pide, aunque solo agregue una columna: basta un diseño de pocos renglones, con dueña "Ninguna: motivo".

**Pasos**
1. El constructor copia `docs/disenos/PLANTILLA.md` a `docs/disenos/<tema>.md`, lo llena y sube **solo eso** (el repo es público: sin datos reales). Abre el PR en borrador.
2. Pide al coordinador un revisor independiente, que lee el diseño y el contrato completo. Si lo aprueba, comenta en el PR **solo** este renglón, sin nada más (la firma automática no estorba): `Diseño: PASA docs/disenos/<tema>.md <huella>`. Las observaciones van en otro comentario. La huella sale de `git rev-parse HEAD:docs/disenos/<tema>.md`. Si no, escribe la lista de lo que falta.
3. El constructor pone en la descripción la sección "Diseño aprobado" con la ruta y el enlace al comentario, y recién entonces programa.
4. Si al programar aparece algo que el diseño no dice, se detiene, cambia el diseño y pide otra aprobación. La descripción conserva el enlace de la primera y agrega la nueva. Un PASA se retira borrando o editando su comentario.
5. El revisor del PR terminado (punto 2) compara el código con el diseño. No repite la discusión del diseño.

**Qué comprueba `barrera` sola** (`ci/barrera/diseno_aprobado.py`):
- Este PR agrega o cambia el diseño, y trae causa, dueña, qué se borra y casos. El de otro PR ya publicado no sirve.
- Cada caso lleva número, dice qué tiene que pasar y su número aparece en la prueba que nombra.
- Cada objeto que tocan las migraciones está nombrado en dueña, qué se borra o qué más cambia, y lo que dice borrar se toca.
- El comentario es de este PR, de alguien con permiso, no dice nada más y aprueba ese texto exacto (una letra distinta pide otra aprobación).
- Todo se programó después de la primera aprobación de un diseño completo, y cada objeto, después de la primera que ya lo nombraba.

**Qué NO puede ver, y el revisor del PR tiene que comprobar siempre** (si falla uno, NO PASA):
- Que quien aprobó no sea quien construyó: todos los hilos escriben en GitHub con la misma cuenta.
- Que el diseño sea bueno y no falten casos, y que cada prueba compruebe de verdad el caso que nombra.
- Que las horas de los commits no estén cambiadas.
- Que un PR sin migración que dice "Ninguna" no cambie una regla.
- Qué cambia por dentro de un objeto ya nombrado. Una política, restricción o disparador se ve por el nombre de su tabla, no por el suyo.
- Las filas que escribe una migración (`alert_rules`, `cron`, `permissions`), lo creado con nombre armado al vuelo, `alter routine`, `create rule`, `alter index` y dar un rol a otro: el diseño se pide igual, pero esos nombres no se comparan.
- Código de la app o del servidor agregado después de ampliar el diseño: solo se compara con la primera aprobación.

Los PR 224, 225 y 226 ya estaban programados: necesitan el diseño aprobado igual, pero no se les mira el orden. Esa lista no crece.

## 10. Publicar lo que toca alertas o pánico, con gente adentro (2026-12-25)
Motivo: publicar no detiene el sistema. **Una función que ya empezó sigue con su texto viejo hasta el final**, aunque la migración la cambie mientras espera. En el PR 237, un pánico que entraba en el medio segundo en que la tabla estaba tomada daba error y se guardaba 10 segundos después, y otras acciones dejaban datos desparejos sin ningún error. El mismo hueco salió en el diseño del PR 249.

**La regla.** Una migración que toca alertas o pánico tiene que servirle a la vez al texto viejo y al nuevo. Si no puede, va en dos, seguidas y en el mismo PR:
1. **La primera solo agrega.** Lo nuevo existe y las funciones ya lo escriben, pero nada lo exige y todas siguen decidiendo con lo de antes. No se borra ni se exige nada que use el texto viejo: ni una función, ni un disparador, ni una columna obligatoria.
2. **La segunda exige y borra.** Empieza esperando, sin ocupar ninguna tabla, a que termine lo que ya había empezado (el primer bloque de `20261224213900_que_hecho_es_una_alerta.sql`, que se copia tal cual). Después llena o corrige lo guardado, exige lo nuevo, pasa a decidir con ello y borra lo viejo.

Entre una y otra el sistema tiene que funcionar completo: si la segunda no entra, así se queda hasta volver a publicar.

**Tomar la tabla de alertas:** al final, lo menos posible, esperando 2 segundos como mucho y soltándola para volver a intentar (el bloque de esas mismas migraciones). Nunca formarse sin límite: detrás de esa fila se forma también el pánico.

**La prueba:** `supabase/tests/dos_conexiones/publicar_con_gente_adentro.sh`. Toma sola las migraciones nuevas que nombran alertas o pánico, las publica mientras un guarda pide auxilio y otros mandan avisos, y compara con lo mismo hecho en calma. No hay que anotar la migración en ninguna parte. Si el PR cambia otra acción que puede quedar a medias (el latido, por ejemplo), la suma en "acciones" y muestra que falla sin su arreglo.

**Si el PR cambia una regla a propósito,** lo que ya había empezado puede terminar bien con la regla de antes, y la prueba saldría roja sin haber falla. La comparación no se afloja ni se quita la acción. Se agrega el segundo resultado bueno: el de esa misma acción en calma con todo sin publicar. Vale terminar entero como antes o entero como después; una mezcla sigue siendo rojo. El diseño nombra qué acciones cambian y los dos resultados de cada una.

**El diseño lo dice:** la sección de publicación explica qué pasa con lo que ya empezó. Si no lo dice, el revisor responde NO PASA.

## 11. Orden de trabajo: uno a la vez por tema (Isaac, 2026-12-26)
Motivo: de los 45 PR que tocaron el sistema del 22 al 25 de diciembre, 7 se llevaron 145 de 239 horas. Eran los que tocaban las mismas reglas a la vez y se esperaban entre sí. Isaac eligió los tres cambios: uno a la vez por tema, diseños cortos y no repetir pruebas de más.

1. **Uno a la vez por tema.** Los temas son tres: puesto y cubrir; alertas y pánico; turnos. De cada uno hay un solo PR con código. El diseño de la parte siguiente puede ir en un PR en borrador, sin código, mientras termina la anterior (Isaac, 2026-12-30): así el revisor lo aprueba antes de que se guarde el primer código. Los demás esperan en la lista del coordinador, sin rama y sin código. Si un PR toca dos temas, ocupa los dos. Lo que no es de estos temas (textos, vista 3D, documentos, CI) sigue en paralelo.
2. **Diseños cortos.** Un diseño resuelve un solo tema y se puede publicar solo. Si para funcionar necesita otra parte, se dice cuál va primero, y el sistema queda completo entre una y otra. "Diseño aprobado antes de programar" (§9) no cambia.
3. **Unir `app-login` una sola vez, al final:** con el PASA escrito y cuando le toca publicar. Antes, solo si GitHub avisa de un choque o si el PR necesita algo recién publicado. La fusión exige la rama al día, así que lo que se publica siempre pasó la ronda completa con ese mismo código (si `app-login` solo trajo documentos, vale la de ese mismo día y no se repite). Si al unir hubo que resolver un choque en código, el revisor mira esa parte antes de fusionar.
4. **Documentos aparte.** Los cambios de solo documentos se suben cuando los chequeos ya terminaron: así no se repiten las pruebas largas (cómo funciona: `docs/ci-y-entorno.md`, "Un cambio solo de documentos no repite las pruebas largas"). Si se suben con los chequeos a medias, GitHub los cancela y empiezan de cero.

**No cambia:** el revisor independiente, los chequeos obligatorios ni la ronda completa antes de publicar. Los PR 224 y 226 ya estaban abiertos y siguen como están.
