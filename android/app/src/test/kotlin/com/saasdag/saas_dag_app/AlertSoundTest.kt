package com.saasdag.saas_dag_app

import android.app.Application
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.media.AudioAttributes
import android.media.AudioManager
import android.os.Build
import android.os.VibrationAttributes
import android.os.Vibrator
import com.saasdag.saas_dag_app.AlertSoundRule.Out
import com.saasdag.saas_dag_app.AlertSoundRule.Tone
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowSystemClock
import org.robolectric.util.ReflectionHelpers
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.time.Duration

/**
 * Un sonido por color: qué suena, cuánto, quién corta a quién y qué lo calla. Los casos C1 a C9, C29 y C31 son los de
 * docs/disenos/avisos-de-las-pruebas-6-y-7.md. Con Android simulado: cómo se oye de verdad se ve en el Redmi.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class AlertSoundTest {
    private val app: Application get() = RuntimeEnvironment.getApplication()
    private val nm get() = app.getSystemService(NotificationManager::class.java)
    private val am get() = app.getSystemService(AudioManager::class.java)
    private val vib get() = shadowOf(app.getSystemService(Vibrator::class.java))
    private fun usoDeLaVibracion() = (vib.vibrationAttributesFromLastVibration as VibrationAttributes).usage
    private val sosNotice = 7302

    @Before
    fun telefonoNormal() {
        PanicTrackStore.clear(app)
        am.ringerMode = AudioManager.RINGER_MODE_NORMAL
        am.setStreamVolume(AudioManager.STREAM_NOTIFICATION, 5, 0)
        nm.setInterruptionFilter(NotificationManager.INTERRUPTION_FILTER_ALL)
    }

    @After
    fun fin() {
        PanicTrackStore.clear(app)
        PanicAlarm.stopAll(app)
        nm.cancelAll()
        ListaAtrasada.olvidar(app)
    }

    private fun alerta(id: String, sev: String?, kind: String = "alert") = GuardNotice.show(app, buildMap {
        put("kind", kind); put("key", "alert:$id"); put("alert_id", id); put("title", "Alerta $id"); put("body", "Casa")
        if (sev != null) put("sev", sev)
    })

    private fun enBarra(id: String): Notification? =
        nm.activeNotifications.firstOrNull { it.id == "alert:$id".hashCode() }?.notification
    private fun canal(id: String): String? = enBarra(id)?.channelId
    private fun pasan(ms: Long) = ShadowSystemClock.advanceBy(Duration.ofMillis(ms))
    private fun sosAbierto() = PanicTrackStore.follow(app, "sos-1", "llave", "https://x", "k", System.currentTimeMillis())
    private fun sosSinSalir() = AlertSound.post(app, sosNotice, Tone.SOS, null) { it.setSmallIcon(1).setContentTitle("NO ha salido") }
    private fun canalSos() = nm.activeNotifications.first { it.id == sosNotice }.notification.channelId

    // C1
    @Test
    fun c1RojaTimbraUnMinutoPorElVolumenDeAlarma() {
        alerta("a", "red")
        val ch = nm.getNotificationChannel(canal("a"))
        assertEquals(AlertSoundRule.channel(Tone.RED), ch.id)
        assertEquals(AudioAttributes.USAGE_ALARM, ch.audioAttributes.usage)
        assertTrue(ch.shouldVibrate())
        assertEquals(60_000L, AlertSoundRule.durationMs(Tone.RED))
        assertEquals(NotificationManager.IMPORTANCE_HIGH, ch.importance)
    }

    // C2
    @Test
    fun c2NaranjaDiezSegundosPorElVolumenDeNotificacion() {
        alerta("a", "orange")
        val ch = nm.getNotificationChannel(canal("a"))
        assertEquals(AlertSoundRule.channel(Tone.ORANGE), ch.id)
        assertEquals(AudioAttributes.USAGE_NOTIFICATION, ch.audioAttributes.usage)
        assertTrue(ch.shouldVibrate())
        assertEquals(10_000L, AlertSoundRule.durationMs(Tone.ORANGE))
    }

    // C3
    @Test
    fun c3SinColorEsElAvisoCortoDeHoy() {
        alerta("a", null)
        assertEquals("avisos_trabajo", canal("a"))
        assertEquals(Tone.SHORT, AlertSoundRule.of("alert", "morado"))
        assertEquals(Tone.SHORT, AlertSoundRule.of("photo", null))
    }

    // C4
    @Test
    fun c4LaRondaNoHechaSigueSiendoElDespertador() {
        assertEquals(Tone.ROUND, AlertSoundRule.of("patrol_alarm", "orange"))
        alerta("r", "orange", kind = "patrol_alarm")
        assertEquals(listOf(RoundAlarm.CHANNEL), nm.activeNotifications.map { it.notification.channelId })
    }

    // C5
    @Test
    fun c5LosArchivosYLaVibracionDuranLoQueDiceLaDuena() {
        for (t in listOf(Tone.RED, Tone.ORANGE, Tone.SOS)) {
            val ogg = File("src/main/res/raw/${AlertSoundRule.sound(t)}.ogg")
            assertEquals("${ogg.name}: corra herramientas/sonidos_de_alerta.py", AlertSoundRule.durationMs(t).toDouble(), oggMs(ogg), 50.0)
            assertEquals("vibración de $t", AlertSoundRule.durationMs(t), AlertSoundRule.vibration(t).sum())
        }
    }

    /** Muestras del último bloque del archivo entre las muestras por segundo de su encabezado. */
    private fun oggMs(f: File): Double {
        val b = f.readBytes()
        val le = ByteBuffer.wrap(b).order(ByteOrder.LITTLE_ENDIAN)
        fun last(s: String) = (b.size - s.length downTo 0).first { i -> s.indices.all { b[i + it] == s[it].code.toByte() } }
        fun first(s: String) = (0..b.size - s.length).first { i -> s.indices.all { b[i + it] == s[it].code.toByte() } }
        return le.getLong(last("OggS") + 6) * 1000.0 / le.getInt(first("vorbis") + 11)
    }

    // C6
    @Test
    fun c6CambiarLaDuracionCreaOtroCanalYBorraElViejo() {
        for (id in listOf("alerta_roja_30s", "alerta_naranja_5s", "sos_sin_salir")) {
            nm.createNotificationChannel(NotificationChannel(id, id, NotificationManager.IMPORTANCE_HIGH))
        }
        PanicAlarm.ensureChannels(app)
        RoundAlarm.ensureChannel(app)
        AlertSound.ensureChannels(app)
        val ids = nm.notificationChannels.map { it.id }.toSet()
        assertFalse(ids.any { it in setOf("alerta_roja_30s", "alerta_naranja_5s", "sos_sin_salir") })
        assertTrue(ids.containsAll(setOf("alerta_roja_60s", "alerta_naranja_10s", "sos_sin_salir_10s", "avisos_trabajo", "avisos_sin_sonido",
            PanicAlarm.CHANNEL, RoundAlarm.CHANNEL)))
        // Actualizar el APK sin cambiar la duración: los mismos canales, y el sonido por nombre de archivo.
        AlertSound.ensureChannels(app)
        assertEquals(ids, nm.notificationChannels.map { it.id }.toSet())
        assertEquals("android.resource://${app.packageName}/raw/alerta_roja", nm.getNotificationChannel("alerta_roja_60s").sound.toString())
        assertEquals("android.resource://${app.packageName}/raw/alerta_naranja", nm.getNotificationChannel("alerta_naranja_10s").sound.toString())
    }

    // C7
    @Test
    fun c7ElDeAbajoNoCortaAlDeArriba() {
        alerta("roja", "red")
        alerta("naranja", "orange")
        alerta("corto", null)
        assertEquals("avisos_sin_sonido", canal("naranja"))
        assertEquals("avisos_sin_sonido", canal("corto"))
        assertEquals("la roja sigue", AlertSoundRule.channel(Tone.RED), canal("roja"))
        assertFalse("callado es callado: tampoco vibra", vib.isVibrating)
        pasan(61_001)
        alerta("naranja2", "orange")
        assertEquals("terminada la roja, suena", AlertSoundRule.channel(Tone.ORANGE), canal("naranja2"))
        alerta("roja2", "red")
        assertEquals("la roja sí corta a la naranja", AlertSoundRule.channel(Tone.RED), canal("roja2"))
    }

    // C7. También es el C15 de la-roja-suena-despues-de-un-panico.md: la ronda sigue callando a los demás.
    @Test
    fun c7LaRojaNoCortaLaRondaNiLaSirena() {
        alerta("r", null, kind = "patrol_alarm")
        assertEquals(Tone.ROUND, AlertSound.playing(app))
        alerta("a", "red")
        assertEquals("avisos_sin_sonido", canal("a"))
        RoundAlarm.stop(app)
        enciendeLaSirena(app)
        assertEquals(Tone.SIREN, AlertSound.playing(app))
        alerta("b", "red")
        assertEquals("avisos_sin_sonido", canal("b"))
    }

    // C7
    @Test
    fun c7LaMismaAlertaQueSubeVuelveASonar() {
        alerta("a", "red")
        alerta("a", "red")
        assertEquals(AlertSoundRule.channel(Tone.RED), canal("a"))
        alerta("a", "orange")
        assertEquals("bajó a naranja: suena como naranja", AlertSoundRule.channel(Tone.ORANGE), canal("a"))
    }

    // C8
    @Test
    fun c8VolverALaAppCallaYDejaElAviso() {
        alerta("a", "red")
        AlertSound.silence(app)
        assertEquals("avisos_sin_sonido", canal("a"))
        assertEquals("Alerta a", enBarra("a")!!.extras.getString(Notification.EXTRA_TITLE))
        assertNotEquals("no vuelve a asomar", 0, enBarra("a")!!.flags and Notification.FLAG_ONLY_ALERT_ONCE)
        assertNull("ya nada suena", AlertSound.playing(app))
        alerta("a", "red")
        assertEquals("si nadie la atiende, vuelve a sonar", AlertSoundRule.channel(Tone.RED), canal("a"))
    }

    // C8
    @Test
    fun c8AbrirEsaAlertaQuitaSoloSuAviso() {
        alerta("a", "red")
        alerta("b", "orange")
        AlertSound.seen(app, "a")
        assertNull(enBarra("a"))
        assertNotNull(enBarra("b"))
        AlertSound.seen(app, "")
        assertNotNull("sin número de alerta no quita nada", enBarra("b"))
    }

    // C8
    @Test
    fun c8AlAbrirElInicioSeQuitanLosDeTrabajoDeTodosLosCanales() {
        alerta("a", "red")
        alerta("b", "orange")
        alerta("c", null)
        enciendeLaSirena(app)
        GuardNotice.clearAll(app)
        assertEquals("el pánico no se toca", listOf(PanicAlarm.idFor("p")), nm.activeNotifications.map { it.id })
    }

    // C9
    @Test
    fun c9ElSosSinSalirSuenaSiSeVaAOir() {
        sosSinSalir()
        assertEquals(AlertSoundRule.channel(Tone.SOS), canalSos())
        assertFalse(vib.isVibrating)
    }

    // C9
    @Test
    fun c9ConElTelefonoCalladoSoloVibra() {
        val callado = mapOf<String, () -> Unit>(
            "silencio" to { am.ringerMode = AudioManager.RINGER_MODE_SILENT },
            "vibración" to { am.ringerMode = AudioManager.RINGER_MODE_VIBRATE },
            "volumen cero" to { am.setStreamVolume(AudioManager.STREAM_NOTIFICATION, 0, 0) },
            "no molestar" to { nm.setInterruptionFilter(NotificationManager.INTERRUPTION_FILTER_PRIORITY) },
        )
        for ((caso, poner) in callado) {
            telefonoNormal()
            poner()
            sosSinSalir()
            assertEquals(caso, "avisos_sin_sonido", canalSos())
            assertTrue("$caso: vibra", vib.isVibrating)
            assertEquals("$caso: como alarma", VibrationAttributes.USAGE_ALARM, usoDeLaVibracion())
            assertEquals("$caso: 10 s", 10_000L, vib.pattern.sum())
            AlertSound.cancel(app, sosNotice)
            assertFalse("$caso: quitar el aviso corta la vibración", vib.isVibrating)
        }
        val ch = nm.getNotificationChannel("avisos_sin_sonido")
        assertEquals("asoma en pantalla", NotificationManager.IMPORTANCE_HIGH, ch.importance)
        assertNull(ch.sound)
        assertFalse(ch.shouldVibrate())
        assertEquals(Notification.VISIBILITY_PUBLIC, ch.lockscreenVisibility)
    }

    // C9
    @Test
    fun c9QuitarOtroAvisoNoCortaLaVibracion() {
        am.ringerMode = AudioManager.RINGER_MODE_SILENT
        sosSinSalir()
        AlertSound.cancel(app, 1)
        assertTrue(vib.isVibrating)
        AlertSound.silence(app)
        assertFalse("abrir la app sí", vib.isVibrating)
    }

    // C29
    @Test
    fun c29ConSuSosAbiertoLaRojaYLaNaranjaSoloVibran() {
        for (modo in listOf(AudioManager.RINGER_MODE_NORMAL, AudioManager.RINGER_MODE_SILENT)) for (sev in listOf("red", "orange")) {
            am.ringerMode = modo
            sosAbierto()
            alerta(sev, sev)
            assertEquals("avisos_sin_sonido", canal(sev))
            assertTrue(vib.isVibrating)
            assertEquals(VibrationAttributes.USAGE_ALARM, usoDeLaVibracion())
            assertEquals(10_000L, vib.pattern.sum())
            PanicTrackStore.clear(app)
            alerta(sev, sev)
            assertEquals("al cerrarse el SOS, suena", AlertSoundRule.channel(AlertSoundRule.of("alert", sev)), canal(sev))
            nm.cancelAll()
        }
    }

    // C29
    @Test
    fun c29PedirAuxilioCallaLaRojaQueYaTimbraba() {
        alerta("a", "red")
        PanicTrackService.start(app, "sos-1", "llave", "https://x", "k")
        assertEquals("avisos_sin_sonido", canal("a"))
    }

    // C29
    @Test
    fun c29NoSePideOtraVibracionEncimaDeLaSirena() {
        assertEquals(Out.QUIET, AlertSoundRule.out(Tone.RED, Tone.SIREN, sosOpen = true, audible = true))
        assertEquals(Out.QUIET, AlertSoundRule.out(Tone.SOS, Tone.ROUND, sosOpen = true, audible = false))
        assertEquals(Out.VIBRATE, AlertSoundRule.out(Tone.SOS, Tone.RED, sosOpen = true, audible = false))
    }

    // C31
    @Test
    fun c31EnAndroid7ElAvisoLlevaSuSonidoYSuVibracion() {
        val real = Build.VERSION.SDK_INT
        ReflectionHelpers.setStaticField(Build.VERSION::class.java, "SDK_INT", 24)
        try {
            alerta("a", "red")
            @Suppress("DEPRECATION")
            with(enBarra("a")!!) {
                assertEquals("android.resource://${app.packageName}/raw/alerta_roja", sound.toString())
                assertEquals(AudioAttributes.USAGE_ALARM, audioAttributes.usage)
                assertEquals(60_000L, vibrate.sum())
            }
            alerta("b", "orange")
            @Suppress("DEPRECATION")
            assertNull("sin sonido mientras suena la roja", enBarra("b")!!.sound)
            AlertSound.silence(app)
            @Suppress("DEPRECATION")
            assertNull(enBarra("a")!!.sound)
            @Suppress("DEPRECATION")
            assertNull(enBarra("a")!!.vibrate)
        } finally {
            ReflectionHelpers.setStaticField(Build.VERSION::class.java, "SDK_INT", real)
        }
    }
}
