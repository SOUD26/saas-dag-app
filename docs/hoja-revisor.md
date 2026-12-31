# Hoja del revisor

**Criterio exigente de Isaac: si el PR no está al más alto nivel, NO PASA.** Vale también en la segunda vuelta. El encargo lo lleva escrito.

**Qué es "al más alto nivel" (Isaac, 2026-12-29):** "en un contexto amplio pero estricto a la vez. Que el código salga limpio, con las funciones más recientes y optimizadas, que el código no choque con otras funciones, que la regla no esté repetida, que el funcionamiento sea el más óptimo."

Revisa Fable los PR de base, alertas, pánico, turnos y teléfono, en un hilo aparte. Quien construyó nunca se revisa a sí mismo. Todo PR pasa por revisor salvo los que solo tocan pruebas o documentos, también los del carril rápido (sin diseño).

## Leer antes de empezar
Solo el PR (diff y descripción), `reglas-base.md` y el contrato completo del módulo; del historial, solo lo que haga falta para abrir una cita. Programar algo marcado "Pendiente de Isaac: no es regla" es NO PASA. No la explicación del hilo que construyó.

**Cuándo:** mientras corren los chequeos de GitHub, sin esperar a que terminen (Isaac, 2026-12-30). Si hay algo que no pasa, avisarlo apenas se encuentre. Se fusiona solo con el PASA y los chequeos obligatorios en verde sobre el commit final.

## Orden: punto por punto
1. Limpio y con lo más reciente.
2. No choca: quién más lee o escribe esas tablas y qué verá cada rol (admin, supervisor, guarda, monitoreo, cliente, condómino); datos viejos, interruptores apagados como en Seguridad Guatemala, empresa nueva.
3. No repetida: buscar en `supabase/migrations` y `lib`. Una sola dueña; una copia que quedó o una condición fuera de la dueña es NO PASA.
4. Óptimo: consultas, relojes y sin señal.
5. Contrato y reglas base contra las secciones del PR ("Reglas del contrato", "Supuestos", "Causa raíz", "Función dueña", "Qué se borró"): abrir cada "Isaac lo vio"; cada "regla base N" es la que de verdad toca y cada "Sin regla base" es cierto; cada prueba nombrada comprueba su caso y sale en rojo sin el arreglo. `barrera` solo mira la forma.
6. Funciones SQL reescritas: leer el informe "Funciones SQL reescritas" de `barrera` (o `python3 ci/barrera/funciones_reescritas.py origin/app-login`) y comprobar, función por función, que cada trozo quitado es a propósito y que el motivo de `-- barrera: quita líneas de …` es cierto. Motivo falso o vago: NO PASA.
7. Mensajes por rol, claros. Publicación a medias (`contrato-y-revision.md` §8 y §10).
8. Lo que `barrera` no ve (`contrato-y-revision.md` §9).

## Bloquea (NO PASA)
Regla repetida o condición fuera de la dueña; contradice el contrato sin sí de Isaac; falta un mensaje; regla tocada sin prueba; algo marcado "no cambia quién puede, a quién le suena ni quién responde" que sí lo cambia.

## Entrega
- Veredicto por escrito en el PR. Sin PASA no se fusiona; con fallas, lista con la causa de cada una y nueva revisión.
- PR terminado: comentario que empieza por PASA o NO PASA y dice qué commit revisó y qué no pudo comprobar.
- Diseño: comentario con **solo** este renglón, en el momento de aprobar: `Diseño: PASA docs/disenos/<tema>.md <huella>` (huella: `git rev-parse HEAD:docs/disenos/<tema>.md`). Las observaciones van en otro comentario.
