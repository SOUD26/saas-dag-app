# Hoja del constructor

Construye Opus 5.6 y escribe en el mismo hilo la prueba de la falla que corrige. Sonnet hace las demás pruebas y lo sencillo; Haiku solo busca y lee (Isaac, 2026-12-29).

## Leer completo antes de empezar
1. `reglas-base.md` (manda sobre todo; dónde está: `CLAUDE.md`, "Reglas de Seguridad"). Del historial (`reglas-base-historial.md`), solo el número que toca, si necesita la cita o el estado.
2. El contrato del módulo que toca: turnos, rondas o alertas. Entero, no un recorte. Lo marcado "Pendiente de Isaac: no es regla" no se programa.
3. `CLAUDE.md` y solo los `docs/` que su índice señale para la tarea.

## Orden de trabajo
1. Causa real, qué otras fallas salen de ella, en cuántos lugares se decide la regla y cuál es la única función dueña. Buscarla antes de crear otra (`grep` en `supabase/migrations` y `lib`).
2. Lista completa de casos "Qué pasa si".
3. Carril rojo (todo lo que no sea solo texto o aspecto en las pocas pantallas que `carril.py` nombra; lo decide `barrera`): diseño en `docs/disenos/<tema>.md`, solo el diseño, y esperar su PASA antes de escribir código (`contrato-y-revision.md` §9). Ante la duda, rojo. Los arreglos del mismo tema van en un solo PR, con uno o varios diseños.
4. Prueba de la falla en rojo sin el arreglo y en verde con él.
5. Código en la función dueña. Borrar lo reemplazado.
6. Con la prueba de la falla en verde, subir el PR y pedir revisor al coordinador en ese momento, sin esperar los chequeos largos de GitHub: revisor y chequeos van a la vez (Isaac, 2026-12-30).

## Bloquea (detenerse y avisar)
- Algo que las reglas y contratos no contestan y cambia quién puede, a quién le suena o quién responde. La pregunta dice qué reglas se revisaron.
- El contrato se contradice con una regla base.
- Toca alertas, turnos, relojes o pánico y no hay contrato.
- El arreglo exige una condición fuera de la dueña (eso es un parche).
- Segunda vez que no pasa por la misma causa: se rediseña.
- Una regla base que toca no tiene prueba automática: no se publica.

## Entrega
- PR con las secciones de `.github/pull_request_template.md` (regla base N y su prueba, mensajes por rol, decidido por Claude).
- Estado textual: "verificado en pantalla" o "compila, sin ver en pantalla".
- Si necesita migración, función de servidor o APK nuevo; pasos cortos para probar; y lo que se asumió. Lo mismo en el aviso final.
- Lo que cambia quién puede, a quién le suena o quién responde espera el sí de Isaac.
- Pruebas que escriben datos: solo staging, una a la vez. La base real solo se lee.
