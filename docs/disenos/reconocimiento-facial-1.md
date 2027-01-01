# Diseño: reconocimiento facial, parte 1 (preparar todo, apagado)

Cumple la regla base 30. **Nace apagado para todas las empresas y no cambia nada de lo que hoy ve un guarda.**
La parte 2, cuando cierre comunicación madre, conecta la cara con recibir el puesto, el turno y el trabajo sin internet.

## Causa raíz

No corrige una falla en uso: prepara un módulo. Lo que la base guarda desde noviembre (`face_templates`, vacía) se hizo para otra idea y no sirve así:
- La fecha del consentimiento la escribe quien registra la cara, no el guarda.
- `get_site_face_templates` entrega a cada guarda las plantillas de todo su sitio, para comparar contra todos. La regla 30 compara a cada quien solo con la suya.
- No sabe de país, de motor, ni de quien no acepta. Si se programa encima, "¿usa la cara?" se contestaría en cuatro lugares.

Se arregla antes de guardar la primera cara: no hay datos que pasar.

## Función dueña de la regla

- Qué permite el país de una empresa: `private.face_country(uuid)`
- Si a este guarda se le compara la cara y, si no, por qué: `private.face_mode(uuid)`
- Qué contestó el guarda al texto vigente: `private.face_answer(uuid)`
- Quién maneja la cara de un guarda: `private.can_manage_face_of(uuid, uuid)` (ya existe, no cambia)
- Borrar una plantilla, por la causa que sea: `private.face_forget(uuid, text)`
- Qué motor vale hoy en la base: `private.face_engine()`
- Comparar dos caras y desde qué parecido pasa: `android/app/src/main/kotlin/com/saasdag/saas_dag_app/cara/FaceEngine.kt`
- Si hizo el movimiento pedido: `android/app/src/main/kotlin/com/saasdag/saas_dag_app/cara/Liveness.kt`

## Cómo decide

`private.face_mode` mira en este orden y contesta el primer "no". No se guarda: se calcula cada vez, así que no puede quedar viejo.

| Mira | Si no |
|---|---|
| La ficha del país está aprobada y permite la cara | `pais` |
| La empresa la tiene encendida | `empresa` |
| El administrador no se la apagó a él | `apagada` |
| Aceptó el texto vigente de su país | `sin_contestar` o `no_acepto` |
| Tiene plantilla del motor vigente | `sin_registrar` |
| Alguien la confirmó | `por_confirmar` |
| Todo sí | `comparar` |

- **Ficha del país** (columnas de `countries`): si se permite la cara, quién la aprobó y cuándo. Nacen en "no" y vacías. Una ley nueva es una columna más para todos, con su valor más estricto. Las demás opciones (exigirla, días de las fotos, jornada) entran con el PR que las haga cumplir: una casilla que no hace nada engaña.
- **Texto del permiso** (`face_texts`): por país, con versión y completo. No se edita: se publica otro y se vuelve a preguntar.
- **Respuesta** (`face_answers`): aceptó, no aceptó o retiró. Solo se agregan filas; vale la última. Va aparte de `terms_acceptances` porque es otra regla: sin términos no se usa la app, sin cara se trabaja igual.
- **Apagada a un guarda** (`face_exemptions`): motivo, quién y cuándo, y quién la volvió a encender.
- **Plantilla** (`face_templates`): una por guarda y motor. Nace sin confirmar y con una foto pequeña dentro de la misma fila. Al confirmarla o rechazarla la foto se borra en la misma operación: no quedan fotos sueltas.
- **Se borra la plantilla** al rechazarla, al no aceptar o retirar el permiso, al dar de baja al guarda, al apagar la empresa, al cambiar la empresa de país y al quitar la aprobación del país. Apagársela a un guarda no la borra.
- **Motor:** `FaceEngine` recibe la cara enderezada y devuelve números. Hoy es SFace reducido (licencia Apache 2.0) con el detector ML Kit, todo dentro del teléfono. Cambiarlo es otra clase y otro nombre en `private.face_engine()`.
- **Registrar:** el guarda, en su teléfono y sin turno, se toma 3 fotos con un movimiento al azar. Suben el promedio en números y una foto pequeña. Administración, o el supervisor con `caras.gestionar`, la compara con la foto de su ficha.
- **Medir el motor:** "Probar el reconocimiento facial", en la pantalla del súper admin. Compara a quien esté frente al teléfono consigo mismo, muestra parecido y segundos, y no guarda ni envía nada.
- **SOS:** la pantalla del permiso lleva el botón de siempre. La de la cámara lleva uno que la cierra y abre ese mismo SOS.

