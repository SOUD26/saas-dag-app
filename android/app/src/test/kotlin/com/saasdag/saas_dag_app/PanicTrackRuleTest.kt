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

    @Test
    fun noDiceRecibidoHastaQueElServidorContestaPorEsePánico() {
        // Sin señal o con la llave todavía rechazada (el SOS no ha llegado), el teléfono dice "Enviando".
        assertFalse(PanicTrackRule.received(false, Answer.OFFLINE))
        assertFalse(PanicTrackRule.received(false, Answer.REFUSED))
        assertTrue(PanicTrackRule.title(false, true).startsWith("Enviando SOS"))
        assertFalse(PanicTrackRule.title(false, true).contains("enviado", ignoreCase = true))
        assertFalse(PanicTrackRule.title(false, true).contains("recibido", ignoreCase = true))
        // Una respuesta buena prueba que el servidor lo tiene; perder la señal después no lo desdice.
        assertTrue(PanicTrackRule.received(false, Answer.OPEN))
        assertTrue(PanicTrackRule.received(false, Answer.CLOSED))
        assertTrue(PanicTrackRule.received(true, Answer.OFFLINE))
        assertTrue(PanicTrackRule.title(true, false).startsWith("SOS recibido"))
    }

    @Test
    fun conLaAppCerradaYSinConfirmarNoDiceEnviandoYAvisaConSonido() {
        // La cola que manda el SOS vive en la app: si la app murió, "Enviando" sería mentira.
        val title = PanicTrackRule.title(false, false)
        assertFalse(title.contains("Enviando"))
        assertTrue(title.contains("NO ha salido"))
        assertTrue(PanicTrackRule.mustWarn(false, false, 0L, t0))
        // No se repite en cada vuelta de 20 s, pero sí a los 5 min si sigue igual.
        assertFalse(PanicTrackRule.mustWarn(false, false, t0, t0 + 1 * min))
        assertTrue(PanicTrackRule.mustWarn(false, false, t0, t0 + 5 * min))
        // Con la app viva o ya recibido no hay nada que avisar.
        assertFalse(PanicTrackRule.mustWarn(false, true, 0L, t0))
        assertFalse(PanicTrackRule.mustWarn(true, false, 0L, t0))
    }
}
