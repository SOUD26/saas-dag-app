package com.saasdag.saas_dag_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import com.saasdag.saas_dag_app.PanicLaneRule.P
import com.saasdag.saas_dag_app.PanicLaneRule.Sms
import com.saasdag.saas_dag_app.PanicLaneRule.SmsState
import com.saasdag.saas_dag_app.PanicLaneRule.Step

/** El carril propio del pánico: reintento cada 10 s, SMS a los 12 s (o ya, sin internet), y a los 2 min sin atender. */
class PanicLaneRuleTest {
    private val t0 = 1_800_000_000_000L
    private val s = 1_000L

    @Test
    fun reciénPresionadoSeEnvíaYa() {
        assertEquals(Step.SEND, PanicLaneRule.next(P(t0), t0, online = true))
    }

    @Test
    fun seReintentaCadaDiezSegundosNoCada45() {
        val p = P(t0, triedAt = t0)
        assertEquals(Step.WAIT, PanicLaneRule.next(p, t0 + 9 * s, true))
        assertEquals(Step.SEND, PanicLaneRule.next(p, t0 + 10 * s, true))
    }

    @Test
    fun sinInternetElSmsSaleDeInmediato() {
        assertEquals(Step.SMS_NOT_RECEIVED, PanicLaneRule.next(P(t0), t0 + 1 * s, online = false))
    }

    @Test
    fun conInternetQueNoRespondeElSmsSaleALos12sNoALos28() {
        val p = P(t0, triedAt = t0 + 10 * s)
        assertEquals(Step.WAIT, PanicLaneRule.next(p, t0 + 11 * s, true))
        assertEquals(Step.SMS_NOT_RECEIVED, PanicLaneRule.next(p, t0 + 12 * s, true))
    }

    private fun sms(st: SmsState, at: Long) = Sms(st, at, 1)
    private val ok = sms(SmsState.OK, t0 + 12 * s)

    @Test
    fun alQueNoSalióSeLeRepiteYAlConfirmadoNo() {
        val p = P(t0, triedAt = t0 + 20 * s, sms = listOf(ok, sms(SmsState.NO_LINE, t0 + 12 * s)))
        assertEquals(Step.WAIT, PanicLaneRule.next(p, t0 + 21 * s, true))
        assertEquals(Step.SMS_NOT_RECEIVED, PanicLaneRule.next(p, t0 + 22 * s, true))
        val todos = p.copy(sms = listOf(ok, ok))
        assertEquals(Step.WAIT, PanicLaneRule.next(todos, t0 + 25 * s, true))
        assertEquals(Step.SEND, PanicLaneRule.next(todos, t0 + 30 * s, true))
    }

    @Test
    fun faltarLaConfirmaciónNoEsMotivoParaRepetir() {
        // Los SMS siempre han llegado; lo que fallaba era la cuenta (Isaac, 2026-12-22). Un solo SMS por número.
        val p = P(t0, triedAt = t0, sms = listOf(ok, sms(SmsState.FAIL, t0), sms(SmsState.WAIT, t0), sms(SmsState.REJECTED, t0)))
        for (sec in 1..700) {
            assertFalse("a los $sec s", PanicLaneRule.next(p, t0 + sec * s, false) == Step.SMS_NOT_RECEIVED)
            assertFalse("a los $sec s", PanicLaneRule.next(p.copy(sentAt = t0), t0 + sec * s, false) == Step.SMS_UNATTENDED)
        }
        assertEquals(3, p.smsSent)
        assertEquals(1, p.smsConfirmed)
    }

