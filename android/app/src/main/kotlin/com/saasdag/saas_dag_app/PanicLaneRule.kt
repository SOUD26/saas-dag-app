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
        /** La llave del teléfono ya no vale: el carril no puede mandarlo; la app lo manda con la sesión. */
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
        val retryMs = if (age <= FAST_MS) RETRY_MS else SLOW_RETRY_MS
        val smsReady = now - p.smsTriedAt >= RETRY_MS
        if (p.sentAt == 0L) {
            if (smsOpen && smsReady && (age >= SMS_AFTER_MS || !online)) return Step.SMS_NOT_RECEIVED
            if (p.keyBad) return if (smsOpen) Step.WAIT else Step.DONE
            return if (now - p.triedAt >= retryMs) Step.SEND else Step.WAIT
        }
        if (!smsOpen || p.attended || age > UNATTENDED_MS + FAST_MS) return Step.DONE
        if (age < UNATTENDED_MS) return if (now - p.askedAt >= ASK_EVERY_MS) Step.ASK else Step.WAIT
        // A los 2 min: se pregunta una vez más justo antes de mandarlo (no molestar si ya lo atendieron).
        if (p.askedAt < p.pressedAt + UNATTENDED_MS && online) return Step.ASK
        return if (smsReady) Step.SMS_UNATTENDED else Step.WAIT
    }
}
