# Diseño: la roja suena después de un pánico

Falla vista el 26 de diciembre en un teléfono real, versión 1691: doce minutos después de un pánico ya callado, una alerta roja entró por el canal "Avisos sin sonido". No era «No molestar» ni el volumen.

## Causa raíz
**La app cree que la sirena sigue sonando.** Mientras suena la sirena, los demás avisos se muestran callados. Para saber si suena, `PanicAlarm.isAlarm` mira si hay en la barra algún aviso con el canal de la sirena.

Android puede juntar los avisos sueltos de una app y agregar uno propio, el resumen del grupo. Ese resumen **copia el canal** del aviso que lo provocó, lleva una etiqueta que la app no conoce y sigue ahí mientras quede algún aviso del grupo. Si lo provocó la sirena, queda en la barra con su canal después de callarla. `PanicAlarm.stopAll` intenta quitarlo, pero solo con el número y sin la etiqueta, así que no lo quita.

- **Capa donde nace:** código nativo, en `PanicAlarm.isAlarm`. La pregunta es "¿está sonando la sirena?", y un aviso en la barra no la contesta.
- **Comprobado en el código de Android 15 y 16** (`NotificationManagerService.createAutoGroupSummary`): canal del grupo, etiqueta propia y sin los datos del aviso original.
- **Comprobado en el teléfono real** (Android 16, HyperOS 3, versión 1691): el resto nació en el mismo segundo que la sirena, con número 0, la etiqueta `Aggregate_AlertingSection` y la marca `AUTOGROUP_SUMMARY`. Su aviso dice `panic_alarm_v2` aunque Android lo muestra por "Avisos sin sonido", y no trae ningún dato de la app. Siguió ahí al deslizar tres avisos y se fue al deslizar el último. Falta ver que la roja siguiente suene.
- **La alarma de ronda no tiene esta falla:** `RoundAlarm.isAlarm` mira su propio número, y el resumen lleva otro.
- **La versión 1719 también la tiene:** `isAlarm` no cambió.

De lo mismo sale, mientras quede el resto:
- Quedan mudos la roja, la naranja, el aviso corto y **"Su SOS NO ha salido"**.
- Lo que esperaba a una llamada o a otra roja sale mudo al soltarse.

**La misma pregunta falla también al revés.** Desde Android 14 la persona puede deslizar el aviso "PÁNICO" aunque sea fijo. La sirena sigue, pero la app ya no la ve en la barra y una roja timbra encima. Hoy el resto lo tapa a veces, de casualidad. Leído en el código de Android 16; falta verlo en el teléfono.

Por eso la causa de fondo es una sola: **la app deduce si la sirena suena mirando la barra, y quien lo sabe es la sirena.**

No se arregla solo cuando pasa el tiempo: dura hasta que la barra quede sin avisos de la app. La persona no ve el resto ni sabe que está muda.

**No es la causa de los avisos que se quedan en la barra (fallas 4 y 34).** Allá el aviso es de la app y nadie le dice al teléfono que ya terminó. Va en otro PR.

## Función dueña de la regla
- Si la sirena está sonando en este teléfono: `android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicAlarm.kt` (`PanicAlarm.sounding`)
- Qué está sonando en el teléfono y qué se calla por eso, sin cambios: `android/app/src/main/kotlin/com/saasdag/saas_dag_app/AlertSound.kt`

## Cómo decide
`PanicAlarm.sounding` contesta que sí en dos casos:

1. **Sirena normal: el servicio que la toca está encendido.** `PanicAlarmService` se anota al empezar a sonar y se borra al callarse. Corre en el mismo proceso que `AlertSound`. No mira la barra: da igual si deslizan el aviso, si quedó el resumen o si Android lista tarde. Si la app muere, la anotación muere con ella; si Android revive la sirena, se vuelve a anotar, aunque venga sin los datos del pánico.
2. **Sirena de respaldo:** cuando Android no deja encender el servicio, el sonido lo pone el propio aviso. Ahí, y solo ahí, vale ese aviso, reconocido por una marca de respaldo que le pone `buildNotification`. El resumen de Android no la trae.

**Callar es callar en ese momento.** Hoy `stopAll` pide a Android apagar el servicio y la sirena se corta un instante después. Ahora `stopAll` corta ahí mismo el sonido, la vibración y la vigilancia de la llamada, borra la anotación y después pide apagar el servicio. Una roja que entre en ese instante suena, y la sirena ya no le puede quitar la vibración. `onDestroy` hace el mismo corte solo si sigue siendo la sirena anotada: la que termina no apaga a una nueva.

**Qué avisos quitar** es otra pregunta. Todo aviso de la sirena lleva una marca (normal o de respaldo), y `stopAll` quita los que la traen. Además, el servicio quita por su número el segundo aviso que pone `afterCall` al colgar, porque Android lo lista con un instante de retraso. Si uno quedara en la barra porque la app murió, no calla a nadie: el servicio no está encendido.

**Sirena de respaldo y la barra bajada.** Al bajar la barra, Android calla ese sonido y deja el aviso. Se queda como hoy: mientras "PÁNICO" siga ahí sin atender, cuenta como sirena y lo demás llega callado. La app no puede saber que bajaron la barra. Termina al tocarlo, al deslizarlo, o cuando alguien atiende o cierra el pánico. Solo pasa si Android negó el servicio.

