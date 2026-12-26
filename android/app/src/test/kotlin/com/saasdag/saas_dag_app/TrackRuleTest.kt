package com.saasdag.saas_dag_app

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** El teléfono obedece la orden de la base, sin ningún número propio. Los de aquí son de la prueba, distintos a propósito. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class TrackRuleTest {
    private val s = 1000L
    private val min = 60 * s
    private val now = 50_000 * s

    private fun order(json: String, up: Long = now, before: TrackRule.Order? = null) = TrackRule.order(JSONObject(json), up, 3, before)

    private fun seguir(battery: Int = 20, still: Int = 120, queue: Int = 5, batch: Int = 3) = order(
        """{"modo":"seguir","motivo":"ronda","por_s":600,"leer_s":20,"mandar_s":60,"quieto_s":$still,"sin_sensor_s":60,
            "reintento_s":900,"bateria_min":$battery,"cola_max":$queue,"envio_max":$batch,"vive_s":86400}""")

    /** Una lectura a [m] metros al norte del punto de partida. */
    private fun at(m: Double, acc: Double, up: Long) = TrackRule.Fix(14.6 + m / 111_195.0, -90.5, acc, up)

    private fun walk(vararg f: TrackRule.Fix?): TrackRule.Fix? {
        var a: TrackRule.Fix? = null
        for (x in f) a = TrackRule.anchor(a, x)
        return a
    }

    // C507
    @Test
    fun c507QuietoApagaElGpsYAlMoverseLoEnciende() {
        val o = seguir()
        val a = walk(at(0.0, 5.0, now), at(2.0, 5.0, now + 60 * s))
        assertFalse(TrackRule.still(a, now + 119 * s, o))
        assertEquals(20 * s, TrackRule.nextRead(o, true, false, sensor = true))
        assertTrue(TrackRule.still(a, now + 120 * s, o))
        assertNull("quieto y con sensor: GPS apagado", TrackRule.nextRead(o, true, true, sensor = true))
        assertEquals("sin sensor, una por minuto", 60 * s, TrackRule.nextRead(o, true, true, sensor = false))
        // Se mueve: la cuenta de "quieto" empieza de nuevo.
        val b = TrackRule.anchor(a, at(30.0, 5.0, now + 180 * s))
        assertFalse(TrackRule.still(b, now + 200 * s, o))
    }

    @Test
    fun c507SinOrdenDeSeguirNoSeLeeNada() {
        assertNull(TrackRule.nextRead(seguir(), follows = false, still = false, sensor = true))
        assertNull(TrackRule.nextRead(seguir(), follows = false, still = false, sensor = false))
    }

    // C508
    @Test
    fun c508ElGpsQueBailaParadoCuentaComoQuieto() {
        val o = seguir()
        val baila = walk(at(0.0, 20.0, now), at(35.0, 20.0, now + 40 * s), at(-30.0, 20.0, now + 80 * s), at(18.0, 20.0, now + 120 * s))
        assertTrue(TrackRule.still(baila, now + 120 * s, o))
        // Con margen de 5 m, los mismos 35 m sí son caminar.
        assertFalse(TrackRule.still(walk(at(0.0, 5.0, now), at(35.0, 5.0, now + 119 * s)), now + 120 * s, o))
    }

    @Test
    fun c508UnaLecturaSinUbicacionNoDiceQueEstaQuieto() {
        assertFalse(TrackRule.still(walk(at(0.0, 5.0, now), null), now + 200 * s, seguir()))
    }

    // C509
    @Test
    fun c509LaBateriaMinimaEsLaQueMandaLaBase() {
        fun sigue(o: TrackRule.Order, battery: Int, plugged: Boolean?) = TrackRule.follows(o, now, 3, battery, plugged)
        assertTrue(sigue(seguir(20), 21, false))
        assertFalse(sigue(seguir(20), 20, false))
        assertFalse(sigue(seguir(20), 5, null))
        assertTrue("cargando", sigue(seguir(20), 5, true))
        assertFalse("la base manda otro mínimo", sigue(seguir(35), 30, false))
        assertTrue(sigue(seguir(10), 11, false))
        assertTrue("el teléfono no dice la batería", sigue(seguir(20), -1, false))
        // Sin seguir, la posición del latido se guarda igual.
        assertTrue(TrackRule.keeps(seguir(20)))
    }

    // C510
    @Test
    fun c510SinInternetSigueHastaLaHoraDeLaOrden() {
        val o = seguir()
        assertTrue(TrackRule.follows(o, now + 599 * s, 3, 80, false))
        assertFalse(TrackRule.follows(o, now + 600 * s, 3, 80, false))
        assertFalse("se reinició: el contador es otro", TrackRule.follows(o, now + 10 * s, 4, 80, false))
        assertFalse("se reinició y el teléfono no cuenta los encendidos", TrackRule.follows(o, 5 * s, 3, 80, false))
        assertFalse(TrackRule.follows(null, now, 3, 80, true))
        assertTrue("vencida, sigue guardando la del latido", TrackRule.keeps(o))
    }

    @Test
    fun c510QueSeGuardaConCadaOrden() {
        val limites = """"leer_s":20,"cola_max":5,"envio_max":3,"reintento_s":900"""
        assertFalse("sin ninguna orden no se guarda: no se sabe si aceptó", TrackRule.keeps(null))
        assertTrue(TrackRule.keeps(order("""{"modo":"latido",$limites}""")))
        assertTrue("recibió sin señal y la base no lo sabe", TrackRule.keeps(order("""{"modo":"no","motivo":"sin_turno",$limites}""")))
        assertFalse("cubre sin ser guarda", TrackRule.keeps(order("""{"modo":"no","motivo":"rol",$limites}""")))
        assertFalse(TrackRule.keeps(order("""{"modo":"apagado",$limites}""")))
        assertFalse(TrackRule.keeps(order("""{"modo":"aviso"}""", before = seguir())))
    }

    @Test
    fun lasOrdenesSinNumerosConservanLosDeAntes() {
        val o = order("""{"modo":"aviso"}""", before = seguir())
        assertEquals(20 * s, o.readMs)
        assertEquals(5, o.queueMax)
        assertEquals("pero nunca hasta cuándo seguir", now, o.untilUp)
    }

    @Test
    fun dondeNoHayNadaQueSeguirPreguntaMenos() {
        val apagado = order("""{"modo":"apagado","reintento_s":900}""")
        assertFalse(TrackRule.asks(apagado, now + 3 * min, 3))
        assertTrue(TrackRule.asks(apagado, now + 15 * min, 3))
        assertTrue("se reinició", TrackRule.asks(apagado, now + 1, 4))
        assertTrue(TrackRule.asks(seguir(), now + 1, 3))
        assertTrue(TrackRule.asks(order("""{"modo":"no","motivo":"sin_turno","reintento_s":900}"""), now + 3 * min, 3))
        assertTrue(TrackRule.asks(null, now, 3))
    }

    @Test
    fun unaUbicacionGuardadaPorAndroidNoEsDeAhora() {
        assertTrue(TrackRule.fresh(now - 20 * s, now, seguir()))
        assertFalse(TrackRule.fresh(now - 21 * s, now, seguir()))
    }

    // C511 (qué se borra; que salgan las viejas de verdad, en TrackLaneServiceTest)
    @Test
    fun c511ColaLlena() {
        assertEquals(0, TrackRule.overflow(5, seguir(queue = 5)))
        assertEquals(2, TrackRule.overflow(7, seguir(queue = 5)))
    }

    // C547
    @Test
    fun c547LasQueEsperanNoFrenanALasNuevas() {
        val o = seguir(batch = 3)
        fun w(n: Long, tried: Long? = null) = TrackRule.Waiting(n, tried)
        assertEquals("primero las nuevas", listOf(4L, 5L, 1L), TrackRule.batch(listOf(w(1, now - 20 * min), w(2, now - 20 * min), w(4), w(5)), now, o))
        assertEquals("a los 14 min todavía no", emptyList<Long>(), TrackRule.batch(listOf(w(1, now - 14 * min)), now, o))
        assertEquals(listOf(1L), TrackRule.batch(listOf(w(1, now - 15 * min)), now, o))
        assertEquals("después de reiniciar, sí", listOf(1L), TrackRule.batch(listOf(w(1, now + 5 * min)), now, o))
        assertEquals(listOf(6L, 7L, 8L), TrackRule.batch(listOf(w(1, now - 20 * min), w(6), w(7), w(8), w(9)), now, o))
    }

    @Test
    fun comoEstabaElInternet() {
        assertEquals("con", TrackRule.net(online = true, byHand = false, lastFailed = false))
        assertEquals("no_llega", TrackRule.net(online = true, byHand = false, lastFailed = true))
        assertEquals("apagado", TrackRule.net(online = false, byHand = true, lastFailed = true))
        assertEquals("sin", TrackRule.net(online = false, byHand = false, lastFailed = true))
    }
}
