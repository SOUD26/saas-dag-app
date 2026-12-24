## Qué cambia y para quién (rol)

## Causa raíz y capas tocadas
<!-- Se escribe ANTES de corregir: cuál es la causa, qué otras fallas salen de ella, en qué capa nace (pantalla, cola/Edge,
     SQL/RLS) y si necesita migración, función de servidor o APK nuevo. -->

## Función dueña de la regla
<!-- Una por renglón: la regla y la función ÚNICA que la decide (`private.x` o `public.x`), o el archivo de la app o del
     servidor que la decide (ruta completa). Se corrige ahí: una condición agregada fuera de ella para tapar un caso es un
     parche y NO PASA. Si el PR no toca ninguna regla: "Ninguna: motivo". -->

## Qué se borró
<!-- Qué copias de la regla se quitaron de otros lugares. Si no había: "Nada: motivo". -->

## Reglas del contrato que toca y su prueba
<!-- Una por renglón (lista o tabla): la regla del contrato (p. ej. R16 de contrato-turnos) y la prueba automática que la
     cubre, CON SU RUTA COMPLETA en el repositorio (p. ej. `supabase/tests/turnos.sql`). Tiene que ser un archivo de
     prueba que exista (no una carpeta, un documento ni un archivo de la app).
     Si no toca ninguna, la sección es solo: "No toca ninguna: motivo". -->

## Supuestos y decidido por Claude
<!-- Todo lo que se asumió o se decidió sin que estuviera escrito en el contrato. SOLO una lista: sin párrafos ni
     subtítulos. Cada punto, y cada subpunto, termina con UNA de estas dos marcas (no las dos):
       Isaac lo vio: enlace al mensaje o tarjeta del proyecto en claude.ai donde lo aprobó (o a este repositorio en github.com)
       no cambia quién puede, a quién le suena ni quién responde
     Si un punto cambia quién puede hacer algo, a quién le suena o quién responde, necesita el enlace: sin eso no se fusiona.
     Si no hay ninguno: "- Ninguno: no cambia quién puede, a quién le suena ni quién responde." -->

## Otros arreglos recientes del mismo tema y su causa común
<!-- PR recientes del mismo tema (por número: "PR 216") y qué tienen en común con este. Si es el primero: "Ninguno: motivo". -->

## Estado
<!-- Textual: "verificado en pantalla" (Seguridad Guatemala, rol real) o "compila, sin ver en pantalla". De qué interruptores por empresa depende. -->

## Cómo probarlo (pasos exactos)

## Antes de decir "listo"
- [ ] Revisé el flujo completo contra la tabla de ciclo de vida de alertas (`revision-experta-saas-dag.md`, sección 1) y el simulacro automático pasó (chequeo `simulacro`).
- [ ] Si lo visto en pantalla es solo "compila, sin ver en pantalla", lo dije textualmente.

<!-- El chequeo `barrera` lee esta descripción en todo PR que toque algo más que pruebas o documentos: frena si falta una
     de las tres secciones (reglas del contrato, supuestos y decidido, otros arreglos), si está vacía, si la prueba
     nombrada no existe o si un supuesto no trae su marca. Si el PR toca la base, el servidor o la app, exige también la
     causa, la función dueña (que exista) y qué se borró. Comprueba la forma, no que sea verdad: eso lo mira el revisor. -->
