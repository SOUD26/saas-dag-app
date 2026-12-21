package com.saasdag.saas_dag_app

import org.junit.Assert.assertEquals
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

    @Test
    fun llaveVencidaElSmsSaleIgualYElCarrilDejaDeInsistir() {
        val p = P(t0, keyBad = true, triedAt = t0)
        assertEquals(Step.WAIT, PanicLaneRule.next(p, t0 + 10 * s, true))
        assertEquals(Step.SMS_NOT_RECEIVED, PanicLaneRule.next(p, t0 + 12 * s, true))
        assertEquals(Step.DONE, PanicLaneRule.next(p.copy(smsAt = t0 + 13 * s), t0 + 20 * s, true))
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
