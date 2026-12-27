# Diseño: la base le avisa al panel qué cambió

## Causa raíz
**Qué pasa.** Ana tiene abierto el panel y Josselyn, en otra computadora, cambia un cliente: Ana lo ve hasta 5 minutos después. Una llegada se ve hasta un minuto después. Y con todo quieto, el panel igual pregunta 7 cosas cada minuto por si algo cambió.

**Por qué.** Nace en la base: solo avisa cuando cambia una alerta, un mensaje o un pánico. De clientes, personal, permisos, documentos, sitios y turnos no dice nada, así que el panel solo puede preguntar. Preguntar más seguido carga la base; preguntar menos deja ver datos viejos. Con un aviso no hay que escoger.

**Qué más sale de lo mismo.** El permiso que otra persona quitó sigue saliendo como dado en un panel abierto. La base ya lo hace cumplir al instante; lo viejo es lo que se ve.

**Qué no se afirma.** No garantiza que la máquina gratuita alcance. No cambia lo que ven el supervisor, monitoreo ni la ficha de un sitio ya abierta.

## Función dueña de la regla
- ¿Cuándo se avisa que algo cambió, y a qué empresa?: `private.panel_tell`
- ¿Quién puede oír el aviso?: `panel_notices_select`
- ¿Qué partes del panel se piden con cada aviso, y cuáles deja de pedir la vuelta de minuto?: `lib/screens/admin/admin_parts.dart`
- ¿Está conectado el aviso?: `lib/screens/admin/panel_notices.dart`

## Cómo decide
**La base anota, y Supabase reparte.** Un disparador en cada tabla que el panel muestra agrega un renglón a `public.panel_notices`: empresa, lista que cambió y hora. Nada más: ni quién, ni qué fila, ni qué decía. El panel oye los renglones nuevos de su empresa por la misma conexión en vivo que ya usan las alertas, y pide **solo esa lista** por el camino de siempre, con sus permisos de siempre.

- **Un guardado, un aviso por lista.** El renglón lleva un `id` común como llave, y una restricción única de operación (el número de `pg_current_xact_id`), empresa y lista: el segundo aviso igual de la misma operación no entra. Asignar 40 guardas de una vez es un solo aviso, y crear un turno, que escribe dos tablas de la misma lista, también. Como cada operación tiene su número, dos personas guardando a la vez nunca se esperan una a la otra por esto.
- **Solo si cambió algo que el panel usa.** Crear y borrar avisan siempre. Un cambio avisa si quedó distinta alguna de las columnas de la tabla de abajo; esa lista vive en el `when` del disparador mismo, que mira la fila como quedó, y si nada cambió la función ni corre. Así no avisan la hora ni el autor del guardado, que cambian siempre, ni el cuestionario, las consignas o la foto de un sitio.
- **Solo si quedó hecho.** El aviso va en la misma operación: si se deshace, no sale. No hay caso en que quede guardado sin aviso.
- **Mudar algo de una empresa a otra** avisa a las dos.
- **Muchos cambios seguidos:** valen los 8 s entre recargas por aviso que ya están en `ritmo.dart`. Lo que llegue mientras tanto se junta en la siguiente. Cada panel pide como mucho una vez cada 8 s, y solo lo que cambió.

