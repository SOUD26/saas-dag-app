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

    /**
     * ¿El servidor ya tiene ese SOS? Solo una respuesta buena lo prueba (la llave se registra con el SOS). Antes de eso
     * el teléfono dice "Enviando", nunca "enviado" ni "recibido".
     */
    fun received(previous: Boolean, last: Answer): Boolean = previous || last == Answer.OPEN || last == Answer.CLOSED

    /**
     * Lo que dice la notificación fija. El SOS de estos dos roles lo manda la app (su cola): si la app ya no está
     * viva (Android la cerró o el teléfono se reinició) y el servidor no lo ha recibido, NADIE lo está enviando y
     * se dice así, con sonido ([mustWarn]); "Enviando" solo es verdad con la app viva.
     */
    fun title(received: Boolean, appAlive: Boolean): String = when {
        received -> "SOS recibido: compartiendo su ubicación"
        appAlive -> "Enviando SOS: no cierre la app"
        else -> "Su SOS NO ha salido. Toque aquí para enviarlo"
    }

    fun text(received: Boolean, appAlive: Boolean): String = when {
        received -> "Su ubicación se comparte con quienes van a ayudarle, hasta que lleguen o se cierre el caso."
        appAlive -> "Todavía no hay confirmación de que su SOS llegó. Mantenga la app abierta y, si puede, llame."
        else -> "La app se cerró antes de que su SOS llegara. Toque aquí para abrirla y enviarlo, y llame si puede."
    }

    const val WARN_EVERY_MS = 5 * 60_000L

    /** ¿Toca avisar con sonido que el SOS no ha salido? Al notarlo y, mientras siga así, cada 5 min. */
    fun mustWarn(received: Boolean, appAlive: Boolean, lastWarnAt: Long, now: Long): Boolean =
        !received && !appAlive && (lastWarnAt <= 0L || now - lastWarnAt >= WARN_EVERY_MS)

    const val REFUSED_TITLE = "Su SOS NO se envió: el sistema lo rechazó"
    const val REFUSED_TEXT = "Nadie recibió su SOS. Llame por teléfono y abra la app para ver el motivo."
    const val GAVE_UP_TITLE = "Su SOS no se confirmó"
    const val GAVE_UP_TEXT = "No se pudo confirmar que su SOS llegó ni compartir su ubicación. Abra la app y llame por teléfono."

    /** ¿Se sigue mandando? [refusedSince] ya incluye la última respuesta. */
    fun goOn(startedAt: Long, now: Long, refusedSince: Long, last: Answer): Boolean = when {
        last == Answer.CLOSED -> false
        now - startedAt >= GIVE_UP_MS -> false
        refusedSince > 0L && now - refusedSince >= REFUSED_MAX_MS -> false
        else -> true
    }
}
