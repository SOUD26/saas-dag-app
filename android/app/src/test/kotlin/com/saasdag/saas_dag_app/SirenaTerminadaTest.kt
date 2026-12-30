package com.saasdag.saas_dag_app

import android.app.Application
import android.app.Notification
import android.app.NotificationManager
import android.content.Intent
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Looper
import android.os.Vibrator
import com.saasdag.saas_dag_app.AlertSoundRule.Tone
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ServiceController
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowMediaPlayer
import java.time.Duration

/**
 * Después de un pánico callado, cada alerta vuelve a sonar; mientras la sirena suena, nada le pasa por encima. Casos C1 a
 * C13 de docs/disenos/la-roja-suena-despues-de-un-panico.md. El resumen que arma Android 15 y 16 se imita aquí con lo que
 * se leyó en el teléfono; que Android lo arme de verdad y que la roja se oiga se ve en el Redmi.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE, shadows = [ListaAtrasada::class, SonidoDeLaSirena::class])
class SirenaTerminadaTest {
    private val app: Application get() = RuntimeEnvironment.getApplication()
    private val nm get() = app.getSystemService(NotificationManager::class.java)
    private val am get() = app.getSystemService(AudioManager::class.java)
    private val vib get() = shadowOf(app.getSystemService(Vibrator::class.java))
    private var cuidador: ServiceController<AlertSoundService>? = null
    private val sirenas = mutableListOf<ServiceController<PanicAlarmService>>()
    private val roja = AlertSoundRule.channel(Tone.RED)
    private val callada = AlertSoundRule.QUIET_CHANNEL
    private val respaldo = "panic_alarm_fallback_v2"
    private val etiqueta = "0|com.saasdag.saas_dag_app|g:Aggregate_AlertingSection"
    private val sos = 7302
    private val reproductores = mutableListOf<MediaPlayer>()

    @Before
    fun telefono() {
        PanicTrackStore.clear(app)
        ShadowMediaPlayer.setCreateListener { mp, _ -> reproductores += mp }
        am.ringerMode = AudioManager.RINGER_MODE_NORMAL
        am.mode = AudioManager.MODE_NORMAL
        am.setStreamVolume(AudioManager.STREAM_NOTIFICATION, 5, 0)
        shadowOf(am).setStreamMaxVolume(10)
        am.setStreamVolume(AudioManager.STREAM_ALARM, 5, 0) // en cero no hay sirena que se oiga
        nm.setInterruptionFilter(NotificationManager.INTERRUPTION_FILTER_ALL)
    }

    @After
    fun fin() {
        SonidoDeLaSirena.falta = false
        ListaAtrasada.alDia()
        PanicAlarm.stopAll(app)
        sirenas.forEach { it.destroy() }
        cuidador?.destroy()
        PanicTrackStore.clear(app)
        nm.cancelAll()
        ListaAtrasada.olvidar(app)
    }

    private fun suenaPanico(event: String? = "p") = enciendeLaSirena(app, event).also { sirenas += it }

    /** Callan el pánico y Android termina de apagar el servicio, que se lleva su aviso. */
    private fun callan(sirena: ServiceController<PanicAlarmService>) {
        PanicAlarm.stopAll(app)
        seApaga(sirena)
    }

    private fun seApaga(sirena: ServiceController<PanicAlarmService>) {
        sirena.destroy()
        sirenas -= sirena
    }

    /** El resumen que arma Android 15 y 16: el canal del aviso que lo provocó, etiqueta propia y ningún dato de la app. */
    private fun quedaElResumen(canal: String = PanicAlarm.CHANNEL) {
        PanicAlarm.ensureChannels(app)
        val n = Notification.Builder(app, canal).setSmallIcon(1).setGroup(etiqueta).setGroupSummary(true).build()
        n.extras.clear()
        nm.notify(etiqueta, 0, n)
    }

    private fun alerta(id: String, sev: String?) {
        GuardNotice.show(app, buildMap {
            put("kind", "alert"); put("key", "alert:$id"); put("alert_id", id); put("title", "Alerta $id"); put("body", "Casa")
            if (sev != null) put("sev", sev)
        })
        while (true) {
            val i = shadowOf(app).nextStartedService ?: break
            if (i.component?.className != AlertSoundService::class.java.name) continue
            cuidador?.destroy()
            cuidador = Robolectric.buildService(AlertSoundService::class.java, i).create().startCommand(0, 1)
            pasan(0)
        }
    }

    private fun canal(id: String) = nm.activeNotifications.firstOrNull { it.id == "alert:$id".hashCode() }?.notification?.channelId
    private fun seOye() = reproductores.any { shadowOf(it).state == ShadowMediaPlayer.State.STARTED }
    private fun suena() = AlertSound.playing(app) == Tone.SIREN
    private fun panicos() = nm.activeNotifications.filter { it.notification.extras.getString(Notification.EXTRA_TITLE) == "PÁNICO" }.map { it.id }
    private fun pasan(s: Long) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(s))
    private fun conResumenYSinEl(prueba: (String, Boolean) -> Unit) = listOf(false, true).forEach {
        prueba(if (it) "con resumen" else "sin resumen", it)
        PanicAlarm.stopAll(app)
        sirenas.toList().forEach { s -> seApaga(s) }
        nm.cancelAll()
        nm.cancel(etiqueta, 0)
        pasan(70)
    }

    // C1
    @Test
    fun c1CalladoElPanicoLaRojaSuenaAunqueQuedeElResumen() {
        val s = suenaPanico()
        quedaElResumen()
        callan(s)
        assertEquals("el resumen sigue en la barra", listOf(0), nm.activeNotifications.map { it.id })
        alerta("a", "red")
        assertEquals(roja, canal("a"))
    }

    // C2
    @Test
    fun c2LoMismoConLaNaranjaElCortoYElSosQueNoSalio() {
        val s = suenaPanico()
        quedaElResumen()
        callan(s)
        alerta("n", "orange")
        assertEquals(AlertSoundRule.channel(Tone.ORANGE), canal("n"))
        pasan(30)
        alerta("c", null)
        assertEquals(AlertSoundRule.channel(Tone.SHORT), canal("c"))
        pasan(30)
        AlertSound.post(app, sos, Tone.SOS, null) { it.setSmallIcon(1).setContentTitle("NO ha salido") }
        assertEquals(AlertSoundRule.channel(Tone.SOS), nm.activeNotifications.first { it.id == sos }.notification.channelId)
    }

    // C3
    @Test
    fun c3MientrasSuenaNadaLePasaPorEncima() = conResumenYSinEl { caso, resumen ->
        suenaPanico()
        if (resumen) quedaElResumen()
        for (sev in listOf("red", "orange", null)) {
            alerta("x$sev", sev)
            assertEquals("$caso, $sev", callada, canal("x$sev"))
        }
        assertTrue("$caso: la sirena sigue sonando y vibrando", seOye() && vib.isVibrating)
    }

    // C4
    @Test
    fun c4LaRojaQueEsperabaLaLlamadaSuenaAlColgar() {
        val s = suenaPanico()
        quedaElResumen()
        callan(s)
        am.mode = AudioManager.MODE_IN_CALL
        alerta("a", "red")
        assertEquals(callada, canal("a"))
        am.mode = AudioManager.MODE_NORMAL
        pasan(1)
        assertEquals(roja, canal("a"))
    }

    // C5
    @Test
    fun c5ElResumenDeLaSirenaDeRespaldoTampocoCuenta() {
        quedaElResumen(respaldo)
        alerta("a", "red")
        assertEquals(roja, canal("a"))
    }

    // C6
    @Test
    fun c6DeslizanPanicoYLaSirenaSigueMandando() = conResumenYSinEl { caso, resumen ->
        suenaPanico()
        if (resumen) quedaElResumen()
        nm.cancel(PanicAlarm.idFor("p"))
        assertEquals("$caso: ya no está en la barra", emptyList<Int>(), panicos())
        alerta("a", "red")
        assertEquals(caso, callada, canal("a"))
        AlertSound.cancel(app, "alert:a".hashCode())
        assertTrue("$caso: no le quitan la vibración a la sirena", vib.isVibrating)
    }

    // C7
    @Test
    fun c7DeslizanPanicoYDespuesLaCallan() = conResumenYSinEl { caso, resumen ->
        val s = suenaPanico()
        if (resumen) quedaElResumen()
        nm.cancel(PanicAlarm.idFor("p"))
        callan(s)
        assertFalse("$caso: se calló", vib.isVibrating)
        alerta("a", "red")
        assertEquals(caso, roja, canal("a"))
    }

    // C8
    @Test
    fun c8LaSirenaDeRespaldoCuentaMientrasSuAvisoSigaAhi() {
        val quitarla = listOf<() -> Unit>({ PanicAlarm.stopAll(app) }, { nm.cancel(PanicAlarm.idFor("p")) })
        for ((i, quitar) in quitarla.withIndex()) {
            nm.notify(PanicAlarm.idFor("p"), PanicNotice.build(app, mapOf("event_id" to "p"), respaldo))
            alerta("a$i", "red")
            assertEquals(callada, canal("a$i"))
            quitar()
            assertEquals(emptyList<Int>(), panicos())
            alerta("b$i", "red")
            assertEquals(roja, canal("b$i"))
            pasan(70)
        }
    }

    // C8
    @Test
    fun c8CalladaLaDeRespaldoNoCuentaAunqueAndroidTardeEnQuitarla() {
        nm.notify(PanicAlarm.idFor("p"), PanicNotice.build(app, mapOf("event_id" to "p"), respaldo))
        ListaAtrasada.parar(nm)
        PanicAlarm.stopAll(app)
        assertFalse(suena())
        ListaAtrasada.alDia()
        // Otro pánico enseguida, en el mismo instante: este sí suena.
        nm.notify(PanicAlarm.idFor("q"), PanicNotice.build(app, mapOf("event_id" to "q"), respaldo))
        assertTrue(suena())
    }

    // C9
    @Test
    fun c9AlCallarSeVanLosDosAvisosAunqueAndroidListeTarde() {
        am.mode = AudioManager.MODE_IN_CALL
        val s = suenaPanico()
        ListaAtrasada.parar(nm)
        am.mode = AudioManager.MODE_NORMAL
        pasan(1)
        callan(s)
        ListaAtrasada.alDia()
        assertEquals(emptyList<Int>(), panicos())
        assertFalse(vib.isVibrating)
        pasan(3)
        assertEquals("la vigilancia de la llamada se fue con ella", emptyList<Int>(), panicos())
    }

    // C10
    @Test
    fun c10LaAppMuereYElSegundoAvisoNoCallaANadie() {
        // Lo que queda de la app muerta: el aviso que salió al colgar. Su servicio y su anotación murieron con ella.
        nm.notify(PanicAlarm.idFor("p") + 2, PanicNotice.build(app, mapOf("event_id" to "p"), PanicAlarm.CHANNEL))
        alerta("a", "red")
        assertEquals(roja, canal("a"))
        val s = suenaPanico(null) // Android revive la sirena
        alerta("b", "red")
        assertEquals("vuelven a callarse", callada, canal("b"))
        callan(s)
        assertEquals(emptyList<Int>(), panicos())
    }

    // C11
    @Test
    fun c11RevividaSinDatosCuentaYSeCallaCompleta() {
        am.mode = AudioManager.MODE_IN_CALL
        val s = Robolectric.buildService(PanicAlarmService::class.java, null as Intent?).create()
        s.get().onStartCommand(null, 0, 1)
        sirenas += s
        am.mode = AudioManager.MODE_NORMAL
        pasan(1)
        assertEquals("al colgar asoma uno nuevo y se quita el anterior", listOf(PanicAlarm.idFor(null) + 2), panicos())
        alerta("a", "red")
        assertEquals(callada, canal("a"))
        callan(s)
        assertEquals(emptyList<Int>(), panicos())
        alerta("b", "red")
        assertEquals(roja, canal("b"))
    }

    // C12
    @Test
    fun c12LaRojaEntraAntesDeQueElServicioTermineDeApagarse() {
        val s = suenaPanico()
        PanicAlarm.stopAll(app)
        assertFalse("se calla ahí mismo, sin esperar a que Android apague el servicio", seOye() || vib.isVibrating)
        alerta("a", "red")
        assertEquals(roja, canal("a"))
        // La vibración de la roja la pone su canal; aquí se imita para ver que nadie la corta.
        app.getSystemService(Vibrator::class.java).vibrate(60_000)
        seApaga(s)
        assertTrue("la sirena que se apaga no le quita la vibración", vib.isVibrating)
        assertEquals(roja, canal("a"))
    }

    // C13
    @Test
    fun c13OtroPanicoMientrasElPrimeroSeApaga() {
        val uno = suenaPanico("uno")
        PanicAlarm.stopAll(app)
        val dos = suenaPanico("dos")
        seApaga(uno)
        assertTrue("el que se apaga no calla al nuevo", seOye() && vib.isVibrating)
        alerta("a", "red")
        assertEquals(callada, canal("a"))
        callan(dos)
        alerta("b", "red")
        assertEquals(roja, canal("b"))
    }

    // C13: Android puede usar el mismo servicio si todavía no lo había apagado.
    @Test
    fun c13OtroPanicoEnElMismoServicioVuelveASonar() {
        val s = suenaPanico("uno")
        PanicAlarm.stopAll(app)
        s.get().onStartCommand(Intent().putExtra("event_id", "dos"), 0, 2)
        assertTrue(suena())
        assertTrue(seOye() && vib.isVibrating)
        callan(s)
        assertFalse(suena())
        assertFalse(seOye() || vib.isVibrating)
    }

    // Si el reproductor falla al arrancar, suena el aviso de respaldo: cuenta, vibra y se calla igual.
    @Test
    fun siElReproductorFallaLaSirenaVibraCuentaYSeCalla() {
        SonidoDeLaSirena.falta = true
        val s = suenaPanico()
        assertFalse(seOye())
        assertTrue(vib.isVibrating)
        val aviso = nm.activeNotifications.single { it.id in panicos() }.notification
        assertEquals(respaldo, aviso.channelId)
        assertTrue("suena sin parar", aviso.flags and Notification.FLAG_INSISTENT != 0)
        alerta("a", "red")
        assertEquals(callada, canal("a"))
        callan(s)
        assertFalse(vib.isVibrating)
        assertNull(AlertSound.playing(app))
        alerta("b", "red")
        assertEquals(roja, canal("b"))
    }
}
