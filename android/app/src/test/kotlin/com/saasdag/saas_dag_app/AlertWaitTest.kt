package com.saasdag.saas_dag_app

import android.app.AlarmManager
import android.app.Application
import android.app.Notification
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Intent
import android.content.ContextWrapper
import android.media.AudioManager
import android.os.Looper
import android.os.Vibrator
import com.saasdag.saas_dag_app.AlertSoundRule.Tone
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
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
import java.time.Duration

/**
 * La naranja que llega mientras timbra una roja suena al terminar la roja (Isaac, 2026-12-26). Casos C48 a C56 de
 * docs/disenos/avisos-de-las-pruebas-6-y-7.md; espera hasta 1 s después de la roja (C27 de
 * docs/disenos/la-roja-se-oye-con-la-alarma-baja.md). Que Android lo cumpla con la pantalla apagada se ve en el Redmi.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE, shadows = [ListaAtrasada::class])
class AlertWaitTest {
    private val app: Application get() = RuntimeEnvironment.getApplication()
    private val nm get() = app.getSystemService(NotificationManager::class.java)
    private val vib get() = shadowOf(app.getSystemService(Vibrator::class.java))
    private var espera: ServiceController<AlertSoundService>? = null
    private val suena = AlertSoundRule.channel(Tone.ORANGE)
    private val roja = AlertSoundRule.channel(Tone.RED)
    private val callada = AlertSoundRule.QUIET_CHANNEL

    @Before
    fun telefonoNormal() {
        PanicTrackStore.clear(app)
        val am = app.getSystemService(AudioManager::class.java)
        am.ringerMode = AudioManager.RINGER_MODE_NORMAL
        am.setStreamVolume(AudioManager.STREAM_NOTIFICATION, 5, 0)
        // Alta: aquí solo se mira la espera. Lo de subirla está en AlertVolumeTest.
        am.setStreamVolume(AudioManager.STREAM_ALARM, am.getStreamMaxVolume(AudioManager.STREAM_ALARM), 0)
        nm.setInterruptionFilter(NotificationManager.INTERRUPTION_FILTER_ALL)
    }

    @After
    fun fin() {
        espera?.destroy()
        PanicTrackStore.clear(app)
        nm.cancelAll()
        ListaAtrasada.olvidar(app)
    }

    private fun llega(id: String, sev: String) {
        GuardNotice.show(app, mapOf("kind" to "alert", "key" to "alert:$id", "alert_id" to id, "title" to "Alerta $id", "body" to "Casa", "sev" to sev))
        // Robolectric anota que se pidió el servicio y no lo arranca: aquí se arranca con lo que se pidió.
        while (true) {
            val i = shadowOf(app).nextStartedService ?: break
            if (i.component?.className != AlertSoundService::class.java.name) continue
            espera?.destroy()
            espera = Robolectric.buildService(AlertSoundService::class.java, i).create().startCommand(0, 1)
        }
    }

    private fun aviso(id: String): Notification? = nm.activeNotifications.firstOrNull { it.id == "alert:$id".hashCode() }?.notification
    private fun canal(id: String) = aviso(id)?.channelId
    private fun pasan(s: Long) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(s))
    private fun apagado() = shadowOf(espera!!.get()).isStoppedBySelf

    // C48
    @Test
    fun c48SuenaAunqueAndroidTardeEnListarlas() {
        ListaAtrasada.parar(nm)
        llega("r", "red")
        llega("n", "orange")
        pasan(0)
        assertFalse(apagado())
        ListaAtrasada.alDia()
        assertEquals("sabe que la roja timbra aunque no esté en la lista", callada, canal("n"))
        pasan(62)
        assertEquals(suena, canal("n"))
    }

    // C48
    @Test
    fun c48SuenaAlTerminarLaRoja() {
        llega("r", "red")
        pasan(20)
        llega("n", "orange")
        assertEquals(callada, canal("n"))
        assertEquals("la roja sigue", roja, canal("r"))
        pasan(40)
        assertEquals("todavía timbra la roja", callada, canal("n"))
        assertFalse(apagado())
        pasan(1)
        assertEquals("terminó la roja", suena, canal("n"))
        assertEquals("vuelve a avisar", 0, aviso("n")!!.flags and Notification.FLAG_ONLY_ALERT_ONCE)
        assertEquals("Alerta n", aviso("n")!!.extras.getString(Notification.EXTRA_TITLE))
        assertEquals(Tone.ORANGE, AlertSound.playing(app))
        assertTrue("el servicio se apaga solo", apagado())
        pasan(11)
        AlertSound.release(app)
        assertNull("suena una sola vez", AlertSound.playing(app))
    }

    // C49
    @Test
    fun c49AbrirLaAppCallaLaRojaYSuenaLaQueEsperaba() {
        llega("r", "red")
        llega("n", "orange")
        AlertSound.silence(app)
        assertEquals(callada, canal("r"))
        assertEquals(suena, canal("n"))
        assertTrue(apagado())
        AlertSound.silence(app)
        assertEquals("la que ya sonaba se calla al volver a abrir", callada, canal("n"))
    }

    // C49
    @Test
    fun c49AbrirEsaRojaDesdeLaListaTambienLaSuelta() {
        llega("r", "red")
        llega("n", "orange")
        AlertSound.seen(app, "r")
        assertNull(aviso("r"))
        assertEquals(suena, canal("n"))
    }

    // C50
    @Test
    fun c50LaQueSeAbreOSeQuitaMientrasEsperaNoSuena() {
        for (quitar in listOf<() -> Unit>({ AlertSound.seen(app, "n") }, { nm.cancel("alert:n".hashCode()) })) {
            llega("r", "red")
            llega("n", "orange")
            quitar()
            assertEquals("la roja sigue", roja, canal("r"))
            pasan(61)
            assertNull(aviso("n"))
            assertNull(AlertSound.playing(app))
            assertTrue(apagado())
        }
    }

    // C51
    @Test
    fun c51DosNaranjasSuenanUnaVezYQuedanALaVista() {
        llega("r", "red")
        pasan(5)
        llega("n1", "orange")
        pasan(5)
        llega("n2", "orange")
        pasan(51)
        assertEquals("suena por la última", suena, canal("n2"))
        assertEquals("la otra sigue a la vista", callada, canal("n1"))
        pasan(11)
        assertNull(AlertSound.release(app))
        assertEquals("no suena después", callada, canal("n1"))
    }

    // C52
    @Test
    fun c52OtraRojaTampocoSeCorta() {
        llega("r1", "red")
        llega("n", "orange")
        pasan(50)
        llega("r2", "red")
        pasan(11)
        assertEquals("terminó la primera, sigue la segunda", callada, canal("n"))
        assertEquals(roja, canal("r2"))
        pasan(50)
        assertEquals(suena, canal("n"))
    }

    // C52
    @Test
    fun c52PasadoElTopeQuedaALaVistaSinSonar() {
        llega("r1", "red")
        llega("n", "orange")
        pasan(55)
        llega("r2", "red")
        pasan(55)
        llega("r3", "red")
        llega("n2", "orange") // no alarga el tope
        pasan(55)
        llega("r4", "red") // termina a los 225 s
        assertFalse(apagado())
        pasan(6)
        assertEquals("170 s desde la primera", callada, canal("n"))
        assertTrue(apagado())
        pasan(60)
        AlertSound.silence(app)
        assertEquals("ya no suena en este paso", callada, canal("n"))
        assertEquals(callada, canal("n2"))
        assertNull(AlertSound.playing(app))
    }

    // C53
    @Test
    fun c53ConUnPanicoSonandoNoSuenaNiSigueEsperando() {
        llega("r", "red")
        llega("n", "orange")
        nm.notify(5, PanicAlarm.buildNotification(app, mapOf("event_id" to "p")))
        pasan(61)
        assertEquals(callada, canal("n"))
        assertTrue(apagado())
        nm.cancel(5)
        AlertSound.silence(app)
        assertEquals("tampoco al callarse el pánico", callada, canal("n"))
        assertNull(AlertSound.playing(app))
    }

    // C54
    @Test
    fun c54PedirAuxilioMientrasEsperaSoloVibra() {
        llega("r", "red")
        llega("n", "orange")
        PanicTrackService.start(app, "sos-1", "llave", "https://x", "k")
        assertEquals(callada, canal("r"))
        assertEquals(callada, canal("n"))
        assertTrue(vib.isVibrating)
        assertEquals(10_000L, vib.pattern.sum())
        pasan(61)
        assertEquals(callada, canal("n"))
    }

    // C55
    @Test
    fun c55LaQueEsperaSeVuelveRoja() {
        llega("r", "red")
        llega("n", "orange")
        llega("n", "red")
        assertEquals(roja, canal("n"))
        pasan(61)
        assertEquals("no volvió a salir como naranja", roja, canal("n"))
        assertNull(AlertSound.playing(app))
        assertTrue(apagado())
    }

    // C56
    @Test
    fun c56SiAndroidNoDejaEsperarLaNaranjaSigueALaVista() {
        val sinServicio = object : ContextWrapper(app) {
            override fun startForegroundService(service: Intent): ComponentName = throw IllegalStateException("no permitido")
        }
        llega("r", "red")
        GuardNotice.show(sinServicio, mapOf("kind" to "alert", "key" to "alert:n", "alert_id" to "n", "title" to "Alerta n", "sev" to "orange"))
        assertEquals(callada, canal("n"))
        assertNotNull(aviso("n"))
        AlertSound.silence(app)
        assertEquals("abre la app a tiempo: suena", suena, canal("n"))
    }

    // C56
    @Test
    fun c56ApagarNoSeLlevaUnArranqueQueVieneEnCamino() {
        llega("r", "red")
        llega("n1", "orange") // arranque 1
        val s = espera!!.get()
        GuardNotice.show(app, mapOf("kind" to "alert", "key" to "alert:n2", "alert_id" to "n2", "title" to "Alerta n2", "sev" to "orange"))
        val segundo = generateSequence { shadowOf(app).nextStartedService }.first { it.component?.className == AlertSoundService::class.java.name }
        AlertSound.silence(app) // abre la app antes de que el servicio reciba el arranque 2
        assertEquals("se apaga con el 1: Android lo ignora, porque hay uno más nuevo", 1, shadowOf(s).stopSelfId)
        s.onStartCommand(segundo, 0, 2)
        pasan(61)
        assertEquals("el 2 se apaga solo en su vuelta", 2, shadowOf(s).stopSelfId)
        assertEquals(suena, canal("n2"))
    }

    // C54
    @Test
    fun c54SiCallarFallaElSosSale() {
        val sinAvisos = object : ContextWrapper(app) {
            override fun getSystemService(name: String): Any? =
                if (name == NOTIFICATION_SERVICE) throw IllegalStateException("falla de avisos") else super.getSystemService(name)
        }
        PanicTrackService.cancelAlarm(app)
        assertTrue(PanicTrackService.start(sinAvisos, "sos-1", "llave", "https://x", "k"))
        assertEquals(PanicTrackService::class.java.name, shadowOf(app).nextStartedService.component?.className)
        assertNotNull("queda su alarma", shadowOf(app.getSystemService(AlarmManager::class.java)).nextScheduledAlarm)
    }

    // C56
    @Test
    fun c56ElAvisoDeEsperaVaPorUnCanalMudo() {
        llega("r", "red")
        llega("n", "orange")
        val ch = nm.getNotificationChannel(AlertSound.waitNotice(app).channelId)
        assertEquals("avisos_en_espera", ch.id)
        assertEquals(NotificationManager.IMPORTANCE_LOW, ch.importance)
        assertNull(ch.sound)
        assertFalse(ch.shouldVibrate())
    }
}
