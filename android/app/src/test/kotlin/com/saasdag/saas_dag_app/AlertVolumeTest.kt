package com.saasdag.saas_dag_app

import android.app.Application
import android.app.Notification
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import android.os.Looper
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
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.shadows.AudioDeviceInfoBuilder
import org.robolectric.shadows.ShadowAudioManager
import org.robolectric.shadows.ShadowSystemClock
import org.robolectric.util.ReflectionHelpers
import java.io.File
import java.time.Duration

/** Un teléfono que, como Android 17 con una app sin pantalla ni servicio, no hace caso al volumen y no dice nada. */
@Implements(AudioManager::class)
open class SordoAudioManager : ShadowAudioManager() {
    @Implementation
    override fun setStreamVolume(streamType: Int, index: Int, flags: Int) {
        if (sordo && streamType == AudioManager.STREAM_ALARM) return
        if (streamType == AudioManager.STREAM_ALARM) puestos += index to barra()
        super.setStreamVolume(streamType, index, flags)
    }

    companion object {
        var sordo = false
        /** Cada volumen que se puso y qué rojas había en la barra en ese momento. */
        val puestos = mutableListOf<Pair<Int, Int>>()
        var barra: () -> Int = { 0 }
    }
}

/**
 * La roja se oye aunque «Alarma» esté baja, y después el volumen vuelve al de la persona. Casos C1 a C15, C26 a C31, C34 y
 * C35 de docs/disenos/la-roja-se-oye-con-la-alarma-baja.md. Todas juntas son también el
 * C18 de docs/disenos/la-sirena-nunca-falla-callada.md: la roja sola sigue igual. Si se oye de verdad se ve en el Redmi.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE, shadows = [SordoAudioManager::class, ServicioNegado::class, ListaAtrasada::class])
class AlertVolumeTest {
    private val app: Application get() = RuntimeEnvironment.getApplication()
    private val nm get() = app.getSystemService(NotificationManager::class.java)
    private val am get() = app.getSystemService(AudioManager::class.java)
    private var servicio: ServiceController<AlertSoundService>? = null
    private val roja = AlertSoundRule.channel(Tone.RED)
    private val naranja = AlertSoundRule.channel(Tone.ORANGE)

    @Before
    fun telefono() {
        SordoAudioManager.sordo = false
        SordoAudioManager.barra = { nm.activeNotifications.count { it.notification.channelId == roja } }
        PanicTrackStore.clear(app)
        shadowOf(am).setStreamMaxVolume(10)
        am.ringerMode = AudioManager.RINGER_MODE_NORMAL
        am.setStreamVolume(AudioManager.STREAM_NOTIFICATION, 5, 0)
        nm.setInterruptionFilter(NotificationManager.INTERRUPTION_FILTER_ALL)
        shadowOf(nm).setNotificationsEnabled(true)
        alarma(1)
    }

    @After
    fun fin() {
        ServicioNegado.negar = false
        SordoAudioManager.sordo = false
        servicio?.destroy()
        PanicTrackStore.clear(app)
        PanicAlarm.stopAll(app)
        nm.cancelAll()
        ListaAtrasada.olvidar(app)
    }

    private fun alarma(v: Int) { am.setStreamVolume(AudioManager.STREAM_ALARM, v, 0); SordoAudioManager.puestos.clear() }
    private fun volumen() = am.getStreamVolume(AudioManager.STREAM_ALARM)
    private fun datos(id: String, sev: String?) = buildMap {
        put("kind", "alert"); put("key", "alert:$id"); put("alert_id", id); put("title", "Alerta $id"); put("body", "Casa")
        if (sev != null) put("sev", sev)
    }

    /** Arranca el servicio que se haya pedido. Contesta si se pidió. */
    private fun arranca(): Boolean {
        var hubo = false
        while (true) {
            val i = shadowOf(app).nextStartedService ?: break
            if (i.component?.className != AlertSoundService::class.java.name) continue
            hubo = true
            servicio?.destroy()
            servicio = Robolectric.buildService(AlertSoundService::class.java, i).create().startCommand(0, 1)
            pasan(0)
        }
        return hubo
    }

    private fun olvidaLoPedido() { while (shadowOf(app).nextStartedService != null) continue }

    private fun llega(id: String, sev: String?): Boolean { GuardNotice.show(app, datos(id, sev)); return arranca() }
    private fun aviso(id: String): Notification? = nm.activeNotifications.firstOrNull { it.id == "alert:$id".hashCode() }?.notification
    private fun canal(id: String) = aviso(id)?.channelId
    private fun pasan(s: Long) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(s))
    private fun apagado() = shadowOf(servicio!!.get()).isStoppedBySelf
    private fun salida(vararg tipos: Int) =
        shadowOf(am).setOutputDevices(tipos.map { AudioDeviceInfoBuilder.newBuilder().setType(it).build() })
    private val sinServicio = object : ContextWrapper(RuntimeEnvironment.getApplication()) {
        override fun getApplicationContext(): Context = this
        override fun startForegroundService(service: Intent): ComponentName = throw IllegalStateException("no permitido")
    }

    // C1
    @Test
    fun c1ConAlarmaBajaSubeA80YSuena() {
        assertTrue(llega("a", "red"))
        assertEquals(8, volumen())
        assertEquals(roja, canal("a"))
    }

    // C1
    @Test
    fun c1ElMinimoEsEl80PorCientoEnCualquierTelefono() {
        for (max in listOf(7, 10, 15, 16)) {
            val put = AlertSoundRule.raiseTo(0, max, headset = false)!!
            assertTrue("$put de $max", put * 100 >= max * 80 && (put - 1) * 100 < max * 80)
        }
    }

    // C2
    @Test
    fun c2EnCeroPrimeroSubeYDespuesSaleSinEsperarAlServicio() {
        alarma(0)
        GuardNotice.show(app, datos("a", "red"))
        assertEquals("subió cuando la roja aún no estaba en la barra", listOf(8 to 0), SordoAudioManager.puestos)
        assertEquals("ya sonando, y el servicio ni ha arrancado", roja, canal("a"))
        arranca()
        pasan(61)
        assertEquals(0, volumen())
    }

    // C3
    @Test
    fun c3SiYaEstaAltaNoSeTocaNiSeEnciendeElServicio() {
        for (v in listOf(8, 10)) {
            alarma(v)
            assertFalse(llega("a", "red"))
            assertTrue(SordoAudioManager.puestos.isEmpty())
            assertEquals(roja, canal("a"))
            nm.cancelAll()
        }
    }

    // C4
    @Test
    fun c4AlPasarElMinutoVuelveYElServicioSeApaga() {
        llega("a", "red")
        pasan(59)
        assertEquals(8, volumen())
        assertFalse(apagado())
        pasan(3)
        assertEquals(1, volumen())
        assertTrue(apagado())
        assertFalse(AlertVolume.held(app))
    }

    // C5
    @Test
    fun c5SiLaPersonaLaAtiendeVuelveEnseguida() {
        val formas = mapOf<String, () -> Unit>(
            "abre la app" to { AlertSound.silence(app) },
            "abre esa alerta" to { AlertSound.seen(app, "a") },
            "la quita o la toca en la barra" to { pasan(3); nm.cancel("alert:a".hashCode()); pasan(1) },
        )
        for ((forma, hacer) in formas) {
            llega("a", "red")
            assertEquals(forma, 8, volumen())
            hacer()
            assertEquals(forma, 1, volumen())
            assertTrue(forma, apagado())
            nm.cancelAll()
        }
    }

    // C6
    @Test
    fun c6DosRojasVuelveAlVolumenDeAntesDeLaPrimera() {
        llega("a", "red")
        pasan(30)
        llega("b", "red")
        pasan(40)
        assertEquals("terminó la primera, sigue la segunda", 8, volumen())
        pasan(25)
        assertEquals(1, volumen())
    }

    // C7
    @Test
    fun c7SiLaPersonaLoBajaSeRespetaYLaSiguienteRojaSiLoSube() {
        llega("a", "red")
        pasan(10)
        am.setStreamVolume(AudioManager.STREAM_ALARM, 3, 0)
        pasan(10)
        assertEquals("no se vuelve a subir", 3, volumen())
        pasan(45)
        assertEquals("ni se le devuelve nada", 3, volumen())
        llega("b", "red")
        assertEquals(8, volumen())
        pasan(62)
        assertEquals(3, volumen())
    }

    // C8
    @Test
    fun c8NoMolestarEnSilencioTotalNoSeToca() {
        nm.setInterruptionFilter(NotificationManager.INTERRUPTION_FILTER_NONE)
        assertFalse(llega("a", "red"))
        assertEquals(1, volumen())
        nm.setInterruptionFilter(NotificationManager.INTERRUPTION_FILTER_ALARMS)
        llega("b", "red")
        assertEquals("solo alarmas: sí", 8, volumen())
    }

    // C9
    @Test
    fun c9ConAudifonosSubeALaMitad() {
        salida(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER, AudioDeviceInfo.TYPE_BLUETOOTH_A2DP)
        llega("a", "red")
        assertEquals(5, volumen())
        pasan(62)
        assertEquals(1, volumen())
    }

    // C10
    @Test
    fun c10SiEntraLaSirenaLaAppNoLeBajaElVolumen() {
        for (maximo in listOf(10, 4)) { // con 4 pasos, el 80 % y el máximo son el mismo número
            shadowOf(am).setStreamMaxVolume(maximo)
            alarma(1)
            llega("a", "red")
            enciendeLaSirena(app)
            pasan(62)
            assertEquals(maximo, volumen())
            assertTrue(apagado())
            PanicAlarm.stopAll(app)
            nm.cancelAll()
            pasan(1)
        }
    }

    // C11
    @Test
    fun c11LoQueNoTimbraNoTocaElVolumen() {
        llega("n", "orange")
        llega("c", null)
        PanicTrackStore.follow(app, "sos-1", "llave", "https://x", "k", System.currentTimeMillis())
        llega("a", "red")
        PanicTrackStore.clear(app)
        AlertSound.ensureChannels(app)
        nm.getNotificationChannel(roja).importance = NotificationManager.IMPORTANCE_NONE
        llega("b", "red")
        assertTrue(SordoAudioManager.puestos.isEmpty())
        nm.getNotificationChannel(roja).importance = NotificationManager.IMPORTANCE_HIGH
        shadowOf(nm).setNotificationsEnabled(false)
        llega("d", "red")
        assertTrue("sin permiso de avisos", SordoAudioManager.puestos.isEmpty())
    }

    // C12
    @Test
    fun c12SinServicioYaSonoYElVolumenVuelveSolo() {
        GuardNotice.show(sinServicio, datos("a", "red"))
        assertEquals(roja, canal("a"))
        assertEquals(8, volumen())
        pasan(62)
        assertEquals(1, volumen())
    }

    // C13
    @Test
    fun c13SiAndroidCerroLaAppSeDevuelveAlAbrirlaOConElSiguienteAviso() {
        for (volver in listOf<() -> Unit>({ AlertSound.release(app) }, { llega("c", null) }, { llega("n", "orange") })) {
            GuardNotice.show(app, datos("a", "red"))
            // Android cierra la app: ni servicio ni reloj, solo lo guardado. Pasa el minuto.
            olvidaLoPedido()
            ShadowSystemClock.advanceBy(Duration.ofSeconds(70))
            assertEquals(8, volumen())
            volver()
            assertEquals(1, volumen())
            nm.cancelAll()
        }
    }

    // C13
    @Test
    fun c13SiAndroidNoDejaDevolverloLoGuardadoNoSeBorra() {
        llega("a", "red")
        SordoAudioManager.sordo = true
        pasan(62)
        assertEquals(8, volumen())
        assertTrue(AlertVolume.held(app))
        SordoAudioManager.sordo = false
        AlertSound.release(app)
        assertEquals(1, volumen())
        assertFalse(AlertVolume.held(app))
    }

    // C15
    @Test
    fun c15ElTimbreNuevoNoSuenaMasBajoQueElDeAntes() {
        // Lo mide herramientas/sonidos_de_alerta.py en el archivo ya hecho. El de la versión 1685 medía -5.9 LUFS.
        // Que dure 60 s y siga a la vibración lo mira AlertSoundTest (C5).
        val ogg = String(File("src/main/res/raw/alerta_roja.ogg").readBytes(), Charsets.ISO_8859_1)
        val medido = Regex("FUERZA_LUFS=(-?[0-9.]+)").find(ogg)!!.groupValues[1].toDouble()
        assertTrue("$medido", medido >= -5.9)
    }

    // C26
    @Test
    fun c26SoloLaRojaYElSosSalenComoAlarma() {
        llega("a", "red")
        pasan(30)
        llega("b", "red")
        assertEquals(Notification.CATEGORY_ALARM, aviso("a")!!.category)
        assertEquals(Notification.CATEGORY_ALARM, aviso("b")!!.category)
        llega("n", "orange")
        llega("c", null)
        assertEquals(Notification.CATEGORY_REMINDER, aviso("n")!!.category)
        assertEquals(Notification.CATEGORY_REMINDER, aviso("c")!!.category)
    }

    // C27
    @Test
    fun c27LaNaranjaQueEsperabaSuenaUnSegundoDespues() {
        llega("a", "red")
        pasan(20)
        llega("n", "orange")
        pasan(40)
        assertEquals("a los 60 s Android la bajaría", AlertSoundRule.QUIET_CHANNEL, canal("n"))
        pasan(1)
        assertEquals(naranja, canal("n"))
        assertEquals(1, volumen())
    }

    // C28
    @Test
    fun c28SiAndroidNoHizoCasoElServicioSubeSinHacerlaSonarDosVeces() {
        SordoAudioManager.sordo = true
        GuardNotice.show(app, datos("a", "red"))
        assertEquals("suena ya, con lo que haya", roja, canal("a"))
        val hasta = aviso("a")!!.extras.getLong("saasdag.until")
        SordoAudioManager.sordo = false
        pasan(5)
        arranca()
        assertEquals(8, volumen())
        assertEquals("no volvió a empezar", hasta, aviso("a")!!.extras.getLong("saasdag.until"))
        pasan(60)
        assertEquals(1, volumen())
    }

    // C28
    @Test
    fun c28UnaSubidaIgnoradaNoSeTomaPorUnCambioDeLaPersona() {
        SordoAudioManager.sordo = true
        llega("a", "red")
        pasan(10)
        assertEquals(1, volumen())
        SordoAudioManager.sordo = false
        pasan(1)
        assertEquals("lo sigue intentando", 8, volumen())
        pasan(55)
        assertEquals(1, volumen())
    }

    // C29
    @Test
    fun c29IgnoradaYEnCeroElServicioLaHaceSonarUnaVez() {
        alarma(0)
        SordoAudioManager.sordo = true
        GuardNotice.show(app, datos("a", "red"))
        SordoAudioManager.sordo = false
        pasan(5)
        arranca()
        assertEquals(8, volumen())
        assertEquals(0, aviso("a")!!.flags and Notification.FLAG_ONLY_ALERT_ONCE)
        val hasta = aviso("a")!!.extras.getLong("saasdag.until")
        assertEquals("empieza de nuevo", android.os.SystemClock.elapsedRealtime() + 61_000L, hasta)
        pasan(20)
        assertEquals("una sola vez", hasta, aviso("a")!!.extras.getLong("saasdag.until"))
        pasan(42)
        assertEquals(0, volumen())
    }

    // C30
    @Test
    fun c30SiElServicioFallaAlArrancarONuncaLlegaElVolumenVuelve() {
        GuardNotice.show(app, datos("a", "red")) // pedido y nunca llega
        olvidaLoPedido()
        assertEquals(roja, canal("a"))
        pasan(62)
        assertEquals(1, volumen())
        nm.cancelAll()

        GuardNotice.show(app, datos("b", "red"))
        val i = generateSequence { shadowOf(app).nextStartedService }.first { it.component?.className == AlertSoundService::class.java.name }
        servicio = Robolectric.buildService(AlertSoundService::class.java, i).create()
        ServicioNegado.negar = true
        servicio!!.startCommand(0, 1)
        assertTrue(apagado())
        assertEquals(roja, canal("b"))
        assertEquals(8, volumen())
        pasan(62)
        assertEquals(1, volumen())
    }

    // C31
    @Test
    fun c31AlCambiarDeSalidaCadaUnaVuelveASuVolumen() {
        // Android guarda un volumen por salida; aquí se imita cambiando el número al cambiar de salida.
        salida(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER)
        llega("a", "red")
        assertEquals(8, volumen())
        salida(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER, AudioDeviceInfo.TYPE_WIRED_HEADSET)
        alarma(2) // los audífonos tenían 2
        pasan(1)
        assertEquals("en la salida nueva se vuelve a preguntar", 5, volumen())
        pasan(62)
        assertEquals(2, volumen())
        assertTrue("lo del altavoz sigue guardado", AlertVolume.held(app))
        salida(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER)
        alarma(8)
        AlertSound.release(app)
        assertEquals(1, volumen())
        assertFalse(AlertVolume.held(app))
    }

    // C31
    @Test
    fun c31SiElTelefonoLlevaUnSoloVolumenAlCambiarDeSalidaVuelveAlDeLaPersona() {
        val altavoz = intArrayOf(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER)
        val audifonos = intArrayOf(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER, AudioDeviceInfo.TYPE_WIRED_HEADSET)
        for ((antes, despues, mientras) in listOf(Triple(altavoz, audifonos, 5), Triple(audifonos, altavoz, 8))) {
            salida(*antes)
            llega("a", "red")
            salida(*despues)
            pasan(1)
            assertEquals("el mínimo de la salida nueva, desde el 1 de la persona", mientras, volumen())
            salida(*antes)
            pasan(1)
            salida(*despues)
            pasan(62)
            assertEquals(1, volumen())
            assertFalse(AlertVolume.held(app))
            nm.cancelAll()
            pasan(6)
        }
    }

    // C31
    @Test
    fun c31UnSoloVolumenYLaPersonaLoMovioOLaRojaTerminoAlCambiar() {
        val audifonos = intArrayOf(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER, AudioDeviceInfo.TYPE_WIRED_HEADSET)
        llega("a", "red")
        am.setStreamVolume(AudioManager.STREAM_ALARM, 3, 0)
        pasan(1)
        salida(*audifonos)
        pasan(5)
        assertEquals("lo movió ella: no se vuelve a subir", 3, volumen())
        pasan(60)
        assertEquals(3, volumen())
        assertFalse(AlertVolume.held(app))

        alarma(1)
        salida(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER)
        llega("b", "red")
        nm.cancel("alert:b".hashCode())
        salida(*audifonos)
        pasan(1)
        assertEquals("se conectan justo al terminar", 1, volumen())

        // Más de lo que pide la salida nueva: queda el de la persona, sin subir.
        alarma(6)
        salida(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER)
        llega("c", "red")
        assertEquals(8, volumen())
        salida(*audifonos)
        pasan(1)
        assertEquals(6, volumen())
        pasan(62)
        assertEquals(6, volumen())
    }

    // C4
    @Test
    fun c4AndroidTardaEnListarLaRojaYElVolumenNoSeDevuelveAlNacer() {
        ListaAtrasada.parar(nm)
        llega("a", "red")
        assertEquals(8, volumen())
        assertFalse(apagado())
        pasan(2)
        assertEquals("sigue contando como sonando", Tone.RED, AlertSound.playing(app))
        assertEquals(8, volumen())
        ListaAtrasada.alDia()
        pasan(57)
        assertEquals(8, volumen())
        pasan(3)
        assertEquals(1, volumen())
    }

    // C30
    @Test
    fun c30SiAndroidNuncaListaLaRojaElVolumenVuelve() {
        ListaAtrasada.parar(nm)
        llega("a", "red")
        pasan(6)
        assertEquals(1, volumen())
        assertTrue(apagado())
    }

    // C5
    @Test
    fun c5LaAbreAntesDeQueAndroidLaListe() {
        ListaAtrasada.parar(nm)
        llega("a", "red")
        AlertSound.seen(app, "a")
        assertEquals(1, volumen())
        assertNull(AlertSound.playing(app))
        assertTrue(apagado())
    }

    // C5
    @Test
    fun c5LaAbreYAndroidTardaEnQuitarlaDeLaLista() {
        llega("a", "red")
        ListaAtrasada.parar(nm)
        AlertSound.seen(app, "a")
        assertEquals(1, volumen())
        assertNull(AlertSound.playing(app))
        assertTrue(apagado())
    }

    // C34. También es el C14 de la-roja-suena-despues-de-un-panico.md: en Android 7 la sirena sí, la roja y la ronda no.
    @Test
    fun c34EnAndroid7LaRojaNoSeConfundeConLaSirena() {
        val real = Build.VERSION.SDK_INT
        ReflectionHelpers.setStaticField(Build.VERSION::class.java, "SDK_INT", 24)
        try {
            llega("a", "red")
            assertFalse(PanicAlarm.sounding(app))
            assertEquals(Tone.RED, AlertSound.playing(app))
            llega("b", "red")
            @Suppress("DEPRECATION")
            assertEquals("el siguiente suena", "android.resource://${app.packageName}/raw/alerta_roja", aviso("b")!!.sound.toString())
            PanicAlarm.stopAll(app)
            assertTrue("callar un pánico no la borra", aviso("a") != null && aviso("b") != null)
            RoundAlarm.show(app, mapOf("title" to "Ronda"))
            assertFalse("la ronda tampoco es la sirena", PanicAlarm.sounding(app))
            assertEquals(Tone.ROUND, AlertSound.playing(app))
            RoundAlarm.stop(app)
            pasan(62)
            assertEquals(1, volumen())
            enciendeLaSirena(app)
            assertEquals("y la sirena sí", Tone.SIREN, AlertSound.playing(app))
            PanicAlarm.stopAll(app)
            nm.notify(9, PanicNotice.build(app, mapOf("event_id" to "p"), "panic_alarm_fallback_v2"))
            assertEquals("también la de respaldo", Tone.SIREN, AlertSound.playing(app))
            PanicAlarm.stopAll(app)
            assertFalse(PanicAlarm.sounding(app))
        } finally {
            ReflectionHelpers.setStaticField(Build.VERSION::class.java, "SDK_INT", real)
        }
    }

    // C35
    @Test
    fun c35ElSosSinSalirSaleComoAlarmaYElAvisoFijoNo() {
        llega("n", "orange")
        pasan(30)
        PanicTrackStore.follow(app, "sos-1", "llave", "https://x", "k", System.currentTimeMillis())
        AlertSound.post(app, 7302, Tone.SOS, null) { it.setSmallIcon(1).setContentTitle("NO ha salido") }
        val n = nm.activeNotifications.first { it.id == 7302 }.notification
        assertEquals(Notification.CATEGORY_ALARM, n.category)
        assertEquals(AlertSoundRule.channel(Tone.SOS), n.channelId)
        assertEquals("en Android 7, como hoy", Notification.CATEGORY_SERVICE, AlertSoundRule.category(Tone.SOS, 24))
        val c = PanicTrackService.Companion
        val fijo = c.javaClass.getDeclaredMethod("buildNotification", Context::class.java).apply { isAccessible = true }.invoke(c, app) as Notification
        assertEquals(Notification.CATEGORY_SERVICE, fijo.category)
    }

    // C35
    @Test
    fun c35NadieMasEscribeLaCategoriaDeUnAviso() {
        assertNull(Regex("setCategory").find(File("src/main/kotlin/com/saasdag/saas_dag_app/GuardNotice.kt").readText()))
        assertEquals(1, Regex("setCategory").findAll(File("src/main/kotlin/com/saasdag/saas_dag_app/PanicTrackService.kt").readText()).count())
    }
}
