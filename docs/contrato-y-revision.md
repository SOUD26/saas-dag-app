# Contrato primero, revisor independiente y pruebas de coherencia (Isaac, 2026-12-19)

**Por qué:** las fallas del 19/12 nacieron de reglas repetidas en varios PR (3 reglas distintas para "quién tiene el puesto", un cuaderno del sitio compartido por todos los roles sin pensar en lo que ve el guarda, la hora armada en ~36 funciones) y de probar solo en una empresa limpia. Cada PR resolvía su pedazo y todo salía verde.

## 1. Contrato primero: una regla, un lugar
- Toda regla de negocio (quién tiene el puesto, cuándo hay alarma, qué ve cada rol, cómo se arma la hora) vive en UNA función SQL (o un solo helper en `lib/`) y está descrita en el contrato de su módulo. El resto del código la llama; no la copia.
- Antes de escribir una regla: buscarla. `grep -rn "<palabra clave>" supabase/migrations lib` y reutilizar la que exista. Si hay varias, no se agrega otra: se dice en el PR cuál es la dueña y, si hace falta unificar, va en un PR aparte.
- Prohibido duplicar una regla en pantalla y en SQL, o en dos funciones. Una tabla compartida por varios roles (p. ej. `site_log`) se escribe y se lee pensando en lo que ve CADA rol, incluido el guarda.
- Si el módulo aún no tiene contrato, el PR que lo toca lo declara en el cuerpo ("sin contrato: regla X vive en función Y") y avisa al coordinador. Contratos por módulo: turnos y alertas primero.

## 2. Revisor independiente (obligatorio)
Aplica a todo PR que toque **base de datos (migraciones/RLS), alertas o turnos**. Los PR solo de pantallas o documentos no lo necesitan.
1. Cuándo: antes de pasar el PR de borrador a listo. El hilo que construye lo pide al coordinador (no se revisa a sí mismo).
2. Quién: otro Claude (Fable) que no participó. Recibe SOLO el PR (diff) y el contrato del módulo; no recibe la explicación del hilo, para no heredar sus supuestos.
3. Lista fija que responde:
   - ¿Esta regla ya existe en otra parte (SQL o `lib/`)?
   - ¿Quién más lee o escribe estas tablas y qué verá cada rol (admin, supervisor, guarda, monitoreo, cliente, condómino)?
   - ¿Qué pasa con datos viejos, con interruptores apagados (como en Seguridad Guatemala) y con una empresa nueva?
   - ¿Contradice el contrato?
4. Resultado: **"pasa"** o una lista de fallas. Sin "pasa" por escrito en el PR, no se fusiona. Con fallas, se corrigen y se pide nueva revisión.

## 3. Pruebas de coherencia
- "Pruebas de coherencia" = pruebas que comparan lo que ve cada rol con la verdad de la base, con datos como los de Seguridad Guatemala (interruptores apagados, datos viejos). Se construyen en un hilo aparte.
- Todo PR que cambie lo que ve un rol debe dejarlas en verde y, si agrega una vista o regla nueva, agregar su caso. Mientras no existan, el PR lo dice textualmente ("pruebas de coherencia: aún no existen") y cumple el punto 2.

## 4. "Persona vigente" está escrita en cuatro funciones (2026-12-19)
- La condición "persona activa y, si tiene empresa, empresa activa" vive hoy en `private.user_role`, `private.user_company`, `private.user_client` y `private.sees_site` (esta última lee el perfil directo por velocidad, PR 166).
- Quien agregue una condición nueva (p. ej. otra columna que suspenda a la persona) debe ponerla en las cuatro y sumar su caso a `supabase/tests/permiso_del_sitio_una_lectura.sql`: esa prueba compara `sees_site` con las otras tres, pero solo con los casos que tiene escritos.
- Pendiente (PR aparte): una sola función "mi perfil vigente" que usen las cuatro.
