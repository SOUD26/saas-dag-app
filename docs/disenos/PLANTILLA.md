# Diseño: <tema>
<!-- Copiar a docs/disenos/<tema>.md y subirlo SOLO, antes de programar. El repositorio es público: sin datos reales. -->

## Causa raíz
<!-- Qué pasa, por qué pasa, en qué capa nace y qué otras fallas salen de lo mismo. -->

## Función dueña de la regla
<!-- Una regla por renglón con lo ÚNICO que la decide: función (`private.x`), restricción, política, disparador o archivo.
     Si de verdad no hay regla (p. ej. solo agrega una columna): "Ninguna: motivo", en un solo renglón.
     Solo la lista: si hay que explicar cómo funciona, va en una sección aparte ("## Cómo decide"). -->

## Qué se borra
<!-- Cada copia de la regla que se quita, con su nombre (`private.x` o la ruta del archivo). Si no hay: "Nada: motivo". -->

## Qué más cambia
<!-- Toda otra función, tabla, vista o permiso que se vaya a crear, cambiar o borrar, con su nombre y para qué.
     Lo que una migración toque y no esté nombrado aquí, en la dueña o en lo que se borra, frena el PR. -->

## Casos
<!-- Uno por renglón, con número, lo que tiene que pasar y su prueba. El número aparece también dentro de la prueba.
| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C1 | Beto entrega y llega Juan: el puesto es de Juan | `supabase/tests/<tema>.sql` |
-->
