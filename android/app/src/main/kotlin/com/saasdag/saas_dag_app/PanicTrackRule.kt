package com.saasdag.saas_dag_app

/**
 * UNA regla para el seguimiento del SOS en ruta (supervisor y administrador): hasta cuándo el teléfono sigue mandando
 * la posición de quien pidió auxilio. Regla pura (sin Android) para poder probarla: PanicTrackRuleTest.
 *
 *  - Sale una posición cada 20 s mientras el servidor diga que el pánico sigue abierto y sin que la ayuda haya llegado.
 *  - El servidor contesta "open: false" cuando alguien marcó "Llegué" o el caso se cerró: ahí se deja de mandar. Fuera
 *    del pánico no se lee ni se manda la ubicación.
 *  - Sin señal no es un "no": se sigue intentando.
 *  - Llave rechazada: puede ser que el pánico todavía no haya llegado al servidor (lo sigue mandando la cola de la app).
 *    Se insiste 30 min; si sigue rechazada, se apaga.
 *  - Tope de 12 h, el mismo del pánico: después el servidor tampoco lo haría sonar.
 */
object PanicTrackRule {
    const val EVERY_MS = 20_000L
    const val GIVE_UP_MS = 12 * 3600_000L
    const val REFUSED_MAX_MS = 30 * 60_000L

    enum class Answer { OPEN, CLOSED, REFUSED, OFFLINE }

    private val closed = Regex("\"open\"\\s*:\\s*false")

    /** Qué dijo el servidor. [code] <= 0 = no hubo respuesta. */
    fun answer(code: Int, body: String?): Answer = when {
        code in 200..299 -> if (body != null && closed.containsMatchIn(body)) Answer.CLOSED else Answer.OPEN
        code <= 0 || code >= 500 || code == 408 || code == 429 -> Answer.OFFLINE
        else -> Answer.REFUSED
    }

    /** Desde cuándo viene rechazada la llave sin una sola respuesta buena en medio (0 = no está rechazada). */
    fun refusedSince(previous: Long, now: Long, last: Answer): Long = when (last) {
        Answer.REFUSED -> if (previous > 0L) previous else now
        Answer.OPEN, Answer.CLOSED -> 0L
        Answer.OFFLINE -> previous
    }

    /** ¿Se sigue mandando? [refusedSince] ya incluye la última respuesta. */
    fun goOn(startedAt: Long, now: Long, refusedSince: Long, last: Answer): Boolean = when {
        last == Answer.CLOSED -> false
        now - startedAt >= GIVE_UP_MS -> false
        refusedSince > 0L && now - refusedSince >= REFUSED_MAX_MS -> false
        else -> true
    }
}
