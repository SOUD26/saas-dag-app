## Qué cambia y para quién (rol)

## Causa raíz y capas tocadas
<!-- Se escribe ANTES de corregir: cuál es la causa, qué otras fallas salen de ella, en qué capa nace (pantalla, cola/Edge,
     SQL/RLS) y si necesita migración, función de servidor o APK nuevo. -->

## Diseño aprobado
<!-- Carril rojo (todo lo que no sea solo textos y aspecto en las pocas pantallas que `carril.py` nombra; lo decide `barrera` mirando el
     código): la ruta de cada diseño (docs/disenos/<tema>.md) y el enlace a cada comentario del revisor que lo aprobó
     ANTES de programar. Cómo: docs/contrato-y-revision.md, sección 9. Carril rápido: "No aplica: motivo". -->

## Función dueña de la regla
<!-- SOLO una lista o tabla, una regla por renglón, con lo ÚNICO que la decide: la función (`private.x` o `public.x`), la
     restricción, política o disparador de la base (su nombre), o el archivo de la app o del servidor (ruta completa).
     Se corrige ahí: una condición agregada fuera de la dueña para tapar un caso es un parche y NO PASA.
     Si el PR no toca ninguna regla, la sección es solo "Ninguna: motivo". No vale si una migración del PR crea, cambia o
     borra una función, política, restricción o disparador. -->

## Qué se borró
<!-- Qué copias de la regla se quitaron de otros lugares. Si no había: "Nada: motivo". -->

## Mensajes que verá cada rol
<!-- Por rol: el texto exacto que lee en cada paso (qué pasó, qué pasa si sigue, qué le toca hacer; si algo no se puede, por
     qué y cómo resolverlo). Si falta uno o no se entiende, el revisor dice NO PASA. Si nadie ve nada distinto, decirlo. -->

## Reglas del contrato que toca y su prueba
<!-- Una por renglón (lista o tabla): la regla del contrato (p. ej. R16 de contrato-turnos) y la prueba automática que la
     cubre, CON SU RUTA COMPLETA en el repositorio (p. ej. `supabase/tests/una_regla_un_dueno.sql`). Tiene que ser un archivo de
     prueba que exista (no una carpeta, un documento ni un archivo de la app).
     Si el PR cambia una regla, un renglón dice cuál: "regla base 17" (o "Sin regla base: motivo"), con su prueba.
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
     causa, la función dueña (o restricción, política, disparador o archivo; que exista), qué se borró y el diseño aprobado
     antes de programar. Comprueba la forma, no que sea verdad: eso lo mira el revisor. -->
