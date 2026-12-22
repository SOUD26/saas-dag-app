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
        assertNull(PowerRule.offline(t0, 1, null, 50, t0 + min, 4 * min))
        assertNull(PowerRule.offline(0L, 0, null, 50, t0, 4 * min))
    }

    @Test
    fun encendidoSinPoderEnviarEsSinInternet() {
        assertEquals(PowerRule.Report("sin_internet", t0, 50, 6), PowerRule.offline(t0, 6, null, 50, t0 + 9 * min, 4 * min))
    }

    private fun avion(from: Long, ms: Long, to: Long = 0L) = PowerRule.Cut("modo_avion", from, ms, to)

    @Test
    fun conModoAvionLoDiceConSuHora() {
        // Lo puso a t0 y lo quitó 18 min después: "Activó modo avión 9:52, volvió 10:10".
        assertEquals(PowerRule.Report("modo_avion", t0, 50, 6, t0 + 18 * min),
            PowerRule.offline(t0, 6, avion(t0, 18 * min, t0 + 18 * min), 50, t0 + 18 * min, 4 * min))
    }

    @Test
    fun datosYWifiApagadosLoDice() {
        assertEquals("datos_apagados", PowerRule.offline(t0, 6, PowerRule.Cut("datos_apagados", t0, 9 * min), 50, t0 + 9 * min, 4 * min)?.reason)
    }

    @Test
    fun quitarYPonerElModoAvionParaRecuperarSenalNoAcusa() {
        assertEquals("sin_internet", PowerRule.offline(t0, 9, avion(t0 + 10 * min, 20_000L, t0 + 10 * min + 20_000L), 50, t0 + 30 * min, 4 * min)?.reason)
    }

    @Test
    fun masDeSeisMinutosAManoCuentaAunqueSeaMenosDeLaMitad() {
        // 9 min de modo avión dentro de un corte de 20: antes solo se decía "sin internet" y podía cerrarse sola.
        assertEquals(PowerRule.Report("modo_avion", t0 + 5 * min, 50, 6, t0 + 14 * min),
            PowerRule.offline(t0, 6, avion(t0 + 5 * min, 9 * min, t0 + 14 * min), 50, t0 + 20 * min, 4 * min))
    }

    @Test
    fun conLosDatosApagadosLoDiceSinTaparElCorteAMano() {
        assertEquals("sin_datos", PowerRule.offline(t0, 6, null, 50, t0 + 9 * min, 4 * min, dataOff = true)?.reason)
        assertEquals("modo_avion", PowerRule.offline(t0, 6, avion(t0, 9 * min), 50, t0 + 9 * min, 4 * min, dataOff = true)?.reason)
        assertEquals("sin_datos", PowerRule.beforeBoot(t0, 5, null, 60, t0 + 15 * min, t0 + 14 * min, 4 * min, dataOff = true)?.reason)
    }

    @Test
    fun queInterruptorCorta() {
        assertEquals("modo_avion", PowerRule.switchedOff(airplane = true, mobileData = true, wifi = false))
        assertEquals("datos_apagados", PowerRule.switchedOff(airplane = false, mobileData = false, wifi = false))
        // Datos apagados y el Wi-Fi encendido sin red: se dice, pero no es un corte a mano (hay quien trabaja con el Wi-Fi del sitio).
        assertEquals("sin_datos", PowerRule.switchedOff(airplane = false, mobileData = false, wifi = true))
        assertEquals(listOf(true, true, false, false), listOf("modo_avion", "datos_apagados", "sin_datos", null).map { PowerRule.byHand(it) })
        assertNull(PowerRule.switchedOff(airplane = false, mobileData = true, wifi = false))
    }

    @Test
    fun appCerrada() {
        assertEquals(PowerRule.Report("app_cerrada", t0, 71), PowerRule.appClosed(t0, 71))
    }

    @Test
    fun modoAvionYLuegoReinicioSigueSiendoModoAvion() {
        // Modo avión 50 min y un reinicio al final: el motivo es el modo avión, no "apagado a mano".
        val r = PowerRule.beforeBoot(t0, 12, avion(t0, 50 * min), 60, t0 + 50 * min, t0 + 49 * min, 4 * min)
        assertEquals(PowerRule.Report("modo_avion", t0, 60, 12, t0 + 50 * min), r)
        // Aunque se apague al minuto de ponerlo.
        assertEquals("modo_avion", PowerRule.beforeBoot(t0, 1, avion(t0, min), 60, t0 + min, t0, 4 * min)?.reason)
    }

    @Test
    fun sinInternetYLuegoReinicioDiceSinInternet() {
        assertEquals("sin_internet", PowerRule.beforeBoot(t0, 5, null, 60, t0 + 15 * min, t0 + 14 * min, 4 * min)?.reason)
    }

    @Test
    fun unEnvioFallidoAntesDeApagarNoTapaElApagado() {
        assertNull(PowerRule.beforeBoot(t0, 1, null, 60, t0 + min, t0, 4 * min))
        assertNull(PowerRule.beforeBoot(0L, 0, null, -1, t0, t0, 4 * min))
    }
}
