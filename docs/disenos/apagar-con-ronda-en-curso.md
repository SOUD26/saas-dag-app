# Diseño: apagar o cambiar las rondas con una en curso

Contrato de rondas v1.2: R1, R2, R4, R5, R7, R8 y R10. Un solo tema: cuándo se cancela una ronda abierta. Sigue a `docs/disenos/ronda-completa.md`.

## Causa raíz
**Qué pasa.** Beto lleva 1 de 3 puntos. Alguien apaga las rondas del sitio, cambia entre foto y QR, pasa a una ronda por puesto o cambia el horario de fijo a al azar. La ronda se **cancela sin alerta** y a Beto le desaparece de la pantalla. Sirve para tapar una ronda no hecha.

**Por qué.** Nace en SQL, y son dos cosas:
1. **"¿Se cancela esta ronda?" se decide en tres lugares.** `public.save_patrol_settings` cancela al guardar; `private.patrol_tick` cancela, con dos reglas distintas, cuando el sitio está apagado o no hay guarda; `public.set_company_module` cancela al apagar el módulo.
2. **La ronda en curso se lee con los ajustes de hoy, no con los suyos.** `public.patrol_guard_state` no la entrega si las rondas están apagadas o si cambió el modo por puesto, y toma de ahí si es con foto o QR.

**Qué más sale de la misma causa:**
- En un sitio de una sola ronda, si Beto entrega el puesto antes de que el reloj la juzgue, se cancela al instante, aunque ya hubiera vencido. Por puesto hay 15 minutos de margen; por sitio, ninguno.
- Un relevo normal, con dos minutos entre entrega y recibo, también borra la ronda de un sitio de una sola ronda si el reloj pasa en ese hueco.
- Una ronda vencida que espera al teléfono de Beto ("Sin señales") se cancela si el puesto queda vacío después.
- Al apagar las rondas, al guarda también le desaparece el aviso de la ronda que ya no hizo.

## Función dueña de la regla
- Qué ronda abierta se cancela, y quién la cancela: `private.patrol_void`
- Qué ronda en curso le toca a quien pregunta: `private.patrol_my_round`

## Lo que decidió Isaac
El 26 de diciembre, en el chat del proyecto:
- Apagar las rondas con una a medias: **"Termina, y si falta algo avisa"**. El cambio vale desde la ronda siguiente. Si Beto no la completa, suena "Ronda incompleta" como siempre y dice quién apagó las rondas. La tarjeta decía también que cambiar entre foto y QR hoy la borra.
- **"Quien quita las rondas le debe salir un mensaje del sistema que alguien está realizando esa ronda."**

## Cómo decide
**Cambiar los ajustes de rondas ya no toca la ronda en curso.** `private.patrol_void` recibe una empresa, o ninguna para revisar todas, y es la única que cancela. Cancela una ronda pendiente solo si:
1. El módulo de rondas está apagado en la empresa (R5).
2. El sitio está apagado, o el puesto de la ronda se quitó.
3. No tiene guarda: nadie tiene el puesto ahora y pasaron 15 minutos desde la última entrega o recibo. Ese reloj **se detiene 5 minutos después de vencer la ronda**, que es cuando se juzga: lo que pase después ya no la cancela. En una ronda por puesto mira ese puesto; en una de todo el sitio, cualquiera de sus puestos.

Con eso, una ronda con guarda al vencer, o que lo tuvo hasta 10 minutos antes, se juzga. La que se quedó sin guarda antes se cancela, porque ya existe "Puesto sin guarda". Es la regla de hoy por puesto, ahora igual para las dos.

**La ronda guarda cómo se marca.** Al nacer, el mismo disparador que anota sus puntos anota si es con foto o con QR. El teléfono y los avisos leen el de la ronda.

**`private.patrol_my_round`** da la ronda en curso de quien pregunta, sin mirar los ajustes: la del puesto que tiene; si no hay, la de todo el sitio. Si hay una en plazo y otra vencida, la que está en plazo.

**No se enciman dos rondas por cambiar de modo.** Al pasar de una sola a una por puesto, o al revés, no nace ninguna del modo nuevo mientras haya en el sitio una del modo anterior **en plazo**. Una vencida que espera al teléfono no detiene a nadie.

**Quién las apagó.** Al apagar, las rondas en curso anotan quién y a qué hora. Si vence incompleta, la alerta lo agrega. Si las vuelven a encender, lo anotado se queda, porque pasó; si las apagan otra vez, vale la última.

**El aviso a quien cambia.** Antes de apagar, cambiar entre foto y QR, cambiar el modo por puesto o cambiar entre horario fijo y al azar, la app pregunta en ese momento qué rondas hay en curso y muestra el mismo aviso del PR anterior, con "Volver" y el botón de lo que va a hacer. No impide hacerlo. Si la pregunta falla por falta de señal, no cambia nada y lo dice. Los demás ajustes (cada cuánto, plazo, GPS) no avisan: tampoco cancelaban.

