## Qué cambia y para quién (rol)

## Causa raíz y capas tocadas
<!-- En qué capa nace (pantalla, cola/Edge, SQL/RLS) y si necesita migración, función de servidor o APK nuevo. -->

## Reglas del contrato que toca y su prueba
<!-- Una por renglón: regla del contrato (p. ej. R16 de contrato-turnos) y la prueba automática que la cubre.
     Si no toca ninguna, escribirlo y decir por qué. -->

## Supuestos y decidido por Claude
<!-- Todo lo que se asumió o se decidió sin que estuviera escrito en el contrato. En lista, y CADA punto termina con una de dos:
       Isaac lo vio: <enlace https al mensaje o tarjeta donde lo aprobó>
       no cambia quién puede, a quién le suena ni quién responde
     Si un punto cambia quién puede hacer algo, a quién le suena o quién responde, necesita el enlace: sin eso no se fusiona.
     Si no hay ninguno: "- Ninguno: no cambia quién puede, a quién le suena ni quién responde." -->

## Otros arreglos recientes del mismo tema y su causa común
<!-- PR o fallas recientes del mismo tema y qué tienen en común con este. Si es la primera, decirlo. -->

## Estado
<!-- Textual: "verificado en pantalla" (Seguridad Guatemala, rol real) o "compila, sin ver en pantalla". De qué interruptores por empresa depende. -->

## Cómo probarlo (pasos exactos)

## Antes de decir "listo"
- [ ] Revisé el flujo completo contra la tabla de ciclo de vida de alertas (`revision-experta-saas-dag.md`, sección 1) y el simulacro automático pasó (chequeo `simulacro`).
- [ ] Si lo visto en pantalla es solo "compila, sin ver en pantalla", lo dije textualmente.

<!-- El chequeo `barrera` lee esta descripción en los PR que tocan supabase/migrations, supabase/functions o lib:
     frena si falta una de las tres secciones (reglas del contrato, supuestos y decidido, otros arreglos), si está vacía
     o si un supuesto no trae su marca. Comprueba que las listas existan, no que sean verdad: eso lo mira el revisor. -->