    @Test
    fun sinLíneaSeInsisteHastaDiezMinutosOHastaQueAtiendan() {
        // Revisión del PR 191 (F3): si nadie lo recibió, nunca se insiste menos que antes (cada 10 s).
        var p = P(t0, triedAt = t0)
        val veces = mutableListOf<Int>()
        for (sec in 0..700) {
            val now = t0 + sec * s
            if (PanicLaneRule.next(p, now, online = false) != Step.SMS_NOT_RECEIVED) continue
            p = p.copy(sms = p.sms.ifEmpty { List(3) { Sms() } }
                .map { PanicLaneRule.smsAnswered(PanicLaneRule.smsHanded(it, now), it.attempt + 1, SmsState.NO_LINE) })
            veces.add(sec)
        }
        assertEquals((0..600 step 10).toList(), veces)
        // Ya recibido por el servidor: antes de mandar los que faltan se pregunta si ya atienden.
        val q = p.copy(sentAt = t0 + 14 * s, sms = listOf(ok, sms(SmsState.NO_LINE, t0 + 12 * s)))
        assertEquals(Step.ASK, PanicLaneRule.next(q.copy(askedAt = t0 + 15 * s), t0 + 42 * s, true))
        assertEquals(Step.SMS_UNATTENDED, PanicLaneRule.next(q.copy(askedAt = t0 + 35 * s), t0 + 42 * s, true))
        assertEquals(Step.DONE, PanicLaneRule.next(q.copy(attended = true), t0 + 200 * s, true))
    }

    @Test
    fun conMuchosNúmerosYSinLíneaNoPasaDeVeinteSmsPorMinuto() {
        // Android frena a la app que manda 30 en un minuto, y entonces no saldría ninguno.
        for (n in listOf(1, 3, 5, 12, 40)) {
            val x = Sms(SmsState.NO_LINE, t0, 1)
            val every = (1..600).first { PanicLaneRule.smsDue(x, n, t0 + it * s) }
            assertTrue("$n números cada $every s", n * 60.0 / every <= 20.0)
        }
    }

    @Test
    fun laRespuestaTardíaDeUnIntentoViejo() {
        val dos = PanicLaneRule.smsHanded(PanicLaneRule.smsHanded(Sms(), t0), t0 + 30 * s)
        // El error del primero (a los 66 s) no dice nada del segundo, que sigue saliendo.
        assertEquals(SmsState.WAIT, PanicLaneRule.smsAnswered(dos, 1, SmsState.FAIL).state)
        assertEquals(SmsState.FAIL, PanicLaneRule.smsAnswered(dos, 2, SmsState.FAIL).state)
        // Un "sí" vale venga de cuál venga, y un error posterior no lo borra.
        val si = PanicLaneRule.smsAnswered(dos, 1, SmsState.OK)
        assertEquals(SmsState.OK, si.state)
        assertEquals(SmsState.OK, PanicLaneRule.smsAnswered(si, 2, SmsState.FAIL).state)
    }

    @Test
    fun aunConSmsEnviadoElPánicoSigueIntentandoLlegarAlServidor() {
        val p = P(t0, triedAt = t0, sms = listOf(ok))
        assertEquals(Step.SEND, PanicLaneRule.next(p, t0 + 10 * s, false))
    }

    @Test
    fun laCuentaSeLeDiceAlCasoAntesDeTerminar() {
        val p = P(t0, sentAt = t0 + 14 * s, attended = true, sms = listOf(ok), smsUnreported = true)
        assertEquals(Step.REPORT, PanicLaneRule.next(p, t0 + 30 * s, true))
        assertEquals(Step.WAIT, PanicLaneRule.next(p.copy(reportTriedAt = t0 + 30 * s), t0 + 35 * s, true))
        assertEquals(Step.DONE, PanicLaneRule.next(p.copy(smsUnreported = false), t0 + 35 * s, true))
        // Nadie ha confirmado y todavía puede resultar "sin línea": no se le dice al caso que salió.
        val saliendo = P(t0, sentAt = t0 + 14 * s, askedAt = t0 + 29 * s, sms = listOf(sms(SmsState.WAIT, t0 + 12 * s)), smsUnreported = true)
        assertEquals(Step.WAIT, PanicLaneRule.next(saliendo, t0 + 30 * s, true))
        assertEquals(Step.REPORT, PanicLaneRule.next(saliendo, t0 + 103 * s, true))
        // Señal que vuelve a las 2 horas: el caso también se entera de los SMS que ya habían salido.
        assertEquals(Step.REPORT, PanicLaneRule.next(p.copy(sentAt = t0 + 7200 * s), t0 + 7201 * s, true))
    }

    @Test
    fun fueUnErrorNoFrenaElPánicoPeroSíElSms() {
        val p = P(t0, cancelled = true, triedAt = t0)
        assertEquals(Step.WAIT, PanicLaneRule.next(p, t0 + 5 * s, false))
        assertEquals(Step.SEND, PanicLaneRule.next(p, t0 + 13 * s, false))
        assertEquals(Step.DONE, PanicLaneRule.next(p.copy(sentAt = t0 + 14 * s), t0 + 15 * s, true))
    }

