# Pruebas Maestro del guarda (emulador Android)

Corren en GitHub (`.github/workflows/maestro-guarda.yml`) con la empresa "PRUEBA Claude (borrar)", sitio "PRUEBA Sitio A"
y el guarda `e2eguarda`. Corre contra el STAGING (nunca la real); la clave sale del secreto `STAGING_TEST_PASSWORD`; aquí no hay ninguna.

Flujos: 1 login · 2 iniciar turno (solo dice "En turno" cuando el servidor lo confirmó) · 4 pedir foto
(la pide el administrador, el guarda contesta) · 5 novedad (sin alarma, con hora).
 · 7 lo que el guarda le hace al
teléfono con la app quitada de recientes: GPS apagado, ahorro de batería, modo avión dos veces seguidas, "¿Qué pasó?" y turno
cerrado por la administración (`telefono/`, `telefono.js`; una corrida solo de esto: Run workflow → solo = `telefono`).

El flujo 3 (pánico sin señal: queda en cola y sale al volver) existe en `panico/` pero viene APAGADO: en el emulador
de GitHub apretar SOS tumba el emulador entero. Se puede intentar a mano (Actions → maestro-guarda → Run workflow →
"probar_panico"). Mientras tanto, el pánico se prueba en teléfono real.

## Lo que el emulador NO prueba (queda para teléfono real)
Pánico sin señal (ver arriba), GPS real (aquí es un punto fijo), SMS de respaldo del pánico, pánico con pantalla apagada o bloqueada,
sonido y vibración de la alarma, avisos con pantalla bloqueada, cámara y cara reales,
batería en segundo plano y teléfonos de marcas distintas.

## Limitar minutos si el repo pasa a privado (2.000 min/mes; una corrida ≈ 30 min)
En el flujo borrar el bloque `pull_request` (queda solo de noche) o dejar `paths` (solo cuando cambia el guarda).
