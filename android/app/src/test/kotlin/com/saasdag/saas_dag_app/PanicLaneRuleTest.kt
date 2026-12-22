package com.saasdag.saas_dag_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import com.saasdag.saas_dag_app.PanicLaneRule.P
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

    @Test
    fun elSmsQueFallóSeReintentaYElQueSalióNoSeRepite() {
        val falló = P(t0, triedAt = t0 + 20 * s, smsTriedAt = t0 + 12 * s)
        assertEquals(Step.WAIT, PanicLaneRule.next(falló, t0 + 21 * s, true))
        assertEquals(Step.SMS_NOT_RECEIVED, PanicLaneRule.next(falló, t0 + 22 * s, true))
        val salió = falló.copy(smsAt = t0 + 22 * s)
        assertEquals(Step.WAIT, PanicLaneRule.next(salió, t0 + 25 * s, true))
        assertEquals(Step.SEND, PanicLaneRule.next(salió, t0 + 30 * s, true))
    }

    @Test
    fun aunConSmsEnviadoElPánicoSigueIntentandoLlegarAlServidor() {
        val p = P(t0, triedAt = t0, smsAt = t0 + 2 * s)
        assertEquals(Step.SEND, PanicLaneRule.next(p, t0 + 10 * s, false))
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
        val conSms = p.copy(smsAt = t0 + 13 * s)
        assertEquals(Step.WAIT, PanicLaneRule.next(conSms, t0 + 59 * s, true))
        assertEquals(Step.SEND, PanicLaneRule.next(conSms, t0 + 60 * s, true))
        // el tope de pánicos seguidos se libera a los 10 min: a los 11 todavía se intenta
        assertEquals(Step.SEND, PanicLaneRule.next(conSms.copy(triedAt = t0 + 600 * s), t0 + 660 * s, true))
    }

    @Test
    fun llaveRechazadaDelTodoQuedaParaLaAppNoHuérfano() {
        val p = P(t0, keyBad = true, triedAt = t0 + 900 * s, smsAt = t0 + 13 * s)
        assertEquals(Step.DONE, PanicLaneRule.next(p, t0 + 961 * s, true))
        assertTrue(PanicLaneRule.needsApp(p, t0 + 961 * s))
        assertFalse(PanicLaneRule.needsApp(p.copy(sentAt = t0 + 970 * s), t0 + 971 * s))
        assertFalse(PanicLaneRule.needsApp(p.copy(refused = true), t0 + 971 * s))
        assertFalse(PanicLaneRule.needsApp(p, t0 + 13 * 3600 * s))
    }

    @Test
    fun elPánicoDeOtroGuardaNoPideAbrirLaAppAQuienNoPuedeMandarlo() {
        val t = PanicLaneRule.notice(P(t0, keyBad = true), t0 + 961 * s, false, "", own = false) { "14:00" }
        assertFalse(t, t.contains("abra la app"))
        assertTrue(t, t.contains("otro guarda") && t.contains("llame a su supervisor"))
    }

    private fun notice(p: P, now: Long, noLine: Boolean = false) = PanicLaneRule.notice(p, now, noLine, "", own = true) { "14:00" }

    @Test
    fun laNotificaciónNoDiceQueSeEnvíaSiYaNadieLoIntenta() {
        val base = P(t0, triedAt = t0)
        val muertos = listOf(
            base.copy(keyBad = true) to t0 + 961 * s,
            base.copy(keyBad = true, smsAt = t0 + 13 * s) to t0 + 961 * s,
            base.copy(refused = true) to t0 + 5 * s,
            base to t0 + 13 * 3600 * s,
            base.copy(smsAt = t0 + 13 * s) to t0 + 13 * 3600 * s,
        )
        for ((p, now) in muertos) {
            assertEquals(Step.DONE, PanicLaneRule.next(p.copy(smsAt = maxOf(p.smsAt, 1L)), now, true))
            for (noLine in listOf(false, true)) {
                val t = notice(p, now, noLine)
                assertFalse("$p: $t", t.contains("Enviando") || t.contains("sigue intentando"))
                assertTrue("$p: $t", t.contains("lame a su supervisor"))
            }
        }
        assertTrue(notice(base.copy(keyBad = true), t0 + 961 * s).contains("abra la app"))
        assertTrue(notice(base, t0 + 13 * 3600 * s).contains("se dejó de intentar"))
        assertEquals("Enviando pánico…", notice(base, t0 + 5 * s))
    }

    @Test
    fun sinPermisoDeSmsNoSeQuedaIntentandoElSms() {
        val p = P(t0, smsImpossible = true, triedAt = t0)
        assertEquals(Step.SEND, PanicLaneRule.next(p, t0 + 12 * s, false))
    }

    @Test
    fun despuésDeDiezMinutosInsisteCadaMinutoYYaNoIntentaElSms() {
        val min = 60 * s
        val p = P(t0, triedAt = t0 + 11 * min, smsTriedAt = t0 + 9 * min)
        assertEquals(Step.WAIT, PanicLaneRule.next(p, t0 + 11 * min + 30 * s, false))
        assertEquals(Step.SEND, PanicLaneRule.next(p, t0 + 12 * min, false))
    }

    @Test
    fun pasadasDoceHorasSeSuelta() {
        assertEquals(Step.DONE, PanicLaneRule.next(P(t0), t0 + 13 * 3600 * s, true))
    }
}
