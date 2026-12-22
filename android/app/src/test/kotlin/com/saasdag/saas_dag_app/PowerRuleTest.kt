package com.saasdag.saas_dag_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** El dato del teléfono para "¿Qué pasó?": cada forma de dejar de reportar da su motivo. */
class PowerRuleTest {
    private val min = 60_000L
    private val t0 = 1_800_000_000_000L
    private val on = t0 + 20 * min // cuándo volvió a encender

    @Test
    fun apagadoAvisadoConBateriaEsAMano() {
        assertEquals(PowerRule.Report("apagado_a_mano", t0, 37, to = on), PowerRule.afterBoot(t0, 37, t0 - 2 * min, 38, on))
    }

    @Test
    fun apagadoAvisadoConBateriaBajaEsSinBateria() {
        assertEquals(PowerRule.Report("sin_bateria", t0, 2, to = on), PowerRule.afterBoot(t0, 2, t0 - min, 3, on))
        assertEquals("sin_bateria", PowerRule.afterBoot(t0, PowerRule.LOW, t0 - min, 6, on)?.reason)
        assertEquals("apagado_a_mano", PowerRule.afterBoot(t0, PowerRule.LOW + 1, t0 - min, 7, on)?.reason)
    }

    @Test
    fun apagadoAvisadoSinSaberLaBateriaEsAMano() {
        assertEquals("apagado_a_mano", PowerRule.afterBoot(t0, -1, t0 - min, -1, on)?.reason)
    }

    @Test
    fun reinicioSinAvisoEsBruscoDesdeLaUltimaVuelta() {
        assertEquals(PowerRule.Report("apagado_brusco", t0, 60, to = on), PowerRule.afterBoot(0L, -1, t0, 60, on))
    }

    @Test
    fun avisoDeApagadoViejoNoCuenta() {
        // Avisó un apagado hace una hora, pero el reloj siguió dando vueltas después: el corte de ahora fue brusco.
        assertEquals(PowerRule.Report("apagado_brusco", t0, 44, to = on), PowerRule.afterBoot(t0 - 60 * min, 80, t0, 44, on))
    }

    @Test
    fun sinNadaQueContarNoHayReporte() {
        assertNull(PowerRule.afterBoot(0L, -1, 0L, -1, on))
    }

    @Test
    fun unEnvioFallidoNoEsUnCorte() {
        assertNull(PowerRule.offline(t0, 1, false, 50, t0 + min, 4 * min))
        assertNull(PowerRule.offline(0L, 0, false, 50, t0, 4 * min))
    }

    @Test
    fun encendidoSinPoderEnviarEsSinInternet() {
        assertEquals(PowerRule.Report("sin_internet", t0, 50, 6), PowerRule.offline(t0, 6, false, 50, t0 + 9 * min, 4 * min))
    }

    @Test
    fun conModoAvionLoDice() {
        assertEquals("modo_avion", PowerRule.offline(t0, 6, true, 50, t0 + 9 * min, 4 * min)?.reason)
    }

    @Test
    fun appCerrada() {
        assertEquals(PowerRule.Report("app_cerrada", t0, 71), PowerRule.appClosed(t0, 71))
    }

    @Test
    fun modoAvionYLuegoReinicioSigueSiendoModoAvion() {
        // Modo avión 50 min y un reinicio al final: el motivo es el modo avión, no "apagado a mano".
        val r = PowerRule.beforeBoot(t0, 12, true, 60, t0 + 50 * min, t0 + 49 * min, 4 * min)
        assertEquals(PowerRule.Report("modo_avion", t0, 60, 12, t0 + 50 * min), r)
        // Aunque se apague al minuto de ponerlo.
        assertEquals("modo_avion", PowerRule.beforeBoot(t0, 1, true, 60, t0 + min, t0, 4 * min)?.reason)
    }

    @Test
    fun sinInternetYLuegoReinicioDiceSinInternet() {
        assertEquals("sin_internet", PowerRule.beforeBoot(t0, 5, false, 60, t0 + 15 * min, t0 + 14 * min, 4 * min)?.reason)
    }

    @Test
    fun unEnvioFallidoAntesDeApagarNoTapaElApagado() {
        assertNull(PowerRule.beforeBoot(t0, 1, false, 60, t0 + min, t0, 4 * min))
        assertNull(PowerRule.beforeBoot(0L, 0, false, -1, t0, t0, 4 * min))
    }
}
