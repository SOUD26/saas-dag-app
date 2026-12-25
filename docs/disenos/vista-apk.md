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
- **Botón atrás.** Cierra lo que esté abierto, de adentro hacia afuera: guarda, mapa completo, sitio, ejemplo; después sale. Lo decide la página (`VistaEstado.atras`), así que en el navegador del teléfono funciona igual. No cierra la sesión de una cuenta: para eso está "Salir".
- **Sin librerías ni Gradle.** Se arma con las herramientas del SDK de Android. Pesa menos de 100 kB.

## Cómo se publica
`vista.yml` lo arma al publicar la página, lo firma con la llave de la empresa y lo deja en https://saas-dag-vista.pages.dev/descargas/vista-de-prueba.apk. La misma llave que la app real solo sirve para que cada versión se instale encima de la anterior: con otro paquete, ninguna reemplaza a la otra. La app termina con la fecha límite de la vista, que ya lo dice.

## Qué se borra
Nada.

## Qué cambia
Nuevos `vista_android/`, `ci/vista-apk.sh`, `e2e/vista-apk.js` y `.github/workflows/vista-apk.yml`; un paso en `.github/workflows/vista.yml`; y el botón atrás en `lib/vista/vista_estado.dart` y `lib/vista/vista_pantalla.dart`. `android/`, el APK real, la web y las bases: nada.

## Mensajes
Los de la vista, y estos tres propios. Los lee quien la abra, sin importar su rol.

| Cuándo | Qué se lee |
|---|---|
| Mientras abre | "Abriendo la vista…" |
| Sin internet, o la página no contesta | "No se pudo abrir la vista. Revise su internet y toque Reintentar. Esta app es solo para mirar. Si hay una emergencia, use la app de siempre." |
| El teléfono cerró la página por falta de memoria | "No se pudo abrir la vista. El teléfono la cerró por falta de memoria. Toque Reintentar. Esta app es solo para mirar. Si hay una emergencia, use la app de siempre." |

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| A1 | Se instala junto al APK real publicado, y la real queda igual | `e2e/vista-apk.js` |
| A2 | Abre, se lee que no suena, y el 3D dibuja los sitios, uno de ellos y un guarda | `e2e/vista-apk.js` |
| A3 | El botón atrás cierra guarda, sitio y ejemplo, y al final sale | `e2e/vista-apk.js` |
| A4 | Sin internet lo dice; Reintentar vuelve a decirlo, y con internet abre | `e2e/vista-apk.js` |
| A5 | El teclado no tapa la contraseña | `e2e/vista-apk.js` |
| A6 | Un solo permiso, y nada corre ni queda programado | `e2e/vista-apk.js`, `ci/vista-apk.sh` |
| A7 | El APK tal como se publica: en modo sin internet lo dice, y con internet abre la página publicada | `e2e/vista-apk.js` |
| A8 | Se quita sin tocar la real, y la real abre | `e2e/vista-apk.js` |
| C65 | El botón atrás cierra lo abierto, de adentro hacia afuera, y nunca la sesión | `test/vista/vista_pantalla_test.dart`, `e2e/vista.js` |

Lo que el emulador no prueba: un teléfono Xiaomi verdadero. Eso se mira en el de Isaac.

## Decidido por Claude
Ninguno cambia quién puede hacer algo, a quién le suena ni quién responde.
- App aparte en lugar de meter la vista en el APK de staging.
- Necesita internet: no guarda la vista en el teléfono.
- Android 8 en adelante.
