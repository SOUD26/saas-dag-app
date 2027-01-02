package com.saasdag.saas_dag_app

import android.app.Application
import android.app.Notification
import android.app.NotificationManager
import android.content.ComponentName
import android.content.ContextWrapper
import android.content.Intent
import android.media.AudioManager
import android.media.AudioRecordingConfiguration
import android.media.MediaRecorder
import android.os.Looper
import android.os.SystemClock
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
import java.time.Duration

/**
 * Lo que llega en una llamada vibra y suena una vez al colgar (Isaac, 2026-12-26). Casos C16 a C25, C32 y C33 de
 * docs/disenos/la-roja-se-oye-con-la-alarma-baja.md. Que el Redmi lo cumpla se ve en el Redmi.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE, shadows = [ServicioNegado::class, ListaAtrasada::class])
class AlertCallTest {
    private val app: Application get() = RuntimeEnvironment.getApplication()
    private val nm get() = app.getSystemService(NotificationManager::class.java)
    private val am get() = app.getSystemService(AudioManager::class.java)
    private val vib get() = shadowOf(app.getSystemService(Vibrator::class.java))
    private var servicio: ServiceController<AlertSoundService>? = null
    private val roja = AlertSoundRule.channel(Tone.RED)
    private val naranja = AlertSoundRule.channel(Tone.ORANGE)
    private val callada = AlertSoundRule.QUIET_CHANNEL

    @Before
    fun telefono() {
        PanicTrackStore.clear(app)
        shadowOf(am).setStreamMaxVolume(10)
        am.ringerMode = AudioManager.RINGER_MODE_NORMAL
        am.setStreamVolume(AudioManager.STREAM_NOTIFICATION, 5, 0)
        am.setStreamVolume(AudioManager.STREAM_ALARM, 1, 0)
        nm.setInterruptionFilter(NotificationManager.INTERRUPTION_FILTER_ALL)
        cuelga()
        microfono(false)
    }

    @After
    fun fin() {
        ServicioNegado.negar = false
        servicio?.destroy()
        PanicTrackStore.clear(app)
        PanicAlarm.stopAll(app)
        nm.cancelAll()
        ListaAtrasada.olvidar(app)
    }

    private fun llamada(modo: Int = AudioManager.MODE_IN_CALL) { am.mode = modo }
    private fun cuelga() { am.mode = AudioManager.MODE_NORMAL }
    private fun microfono(enUso: Boolean) {
        val quien = shadowOf(am).createActiveRecordingConfiguration(0, MediaRecorder.AudioSource.MIC, "otra.app")
        shadowOf(am).setActiveRecordingConfigurations(if (enUso) listOf<AudioRecordingConfiguration>(quien) else emptyList(), false)
    }

    private fun datos(id: String, sev: String?) = buildMap {
        put("kind", "alert"); put("key", "alert:$id"); put("alert_id", id); put("title", "Alerta $id"); put("body", "Casa")
        if (sev != null) put("sev", sev)
    }

    private fun llega(id: String, sev: String?) {
        GuardNotice.show(app, datos(id, sev))
        while (true) {
            val i = shadowOf(app).nextStartedService ?: break
            if (i.component?.className != AlertSoundService::class.java.name) continue
            servicio?.destroy()
            servicio = Robolectric.buildService(AlertSoundService::class.java, i).create().startCommand(0, 1)
            pasan(0)
        }
    }

    private fun aviso(id: String): Notification? = nm.activeNotifications.firstOrNull { it.id == "alert:$id".hashCode() }?.notification
    private fun canal(id: String) = aviso(id)?.channelId
    private fun pasan(s: Long) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(s))
    private fun apagado() = shadowOf(servicio!!.get()).isStoppedBySelf
    private fun volumen() = am.getStreamVolume(AudioManager.STREAM_ALARM)
    private fun dice() = AlertSound.waitNotice(app).extras.getString(Notification.EXTRA_TITLE)

    // C17
    @Test
    fun c17SuenaAlColgarAunqueAndroidTardeEnListarla() {
        for (sev in listOf("red", "orange")) {
            llamada()
            ListaAtrasada.parar(nm)
            llega(sev, sev)
            assertFalse("no se apaga sin haberla cuidado", apagado())
            ListaAtrasada.alDia()
            pasan(20)
            cuelga()
            // Al sonar, Android todavía lista la muestra anterior, la callada: no puede sonar otra vez.
            ListaAtrasada.parar(nm)
            pasan(1)
            val sono = SystemClock.elapsedRealtime()
            pasan(3)
            if (sev == "red") assertEquals("ni se devuelve el volumen mientras timbra", 8, volumen())
            ListaAtrasada.alDia()
            assertEquals(if (sev == "red") roja else naranja, canal(sev))
            assertTrue("una sola vez", aviso(sev)!!.extras.getLong("saasdag.until") <= sono + AlertSoundRule.busyMs(Tone.valueOf(sev.uppercase())))
            pasan(70)
            nm.cancelAll()
            pasan(6)
        }
    }

    // C18
    @Test
    fun c18LaTocaAntesDeQueLaAppLaVeaListadaYNoVuelveALaBarra() {
        llega("n", "orange")
        nm.cancel("alert:n".hashCode()) // Android la quita al tocarla
        AlertSound.silence(app)
        assertNull(aviso("n"))
    }

    // C16
    @Test
    fun c16EnLlamadaSeVeVibraYNoSuena() {
        val modos = listOf(AudioManager.MODE_RINGTONE, AudioManager.MODE_IN_CALL, AudioManager.MODE_IN_COMMUNICATION)
        for (modo in modos) for (sev in listOf("red", "orange")) {
            llamada(modo)
            llega(sev, sev)
            assertEquals(callada, canal(sev))
            assertTrue(vib.isVibrating)
            assertEquals(10_000L, vib.pattern.sum())
            assertEquals("«Alarma» no se toca todavía", 1, volumen())
            assertEquals("Le llegó una alerta durante la llamada. Sonará al colgar.", dice())
            AlertSound.cancel(app, "alert:$sev".hashCode())
            assertFalse("quitarla corta la vibración", vib.isVibrating)
            pasan(1)
        }
    }

    // C17
    @Test
    fun c17AlColgarSuenaUnaVez() {
        for ((sev, suena) in mapOf("red" to roja, "orange" to naranja)) {
            llamada()
            llega(sev, sev)
            pasan(120)
            assertEquals(callada, canal(sev))
            cuelga()
            pasan(1)
            assertEquals(suena, canal(sev))
            assertEquals("vuelve a avisar", 0, aviso(sev)!!.flags and Notification.FLAG_ONLY_ALERT_ONCE)
            assertEquals("Alerta $sev", aviso(sev)!!.extras.getString(Notification.EXTRA_TITLE))
            if (sev == "red") {
                assertEquals("con su volumen mínimo", 8, volumen())
                assertEquals("Una alerta roja está timbrando. Al terminar, el volumen vuelve a como estaba.", dice())
            }
            val hasta = aviso(sev)!!.extras.getLong("saasdag.until")
            pasan(62)
            assertEquals("una sola vez", hasta, aviso(sev)!!.extras.getLong("saasdag.until"))
            assertEquals(1, volumen())
            assertTrue(apagado())
            nm.cancelAll()
        }
    }

    // C18
    @Test
    fun c18LaQueAbrioOQuitoNoSuenaAlColgar() {
        for (quitar in listOf<() -> Unit>({ AlertSound.seen(app, "a") }, { nm.cancel("alert:a".hashCode()) })) {
            llamada()
            llega("a", "red")
            quitar()
            pasan(1)
            assertTrue("el servicio no se queda", apagado())
            cuelga()
            pasan(2)
            assertNull(aviso("a"))
            assertNull(AlertSound.playing(app))
            assertEquals(1, volumen())
        }
    }

    // C19
    @Test
    fun c19RojaYNaranjaSuenanUnaTrasOtra() {
        llamada()
        llega("n", "orange")
        llega("r1", "red")
        llega("r2", "red")
        cuelga()
        pasan(1)
        assertEquals("la última roja", roja, canal("r2"))
        assertEquals("la otra queda a la vista", callada, canal("r1"))
        assertEquals(callada, canal("n"))
        assertEquals("Otra alerta sonará al terminar la roja.", dice())
        pasan(60)
        assertEquals(callada, canal("n"))
        pasan(1)
        assertEquals(naranja, canal("n"))
        assertEquals(1, volumen())
    }

    // C20
    @Test
    fun c20LaMismaRojaRepetidaSuenaUnaVez() {
        llamada()
        llega("a", "red")
        pasan(300)
        llega("a", "red")
        cuelga()
        pasan(1)
        assertEquals(listOf(roja), nm.activeNotifications.filter { it.id != AlertSoundService.NOTICE_ID }.map { it.notification.channelId })
        pasan(62)
        assertNull(AlertSound.playing(app))
        assertTrue(apagado())
    }

    // C21
    @Test
    fun c21AlColgarSeVuelveAPreguntar() {
        llamada()
        llega("a", "red")
        pasan(20)
        PanicTrackStore.follow(app, "sos-1", "llave", "https://x", "k", System.currentTimeMillis())
        cuelga()
        pasan(1)
        assertEquals("con su SOS abierto solo vibra", callada, canal("a"))
        assertTrue(vib.isVibrating)
        assertEquals(1, volumen())
        PanicTrackStore.clear(app)
        nm.cancelAll()

        val otros = listOf<() -> Unit>(
            { GuardNotice.show(app, mapOf("kind" to "patrol_alarm", "key" to "r", "title" to "Ronda")) },
            { enciendeLaSirena(app) })
        for (otro in otros) {
            llamada()
            llega("a", "red")
            otro()
            val antes = volumen() // la sirena sube «Alarma» ella misma
            cuelga()
            pasan(1)
            assertEquals("queda a la vista", callada, canal("a"))
            assertEquals("la roja no lo toca", antes, volumen())
            assertTrue(apagado())
            PanicAlarm.stopAll(app)
            nm.cancelAll()
        }
    }

    // C22
    @Test
    fun c22ConElMicrofonoEnUsoSaleComoHoyYSuenaOtraVezAlSoltarlo() {
        microfono(true)
        llega("n", "orange")
        assertEquals("sale ya", naranja, canal("n"))
        assertEquals("Hay una alerta y otra app usa el micrófono. Volverá a sonar cuando lo suelte.", dice())
        pasan(120)
        val antes = aviso("n")!!.extras.getLong("saasdag.until")
        microfono(false)
        pasan(1)
        assertTrue("suena otra vez", aviso("n")!!.extras.getLong("saasdag.until") > antes)
        assertEquals(0, aviso("n")!!.flags and Notification.FLAG_ONLY_ALERT_ONCE)
        assertTrue("y ya no espera", apagado())
    }

    // C22
    @Test
    fun c22LaNaranjaEsperaElMinutoParaQueAndroidNoLaBaje() {
        microfono(true)
        llega("n", "orange")
        val antes = aviso("n")!!.extras.getLong("saasdag.until")
        pasan(20)
        microfono(false)
        pasan(40)
        assertEquals(antes, aviso("n")!!.extras.getLong("saasdag.until"))
        pasan(1)
        assertTrue(aviso("n")!!.extras.getLong("saasdag.until") > antes)
    }

    // C22
    @Test
    fun c22SiAbreLaAppOLaAlertaNoSeRepite() {
        for (abrir in listOf<() -> Unit>({ AlertSound.silence(app) }, { AlertSound.seen(app, "n") })) {
            microfono(true)
            llega("n", "orange")
            pasan(15)
            abrir()
            microfono(false)
            pasan(90)
            assertNull(AlertSound.playing(app))
            assertTrue(aviso("n") == null || canal("n") == callada)
            assertTrue(apagado())
        }
    }

    // C22
    @Test
    fun c22LaRojaConElMicrofonoEnUsoTambienSubeElVolumenYLoDevuelve() {
        microfono(true)
        llega("a", "red")
        assertEquals(8, volumen())
        pasan(62)
        assertEquals("devuelto aunque siga esperando", 1, volumen())
        assertFalse(apagado())
        microfono(false)
        pasan(1)
        assertEquals(roja, canal("a"))
        assertEquals(8, volumen())
        pasan(62)
        assertEquals(1, volumen())
        assertTrue(apagado())
    }

    // C23
    @Test
    fun c23PasadaMediaHoraQuedaALaVista() {
        llamada()
        llega("a", "red")
        pasan(29 * 60)
        assertFalse(apagado())
        pasan(61)
        assertTrue(apagado())
        assertEquals(callada, canal("a"))
        cuelga()
        AlertSound.release(app)
        assertEquals("ya no suena", callada, canal("a"))
    }

    // C24
    @Test
    fun c24SiElServicioFallaSaleConElPitidoDeHoy() {
        val sinServicio = object : ContextWrapper(app) {
            override fun startForegroundService(service: Intent): ComponentName = throw IllegalStateException("no permitido")
        }
        llamada()
        GuardNotice.show(sinServicio, datos("a", "red"))
        assertEquals(roja, canal("a"))
        assertTrue("y vibró", vib.isVibrating)
        assertEquals("en llamada subir «Alarma» no sirve", 1, volumen())

        GuardNotice.show(app, datos("n", "orange"))
        assertEquals(callada, canal("n"))
        val i = generateSequence { shadowOf(app).nextStartedService }.first { it.component?.className == AlertSoundService::class.java.name }
        servicio = Robolectric.buildService(AlertSoundService::class.java, i).create()
        ServicioNegado.negar = true
        servicio!!.startCommand(0, 1)
        assertEquals(naranja, canal("n"))
        assertTrue(apagado())
    }

    // C25
    @Test
    fun c25ElSosVibraYLoDemasSigueIgual() {
        llamada()
        AlertSound.post(app, 7302, Tone.SOS, null) { it.setSmallIcon(1).setContentTitle("NO ha salido") }
        assertEquals(callada, nm.activeNotifications.first { it.id == 7302 }.notification.channelId)
        assertTrue(vib.isVibrating)
        assertEquals(10_000L, vib.pattern.sum())
        llega("c", null)
        assertEquals(AlertSoundRule.SHORT_CHANNEL, canal("c"))
        GuardNotice.show(app, mapOf("kind" to "patrol_alarm", "key" to "r", "title" to "Ronda"))
        assertTrue(nm.activeNotifications.any { it.notification.channelId == RoundAlarm.CHANNEL })
        assertNull("nada quedó esperando", servicio)
    }

    // C32
    @Test
    fun c32AunqueOtroLaAtiendaSuenaAlColgar() {
        llamada()
        llega("a", "red")
        // El teléfono no se entera de que otra persona la tomó: al colgar no le pregunta a nadie más.
        pasan(600)
        cuelga()
        pasan(1)
        assertEquals(roja, canal("a"))
    }

    // C33
    @Test
    fun c33UnaLlamadaLargaNoPierdeLaNaranjaPorElTope() {
        llamada()
        llega("n", "orange")
        llega("r", "red")
        pasan(20 * 60)
        cuelga()
        pasan(1)
        assertEquals(roja, canal("r"))
        pasan(61)
        assertEquals(naranja, canal("n"))
    }

    // C33
    @Test
    fun c33LaNaranjaQueEsperabaALaRojaYSuenaElTelefono() {
        llega("r", "red")
        llega("n", "orange")
        pasan(10)
        llamada()
        pasan(1)
        assertTrue("vibra ya", vib.isVibrating)
        pasan(60)
        assertEquals("terminó la roja, pero está hablando", callada, canal("n"))
        cuelga()
        pasan(1)
        assertEquals(naranja, canal("n"))
    }
}