## Qué se borra

- `public.get_site_face_templates`.
- `face_templates.consent_signed_at` y las políticas `face_insert` y `face_delete` de `public.face_templates`: se escribe solo por las funciones de abajo.

## Qué más cambia

- `public.countries`: columnas `face_allowed`, `face_approved_by`, `face_approved_on`.
- `public.companies`: columna `face_on`. `face_required` no se toca: la lee el inicio de turno y nadie la enciende; la parte 2 la borra.
- `public.face_templates`: llave por guarda y motor; `model_version` pasa a `engine`; entran `photo`, `confirmed_by` y `confirmed_at`. `private.audit_face` anota también la confirmación.
- Tablas nuevas, sin escritura directa: `public.face_texts`, `public.face_answers`, `public.face_exemptions`.
- Funciones nuevas: `public.face_country_save` (súper admin), `public.face_company_set` y `public.face_exempt_set` (administrador), `public.face_mine`, `public.face_reply` y `public.face_enroll` (el guarda, solo lo suyo), `public.face_list`, `public.face_photo` y `public.face_confirm` (quien maneja caras).
- Disparadores que llaman a `private.face_forget`: `private.face_on_profile` (baja) en `public.profiles` y `private.face_on_company` (apagar o cambiar de país) en `public.companies`.
- App: `lib/cara/` (permiso, registro, lista, ficha del país, prueba), una línea en `lib/legal/terms_gate.dart`, `lib/screens/admin/admin_home.dart`, `lib/screens/supervisor/supervisor_home.dart` y `lib/screens/super/super_home.dart`.
- Android: carpeta `cara/`, su canal en `MainActivity.kt`, CameraX, ML Kit y onnxruntime. El APK de 64 bits pasa de 33 MB a unos 75; se mide en el PR.
- `supabase/tests/demo_staging.sql` y `ci/anonimizar-reglas.tsv`, por las columnas. Las plantillas, las fotos y las respuestas no viajan a la copia de staging.

**No se toca:** `guard_store.dart`, `guard_home.dart`, el cuaderno, la cola, el latido ni ningún archivo de los PR 333 y 335, salvo la lista de `supabase/tests/una_regla_un_dueno.sql`, donde se agregan las dueñas nuevas.
**Por eso la ficha no se puede aprobar todavía:** ver o retirar el permiso desde el menú del guarda vive en `guard_home.dart` y va en la parte 2. Hasta entonces el botón "Aprobar" sale apagado y lo dice. Nadie puede aceptar algo que no pueda retirar.

## Qué lee cada rol

