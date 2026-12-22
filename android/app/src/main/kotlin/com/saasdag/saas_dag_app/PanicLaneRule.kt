package com.saasdag.saas_dag_app

/**
 * UNA regla para el carril propio del pánico en el teléfono: qué toca hacer ahora con un pánico presionado.
 * Regla pura (sin Android) para poder probarla: PanicLaneRuleTest.
 *
 *  - Mientras el servidor no lo recibe, se reintenta cada 10 s (antes: cada 45 s, en la cola de todo lo demás).
 *    Pasados 10 min sin lograrlo sigue cada minuto, hasta 12 h (para no acabar la batería).
 *  - Si a los 12 s no ha llegado, o el teléfono no tiene internet, sale el SMS a toda la cadena. El SMS que falló
 *    (sin señal de llamadas) se reintenta cada 10 s hasta 10 min; el que salió no se repite.
 *  - Ya recibido por el servidor: si a los 2 min nadie lo atendió, sale el SMS "sin atender".
 *  - "Fue un error" no frena el pánico; solo evita el SMS.
 *  - Solo UNA respuesta es un "no" definitivo: el código 22023 del servidor. Cualquier otro error (sin cuota, función
 *    sin publicar, base caída, demasiadas peticiones) es pasajero: ni frena el reintento ni cancela el SMS.
 *  - Llave rechazada (42501): el SMS sale igual y se reintenta cada minuto 15 min (el tope de pánicos seguidos con
 *    llave se libera a los 10). Si sigue sin pasar, lo manda la app con la sesión al abrirse ([needsApp]).
 */
object PanicLaneRule {
    const val RETRY_MS = 10_000L
    const val SMS_AFTER_MS = 12_000L
    const val UNATTENDED_MS = 120_000L
    const val ASK_EVERY_MS = 20_000L
    /** Los primeros 10 min se insiste rápido; después, cada minuto. El SMS que no pudo salir en 10 min ya no se intenta. */
    const val FAST_MS = 600_000L
    const val SLOW_RETRY_MS = 60_000L
    /** Después de esto el pánico ya no se reintenta (el servidor tampoco lo haría sonar). */
    const val GIVE_UP_MS = 12 * 3600_000L

    /** Llave rechazada: cuánto se sigue probando sola antes de dejárselo a la app. */
    const val KEY_BAD_RETRY_MS = 900_000L

    /** Lo que significa la respuesta del servidor a un envío. */
    enum class Answer { RECEIVED, KEY_BAD, REFUSED, RETRY }

    /**
     * [http] = código de la respuesta; [code] = campo "code" del cuerpo (el error que levantó la base; vacío si no vino).
     * Se decide por el código de la base y no por el número HTTP: un 402, 403 o 404 del servicio no es un "no" al pánico.
     */
    fun answer(http: Int, code: String): Answer = when {
        http in 200..299 -> Answer.RECEIVED
        code == "22023" -> Answer.REFUSED
        code == "42501" -> Answer.KEY_BAD
        else -> Answer.RETRY
    }

    enum class Step { SEND, SMS_NOT_RECEIVED, SMS_UNATTENDED, ASK, WAIT, DONE }

    data class P(
        val pressedAt: Long,
        /** El servidor lo recibió (hora del teléfono). 0 = todavía no. */
        val sentAt: Long = 0L,
        /** Último intento de envío. */
        val triedAt: Long = 0L,
        /** Un SMS salió de verdad (Android lo confirmó). */
        val smsAt: Long = 0L,
        /** Último intento de SMS que falló y se puede reintentar. */
        val smsTriedAt: Long = 0L,
        /** El SMS no va a poder salir nunca en este teléfono (sin permiso o sin números). */
        val smsImpossible: Boolean = false,
        val cancelled: Boolean = false,
        val attended: Boolean = false,
        /** El servidor lo rechazó para siempre (p. ej. se presionó con la cuenta desactivada). */
        val refused: Boolean = false,
        /** El servidor rechazó la llave del teléfono (vencida, cuenta desactivada o demasiados pánicos seguidos). */
        val keyBad: Boolean = false,
        val askedAt: Long = 0L,
    )