| Tabla | Columnas que avisan, además de `company_id` | Lista | Qué pide el panel |
|---|---|---|---|
| `clients` | `name`, `active`, `contract_end` | `clients` | clientes y documentos (el fin de contrato sale ahí) |
| `sites` | `client_id`, `name`, `lat`, `lng`, `radius_m`, `active`, `status`, `proposed_by`, `review_note`, `region`, `list_order` | `sites` | sitios (y, con esa pestaña abierta, su estado, provincia y orden) |
| `guard_sites` | `guard_id`, `site_id`, `active` | `guard_sites` | guardas por sitio |
| `supervisor_sites` | `supervisor_id`, `site_id` | `supervisor_sites` | supervisores por sitio |
| `profiles` | `full_name`, `role`, `active`, `username`, `email`, `client_id`, `phone`, `avatar_path` | `profiles` | guardas, personal, documentos (solo cuentan personas activas, y ahí sale la foto que falta) y, si se están viendo, fichas incompletas |
| `staff_records` | Las que miran `profile_gaps` y `document_alerts`: `dpi`, `birth_date`, `address`, `emergency_contact_name`, `emergency_contact_phone`, `carries_weapon`, `drives_motorcycle`, `drives_vehicle` | `staff_records` | documentos (arma, moto y vehículo exigen licencia) y, si se están viendo, fichas incompletas |
| `user_permissions` | `user_id`, `permission` | `user_permissions` | permisos dados |
| `documents` | `type_id`, `profile_id`, `client_id`, `expires_on` | `documents` | documentos |
| `document_snoozes` | `document_id`, `until` | `documents` | documentos |
| `shifts` | `site_id`, `guard_id`, `starts_at`, `ends_at`, `grace_minutes`, `cancelled`, `notes` | `shifts` | turnos (y, si se están viendo, historial y estado de cada sitio) |
| `private.shift_snapshots` | `site_id`, `facts` | `shifts` | lo mismo |

`private.shift_snapshots` guarda los hechos de cada turno (llegó, lo cubrieron, entregó) y solo se escribe cuando uno cambia. El latido no la toca.

**Las vueltas quedan de respaldo.** Hay cosas que nadie avisa porque nadie las escribe: un turno que pasa a "sin llegada" o un documento que vence por la hora. Y un aviso se pierde si se corta el internet.

| | Con el aviso conectado | Sin él |
|---|---|---|
| Vuelta de cada minuto, en Panel | 4 (alertas, turnos, verificaciones, resumen de fotos) | 7, como hoy |
| En Alertas | 4 | 7 |
| En Sitios | 6 | 10 |
| Todo | cada 5 minutos | cada 5 minutos |

Con el aviso conectado salen de la vuelta de minuto: sitios, guardas por sitio, supervisores por sitio, provincia y orden.

**Conectado** es que llegó el mensaje de sistema "listo": la base ya está repartiendo. "Suscrito" no basta, porque llega antes. El canal lo pide con `replicationReady` y lo oye con `onSystemEvents` (extensión `system`, estado `ok`). Cualquier error, cierre o vencimiento lo apaga, y valen las cuentas de hoy hasta el siguiente "listo".

En cada "listo", también el primero, se marcan todas las listas de la tabla de arriba y salen en la vuelta de minuto que sigue: lo que cambió entre la carga y ese momento no lo avisó nadie. No salen en el acto: si la base se cayó, todos los paneles vuelven a la vez y no se le echan encima. Volver a la app, "Reintentar" y deslizar siguen pidiendo todo ya.

**Lo que guarda la propia persona** se sigue pidiendo en el acto con la tabla de guardados, sin esperar el aviso, porque también vale sin conexión en vivo. Después llega el aviso de ese guardado y se pide otra vez solo la lista que cambió de verdad. Es un pedido de más por lista; no se le pone una marca al envío para evitarlo, porque eso agregaría un encabezado a todos los envíos de la app, el SOS incluido.

**Por qué esta forma y no otra.**

| Forma | Por qué no |
|---|---|
| Publicar las tablas mismas, como `alerts` | Supabase manda la fila entera: datos personales de clientes y personal en cada cambio |
| Un renglón por empresa que se actualiza | Dos personas de la empresa guardando a la vez se esperan una a la otra; un relevo esperaría a un formulario |
| "Broadcast" de Supabase | Mantiene siempre abierta una conexión y una cola más en la base, aunque no haya nadie. La elegida usa las que las alertas ya abren, y solo mientras hay alguien conectado |

**Cuánto cuesta.** Leído en la real el 27 dic, en toda su historia: menos de 1,600 escrituras en `shifts`, unas 800 en `private.shift_snapshots` y menos de 600 en cada una de las demás; `alerts`, que ya avisa, lleva 9,700. Por cada aviso Supabase revisa el permiso de cada panel que lo oye, y son los administradores de una empresa, no sus guardas. Los renglones se borran al día: son decenas o cientos.

**Con qué permiso escribe.** `private.panel_tell` corre con permisos propios (`security definer`, `search_path` vacío), nadie de la app la puede ejecutar por su cuenta, y sus disparadores van después del cambio (`after`). Así quien guarda no necesita permiso sobre la tabla de avisos, y nadie más se lo gana.

