# Diseño: la vista de prueba como app de Android

Isaac pidió la vista de prueba (`docs/disenos/vista-de-prueba.md`) en APK (`cmsg_01TX43QbsF339eUqDUfQV4WuEe1kYPV83C81wUNU9J671B`). Es una app **aparte**: se instala junto a la real y no la toca.

## Causa raíz
La vista es una página: en el teléfono hay que abrir el navegador y escribir su dirección. El APK de siempre no se puede generar con ella adentro sin meter una pantalla de prueba, que no suena, en la app con que se atiende una emergencia. Nace en cómo se entrega, no en la vista.

## Función dueña de la regla
Ninguna: es una ventana a la página publicada; no decide ni guarda nada.

## Cómo es
- **Una sola pantalla** (`vista_android/src/com/saasdag/vista/Vista.java`) que abre https://saas-dag-vista.pages.dev. Cuando la vista cambia, el APK la enseña sin instalar nada.
- **No es la app real.** Otro paquete (`com.saasdag.vista`; la real y la de staging son `com.saasdag.saas_dag_app`), otro nombre ("Vista de prueba") y otro ícono (una maqueta sobre fondo oscuro).
- **Solo puede usar internet.** Sin GPS, cámara, avisos, SMS ni servicios: no puede seguir a nadie, sonar, iniciar un turno ni pedir auxilio. `ci/vista-apk.sh` se detiene si alguna vez pide otro permiso o trae un servicio.
- **No abre otra dirección.** Un enlace a otro lugar no hace nada, y sin `https` verdadero no carga.
- **Botón atrás.** Cierra lo que esté abierto, de adentro hacia afuera: guarda, mapa completo, sitio; después sale. Lo decide la página (`VistaEstado.atras`): la app le pregunta si cerró algo (`vistaAtras`, en `lib/vista/vista_atras_web.dart`) y, si no quedaba nada, sale ella, al primer toque. No usa el historial de la página: Flutter lo desarma al salir y dejaba el botón muerto cuando la página seguía abierta. En el navegador, sin nada que cerrar se vuelve a la página de antes; si no hay, no pasa nada y el botón sigue sirviendo. No cierra la sesión de una cuenta: para eso está "Salir".
- **Nunca espera sin decirlo.** "Abriendo la vista…" se quita cuando la página ya dibuja. Si en 25 segundos no pasó, avisa y ofrece Reintentar, sin cortar la descarga: si con señal lenta termina de llegar, se abre sola.
- **Sin librerías ni Gradle.** Se arma con las herramientas del SDK de Android. Pesa menos de 100 kB.

## Cómo se publica
`vista.yml` lo arma y lo firma con la llave de la empresa en un trabajo aparte, que no instala nada de internet: esa llave es la de la app real, y ningún paquete de afuera corre donde se abre. El trabajo que publica la página recibe el archivo ya firmado, lo deja en https://saas-dag-vista.pages.dev/descargas/vista-de-prueba.apk y comprueba que se baja ese mismo. La misma llave que la app real solo sirve para que cada versión se instale encima de la anterior: con otro paquete, ninguna reemplaza a la otra. La app termina con la fecha límite de la vista, que ya lo dice.

## Qué se borra
Nada.

## Qué cambia
Nuevos `vista_android/`, `ci/vista-apk.sh`, `e2e/vista-apk.js` y `.github/workflows/vista-apk.yml`; un trabajo en `.github/workflows/vista.yml`; y el botón atrás en `lib/vista/vista_estado.dart`, `lib/vista/vista_pantalla.dart` y `lib/vista/vista_atras*.dart`. `android/`, el APK real, la web y las bases: nada.

## Mensajes
Los de la vista, y estos tres propios. Los lee quien la abra, sin importar su rol.

| Cuándo | Qué se lee |
|---|---|
| Mientras abre | "Abriendo la vista…" |
| Sin internet, o la página no aparece en 25 segundos | "No se pudo abrir la vista. Revise su internet y toque Reintentar. Esta app es de prueba y no suena. Si hay una emergencia, use la app de siempre." |
| La página se cayó, por una falla o porque el teléfono la cerró | "No se pudo abrir la vista. Se cerró de repente. Toque Reintentar. Esta app es de prueba y no suena. Si hay una emergencia, use la app de siempre." |

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| A1 | Se instala junto al APK real publicado, y la real queda igual | `e2e/vista-apk.js` |
| A2 | Abre, se lee que no suena, se entra con correo y contraseña escritos con el teclado de Android, y el 3D dibuja los sitios, uno de ellos y un guarda (también M15 de `vista-sitios-modelados.md`) | `e2e/vista-apk.js` |
| A3 | El botón atrás cierra guarda y sitio, y al final sale con un toque, sin cerrar la sesión | `e2e/vista-apk.js` |
| A4 | Sin internet lo dice; Reintentar vuelve a decirlo, y con internet abre, con la sesión que tenía | `e2e/vista-apk.js` |
| A5 | "Salir" vuelve a la entrada, y el teclado no tapa la contraseña | `e2e/vista-apk.js` |
| A6 | Un solo permiso, y nada corre ni queda programado | `e2e/vista-apk.js`, `ci/vista-apk.sh` |
| A7 | El APK tal como se publica: sin internet lo dice, y con internet abre la página publicada. La prueba termina de preparar el emulador al inicio (a veces arranca con los datos apagados; ya preparado, se le quita la pantalla de bloqueo) y, antes de tocar Reintentar, confirma que el emulador ya llega a esa página | `e2e/vista-apk.js` |
| A8 | Se quita sin tocar la real, y la real abre | `e2e/vista-apk.js` |
| A9 | En la entrada, atrás sale al primer toque; al volver a abrirla se entra y el botón sirve igual | `e2e/vista-apk.js` |
| A10 | Si la página se cae, lo dice y la app sigue; Reintentar la abre | `e2e/vista-apk.js` |
| A11 | Con señal pero sin respuesta, avisa a los 25 segundos; Reintentar vuelve a esperar; si llega, se abre sola | `e2e/vista-apk.js` |
| A12 | Mientras abre, atrás sale | `e2e/vista-apk.js` |
| A13 | Al girar el teléfono, o si Android cambia sus colores o su barra, sigue abierto lo que estaba | `e2e/vista-apk.js` |
| A14 | Con la página ocupada tres segundos, atrás espera y no cierra la app | `e2e/vista-apk.js` |
| C65 | El botón atrás cierra lo abierto, de adentro hacia afuera, y nunca la sesión; en la entrada vuelve a la página de antes, y si no hay, sigue sirviendo | `test/vista/vista_pantalla_test.dart`, `e2e/vista.js` |

Lo que el emulador no prueba: un teléfono Xiaomi verdadero, que se mira en el de Isaac, y Android 12 o anterior, donde el botón atrás entra por `onBackPressed` a la misma función. De Android 13 en adelante entra siempre por el camino nuevo, que es el que se prueba.

## Decidido por Claude
Ninguno cambia quién puede hacer algo, a quién le suena ni quién responde.
- App aparte en lugar de meter la vista en el APK de staging.
- Necesita internet: no guarda la vista en el teléfono.
- Android 8 en adelante.
