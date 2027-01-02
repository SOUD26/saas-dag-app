# Diseño: tres detalles de pantalla

Solo pantalla: no cambia reglas de la base, quién puede hacer algo, a quién le suena ni quién responde.

## Causa raíz
Nacen en la capa de pantalla.

1. **"Terminar relevo" no se lee** (monitoreo cubriendo). `lib/screens/monitor/monitor_home.dart` fuerza la letra blanca en
   un botón que va sobre la barra clara del tema. El color del botón lo decide el tema; ese estilo suelto lo contradice.
2. **Un espacio dentro del usuario impide entrar** (visto en un teléfono cuyo teclado mete un espacio después del punto).
   `AppConfig.guardEmail` solo quita los espacios de los extremos.
3. **El reloj para escoger la hora sale en 24 h en una empresa de 12 h** y no acepta lo que muestran los botones. Cada
   pantalla abre `showTimePicker` por su cuenta y solo algunas le pasan el formato de la empresa (`Clock.use24h`). La misma
   causa está en "Nuevo turno", "Cubrir" y los reportes con foto.

## Función dueña de la regla
- Cómo se escoge una hora (formato 12 o 24 h de la empresa): `pickTime` en `lib/widgets/time_field.dart`.
- Cómo se arma la cuenta con lo que escribe el guarda: `AppConfig.guardEmail` en `lib/config.dart`.
- Color de un botón sobre la barra: el tema, `lib/theme.dart`.

## Qué se borra
- El estilo blanco de "Terminar relevo" en `lib/screens/monitor/monitor_home.dart`.
- Las llamadas propias a `showTimePicker` en `lib/screens/admin/shift_form.dart`, `lib/screens/supervisor/shift_cover.dart`,
  `lib/screens/sites/photo_reports.dart` y `lib/widgets/time_field.dart`: queda una, dentro de `pickTime`.

## Qué más cambia
Nada en la base ni en el servidor. No se tocan Condominios ni el levantamiento del sitio, que ya pasan el formato.

## Lo que ve cada rol
Ningún mensaje nuevo. Monitoreo lee "Terminar relevo". Administración y supervisor ven el reloj como el resto de la app. El
guarda entra aunque el teclado haya metido un espacio.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Cubriendo monitoreo, "Terminar relevo" se dibuja con el color de letra del tema, no blanco | `test/detalles_de_pantalla_test.dart` |
| C2 | "prueba. guarda2" y " Prueba.Guarda2 " arman la misma cuenta que "prueba.guarda2" | `test/detalles_de_pantalla_test.dart` |
| C3 | Con la empresa en 12 h, el reloj de `pickTime` ofrece AM y PM; con 24 h, no | `test/detalles_de_pantalla_test.dart` |