**Si el aviso falla.** El renglón no tiene llaves hacia otras tablas, y su única restricción, la que evita repetidos, descarta el renglón sin dar error (`on conflict do nothing`): nunca tumba un guardado. No se traga errores: si la base no puede ni agregar un renglón, tampoco podía guardar lo demás.

## Al publicar, con gente adentro
Una sola migración, y la base antes que la web. Poner un disparador no frena a quien lee ni a un SOS; sí hace esperar a quien escribe en esa tabla. Por eso van todos juntos, al final, con intentos cortos (800 ms, hasta 10): si no entra, no cambia nada y se repite. Un panel viejo no oye los avisos y sigue con sus vueltas.

## Qué se borra
- De `lib/screens/admin/admin_parts.dart`: sitios, guardas por sitio, supervisores por sitio y provincia dejan de ser fijos de la vuelta de minuto.

## Qué más cambia
- `public.panel_notices`: tabla nueva, con RLS. Solo la leen el administrador activo de esa empresa (`private.my_admin_company`) y el súper administrador. Nadie de la app puede escribirla. Entra en la publicación `supabase_realtime`.
- Dos disparadores en cada tabla, `panel_tell` (crear y borrar) y `panel_tell_upd` (cambiar): `public.clients`, `public.sites`, `public.guard_sites`, `public.supervisor_sites`, `public.profiles`, `public.staff_records`, `public.user_permissions`, `public.documents`, `public.document_snoozes`, `public.shifts` y `private.shift_snapshots`. Las tablas no cambian.
- `private.panel_notices_cleanup`: borra los renglones de más de un día. Reloj nuevo `panel-notices-cleanup`, una vez al día.
- `lib/screens/admin/panel_notices.dart`: nuevo. Abre el canal de la empresa, lo cambia si el súper administrador cambia de empresa y lo cierra con el panel. Va en un canal aparte del de las alertas: si falla, las alertas no se enteran.
- `supabase/tests/una_regla_un_dueno.sql`: nadie más que `private.panel_tell` escribe en `public.panel_notices`.
- `test/panel_por_partes_test.dart`: la cuenta de la vuelta de minuto, con aviso y sin él.
- `ci/anonimizar-reglas.tsv` (no lleva datos de nadie), `docs/estabilidad.md` y `docs/mapa-de-pantallas.md`.
- Sin función de servidor. Necesita web y APK nuevos.

## Mensajes
Ninguno nuevo para ningún rol. La franja "No se pudo actualizar", con la lista y su hora, sigue igual.