## Qué se borra
- `PanicAlarm.isAlarm`: la comparación por canal y, en Android 7, la comparación por categoría con su excepción para la ronda. Nadie más pregunta por ella.
- En `AlertSound.playing`: la pregunta aviso por aviso. Se pregunta una sola vez.
- En `PanicAlarmService.kt`: `ACTION_STOP_SERVICE`, que nadie usa y callaba la sirena sin quitar su segundo aviso.

## Qué más cambia
- El resumen de Android se deja en la barra: es invisible y Android lo quita con su grupo.
- `AlertSoundRule.category`: solo su comentario, que cita la regla vieja de Android 7. La decisión queda igual.
- `test/un_solo_dueno_del_sonido_test.dart`: ningún otro archivo pregunta por el canal, la marca o el servicio de la sirena.
- **Pruebas de hoy que se ajustan:** `AlertSoundTest`, `AlertWaitTest`, `AlertCallTest`, `AlertVolumeTest` y `PanicAnswerTest` ponen el aviso de la sirena sin encenderla. Pasan a encender el servicio. Lo que comprueban no cambia.
- Necesita APK nuevo. Sin migración, sin función de servidor y sin permisos nuevos.

## Lo que ya empezó
Al instalar el APK, Android cierra la app, su sirena y sus avisos: no puede quedar una sirena vieja sin anotar. El resto que haya en la barra deja de contar desde ese momento. Hasta instalarlo, el teléfono puede seguir mudo después de un pánico.

## Mensajes
Ningún texto cambia. Supervisor, monitoreo y administración con el APK, y el guarda en sus avisos: después de un pánico, cada aviso vuelve a sonar como dice la regla base 29.

## Casos
La prueba imita el resumen de Android: mismo canal, otra etiqueta y sin datos. C1, C2, C4, C5, C6 y C10 se corren primero contra el código de hoy y tienen que fallar.

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Se calló la sirena y queda el resumen: la roja suena por su canal | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaTerminadaTest.kt` |
| C2 | Igual con la naranja, el aviso corto y "Su SOS NO ha salido" | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaTerminadaTest.kt` |
| C3 | La sirena sigue sonando, con resumen o sin él: los demás quedan callados, como hoy | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaTerminadaTest.kt` |
| C4 | Queda el resumen y una roja esperaba a que colgara: al colgar suena | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaTerminadaTest.kt` |
| C5 | El resumen quedó con el canal de respaldo de la sirena: la roja suena | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaTerminadaTest.kt` |
| C6 | Con la sirena sonando deslizan "PÁNICO", con resumen y sin él: los demás siguen callados y no le quitan la vibración | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaTerminadaTest.kt` |
| C7 | Lo mismo, y después la callan desde la app: se calla y la roja siguiente suena | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaTerminadaTest.kt` |
| C8 | La sirena de respaldo está puesta: cuenta como sirena, también con la barra bajada; `stopAll` la quita y la roja siguiente suena. Si la deslizan, también suena | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaTerminadaTest.kt` |
| C9 | Sonó durante una llamada, colgó y salió el segundo aviso: al callar se van los dos, aunque Android liste tarde | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaTerminadaTest.kt` |
| C10 | La app muere después de una llamada y queda el segundo aviso: la roja suena. Si Android revive la sirena, vuelven a callarse | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaTerminadaTest.kt` |
| C11 | Android revive la sirena sin los datos del pánico: cuenta como sirena, y al callarla se van todos sus avisos | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaTerminadaTest.kt` |
| C12 | Callan, y la roja entra antes de que el servicio termine de apagarse: suena, y conserva su vibración | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaTerminadaTest.kt` |
| C13 | Dos pánicos seguidos, el segundo mientras el primero se apaga: el segundo suena y cuenta; al callarlo, la siguiente roja suena | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaTerminadaTest.kt` |
| C14 | Android 7: una roja o una ronda no se toman por sirena, y la sirena sí | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertVolumeTest.kt` |
| C15 | La ronda sonando sigue callando a los demás, como hoy | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/AlertSoundTest.kt` |
| C16 | Ningún otro archivo deduce si suena la sirena | `test/un_solo_dueno_del_sonido_test.dart` |

## En el teléfono real
Con un turno activo y otro aviso en la barra:
1. Pedir un pánico, callarlo, comprobar que quedó el resumen y mandar una roja. Tiene que timbrar.
2. Con la sirena sonando, deslizar "PÁNICO" y mandar una roja. No tiene que timbrar.
3. Callar la sirena desde la app y mandar otra roja. Tiene que timbrar.

## Reglas que toca
| Regla | Prueba |
|---|---|
| Regla base 29: cada color con su sonido, y nada encima de la sirena | `android/app/src/test/kotlin/com/saasdag/saas_dag_app/SirenaTerminadaTest.kt` |

## Decidido por Claude
No cambia quién puede, a quién le suena ni quién responde.
- La sirena dice si suena; la barra solo cuenta para la de respaldo.
- La sirena de respaldo, con la barra bajada, sigue como hoy: calla a los demás hasta que atiendan, deslicen o cierren el pánico.
- Dejar en la barra el resumen que arma Android, que no se ve.

## Fuera de este PR
- El volumen de «Alarma» queda al máximo después de un pánico, como hoy. No sale de esta causa.