- **Guarda, permiso:** el texto del país y "Puede decir que no: trabaja igual y una persona revisa su foto". Botones "Acepto", "No acepto" y "Decidir después".
- **Guarda, registro:** "Mire al frente", "Cierre los ojos y ábralos", "Gire la cabeza a su izquierda", "Hay poca luz. Acerque la cara a la pantalla". Al terminar: "Listo. Su administración va a confirmar que es usted". Sin señal: "No se pudo enviar. Busque señal y toque Reintentar".
- **Guarda, rechazada:** "Su administración no pudo confirmar su foto. Tómela otra vez, con buena luz y sin gorra".
- **Administrador, lista:** cuántos hay y quiénes en cada estado: registrada, por confirmar, falta registrar, no ha contestado, no aceptó, apagada (motivo, quién y desde cuándo).
- **Administrador, confirmar:** las dos fotos y "¿Es la misma persona?": "Sí, es Beto" o "No es Beto". Sin foto en la ficha: "Beto no tiene foto en su ficha. Súbala primero para poder comparar".
- **Administrador, apagar la empresa:** "Se borran las 41 caras registradas. Si la enciende otra vez, todos se registran de nuevo".
- **Administrador, apagársela a uno:** "Beto entra con contraseña y una persona revisa su foto. Escriba el motivo: queda con su nombre".
- **Administrador, país sin aprobar:** "El reconocimiento facial todavía no está aprobado en su país. No tiene que hacer nada".
- **Supervisor con permiso:** confirmar, solo los guardas de sus sitios. **Monitoreo:** no cambia.
- **Súper admin:** la ficha de cada país y a cuántas empresas toca. Nunca caras, fotos ni nombres.

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| F1 | País nuevo o sin aprobar: nadie usa la cara, aunque la empresa quiera encenderla | `supabase/tests/cara.sql` |
| F2 | Solo el súper admin cambia la ficha; los demás roles reciben un rechazo | `supabase/tests/cara.sql` |
| F3 | Se quita la aprobación del país: `pais` para todos y sus plantillas se borran | `supabase/tests/cara.sql` |
| F4 | El administrador enciende y apaga solo su empresa; al apagar se borran sus plantillas y queda en la bitácora | `supabase/tests/cara.sql` |
| F5 | Apagarla a un guarda sin motivo, o siendo supervisor: rechazado. Con motivo: quedan quién y cuándo, y al encenderla vuelve a como estaba | `supabase/tests/cara.sql` |
| F6 | El guarda no contesta o dice que no: `sin_contestar` o `no_acepto`, y sigue trabajando igual | `supabase/tests/cara.sql` |
| F7 | Retira el permiso: la plantilla se borra en la misma operación; si acepta otra vez, se registra de nuevo | `supabase/tests/cara.sql` |
| F8 | Se publica un texto nuevo: se pregunta otra vez; las respuestas viejas no se tocan | `supabase/tests/cara.sql` |
| F9 | Registrar sin haber aceptado, o a nombre de otro: rechazado | `supabase/tests/cara.sql` |
| F10 | Registrada y sin confirmar no cuenta; al confirmar cuenta y la foto se borra; al rechazar se borran foto y plantilla | `supabase/tests/cara.sql` |
| F11 | Nadie confirma su propia cara. Supervisor sin permiso, de otro sitio, u otra empresa: rechazado | `supabase/tests/cara.sql` |
| F12 | Un guarda no puede leer la plantilla ni la foto de otro; el súper admin no lee ninguna | `supabase/tests/cara.sql` |
| F13 | Baja del guarda o cambio de país de la empresa: la plantilla se borra | `supabase/tests/cara.sql` |
| F14 | Cambia el motor: la plantilla vieja no cuenta y sale "falta registrar" | `supabase/tests/cara.sql` |
| F15 | La lista del administrador dice lo mismo que `private.face_mode` para cada guarda | `supabase/tests/cara.sql` |
| F16 | Con todo apagado, iniciar turno y recibir puesto dan lo mismo que antes | `supabase/tests/cara.sql` |
| F17 | El permiso no sale con turno activo, trae SOS y "Decidir después" deja seguir | `test/cara_test.dart` |
| F18 | Ningún archivo de la app pregunta por un país con nombre para decidir sobre la cara | `test/cara_test.dart` |
| F19 | En la web o sin cámara dice que se registra desde la app de Android; "Aprobar" sale apagado y dice por qué | `test/cara_test.dart` |
| F20 | Foto quieta, foto inclinada o cambio de persona a mitad del movimiento: no vale | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/cara/LivenessTest.kt` |
| F21 | Dos plantillas de motores distintos no se comparan | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/cara/LivenessTest.kt` |

## Decidido por Claude

1. Apagar la empresa o quitar el país borra las plantillas de una vez, sin días de espera: menos datos guardados y ningún reloj nuevo.
2. Quien no ha contestado trabaja igual, como el que no acepta.
3. Sin foto en la ficha no se puede confirmar: no habría contra qué comparar.
4. El guarda se registra solo sin turno activo.

## Lo que falta saber

- Aciertos, segundos y qué pasa con foto impresa, foto en pantalla, video, gorra y poca luz: **sin medir con caras reales.** Se mide en el Redmi con la prueba del súper admin antes de la parte 2. Un video bien hecho puede pasar: el movimiento frena una foto, no un video.
- Con el teléfono alterado, un guarda podría mandar números que no son los de la foto. Lo detecta la parte 2: no pasaría la comprobación con su propia cara.
