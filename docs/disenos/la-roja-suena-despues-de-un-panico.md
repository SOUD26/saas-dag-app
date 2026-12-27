# Diseño: la roja suena después de un pánico

Falla vista el 26 de diciembre en un teléfono real, versión 1691: doce minutos después de un pánico ya callado, una alerta roja entró por el canal "Avisos sin sonido". No era «No molestar» ni el volumen.

## Causa raíz
**La app cree que la sirena sigue sonando.** Mientras suena la sirena, los demás avisos se muestran callados. Para saber si suena, `PanicAlarm.isAlarm` mira si hay en la barra algún aviso con el canal de la sirena.

Android puede juntar los avisos sueltos de una app y agregar uno propio, el resumen del grupo. Ese resumen **copia el canal** del aviso que lo provocó, lleva una etiqueta que la app no conoce y sigue ahí mientras quede algún aviso del grupo. Si lo provocó la sirena, queda en la barra con su canal después de callarla. `PanicAlarm.stopAll` intenta quitarlo, pero solo con el número y sin la etiqueta, así que no lo quita.

- **Capa donde nace:** código nativo, en `PanicAlarm.isAlarm`. La pregunta correcta es "¿este aviso lo puso la sirena?" y el canal no la contesta.
- **Comprobado en el código de Android 15 y 16** (`NotificationManagerService.createAutoGroupSummary`): canal del grupo, etiqueta propia y sin los datos del aviso original.
- **Comprobado en el teléfono real** (Android 16, HyperOS 3, versión 1691): el resto nació en el mismo segundo que la sirena, con número 0, la etiqueta `Aggregate_AlertingSection` y la marca `AUTOGROUP_SUMMARY`. Su aviso dice `panic_alarm_v2` aunque Android lo muestra por "Avisos sin sonido", y no trae ningún dato de la app. Siguió ahí al deslizar tres avisos y se fue al deslizar el último. Falta ver que la roja siguiente suene.
- **La alarma de ronda no tiene esta falla:** `RoundAlarm.isAlarm` mira su propio número, y el resumen lleva otro.
- **La versión 1719 también la tiene:** `isAlarm` no cambió.

De lo mismo sale, mientras quede el resto:
- Quedan mudos la roja, la naranja, el aviso corto y **"Su SOS NO ha salido"**.
- Lo que esperaba a una llamada o a otra roja sale mudo al soltarse.
- Desde la 1719, el volumen de «Alarma» que se subió para una roja no se devuelve: la app cree que lo está usando la sirena.
- La vibración directa no se corta al abrir la alerta.

No se arregla solo cuando pasa el tiempo: dura hasta que la barra quede sin avisos de la app. La persona no ve el resto ni sabe que está muda.

**No es la causa de los avisos que se quedan en la barra (fallas 4 y 34).** Allá el aviso es de la app y nadie le dice al teléfono que ya terminó. Va en otro PR.

## Función dueña de la regla
- Si un aviso de la barra es la sirena sonando: `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicAlarm.kt`
- Qué está sonando en el teléfono y qué se calla por eso, sin cambios: `android/app/src/main/kotlin/com/saasdag/saas_dag_app/AlertSound.kt`

## Cómo decide
`PanicAlarm.buildNotification` es la única que arma el aviso de la sirena, la normal y la de respaldo. Ahora le pone una marca propia en sus datos. `isAlarm` contesta que sí solo si el aviso trae esa marca. El resumen de Android no la trae, en ningún canal ni versión.

**Por qué la marca y no descartar los resúmenes:** descartarlos sería sumar un caso a una pregunta mal hecha. La marca dice quién puso el aviso, y con ella sobra también la excepción de Android 7, que adivinaba por la categoría.

**La marca no puede sobrevivir a la sirena.** Al colgar una llamada, `PanicAlarmService.afterCall` pone un segundo aviso de la sirena. Hoy lo quita solo `stopAll`, leyendo la barra, y Android la lista con un instante de retraso. Ahora lo quita también el servicio al terminar, por su número. Así, sirena callada es aviso quitado.

## Qué se borra
- En `PanicAlarm.isAlarm`: la comparación por canal y, en Android 7, la comparación por categoría con su excepción para la ronda.
- En `PanicAlarmService.kt`: `ACTION_STOP_SERVICE`, que nadie usa y callaba la sirena sin quitar su segundo aviso.

## Qué más cambia
- `PanicAlarm.stopAll` no cambia: quita lo que `isAlarm` reconoce. El resumen de Android se deja; es invisible y Android lo quita con su grupo.
- `AlertSoundRule.category`: solo su comentario, que cita la regla vieja de Android 7. La decisión queda igual.
- `test/un_solo_dueno_del_sonido_test.dart`: nadie más pregunta por el canal de la sirena.
- Necesita APK nuevo. Sin migración, sin función de servidor y sin permisos nuevos.

## Lo que ya empezó
Al instalar el APK, Android cierra la app, su sirena y su aviso: no puede quedar una sirena vieja sin marca sonando. El resto que haya en la barra deja de contar desde ese momento. Hasta instalarlo, el teléfono puede seguir mudo después de un pánico.

## Mensajes
Ningún texto cambia. Supervisor, monitoreo y administración con el APK, y el guarda en sus avisos: después de un pánico, cada aviso vuelve a sonar como dice la regla base 29.

## Casos
La prueba imita el resumen de Android: mismo canal, otra etiqueta y sin datos. C1, C2, C4, C5 y C6 se corren primero contra el código de hoy y tienen que fallar.

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Se calló la sirena y queda el resumen: la roja suena por su canal | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaTerminadaTest.kt` |
| C2 | Igual con la naranja, el aviso corto y "Su SOS NO ha salido" | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaTerminadaTest.kt` |
| C3 | La sirena sigue sonando, con resumen o sin él: los demás quedan callados, como hoy | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaTerminadaTest.kt` |
| C4 | Queda el resumen y una roja esperaba a que colgara: al colgar suena | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaTerminadaTest.kt` |
| C5 | Queda el resumen y una roja subió el volumen: al terminar se devuelve | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaTerminadaTest.kt` |
| C6 | El resumen quedó con el canal de respaldo de la sirena: la roja suena | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaTerminadaTest.kt` |
| C7 | La sirena de respaldo está sonando: cuenta como sirena y `stopAll` la quita | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaTerminadaTest.kt` |
| C8 | Sonó durante una llamada, colgó y salió el segundo aviso: al callar se van los dos, aunque Android liste tarde | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaTerminadaTest.kt` |
| C9 | Dos pánicos seguidos: el segundo suena, y al callarlo la siguiente roja suena | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaTerminadaTest.kt` |
| C10 | Android 7: una roja o una ronda no se toman por sirena, y la sirena sí | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C11 | La ronda sonando sigue callando a los demás, como hoy | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertSoundTest.kt` |
| C12 | Ningún otro archivo pregunta por el canal de la sirena | `test/un_solo_dueno_del_sonido_test.dart` |

En el teléfono real: con un turno activo y otro aviso en la barra, pedir un pánico, callarlo, comprobar que quedó el resumen y mandar una roja. Tiene que timbrar.

## Decidido por Claude
No cambia quién puede, a quién le suena ni quién responde.
- Reconocer la sirena por una marca propia y no por el canal.
- Dejar en la barra el resumen que arma Android, que no se ve.