    /** Cada cuánto mira el servicio: cada segundo al principio, cada 10 s cuando ya lleva 10 min insistiendo. */
    fun tickMs(oldestPendingAge: Long): Long = if (oldestPendingAge <= FAST_MS + UNATTENDED_MS) 1_000L else 10_000L

    fun next(p: P, now: Long, online: Boolean): Step {
        if (p.refused) return Step.DONE
        val age = now - p.pressedAt
        if (age > GIVE_UP_MS) return Step.DONE
        val smsOpen = p.smsAt == 0L && !p.smsImpossible && !p.cancelled && (age <= FAST_MS || p.sentAt != 0L)
        val retryMs = if (age <= FAST_MS && !p.keyBad) RETRY_MS else SLOW_RETRY_MS
        val smsReady = now - p.smsTriedAt >= RETRY_MS
        if (p.sentAt == 0L) {
            if (smsOpen && smsReady && (age >= SMS_AFTER_MS || !online)) return Step.SMS_NOT_RECEIVED
            if (p.keyBad && age > KEY_BAD_RETRY_MS) return Step.DONE
            return if (now - p.triedAt >= retryMs) Step.SEND else Step.WAIT
        }
        if (!smsOpen || p.attended || age > UNATTENDED_MS + FAST_MS) return Step.DONE
        if (age < UNATTENDED_MS) return if (now - p.askedAt >= ASK_EVERY_MS) Step.ASK else Step.WAIT
        // A los 2 min: se pregunta una vez más justo antes de mandarlo (no molestar si ya lo atendieron).
        if (p.askedAt < p.pressedAt + UNATTENDED_MS && online) return Step.ASK
        return if (smsReady) Step.SMS_UNATTENDED else Step.WAIT
    }

    /** El carril no puede con él, pero no hay un "no" definitivo: la app lo manda con la sesión al abrirse. */
    fun needsApp(p: P, now: Long): Boolean =
        p.sentAt == 0L && p.keyBad && !p.refused && now - p.pressedAt <= GIVE_UP_MS

    /** Sigue sin llegar al servidor y todavía tiene arreglo: es el que la notificación debe contar primero. */
    fun unresolved(p: P, now: Long): Boolean =
        p.sentAt == 0L && !p.refused && now - p.pressedAt <= GIVE_UP_MS

    /**
     * Texto de la notificación. Solo dice "enviando" o "se sigue intentando" si de verdad se sigue intentando.
     * [own] = lo presionó quien usa ahora el teléfono: si es de otro guarda, abrir la app no lo manda (sale con SU sesión).
     * [noLine] = el último SMS falló por falta de señal de llamadas; [attendedBy] = quién lo atiende, si se sabe.
     */
    fun notice(p: P, now: Long, noLine: Boolean, attendedBy: String, own: Boolean, hm: (Long) -> String): String {
        val sms = if (p.smsAt > 0L) "Mensaje enviado a las ${hm(p.smsAt)}. " else ""
        return when {
            p.sentAt > 0L -> "Pánico recibido a las ${hm(p.sentAt)}. $sms" +
                (if (attendedBy.isNotEmpty()) "Lo atiende $attendedBy." else "")
            p.refused -> "El sistema no aceptó el pánico. Llame a su supervisor."
            now - p.pressedAt > GIVE_UP_MS ->
                "${sms}El pánico de las ${hm(p.pressedAt)} no llegó al sistema y se dejó de intentar. Llame a su supervisor."
            p.keyBad && !own -> "${sms}Un pánico de otro guarda, de las ${hm(p.pressedAt)}, no ha llegado al sistema: " +
                "llame a su supervisor. Sale si ese guarda abre la app en este teléfono."
            p.keyBad -> "${sms}El pánico no ha llegado al sistema: abra la app para mandarlo, o llame a su supervisor."
            p.smsAt > 0L -> "${sms}Se sigue intentando por internet."
            noLine -> "Sin señal: no ha salido. Se sigue intentando. Llame si puede."
            else -> "Enviando pánico…"
        }.trim()
    }
}
