package com.saasdag.saas_dag_app

/**
 * UNA regla para el carril propio del pánico en el teléfono: qué toca hacer ahora con un pánico presionado.
 * Regla pura (sin Android) para poder probarla: PanicLaneRuleTest.
 *
 *  - Mientras el servidor no lo recibe, se reintenta cada 10 s (antes: cada 45 s, en la cola de todo lo demás).
 *    Pasados 10 min sin lograrlo sigue cada minuto, hasta 12 h (para no acabar la batería).
 *  - Si a los 12 s no ha llegado, o el teléfono no tiene internet, sale UN SMS a cada número de la cadena ([Sms]). Solo se
 *    repite al que con seguridad no salió: el teléfono dijo "sin línea" (hasta 10 min o hasta que alguien atienda). Que
 *    la red no confirme no es que no llegó: los SMS siempre han llegado, lo que fallaba era la cuenta (Isaac, 2026-12-22).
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
    const val SMS_PER_NUMBER_MS = 3_000L
    /** Hasta cuándo se dice "está saliendo" de un SMS entregado a Android sin respuesta, y se espera su confirmación. */
    const val SMS_ACK_MS = 90_000L

    enum class SmsState {
        /** Todavía no se ha entregado a Android. */
        NEW,
        /** Se está entregando a Android. Si la app muere aquí, no se sabe si Android lo recibió: no cuenta como enviado. */
        HANDING,
        /** Entregado a Android; la red no ha contestado. */
        WAIT,
        /** La red confirmó que salió. */
        OK,
        /**
         * No salió, seguro, y puede salir después: el teléfono no tenía señal de llamadas (lo dijo la red, o Android con
         * su error conocido de "sin línea", [smsNotHanded]). Es lo único que se repite.
         */
        NO_LINE,
        /** La red dio otro error: puede haber salido o no (pasó de verdad: error a los 66 s y el SMS sí llegó). */
        FAIL,
        /** Android no lo aceptó por el mensaje mismo (número o texto inválido) o porque el aparato no manda mensajes: no salió y repetirlo no cambia nada. */
        REJECTED,
    }

    /**
     * Entregar el SMS a Android lanzó un error. ¿Salió? ¿Vale la pena repetirlo? Un SMS por número (Isaac): solo se
     * repite cuando es SEGURO que no salió.
     *
     * - Rechazo ([SmsState.REJECTED]): el número o el texto están mal (IllegalArgumentException) o el aparato no manda
     *   mensajes (UnsupportedOperationException). No salió y repetirlo no cambia nada.
     * - Sin línea ([SmsState.NO_LINE], se repite): solo el error conocido de Android 14 sin línea (2026-12-23, modo avión
     *   con Wi-Fi): un SecurityException que nombra [NO_LINE_PERMISSION]. Nace al revisar la línea, antes de mandar.
     * - Cualquier otro error es ambiguo ([SmsState.HANDING], "sin saber si salió", no se repite): Android puede fallar
     *   después de haber pasado el SMS a la radio, y repetirlo mandaría dos. Es el mismo estado, con las mismas reglas,
     *   que cuando la app muere a media entrega; la pantalla dice que no se sabe y manda a llamar.
     */
    fun smsNotHanded(e: Throwable): SmsState = when {
        e is IllegalArgumentException || e is UnsupportedOperationException -> SmsState.REJECTED
        e is SecurityException && e.message.orEmpty().contains(NO_LINE_PERMISSION) -> SmsState.NO_LINE
        else -> SmsState.HANDING
    }

    /** El permiso que Android 14 nombra en el error que lanza cuando no hay línea (ver [smsNotHanded]). */
    const val NO_LINE_PERMISSION = "MANAGE_SUBSCRIPTION_USER_ASSOCIATION"

    /** [attempt] = cuántas veces se entregó a Android. */
    data class Sms(val state: SmsState = SmsState.NEW, val triedAt: Long = 0L, val attempt: Int = 0) {
        /** Falta mandarlo (o repetirlo, si no había línea). */
        val missing get() = state == SmsState.NEW || state == SmsState.NO_LINE
    }

    fun smsDue(s: Sms, total: Int, now: Long): Boolean = when (s.state) {
        SmsState.NEW -> true
        SmsState.NO_LINE -> now - s.triedAt >= maxOf(SMS_NO_LINE_RETRY_MS, total * SMS_PER_NUMBER_MS)
        SmsState.HANDING, SmsState.WAIT, SmsState.OK, SmsState.FAIL, SmsState.REJECTED -> false
    }

    /** Se va a entregar a Android (queda anotado antes, para no mandarlo dos veces si la app muere en medio). */
    fun smsHanding(s: Sms, now: Long): Sms = Sms(SmsState.HANDING, now, s.attempt + 1)

    /** Android aceptó el intento [attempt]. Si la red ya contestó, manda la respuesta. */
    fun smsHanded(s: Sms, attempt: Int): Sms =
        if (s.state == SmsState.HANDING && s.attempt == attempt) s.copy(state = SmsState.WAIT) else s

    /**
     * Llegó la respuesta de la red al intento [attempt], aunque sea tarde. Un "sí" de cualquier intento vale para
     * siempre; un error solo cuenta si es del último (de uno viejo no dice nada del que está saliendo).
     */
    fun smsAnswered(s: Sms, attempt: Int, r: SmsState): Sms = when {
        s.state == SmsState.OK -> s
        r == SmsState.OK -> s.copy(state = SmsState.OK)
        attempt != s.attempt -> s
        else -> s.copy(state = r)
    }

    /** Se entregó (o se estaba entregando) a Android y la red no ha contestado nada de ese intento. */
    private fun unanswered(s: Sms) = s.state == SmsState.WAIT || s.state == SmsState.HANDING

    /** Sin respuesta y dentro de los 90 s en que se dice "está saliendo". Solo sirve para las palabras de la cuenta. */
    private fun inFlight(s: Sms, now: Long) = unanswered(s) && now - s.triedAt < SMS_ACK_MS

    /**
     * La cuenta de los SMS: dónde está CADA número de la cadena, sin callar a ninguno. Es la única cuenta: la leen la
     * notificación, la pantalla de quien presionó y el caso. Los grupos no se juntan por el camino: "está saliendo", "no
     * salió" y "no se sabe" son cosas distintas para quien decide si llama (revisión del PR 201).
     * Solo sirve para decirlo. Si queda algo por esperar lo contesta [smsPending], no esta cuenta.
     */
    data class Tally(
        /** La red confirmó que salió. */
        val confirmed: Int = 0,
        /** Salió, lo haya confirmado la red o no. Uno recién entregado NO cuenta todavía: puede resultar "sin línea". */
        val sent: Int = 0,
        /** Está saliendo: es su turno, o Android ya lo tiene y la red todavía puede contestar. */
        val sending: Int = 0,
        /** No le salió por falta de línea (se le repite mientras se pueda). */
        val noLine: Int = 0,
        /** No salió y ya no va a salir: Android no lo aceptó, o se dejó de mandar antes de su turno. */
        val dropped: Int = 0,
        /** La app murió justo al entregarlo y nadie contestó: no se sabe si salió. */
        val unknown: Int = 0,
        /**
         * Sube cada vez que cambia cualquier número. Dos cuentas pueden llegar cruzadas al servidor: con esto sabe cuál
         * es la última y puede bajar "enviados" sin miedo a que una vieja pise a la nueva.
         */
        val rev: Int = 0,
    ) {
        /** Con seguridad no les ha salido. */
        val missing get() = noLine + dropped
        /** Ya se le puede decir al caso: alguien confirmó, o ya se sabe qué pasó con todos. */
        val telling get() = confirmed > 0 || (sending == 0 && sent + missing + unknown > 0)

        /**
         * Las mismas palabras que `panicSmsCount` en la app. Están escritas dos veces porque la notificación tiene que
         * salir con la app cerrada; que sigan iguales lo vigila la lista `test/fixtures/panico_sms_palabras.txt`, que
         * leen PanicSmsWordsTest (aquí) y `panico_sms_palabras_test.dart` (app). Cambiar una sin la otra rompe una de las dos.
         */
        val words get() = listOfNotNull(
            if (sent > 0) "enviado a $sent, confirmado a $confirmed" else null,
            if (sent == 0 && missing > 0 && sending + unknown == 0) "no ha salido" else null,
            if (missing > 0) (if (missing == 1) "falta 1" else "faltan $missing") else null,
            if (sending > 0) "$sending saliendo" else null,
            if (unknown > 0) "$unknown sin saber si salió" else null,
        ).joinToString(", ")
    }

    fun tally(p: P, now: Long): Tally {
        val open = smsWindow(p, now)
        var t = Tally()
        for (s in p.sms) {
            val flying = inFlight(s, now)
            // Al repetirle a quien no tenía línea sigue siendo cierto que no le ha salido, hasta que la red diga otra cosa.
            t = when {
                s.state == SmsState.OK -> t.copy(confirmed = t.confirmed + 1, sent = t.sent + 1)
                s.state == SmsState.NO_LINE || (flying && s.attempt > 1) -> t.copy(noLine = t.noLine + 1)
                flying || (s.state == SmsState.NEW && open) -> t.copy(sending = t.sending + 1)
                s.state == SmsState.WAIT || s.state == SmsState.FAIL -> t.copy(sent = t.sent + 1)
                s.state == SmsState.HANDING -> t.copy(unknown = t.unknown + 1)
                else -> t.copy(dropped = t.dropped + 1)
            }
            // Cada intento pesa más que cualquier respuesta del anterior; dentro de un intento: saliendo < sin respuesta < error < sí.
            val step = when {
                s.state == SmsState.NEW -> if (open) 0 else 1
                s.state == SmsState.OK -> 3
                s.state == SmsState.WAIT || s.state == SmsState.HANDING -> if (flying) 0 else 1
                else -> 2
            }
            t = t.copy(rev = t.rev + s.attempt * 4 + step)
        }
        return t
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
        /** La cuenta de SMS cambió, ya se puede decir y el caso todavía no la tiene. */
        val smsUnreported: Boolean = false,
        val reportTriedAt: Long = 0L,
        /** El carril solo lleva el SMS; el pánico lo manda la app (supervisor, o guarda sin llave). */
        val smsOnly: Boolean = false,
        /** Desde cuándo se cuentan los 10 min del SMS. */
        val smsFrom: Long = pressedAt,
        /** Se apretó en la pantalla de entrar, sin sesión: abrir la app no basta, hace falta su usuario. */
        val noSession: Boolean = false,
    )

    /** Cada cuánto mira el servicio: cada segundo al principio, cada 10 s cuando ya lleva 10 min insistiendo. */
    fun tickMs(oldestPendingAge: Long): Long = if (oldestPendingAge <= FAST_MS + UNATTENDED_MS) 1_000L else 10_000L

    /** No ha pasado el plazo del SMS de este pánico. Solo el tiempo: lo atiendan o no. */
    fun smsInTime(p: P, now: Long): Boolean =
        if (p.sentAt == 0L || p.smsOnly) now - p.smsFrom <= FAST_MS else now - p.pressedAt <= UNATTENDED_MS + FAST_MS

    /** Todavía se vale mandar SMS de este pánico: a tiempo, sin atender, sin "fue un error" y sin rechazo. */
    fun smsWindow(p: P, now: Long): Boolean =
        !(p.smsImpossible || p.cancelled || p.attended || p.refused) && smsInTime(p, now)

    /** Hay SMS que todavía no han salido y se les va a mandar. */
    fun smsOpen(p: P, now: Long): Boolean = smsWindow(p, now) && (p.sms.isEmpty() || p.sms.any { it.missing })

    /**
     * Queda algo por esperar del SMS: alguno por mandar o repetir, o cualquier intento (también el segundo) cuya respuesta
     * no ha llegado. Mientras sea cierto, quien lo sigue no puede irse: falta decir la cuenta y frenarlo si ya atienden.
     *
     * Un intento sin respuesta se espera mientras dure el plazo del SMS, no solo los 90 s de "está saliendo": la red puede
     * contestar "sin línea" más tarde y [smsAnswered] lo acepta, así que ese SMS se vuelve a mandar. Antes aquí se daba
     * por terminado a los 90 s: el carril borraba el número (ya no se podía repetir) y la app del supervisor dejaba de
     * seguirlo (ni lo frenaba ni corregía la cuenta). Las dos reglas tienen que decir lo mismo (menor m2 del PR 201).
     */
    fun smsPending(p: P, now: Long): Boolean =
        smsOpen(p, now) || p.sms.any { inFlight(it, now) } || (smsInTime(p, now) && p.sms.any { unanswered(it) })

    /** A quien no tenía línea se le sigue intentando. */
    fun smsRetrying(p: P, now: Long): Boolean = smsWindow(p, now) || p.sms.any { it.attempt > 1 && inFlight(it, now) }

    fun next(p: P, now: Long, online: Boolean): Step {
        if (p.refused) return Step.DONE
        val age = now - p.pressedAt
        if (age > GIVE_UP_MS) return Step.DONE
        val open = smsOpen(p, now)
        val started = p.sms.isNotEmpty()
        val due = open && (!started || p.sms.any { smsDue(it, p.sms.size, now) })
        val idle = if (smsPending(p, now)) Step.WAIT else Step.DONE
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
        val t = tally(p, now)
        val sms = if (t.telling) "Mensaje de texto: ${t.words}. " else ""
        return when {
            p.sentAt > 0L -> "Pánico recibido a las ${hm(p.sentAt)}. $sms" +
                (if (attendedBy.isNotEmpty()) "Lo atiende $attendedBy." else "")
            p.refused -> "El sistema no aceptó el pánico. Llame a su supervisor."
            now - p.pressedAt > GIVE_UP_MS ->
                "${sms}El pánico de las ${hm(p.pressedAt)} no llegó al sistema y se dejó de intentar. Llame a su supervisor."
            p.keyBad && !own -> "${sms}Un pánico de otro guarda, de las ${hm(p.pressedAt)}, no ha llegado al sistema: " +
                "llame a su supervisor. Sale si ese guarda abre la app en este teléfono."
            p.keyBad && p.noSession -> "${sms}El pánico no ha llegado al sistema. Llame a su supervisor, " +
                "o abra la app y entre con su usuario para mandarlo."
            p.keyBad -> "${sms}El pánico no ha llegado al sistema: abra la app para mandarlo, o llame a su supervisor."
            p.smsOnly -> "${sms}El pánico no ha llegado al sistema: deje la app abierta, o llame."
            t.confirmed > 0 -> "${sms}Se sigue intentando por internet."
            t.sent == 0 && t.noLine > 0 -> "Sin señal: no ha salido. Se sigue intentando. Llame si puede."
            else -> "Enviando pánico… $sms"
        }.trim()
    }
}