## Qué se borra
- `public.save_patrol_settings`: su regla de cuándo reiniciar y su cancelación.
- `private.patrol_tick`: sus dos cancelaciones.
- `public.set_company_module`: su cancelación de rondas; le pregunta a la dueña.
- `public.patrol_guard_state`: su salida temprana con las rondas apagadas y sus tres búsquedas de la ronda.
- `lib/screens/sites/patrol.dart`: las tres frases que dicen "se cancela sin alerta".

## Qué más cambia
- `public.patrol_rounds`: columnas `method`, `off_by` y `off_at`.
- `private.trg_patrol_round_points`: anota también `method` al nacer.
- `private.patrol_schedule`: espera a que cierre la del modo anterior.
- `private.patrol_notify`: "(foto en cada punto)" o "(QR en cada punto)" según la ronda.
- `lib/screens/sites/patrol.dart` y `lib/widgets/aviso_ronda_en_curso.dart`: el aviso al apagar o cambiar, y la tarjeta que dice que la ronda sigue.
- `supabase/tests/una_regla_un_dueno.sql`: las dos dueñas. Las pruebas de rondas que esperan la cancelación, con la regla nueva.
- `docs/guarda-y-rondas.md`, `docs/mapa-de-pantallas.md`, `docs/disenos/vista-editar-recorridos.md`.
- Las funciones nuevas del esquema `private` no las puede llamar nadie desde fuera.

`public.patrol_scan` y `public.patrol_photo` no cambian: ya reciben la lectura con las rondas apagadas, y no miran si el sitio es de foto o QR. `public.site_rounds` ya muestra la ronda en curso con las rondas apagadas.

## La vista 3D
La lleva otro hilo, y este PR no toca `lib/vista/`. Su frase "La ronda en curso se cancela sin alerta. La siguiente ya sale con el cambio." deja de ser verdad. **Este PR no se fusiona hasta que ese hilo tenga listo el cambio**, con el mismo aviso, para publicar los dos seguidos.

## Mensajes que ve cada rol
| Quién | Cuándo | Qué ve |
|---|---|---|
| Administración o supervisor del sitio | Apaga con Beto a media ronda | "Beto está haciendo una ronda", "Lleva 1 de 3 puntos y la termina. Si le falta alguno, se avisará y dirá que usted apagó las rondas. No saldrán rondas nuevas." Botones "Volver" y "Apagar" |
| Los mismos | Cambia entre foto y QR | Mismo título. "Lleva 1 de 3 puntos y la termina con foto. Si le falta alguno, se avisará. La siguiente ya sale con QR." "Volver" y "Cambiar" |
| Los mismos | Cambia el modo por puesto, o entre fijo y al azar | Mismo título. "… y la termina como empezó. Si le falta alguno, se avisará. Su cambio vale desde la ronda siguiente." "Volver" y "Cambiar" |
| Los mismos | Vencida sin cerrar, sin guarda en ese momento, o varias a la vez | Los títulos del PR anterior, con el texto de arriba |
| Los mismos | No hay señal al preguntar | "No se pudo guardar. Revise la señal e intente otra vez." |
| Los mismos | Tarjeta del sitio, apagadas con una en curso | "Apagadas · termina la ronda en curso (1 de 3)" |
| Guarda | Apagan o cambian a media ronda | Nada cambia: sigue con su ronda, sus puntos y su cámara o su QR |
| Supervisor, monitoreo y administración | Vence incompleta tras apagar | "Ronda incompleta", "Ronda de 2:00 PM a 2:30 PM · 1 de 3 puntos · faltan: Patio, Bodega · Josselyn apagó las rondas a las 2:10 PM" |
| Los mismos | Beto entrega el puesto sin terminar, en un sitio de una sola ronda | La alerta de siempre, que hoy no sale |

## Decidido por Claude
Se le muestran a Isaac antes de fusionar. Ninguno cambia quién puede, a quién le suena ni quién responde.
- Lo que Isaac decidió para apagar y para foto o QR se aplica igual al modo por puesto y al horario fijo o al azar: hoy los cuatro cancelan en la misma línea.
- Los sitios de una sola ronda tienen el mismo margen de 15 minutos que los que van por puesto. Saldrán alertas de rondas a medias que hoy se borran al entregar.
- El nombre de quien apagó sale en la alerta; el de quien cambió entre foto y QR, no: ese cambio no deja de pedir rondas. Queda en la bitácora, como hoy.
- Al cambiar el modo por puesto, las rondas nuevas esperan a que cierre la que está en plazo, para no pedirle dos a la vez a Beto.

