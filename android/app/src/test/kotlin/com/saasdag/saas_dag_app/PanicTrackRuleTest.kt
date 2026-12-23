package com.saasdag.saas_dag_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import com.saasdag.saas_dag_app.PanicTrackRule.Answer

/** SOS en ruta: la posición se sigue mandando hasta que la ayuda llega o el caso se cierra, y ni un minuto más. */
class PanicTrackRuleTest {
    private val t0 = 1_800_000_000_000L
    private val min = 60_000L

    @Test
    fun elServidorDiceAbiertoYSeSigue() {
        assertEquals(Answer.OPEN, PanicTrackRule.answer(200, "{\"open\": true, \"stored\": true}"))
        assertTrue(PanicTrackRule.goOn(t0, t0 + 5 * min, 0L, Answer.OPEN))
    }

    @Test
    fun llegóLaAyudaOSeCerróElCasoYSeDejaDeMandar() {
        val a = PanicTrackRule.answer(200, "{\"open\":false,\"stored\":false}")
        assertEquals(Answer.CLOSED, a)
        assertFalse(PanicTrackRule.goOn(t0, t0 + 1 * min, 0L, a))
    }

    @Test
    fun sinSeñalNoEsUnNoYSeSigueIntentando() {
        assertEquals(Answer.OFFLINE, PanicTrackRule.answer(0, null))
        assertEquals(Answer.OFFLINE, PanicTrackRule.answer(503, ""))
        assertEquals(Answer.OFFLINE, PanicTrackRule.answer(429, ""))
        assertTrue(PanicTrackRule.goOn(t0, t0 + 3 * 60 * min, 0L, Answer.OFFLINE))
    }

    @Test
    fun llaveRechazadaSeInsiste30MinPorqueElPánicoPuedeNoHaberLlegado() {
        val a = PanicTrackRule.answer(401, "{\"code\":\"42501\"}")
        assertEquals(Answer.REFUSED, a)
        val since = PanicTrackRule.refusedSince(0L, t0 + 1 * min, a)
        assertEquals(t0 + 1 * min, since)
        assertTrue(PanicTrackRule.goOn(t0, t0 + 30 * min, since, a))
        assertFalse(PanicTrackRule.goOn(t0, t0 + 31 * min, since, a))
    }

    @Test
    fun unaRespuestaBuenaBorraElRechazoYSinSeñalLoConserva() {
        assertEquals(0L, PanicTrackRule.refusedSince(t0, t0 + 2 * min, Answer.OPEN))
        assertEquals(t0, PanicTrackRule.refusedSince(t0, t0 + 2 * min, Answer.OFFLINE))
        assertEquals(t0, PanicTrackRule.refusedSince(t0, t0 + 2 * min, Answer.REFUSED))
    }

    @Test
    fun aLas12HorasSeApagaAunqueSigaAbierto() {
        assertTrue(PanicTrackRule.goOn(t0, t0 + PanicTrackRule.GIVE_UP_MS - 1, 0L, Answer.OPEN))
        assertFalse(PanicTrackRule.goOn(t0, t0 + PanicTrackRule.GIVE_UP_MS, 0L, Answer.OPEN))
    }
}