    @Test
    fun recibidoPeroSinAtenderALosDosMinutosSaleElSms() {
        val p = P(t0, sentAt = t0 + 1 * s)
        assertEquals(Step.ASK, PanicLaneRule.next(p, t0 + 20 * s, true))
        val preguntado = p.copy(askedAt = t0 + 100 * s)
        assertEquals(Step.WAIT, PanicLaneRule.next(preguntado, t0 + 110 * s, true))
        assertEquals(Step.ASK, PanicLaneRule.next(preguntado, t0 + 120 * s, true))
        assertEquals(Step.SMS_UNATTENDED, PanicLaneRule.next(preguntado.copy(askedAt = t0 + 120 * s), t0 + 121 * s, true))
        // sin internet para preguntar: no se queda esperando, manda el SMS
        assertEquals(Step.SMS_UNATTENDED, PanicLaneRule.next(preguntado, t0 + 121 * s, false))
    }

    @Test
    fun atendidoNoMandaSms() {
        val p = P(t0, sentAt = t0 + 1 * s, attended = true)
        assertEquals(Step.DONE, PanicLaneRule.next(p, t0 + 130 * s, true))
    }

    @Test
    fun rechazadoParaSiempreNoSeReintentaNiMandaSms() {
        assertEquals(Step.DONE, PanicLaneRule.next(P(t0, refused = true), t0 + 13 * s, false))
    }

    // ---------- Un error pasajero no es un "no" (revisión del PR 188, falla 1) ----------

    /** Lo que queda guardado después de que el servidor contesta [http] con el código [code]. */
    private fun afterAnswer(p: P, http: Int, code: String): P = when (PanicLaneRule.answer(http, code)) {
        PanicLaneRule.Answer.RECEIVED -> p.copy(sentAt = p.triedAt)
        PanicLaneRule.Answer.REFUSED -> p.copy(refused = true)
        PanicLaneRule.Answer.KEY_BAD -> p.copy(keyBad = true)
        PanicLaneRule.Answer.RETRY -> p
    }

    @Test
    fun unErrorPasajeroNoFrenaElReintentoNiElSms() {
        // sin cuota, función sin publicar, bloqueo del servicio (con y sin código), tardanza, límite, base caída
        for ((http, code) in listOf(402 to "", 404 to "PGRST202", 401 to "", 403 to "", 400 to "", 408 to "", 409 to "40001",
            429 to "", 500 to "57014", 503 to "PGRST002", 504 to "")) {
            val p = afterAnswer(P(t0, triedAt = t0), http, code)
            assertEquals("$http $code reintenta", Step.SEND, PanicLaneRule.next(p, t0 + 10 * s, true))
            assertEquals("$http $code SMS a los 12 s", Step.SMS_NOT_RECEIVED,
                PanicLaneRule.next(p.copy(triedAt = t0 + 10 * s), t0 + 12 * s, true))
        }
    }

    @Test
    fun soloElRechazoDeLaBaseEsDefinitivo() {
        assertEquals(PanicLaneRule.Answer.REFUSED, PanicLaneRule.answer(400, "22023"))
        assertEquals(PanicLaneRule.Answer.KEY_BAD, PanicLaneRule.answer(401, "42501"))
        assertEquals(PanicLaneRule.Answer.RECEIVED, PanicLaneRule.answer(200, ""))
    }

    // ---------- Llave rechazada con la app cerrada (falla 3) ----------

    @Test
    fun llaveRechazadaElSmsSaleIgualYSeReintentaCadaMinuto() {
        val p = P(t0, keyBad = true, triedAt = t0)
        assertEquals(Step.WAIT, PanicLaneRule.next(p, t0 + 10 * s, true))
        assertEquals(Step.SMS_NOT_RECEIVED, PanicLaneRule.next(p, t0 + 12 * s, true))
        val conSms = p.copy(sms = listOf(ok))
        assertEquals(Step.WAIT, PanicLaneRule.next(conSms, t0 + 59 * s, true))
        assertEquals(Step.SEND, PanicLaneRule.next(conSms, t0 + 60 * s, true))
        // el tope de pánicos seguidos se libera a los 10 min: a los 11 todavía se intenta
        assertEquals(Step.SEND, PanicLaneRule.next(conSms.copy(triedAt = t0 + 600 * s), t0 + 660 * s, true))
    }

