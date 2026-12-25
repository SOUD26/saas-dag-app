# Diseño: ponerle número a un caso no choca con quien escribe en él

Falla de la base publicada, anterior al PR 226. Contrato de alertas v2, §8 (el número de caso) y orden único de candados (`docs/disenos/candado-del-puesto.md`). No cambia ninguna regla: ni quién puede, ni a quién le suena, ni cuándo se da el número.

## Causa raíz

Nace en la base. El número de caso no se puede repetir en una empresa, y eso lo cuida el índice `alerts_case_no_uidx`, que cubre todas las alertas, también las que no tienen número. Para la base, una columna de un índice único así es parte de la **llave** de la alerta, como su identificador.

Cada nota, evento o lectura de un caso apunta a su alerta. Mientras se guarda, la base protege la llave de esa alerta: deja cambiar todo lo demás, pero no la llave. Por eso ponerle número a una alerta, que solo debería tocar un dato, tiene que esperar a todo el que esté escribiendo en ella.

**Lo que se ve hoy, repetido a voluntad con dos conexiones:**

| A la vez | Hoy | Con el cambio |
|---|---|---|
| Un reloj anota algo en la alerta y después la toca; en medio, el administrador toca "Abrir caso" | "deadlock detected", siempre. La base corta a uno de los dos: si corta al reloj, se pierde lo que hizo en esa alerta hasta su vuelta siguiente; si corta a la persona, lee "No se pudo abrir el caso por una falla del sistema" | Los dos terminan |
| Alguien está guardando una nota en la alerta y el administrador toca "Abrir caso" | Espera 2 segundos y lee "No se pudo abrir el caso porque el sistema está ocupado" | El número sale en el momento |

**Qué otras fallas salen de lo mismo.** Todo lo que da número pasa por ese punto: "Abrir caso", la alerta que llega a administración, el cierre con falta, el reloj de los que quedaron esperando y el segundo tiempo del pánico. Todas chocan o esperan contra cualquiera de las tablas que apuntan a la alerta (notas, eventos, lecturas, rondas, faltas, justificaciones). El orden de candados no lo puede evitar: las dos acciones toman la misma alerta y en el orden correcto, pero la segunda vez una de ellas pide más de lo que tenía.

## Función dueña de la regla

- "Dos casos de una empresa no llevan el mismo número": el índice único `alerts_case_no_uidx` de `public.alerts`

## Cómo decide

El índice pasa a cubrir solo las alertas que tienen número (`where case_no is not null`). Cuida exactamente lo mismo: las que no tienen número nunca chocaron entre sí. Un índice que cubre una parte de la tabla no forma parte de la llave, así que poner el número deja de pedir ese permiso extra.

No se toca ninguna función. `private.alert_number` sigue siendo la única que pide el número y `private.next_case_no` la única que lo cuenta.

**Lo que se descartó.** Tomar la alerta con el permiso más fuerte desde el principio: quita el choque, pero cada nota y cada lectura esperaría a quien esté atendiendo la alerta. Volver a intentar cuando choca: es tapar el síntoma.

## Qué se borra

Nada: el mismo índice, con el mismo nombre, se rehace con su condición.

## Qué más cambia

- Ninguna función, tabla, vista, permiso ni pantalla. Las búsquedas por número siguen usando el índice, porque siempre buscan un número concreto.
- `supabase/tests/una_regla_un_dueno.sql` vigila que no vuelva a pasar en ninguna tabla: si una columna es parte de un índice único completo, la tabla tiene otras que apuntan a ella y alguna función cambia esa columna, la prueba sale roja y la nombra. Quedan anotadas dos que hoy cumplen eso y no chocan, con su motivo:
  - `alerts.source_id` en `public.report_rejected_op`: cambia el identificador de un aviso del propio guarda. No se puede limitar el índice, porque todas las alertas lo tienen.
  - `patrol_points.code` en `public.patrol_regenerate_code`: un administrador cambia un solo punto y la acción no toca nada más, así que puede esperar pero no cruzarse.

## Publicar con gente adentro

Va en una sola migración, porque le sirve igual al texto viejo y al nuevo: ninguna función cambia y la regla es la misma antes y después. La tabla de alertas se toma con el bloque ya aprobado: espera menos de un segundo, suelta y vuelve a intentar, hasta 10 veces. Con la tabla tomada se quita el índice y se crea el nuevo, en la misma transacción: nunca hay un momento sin esa regla. Lo que ya había empezado termina antes de que se tome la tabla. Lo que empieza después ya encuentra el índice nuevo. Si no se logra tomar, no cambia nada y se vuelve a publicar.

## Mensajes

Ninguno nuevo. "No se pudo abrir el caso porque el sistema está ocupado…" y "…por una falla del sistema…" se quedan para cuando sea verdad, y dejan de salir por esto.

## Casos

| Caso | Qué tiene que pasar | Prueba |
|---|---|---|
| C301 | Un reloj anota algo en una alerta y después la toca, y en medio el administrador toca "Abrir caso": ningún error, el reloj termina y el administrador lee el número que quedó guardado | `supabase/tests/dos_conexiones/abrir_caso_a_la_vez.sh` |
| C302 | Alguien está guardando una nota en la alerta (3 segundos) y el administrador toca "Abrir caso": el número sale en menos de 1 segundo y la nota queda | `supabase/tests/dos_conexiones/abrir_caso_a_la_vez.sh` |
| C303 | Dos alertas de la misma empresa con el mismo número: la base no lo deja | `supabase/tests/numero_de_caso.sql` |
| C304 | El mismo número en dos empresas, y varias alertas sin número en una: se aceptan | `supabase/tests/numero_de_caso.sql` |
| C305 | Una función que cambia una columna de la llave de una tabla a la que otras apuntan, y no está anotada: sale roja y dice cuál. Sin las dos anotadas, las nombra a ellas | `supabase/tests/una_regla_un_dueno.sql` |
| C306 | Se publica mientras un guarda pide auxilio y otros mandan avisos: igual que en calma | `supabase/tests/dos_conexiones/publicar_con_gente_adentro.sh` |