## Lo que no entra aquí
- Apagar el módulo de la empresa, apagar un sitio o quitar un puesto siguen cancelando la ronda. Los dos primeros son dejar de dar el servicio, y el puesto solo se puede quitar sin guarda en turno.
- Cambiar entre "Validar GPS" y "Solo registrar" vale de inmediato para la ronda en curso, como hoy. No la cancela.

## Publicación con gente adentro
Una migración. Toma `public.patrol_rounds` como `20261226064100_ronda_completa.sql`: espera 2 segundos, suelta y vuelve a intentar. A las rondas en curso les anota el método que tiene hoy su sitio; las cerradas quedan sin él. No toca alertas ni pánico. La app instalada del guarda sigue sirviendo: ya muestra la ronda que le manda la base, aunque estén apagadas. El aviso necesita la web o el APK nuevos; con la app vieja, la ronda tampoco se cancela.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Lee A; apagan; el guarda la sigue viendo, lee B y C: hecha, sin alerta. No nace otra. Por puesto y por sitio. Con el código de antes se cancela | `supabase/tests/apagar_con_ronda.sql` |
| C2 | Lee A; apagan; vence: "Ronda incompleta", 1 de 3, con quién las apagó y a qué hora, a los mismos de siempre. Sin leer nada: "Ronda no hecha" | `supabase/tests/apagar_con_ronda.sql` |
| C3 | Apagan y vuelven a encender a media ronda: es la misma ronda, no nace otra al lado, y si vence incompleta dice quién las apagó. Apagan dos veces: la última | `supabase/tests/apagar_con_ronda.sql` |
| C4 | Cambian de foto a QR y de QR a foto: el guarda la termina como empezó, sus avisos lo dicen así y cuenta. La siguiente sale con lo nuevo | `supabase/tests/apagar_con_ronda.sql` |
| C5 | De una sola a por puesto, y al revés: la que está en curso se termina y se juzga; las nuevas nacen cuando cierra. Una vencida que espera al teléfono no las detiene | `supabase/tests/apagar_con_ronda.sql` |
| C6 | De fijo a al azar y al revés: la ronda en curso sigue | `supabase/tests/apagar_con_ronda.sql` |
| C7 | Entrega el puesto en los 5 minutos de margen, o 5 minutos antes de vencer, con la ronda incompleta: sale su alerta. Por puesto y por sitio | `supabase/tests/apagar_con_ronda.sql` |
| C8 | Relevo con dos minutos entre entrega y recibo, y el reloj pasa en medio: la ronda sigue. Por puesto y por sitio | `supabase/tests/apagar_con_ronda.sql` |
| C9 | El puesto queda vacío más de 10 minutos antes de vencer: se cancela sin alerta de ronda, da igual cuándo pase el reloj | `supabase/tests/apagar_con_ronda.sql` |
| C10 | Vencida y en espera por "Sin señales"; después el puesto queda vacío: no se cancela y se juzga al volver el teléfono o a las 12 horas | `supabase/tests/apagar_con_ronda.sql` |
| C11 | Apagan el módulo, el sitio o el puesto: se cancela, sin alerta; el módulo de una empresa no toca las rondas de otra | `supabase/tests/apagar_con_ronda.sql` |
| C12 | Apagadas y con una ronda ya no hecha: el guarda conserva su aviso hasta que se cierre la alerta | `supabase/tests/apagar_con_ronda.sql` |
| C13 | Con dos guardas por puesto, cada uno ve solo la suya; quien no tiene ninguna ve la de todo el sitio; nadie de otra empresa ve nada | `supabase/tests/apagar_con_ronda.sql` |
| C14 | Guardar solo cada cuánto, plazo o GPS no toca la ronda en curso ni anota que las apagaron | `supabase/tests/apagar_con_ronda.sql` |
| C15 | Falla si otra función cancela rondas o busca por su cuenta la ronda de quien pregunta | `supabase/tests/una_regla_un_dueno.sql` |
| C16 | Dos conexiones: apagan mientras el reloj cierra. La ronda queda en un solo estado y nadie espera sin fin | `supabase/tests/dos_conexiones/ronda_y_puntos.sh` |
| C17 | Al publicar, una ronda en curso conserva sus puntos y anota el método de su sitio; las cerradas no cambian | `supabase/tests/apagar_con_ronda.sql` |
| C18 | Apagar o cambiar con una ronda en curso muestra el aviso; "Volver" no cambia nada y "Apagar" sí. Sin ronda en curso no sale. Sin señal, no cambia y lo dice | `test/aviso_ronda_en_curso_test.dart` |
| C19 | La tarjeta del sitio dice que las rondas están apagadas y que termina la que está en curso | `test/aviso_ronda_en_curso_test.dart` |
| C20 | Las dueñas nuevas no las puede llamar nadie desde fuera | `supabase/tests/apagar_con_ronda.sql` |