    @Test
    fun llaveRechazadaDelTodoQuedaParaLaAppNoHuérfano() {
        val p = P(t0, keyBad = true, triedAt = t0 + 900 * s, sms = listOf(ok))
        assertEquals(Step.DONE, PanicLaneRule.next(p, t0 + 961 * s, true))
        assertTrue(PanicLaneRule.needsApp(p, t0 + 961 * s))
        assertFalse(PanicLaneRule.needsApp(p.copy(sentAt = t0 + 970 * s), t0 + 971 * s))
        assertFalse(PanicLaneRule.needsApp(p.copy(refused = true), t0 + 971 * s))
        assertFalse(PanicLaneRule.needsApp(p, t0 + 13 * 3600 * s))
    }

    @Test
    fun elPánicoDeOtroGuardaNoPideAbrirLaAppAQuienNoPuedeMandarlo() {
        val t = PanicLaneRule.notice(P(t0, keyBad = true), t0 + 961 * s, "", own = false) { "14:00" }
        assertFalse(t, t.contains("abra la app"))
        assertTrue(t, t.contains("otro guarda") && t.contains("llame a su supervisor"))
    }

    private fun notice(p: P, now: Long) = PanicLaneRule.notice(p, now, "", own = true) { "14:00" }

    @Test
    fun laNotificaciónNoDiceQueSeEnvíaSiYaNadieLoIntenta() {
        val base = P(t0, triedAt = t0)
        val muertos = listOf(
            base.copy(keyBad = true) to t0 + 961 * s,
            base.copy(keyBad = true, sms = listOf(ok)) to t0 + 961 * s,
            base.copy(refused = true) to t0 + 5 * s,
            base to t0 + 13 * 3600 * s,
            base.copy(sms = listOf(ok)) to t0 + 13 * 3600 * s,
        )
        for ((p, now) in muertos) {
            assertEquals(Step.DONE, PanicLaneRule.next(p, now, true))
            for (sinLínea in listOf(false, true)) {
                val t = notice(if (sinLínea) p.copy(sms = listOf(sms(SmsState.NO_LINE, t0))) else p, now)
                assertFalse("$p: $t", t.contains("Enviando") || t.contains("sigue intentando"))
                assertTrue("$p: $t", t.contains("lame a su supervisor"))
            }
        }
        assertTrue(notice(base.copy(keyBad = true), t0 + 961 * s).contains("abra la app"))
        assertTrue(notice(base, t0 + 13 * 3600 * s).contains("se dejó de intentar"))
        assertEquals("Enviando pánico…", notice(base, t0 + 5 * s))
        assertTrue(notice(base.copy(sms = listOf(ok, sms(SmsState.WAIT, t0), sms(SmsState.FAIL, t0))), t0 + 20 * s)
            .startsWith("Mensaje enviado a 3, confirmado a 1."))
        // Todos sin respuesta y recién entregados: pueden resultar "sin línea", no se dice que salieron.
        assertEquals("Enviando pánico…", notice(base.copy(sms = listOf(sms(SmsState.WAIT, t0))), t0 + 5 * s))
    }

    @Test
    fun sinPermisoDeSmsNoSeQuedaIntentandoElSms() {
        val p = P(t0, smsImpossible = true, triedAt = t0)
        assertEquals(Step.SEND, PanicLaneRule.next(p, t0 + 12 * s, false))
    }

    @Test
    fun despuésDeDiezMinutosInsisteCadaMinutoYYaNoIntentaElSms() {
        val min = 60 * s
        val p = P(t0, triedAt = t0 + 11 * min, sms = listOf(sms(SmsState.NO_LINE, t0 + 9 * min)))
        assertEquals(Step.WAIT, PanicLaneRule.next(p, t0 + 11 * min + 30 * s, false))
        assertEquals(Step.SEND, PanicLaneRule.next(p, t0 + 12 * min, false))
    }

    @Test
    fun pasadasDoceHorasSeSuelta() {
        assertEquals(Step.DONE, PanicLaneRule.next(P(t0), t0 + 13 * 3600 * s, true))
    }
}