## Lo que sigue igual
- Alertas, mensajes, pánico, sonidos y avisos al teléfono: ni una línea.
- Quién puede ver o cambiar cada cosa.
- Supervisor, monitoreo, guarda, ficha del sitio y Condominios.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Cambia una fila de cada tabla de la lista (crear, cambiar y borrar), cada una con el rol que lo hace de verdad en la app: el guardado sale bien y deja un aviso con su empresa y su lista, y nada más | `supabase/tests/aviso_al_panel.sql` |
| C2 | Se asignan 40 guardas en una operación: un aviso. Se crea y se mueve un turno: uno cada vez, aunque escriba dos tablas. Una operación que toca tres listas: tres | `supabase/tests/aviso_al_panel.sql` |
| C3 | Se guarda un cliente, un sitio, una ficha y un documento sin cambiar nada, y se cambia solo el cuestionario de un sitio: ningún aviso, aunque cambie la hora del guardado. Se cambia cada columna de la tabla, una por una: un aviso | `supabase/tests/aviso_al_panel.sql` |
| C4 | El guardado falla y se deshace: ningún aviso | `supabase/tests/aviso_al_panel.sql` |
| C5 | Algo pasa de una empresa a otra: avisa a las dos. Una persona sin empresa (súper administrador): no avisa y se guarda | `supabase/tests/aviso_al_panel.sql` |
| C6 | Leen avisos el administrador de esa empresa y el súper administrador. No los leen el de otra empresa, uno desactivado, supervisor, monitoreo, guarda, cliente, residente ni quien no entró. Nadie los puede escribir ni borrar | `supabase/tests/aviso_al_panel.sql` |
| C7 | Un guarda late, sin otra novedad: ningún aviso | `supabase/tests/aviso_al_panel.sql` |
| C8 | Con la cuenta del guarda y la del supervisor: un guarda llega, otro lo cubre, entrega: aviso de turnos en cada uno | `supabase/tests/aviso_al_panel.sql` |
| C9 | Se borran los avisos de más de un día y quedan los de hoy | `supabase/tests/aviso_al_panel.sql` |
| C10 | Dos personas de la misma empresa guardan a la vez en la misma lista, una sin terminar: la otra no espera, y salen los dos avisos | `supabase/tests/dos_conexiones/aviso_al_panel_a_la_vez.sh` |
| C11 | Se publica con un guardado y un relevo a medias: ninguno se pierde y un SOS no espera | `supabase/tests/dos_conexiones/publicar_con_gente_adentro.sh` |
| C12 | Llega un aviso de cada lista: el panel pide las partes de su renglón y ninguna más, contadas en cada pestaña | `test/aviso_al_panel_test.dart` |
| C13 | Veinte avisos en 5 s: una recarga, y otra a los 8 s si llegó algo después | `test/aviso_al_panel_test.dart` |
| C14 | Otra persona cambia un cliente, quita un permiso, desactiva a alguien o sube un documento: se ve sin tocar nada. Al desactivar a alguien con un documento vencido, la tarjeta de documentos baja; al marcar que alguien usa arma, sale la licencia que falta | `test/aviso_al_panel_test.dart` |
| C15 | Con el aviso conectado y todo quieto: la vuelta de minuto pide 4, 4 y 6; a la quinta, todo | `test/panel_por_partes_test.dart` |
| C16 | Sin conexión en vivo, suscrito pero sin "listo", con error al preparar, o con un error o cierre después del "listo": 7, 7 y 10, como hoy | `test/panel_por_partes_test.dart` |
| C17 | Llega el primer "listo", y otro al volver de un corte: en la vuelta de minuto que sigue se piden las listas de la tabla, una vez. Un cliente que cambió entre la carga y el primer "listo" sale ahí | `test/aviso_al_panel_test.dart` |
| C18 | El súper administrador cambia de empresa: deja de oír a la anterior y un aviso suyo que venía en camino no pide nada | `test/aviso_al_panel_test.dart` |
| C19 | Llega un aviso de una lista que este panel no conoce (una app vieja con una base nueva): no pide nada y no falla | `test/aviso_al_panel_test.dart` |
| C20 | Falla el canal de los avisos: las alertas en vivo siguen llegando | `test/aviso_al_panel_test.dart` |
| C21 | Se cierra el panel: el canal se cierra y no queda ninguno abierto | `test/aviso_al_panel_test.dart` |
| C22 | La persona guarda y luego llega su propio aviso: se pide otra vez solo la lista que cambió, y no en círculo | `test/aviso_al_panel_test.dart` |
| C23 | Las listas que avisan en las migraciones y las que conoce el panel son las mismas, y toda columna que piden `clients`, `sites`, `guard_sites`, `supervisor_sites`, `profiles` y `user_permissions` está en su disparador: si falta una, sale en rojo | `test/guardados_clasificados_test.dart` |
| C24 | De verdad, con la conexión en vivo de Supabase: dos paneles abiertos, uno cambia un cliente y el otro lo muestra en menos de 20 s, sin tocarlo | `e2e/simulacro.js` |

## Decidido por Claude
Nada cambia quién puede, a quién le suena ni quién responde.
- El aviso es para el panel de administración. Supervisor, monitoreo y la ficha de un sitio abierta siguen como hoy.
- Además de la vuelta completa de cada 5 minutos, quedan de 4 a 6 pedidos por minuto (hoy, 7 a 10). Hace falta: un turno pasa a "sin llegada" por la hora, sin que nadie escriba nada que avisar.
- "Al instante" es uno o dos segundos si no hubo otra recarga en los últimos 8 s, y hasta unos 10 s si la hubo.
- Los cambios del nombre de la empresa, del catálogo de permisos y de las revisiones de reincidentes hechos por otra persona siguen saliendo cada 5 minutos: casi no pasan.
