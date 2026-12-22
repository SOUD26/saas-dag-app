package com.saasdag.saas_dag_app

/**
 * UNA regla para el carril propio del pánico en el teléfono: qué toca hacer ahora con un pánico presionado.
 * Regla pura (sin Android) para poder probarla: PanicLaneRuleTest.
 *
 *  - Mientras el servidor no lo recibe, se reintenta cada 10 s (antes: cada 45 s, en la cola de todo lo demás).
 *    Pasados 10 min sin lograrlo sigue cada minuto, hasta 12 h (para no acabar la batería).
 *  - Si a los 12 s no ha llegado, o el teléfono no tiene internet, sale el SMS a toda la cadena. Cada número lleva su
 *    propia cuenta ([Sms]): al que la red confirmó no se le repite; al que no, se le repite solo (a él) hasta 10 min o
 *    hasta que alguien atienda. En un pánico es mejor un SMS repetido que uno perdido (Isaac, 2026-12-22).
 *  - El SMS y el internet no se esperan entre sí: ninguna espera de uno frena al otro (PanicLaneWork).
 *  - Ya recibido por el servidor: si a los 2 min nadie lo atendió, sale el SMS "sin atender". Si el SMS ya había
 *    empezado a salir, se termina con quien falta sin esperar los 2 min.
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

    enum class Step { SEND, SMS_NOT_RECEIVED, SMS_UNATTENDED, ASK, REPORT, WAIT, DONE }

    // ---------- El SMS, número por número ----------

    /** Sin señal de llamadas el SMS no salió: se insiste cada 10 s. */
    const val SMS_NO_LINE_RETRY_MS = 10_000L
    /** Android frena a la app que manda 30 SMS en un minuto: con muchos números se insiste más despacio (20 por minuto). */
    const val SMS_NO_LINE_PER_NUMBER_MS = 3_000L
    /** Sin confirmación pudo haber llegado: se repite a los 30 s, y luego cada vez más espaciado (1, 2, 4, 8 min). */
    const val SMS_REPEAT_MS = 30_000L
    /** Hasta cuándo se dice "está saliendo" de un SMS entregado a Android sin respuesta, y se espera su confirmación. */
    const val SMS_ACK_MS = 90_000L

    enum class SmsState {
        /** Todavía no se ha entregado a Android. */
        NEW,
        /** Entregado a Android; la red no ha contestado. */
        WAIT,
        /** La red confirmó que salió. */
        OK,
        /** No salió: el teléfono no tenía señal de llamadas. */
        NO_LINE,
        /** Android dio error: puede haber salido o no (pasó de verdad: error a los 66 s y el SMS sí llegó). */
        FAIL,
    }

    /** [attempt] = cuántas veces se entregó a Android; [maybe] = cuántas de esas pudieron llegar (no cuenta "sin línea"). */
    data class Sms(val state: SmsState = SmsState.NEW, val triedAt: Long = 0L, val attempt: Int = 0, val maybe: Int = 0)

    fun smsDue(s: Sms, total: Int, now: Long): Boolean = when (s.state) {
        SmsState.NEW -> true
        SmsState.OK -> false
        SmsState.NO_LINE -> now - s.triedAt >= maxOf(SMS_NO_LINE_RETRY_MS, total * SMS_NO_LINE_PER_NUMBER_MS)
        SmsState.WAIT, SmsState.FAIL -> now - s.triedAt >= (SMS_REPEAT_MS shl (s.maybe - 1).coerceIn(0, 4))
    }

    fun smsHanded(s: Sms, now: Long): Sms = Sms(SmsState.WAIT, now, s.attempt + 1, s.maybe + 1)

    /**
     * Llegó la respuesta de la red al intento [attempt], aunque sea tarde. Un "sí" de cualquier intento vale para
     * siempre; un error solo cuenta si es del último (de uno viejo no dice nada del que está saliendo).
     */
    fun smsAnswered(s: Sms, attempt: Int, r: SmsState): Sms = when {
        s.state == SmsState.OK -> s
        r == SmsState.OK -> s.copy(state = SmsState.OK)
        attempt != s.attempt -> s
        r == SmsState.NO_LINE -> s.copy(state = r, maybe = (s.maybe - 1).coerceAtLeast(0))
        else -> s.copy(state = r)
    }

    data class P(
        val pressedAt: Long,
        /** El servidor lo recibió (hora del teléfono). 0 = todavía no. */
        val sentAt: Long = 0L,
        /** Último intento de envío. */
        val triedAt: Long = 0L,
        /** Un SMS por número de la cadena. Vacío = todavía no ha empezado a salir. */
        val sms: List<Sms> = emptyList(),
        /** Hora del primer SMS confirmado. 0 = ninguno. */
        val smsAt: Long = 0L,
        /** El SMS no va a poder salir nunca en este teléfono (sin permiso o sin números). */
        val smsImpossible: Boolean = false,
        val cancelled: Boolean = false,
        val attended: Boolean = false,
        /** El servidor lo rechazó para siempre (p. ej. se presionó con la cuenta desactivada). */
        val refused: Boolean = false,
        /** El servidor rechazó la llave del teléfono (vencida, cuenta desactivada o demasiados pánicos seguidos). */
        val keyBad: Boolean = false,
        /** Cuándo contestó el servidor (o no contestó) la última pregunta "¿ya lo atienden?". */
        val askedAt: Long = 0L,
        /** La cuenta de SMS cambió y el caso todavía no la tiene. */
        val smsUnreported: Boolean = false,
        val reportTriedAt: Long = 0L,
        /** El carril solo lleva el SMS; el pánico lo manda la app (supervisor, o guarda sin llave). */
        val smsOnly: Boolean = false,
        /** Desde cuándo se cuentan los 10 min del SMS. */
        val smsFrom: Long = pressedAt,
    ) {
        val smsTotal get() = sms.size
        val smsConfirmed get() = sms.count { it.state == SmsState.OK }
        val noLine get() = sms.isNotEmpty() && sms.all { it.state == SmsState.NO_LINE }
    }

    /** Cada cuánto mira el servicio: cada segundo al principio, cada 10 s cuando ya lleva 10 min insistiendo. */
    fun tickMs(oldestPendingAge: Long): Long = if (oldestPendingAge <= FAST_MS + UNATTENDED_MS) 1_000L else 10_000L

    /** Falta gente por confirmar y todavía se le va a mandar (o repetir) el SMS. */
    fun smsOpen(p: P, now: Long): Boolean {
        if (p.smsImpossible || p.cancelled || p.attended || p.refused) return false
        if (p.sms.isNotEmpty() && p.smsConfirmed == p.smsTotal) return false
        return if (p.sentAt == 0L || p.smsOnly) now - p.smsFrom <= FAST_MS else now - p.pressedAt <= UNATTENDED_MS + FAST_MS
    }

    /** Hay un SMS entregado a Android cuya respuesta todavía se espera. */
    fun smsSending(p: P, now: Long): Boolean = p.sms.any { it.state == SmsState.WAIT && now - it.triedAt < SMS_ACK_MS }

    fun next(p: P, now: Long, online: Boolean): Step {
        if (p.refused) return Step.DONE
        val age = now - p.pressedAt
        if (age > GIVE_UP_MS) return Step.DONE
        val open = smsOpen(p, now)
        val started = p.sms.isNotEmpty()
        val due = open && (!started || p.sms.any { smsDue(it, p.smsTotal, now) })
        val idle = if (open || smsSending(p, now)) Step.WAIT else Step.DONE
        if (p.smsOnly) return if (!due) idle else if (p.sentAt == 0L) Step.SMS_NOT_RECEIVED else Step.SMS_UNATTENDED
        if (p.sentAt == 0L) {
            if (due && (started || age >= SMS_AFTER_MS || !online)) return Step.SMS_NOT_RECEIVED
            if (p.keyBad && age > KEY_BAD_RETRY_MS) return Step.DONE
            val retryMs = if (age <= FAST_MS && !p.keyBad) RETRY_MS else SLOW_RETRY_MS
            return if (now - p.triedAt >= retryMs) Step.SEND else Step.WAIT
        }
        val askOld = now - p.askedAt >= ASK_EVERY_MS
        if (due && (started || age >= UNATTENDED_MS)) {
            // Se pregunta justo antes de mandarlo (no molestar si ya lo atendieron).
            val ask = if (started) askOld else p.askedAt < p.pressedAt + UNATTENDED_MS
            return if (ask && online) Step.ASK else Step.SMS_UNATTENDED
        }
        if (p.smsUnreported && !p.keyBad && now - p.sentAt <= UNATTENDED_MS + FAST_MS) {
            return if (now - p.reportTriedAt >= RETRY_MS) Step.REPORT else Step.WAIT
        }
        return if (open && askOld) Step.ASK else idle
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
     * [attendedBy] = quién lo atiende, si se sabe.
     */
    fun notice(p: P, now: Long, attendedBy: String, own: Boolean, hm: (Long) -> String): String {
        val missing = p.smsTotal - p.smsConfirmed
        val sms = when {
            p.smsTotal == 0 || p.noLine -> ""
            missing == 0 -> "Mensaje confirmado a ${p.smsConfirmed} de ${p.smsTotal}. "
            else -> "Mensaje confirmado a ${p.smsConfirmed} de ${p.smsTotal}, $missing sin confirmar. "
        }
        return when {
            p.sentAt > 0L -> "Pánico recibido a las ${hm(p.sentAt)}. $sms" +
                (if (attendedBy.isNotEmpty()) "Lo atiende $attendedBy." else "")
            p.refused -> "El sistema no aceptó el pánico. Llame a su supervisor."
            now - p.pressedAt > GIVE_UP_MS ->
                "${sms}El pánico de las ${hm(p.pressedAt)} no llegó al sistema y se dejó de intentar. Llame a su supervisor."
            p.keyBad && !own -> "${sms}Un pánico de otro guarda, de las ${hm(p.pressedAt)}, no ha llegado al sistema: " +
                "llame a su supervisor. Sale si ese guarda abre la app en este teléfono."
            p.keyBad -> "${sms}El pánico no ha llegado al sistema: abra la app para mandarlo, o llame a su supervisor."
            p.smsOnly -> "${sms}El pánico no ha llegado al sistema: deje la app abierta, o llame."
            p.smsConfirmed > 0 -> "${sms}Se sigue intentando por internet."
            p.noLine -> "Sin señal: no ha salido. Se sigue intentando. Llame si puede."
            else -> "Enviando pánico… $sms"
        }.trim()
    }
}
