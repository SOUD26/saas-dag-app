package com.saasdag.saas_dag_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** El dato del teléfono para "¿Qué pasó?": cada forma de dejar de reportar da su motivo. */
class PowerRuleTest {
    private val min = 60_000L
    private val t0 = 1_800_000_000_000L

    @Test
    fun apagadoAvisadoConBateriaEsAMano() {
        assertEquals(PowerRule.Report("apagado_a_mano", t0, 37), PowerRule.afterBoot(t0, 37, t0 - 2 * min, 38))
    }

    @Test
    fun apagadoAvisadoConBateriaBajaEsSinBateria() {
        assertEquals(PowerRule.Report("sin_bateria", t0, 2), PowerRule.afterBoot(t0, 2, t0 - min, 3))
        assertEquals("sin_bateria", PowerRule.afterBoot(t0, PowerRule.LOW, t0 - min, 6)?.reason)
        assertEquals("apagado_a_mano", PowerRule.afterBoot(t0, PowerRule.LOW + 1, t0 - min, 7)?.reason)
    }

    @Test
    fun apagadoAvisadoSinSaberLaBateriaEsAMano() {
        assertEquals("apagado_a_mano", PowerRule.afterBoot(t0, -1, t0 - min, -1)?.reason)
    }

    @Test
    fun reinicioSinAvisoEsBruscoDesdeLaUltimaVuelta() {
        assertEquals(PowerRule.Report("apagado_brusco", t0, 60), PowerRule.afterBoot(0L, -1, t0, 60))
    }

    @Test
    fun avisoDeApagadoViejoNoCuenta() {
        // Avisó un apagado hace una hora, pero el reloj siguió dando vueltas después: el corte de ahora fue brusco.
        assertEquals(PowerRule.Report("apagado_brusco", t0, 44), PowerRule.afterBoot(t0 - 60 * min, 80, t0, 44))
    }

    @Test
    fun sinNadaQueContarNoHayReporte() {
        assertNull(PowerRule.afterBoot(0L, -1, 0L, -1))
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
}
