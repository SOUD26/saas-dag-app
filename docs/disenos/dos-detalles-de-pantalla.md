# Diseño: dos detalles de pantalla

Solo pantalla: no cambia reglas de la base, quién puede hacer algo, a quién le suena ni quién responde.

## Causa raíz
Nacen en la capa de pantalla.

1. **"Terminar relevo" no se lee** (monitoreo cubriendo). `lib/screens/monitor/monitor_home.dart` fuerza la letra blanca en
   un botón que va sobre la barra clara del tema. El color del botón lo decide el tema; ese estilo suelto lo contradice.
2. **Un espacio dentro del usuario impide entrar** (visto en un teléfono cuyo teclado mete un espacio después del punto).
   `AppConfig.guardEmail` solo quita los espacios de los extremos.

## Función dueña de la regla
- Cómo se arma la cuenta con lo que escribe el guarda: `AppConfig.guardEmail` en `lib/config.dart`.
- Color de un botón sobre la barra: el tema, `lib/theme.dart`.

## Cómo decide
`guardEmail` quita **todos** los espacios en blanco del usuario y del código de empresa y pasa ambos a minúsculas. Es seguro
porque ninguna cuenta los lleva: el alta (`supabase/functions/admin-users/index.ts`) solo acepta `a-z 0-9 . _ -` en el
usuario, y el código de empresa lo genera la base con 6 caracteres hexadecimales.

## Qué se borra
- El estilo blanco de "Terminar relevo" en `lib/screens/monitor/monitor_home.dart`.

## Qué más cambia
Nada: ni base, ni servidor, ni Condominios.

## Lo que ve cada rol
Ningún mensaje nuevo. Monitoreo lee "Terminar relevo". El guarda entra aunque el teclado haya metido un espacio.

## Casos
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Cubriendo monitoreo, "Terminar relevo" se dibuja con el color de letra del tema, no blanco | `test/detalles_de_pantalla_test.dart` |
| C2 | "prueba. guarda2" y " Prueba.Guarda2 " arman la misma cuenta que "prueba.guarda2"; un código de empresa con espacio ("C2 193E") arma la misma que "c2193e" | `test/detalles_de_pantalla_test.dart` |
