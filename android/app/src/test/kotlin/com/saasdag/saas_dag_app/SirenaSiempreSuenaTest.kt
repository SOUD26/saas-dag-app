package com.saasdag.saas_dag_app

import android.app.Application
import android.app.Notification
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Build
import android.os.Looper
import android.os.Vibrator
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
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ServiceController
import org.robolectric.annotation.Config
import org.robolectric.shadows.AudioDeviceInfoBuilder
import org.robolectric.shadows.ShadowMediaPlayer
import org.robolectric.shadows.ShadowPowerManager
import org.robolectric.shadows.ShadowSystemClock
import org.robolectric.util.ReflectionHelpers
import java.time.Duration

/**
 * La sirena del pánico nunca falla callada y devuelve el volumen. Casos C1 a C15 y C19 a C34 de
 * docs/disenos/la-sirena-nunca-falla-callada.md. El teléfono es simulado: si se oye de verdad se ve en el Redmi.
 */
@RunWith(RobolectricTestRunner::class)
@Config(
    sdk = [34], manifest = Config.NONE,
    shadows = [TelefonoConLlamadas::class, ServicioNegado::class, ListaAtrasada::class, SonidoDeLaSirena::class]
)
class SirenaSiempreSuenaTest {
    private val app: Application get() = RuntimeEnvironment.getApplication()
    private val nm get() = app.getSystemService(NotificationManager::class.java)
    private val am get() = app.getSystemService(AudioManager::class.java)
    private val vib get() = shadowOf(app.getSystemService(Vibrator::class.java))
    private var sirena: ServiceController<PanicAlarmService>? = null
    private var cuidador: ServiceController<AlertSoundService>? = null
    private val reproductores = mutableListOf<MediaPlayer>()
    private val respaldo = PanicAlarm.FALLBACK_CHANNEL
    private val normal = PanicAlarm.CHANNEL
    private val roja = AlertSoundRule.channel(Tone.RED)
    private val callada = AlertSoundRule.QUIET_CHANNEL
    private val ronda = 0x524f4e44

    @Before
    fun telefono() {
        ShadowMediaPlayer.setCreateListener { mp, _ -> reproductores += mp }
        PanicTrackStore.clear(app)
        // El contador del teléfono empieza de nuevo en cada prueba; lo último que se calló, también.
        for (f in listOf("quietedAt", "shownAt")) ReflectionHelpers.setStaticField(PanicAlarm::class.java, f, -1L)
        shadowOf(am).setStreamMaxVolume(10)
        am.ringerMode = AudioManager.RINGER_MODE_NORMAL
        am.mode = AudioManager.MODE_NORMAL
        am.setStreamVolume(AudioManager.STREAM_NOTIFICATION, 5, 0)
        nm.setInterruptionFilter(NotificationManager.INTERRUPTION_FILTER_ALL)
        shadowOf(nm).setNotificationsEnabled(true)
        PanicAlarm.ensureChannels(app)
        AlertSound.ensureChannels(app)
        pone(3)
    }

    @After
    fun fin() {
        SonidoDeLaSirena.falta = false
        ServicioNegado.negar = false
        SordoAudioManager.sordo = false
        am.mode = AudioManager.MODE_NORMAL
        PanicAlarm.stopAll(app)
        sirena?.destroy()
        cuidador?.destroy()
        PanicTrackStore.clear(app)
        nm.cancelAll()
        ListaAtrasada.olvidar(app)
        TelefonoConLlamadas.olvida()
        app.getSharedPreferences("alert_volume", 0).edit().clear().commit()
    }

    // ---- El teléfono ----

    private fun pone(v: Int) { am.setStreamVolume(AudioManager.STREAM_ALARM, v, 0); SordoAudioManager.puestos.clear() }
    private fun volumen() = am.getStreamVolume(AudioManager.STREAM_ALARM)
    private fun pasan(s: Long) { shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(s)); arrancan() }
    private fun salida(vararg tipos: Int) = shadowOf(am).setOutputDevices(tipos.map { AudioDeviceInfoBuilder.newBuilder().setType(it).build() })

    /** Lo que Android dice que suena como alarma. Con [avisa], además avisa que cambió. */
    private fun suenaComoAlarma(si: Boolean, avisa: Boolean = true) {
        val a = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build()
        shadowOf(am).setActivePlaybackConfigurationsFor(if (si) listOf(a) else emptyList(), avisa)
        shadowOf(Looper.getMainLooper()).idle()
    }

    /** Android no deja arrancar el servicio de la sirena; con [ninguno], tampoco el que cuida el volumen. */
    private fun sinServicio(ninguno: Boolean = false) = object : ContextWrapper(app) {
        override fun getApplicationContext(): Context = this
        override fun startForegroundService(service: Intent): ComponentName? {
            if (ninguno || service.component?.className == PanicAlarmService::class.java.name) throw IllegalStateException("no permitido")
            return super.startForegroundService(service)
        }
    }

    /** Android arranca lo que se haya pedido. */
    private fun arrancan() {
        while (true) {
            val i = shadowOf(app).nextStartedService ?: return
            when (i.component?.className) {
                PanicAlarmService::class.java.name -> {
                    val s = sirena ?: Robolectric.buildService(PanicAlarmService::class.java).create().also { sirena = it }
                    s.get().onStartCommand(i, 0, 1)
                }
                AlertSoundService::class.java.name -> {
                    cuidador?.destroy()
                    cuidador = Robolectric.buildService(AlertSoundService::class.java, i).create().startCommand(0, 1)
                }
            }
            shadowOf(Looper.getMainLooper()).idle()
        }
    }

    private fun datos(e: String) = mapOf("event_id" to e, "sender_name" to "Beto", "site_name" to "Casa")
    private fun panico(e: String = "p", c: Context = app) { PanicAlarm.show(c, datos(e)); arrancan() }

    private fun callan(como: () -> Unit = { PanicAlarm.stopAll(app) }) {
        como()
        if (shadowOf(app).nextStoppedService != null) apagan()
    }

    private fun apagan() { sirena?.destroy(); sirena = null }

    /** Android cierra la app con la sirena sonando: queda lo guardado, y de la memoria nada. */
    private fun muereLaApp() {
        reproductores.forEach { it.release() }
        reproductores.clear()
        shadowOf(Looper.getMainLooper()).pause()
        Robolectric.flushForegroundThreadScheduler()
        ReflectionHelpers.setStaticField(PanicAlarmService::class.java, "on", null)
        runCatching { ReflectionHelpers.setStaticField(AlertVolume::class.java, "insisting", false) }
        sirena = null
        nm.cancelAll()
        ListaAtrasada.alDia()
    }

    private fun alerta(id: String, sev: String) {
        GuardNotice.show(app, mapOf("kind" to "alert", "key" to "alert:$id", "alert_id" to id, "title" to "Alerta $id", "body" to "Casa", "sev" to sev))
        arrancan()
    }

    private fun llegaRonda() { GuardNotice.show(app, mapOf("kind" to "patrol_alarm", "title" to "RONDA NO HECHA", "body" to "Casa")); arrancan() }
    private fun canal(id: String) = nm.activeNotifications.firstOrNull { it.id == "alert:$id".hashCode() }?.notification?.channelId
    private fun canalRonda() = nm.activeNotifications.firstOrNull { it.id == ronda }?.notification?.channelId
    private fun panicos() = nm.activeNotifications.filter { PanicAlarm.isSiren(it.notification) }
    private fun aviso() = panicos().single()
    private fun insiste(n: Notification) = n.flags and Notification.FLAG_INSISTENT != 0
    private fun seOye() = reproductores.count { shadowOf(it).state == ShadowMediaPlayer.State.STARTED }
    private fun cuenta() = AlertSound.playing(app) == Tone.SIREN
    private fun esElRespaldo() { assertEquals(respaldo, aviso().notification.channelId); assertTrue(insiste(aviso().notification)) }
    private fun muere(que: Int) { shadowOf(reproductores.last()).invokeErrorListener(que, 0); arrancan() }

    // ---- Regla 2: si no puede sonar ----

    // C1
    @Test
    fun c1ElReproductorNoArrancaYSuenaElRespaldo() {
        SonidoDeLaSirena.falta = true
        panico()
        assertEquals(0, seOye())
        esElRespaldo()
        assertTrue(vib.isVibrating && cuenta())
        assertEquals(10, volumen())
        callan()
        assertTrue(panicos().isEmpty())
        assertFalse(vib.isVibrating || cuenta())
        assertEquals(3, volumen())
    }

    // C2
    @Test
    fun c2SiMuereElAudioDeAndroidSeRehaceEnElActo() {
        for (que in listOf(MediaPlayer.MEDIA_ERROR_SERVER_DIED, MediaPlayer.MEDIA_ERROR_UNKNOWN)) {
            panico()
            muere(que)
            assertEquals("otro reproductor, sin respaldo", 1, seOye())
            assertEquals(normal, aviso().notification.channelId)
            muere(que)
            assertEquals("vuelve a morir: ya no se insiste", 0, seOye())
            esElRespaldo()
            assertTrue(cuenta())
            callan()
        }
    }

    // C2
    @Test
    fun c2SiMuereYNoArrancaSuenaElRespaldo() {
        panico()
        SonidoDeLaSirena.falta = true
        muere(MediaPlayer.MEDIA_ERROR_SERVER_DIED)
        assertEquals(0, seOye())
        esElRespaldo()
        assertTrue(cuenta())
    }

    // C3
    @Test
    fun c3AlRepetirseOColgarVuelveElReproductorYQuedaUnaSola() {
        val vuelve = mapOf<String, () -> Unit>(
            "se repite" to { panico() },
            "entra otro" to { panico("q") },
            "cuelgan" to {
                TelefonoConLlamadas.pasaA(am, AudioManager.MODE_IN_CALL)
                TelefonoConLlamadas.pasaA(am, AudioManager.MODE_NORMAL)
                pasan(1)
            },
        )
        for ((caso, como) in vuelve) {
            SonidoDeLaSirena.falta = true
            panico()
            esElRespaldo()
            SonidoDeLaSirena.falta = false
            como()
            assertEquals(caso, 1, seOye())
            assertEquals(caso, normal, aviso().notification.channelId)
            assertFalse(caso, insiste(aviso().notification))
            callan()
            assertEquals(0, seOye())
        }
    }

    // C4
    @Test
    fun c4AndroidLaArrancaYNoLaDejaALaVista() {
        ServicioNegado.negar = true
        panico()
        esElRespaldo()
        assertTrue(cuenta())
        assertEquals(10, volumen())
        assertTrue("el servicio se apaga", shadowOf(sirena!!.get()).isStoppedBySelf)
        sirena!!.destroy()
        sirena = null
        assertTrue("y el respaldo sigue", cuenta())
        esElRespaldo()
        callan()
        assertTrue(panicos().isEmpty())
        assertEquals(3, volumen())
    }

    // C5
    @Test
    fun c5SinRespaldoSeIntentaCadaCincoSegundosHastaQueSuene() {
        val sinAvisos = listOf<(Boolean) -> Unit>(
            { shadowOf(nm).setNotificationsEnabled(!it) },
            { nm.getNotificationChannel(respaldo).importance = if (it) NotificationManager.IMPORTANCE_NONE else NotificationManager.IMPORTANCE_HIGH },
        )
        for (apagar in sinAvisos) {
            apagar(true)
            SonidoDeLaSirena.falta = true
            panico()
            assertEquals(0, seOye())
            assertTrue(vib.isVibrating)
            pasan(6)
            assertEquals(0, seOye())
            SonidoDeLaSirena.falta = false
            pasan(5)
            assertEquals(1, seOye())
            assertTrue(cuenta())
            assertEquals(10, volumen())
            callan()
            SonidoDeLaSirena.falta = true
            panico()
            callan()
            SonidoDeLaSirena.falta = false
            pasan(12)
            assertEquals("callada, no se intenta", 0, seOye())
            apagar(false)
        }
    }

    // C5
    @Test
    fun c5ConRespaldoElReproductorNoSeReintentaPorReloj() {
        SonidoDeLaSirena.falta = true
        panico()
        suenaComoAlarma(true)
        SonidoDeLaSirena.falta = false
        pasan(20)
        assertEquals(0, seOye())
        esElRespaldo()
    }

    // ---- Regla 1: el volumen ----

    // C6
    @Test
    fun c6SubeAlMaximoYVuelveAlSuyoPorCadaForma() {
        val formas = mapOf<String, () -> Unit>(
            "atiende o la calla" to { PanicAlarm.stopAll(app) },
            "solo callar" to { PanicAnswerRun.hushed(app) },
            "lo atiende otro" to { PanicAnswerRun.happened(app, datos("p") + ("attended_name" to "Ana"), PanicAnswer.Fact.OTHER) },
            "se cierra" to { PanicAnswerRun.happened(app, datos("p"), PanicAnswer.Fact.CLOSED) },
            "Android apaga el servicio" to { apagan() },
        )
        for (suyo in listOf(0, 3, 10)) for ((forma, como) in formas) {
            pone(suyo)
            panico()
            assertEquals("$forma, $suyo", 10, volumen())
            pasan(3)
            callan(como)
            assertEquals("$forma, $suyo", suyo, volumen())
            assertFalse("nada quedó guardado", AlertVolume.held(app))
            nm.cancelAll()
            pasan(6)
        }
    }

    // C7
    @Test
    fun c7SiLeBajanElVolumenVuelveASubir() {
        panico()
        am.setStreamVolume(AudioManager.STREAM_ALARM, 1, 0)
        pasan(1)
        assertEquals(10, volumen())
        am.setStreamVolume(AudioManager.STREAM_ALARM, 0, 0)
        pasan(1)
        assertEquals(10, volumen())
        am.setStreamVolume(AudioManager.STREAM_ALARM, 5, 0)
        callan()
        assertEquals("aunque lo tocara un instante antes", 3, volumen())
    }

    // C8
    @Test
    fun c8DosPanicosOUnoRepetidoVuelvenAlDeAntesDelPrimero() {
        for (segundo in listOf("p", "q")) {
            panico("p")
            am.setStreamVolume(AudioManager.STREAM_ALARM, 6, 0)
            panico(segundo)
            assertEquals(10, volumen())
            pasan(2)
            callan()
            assertEquals(3, volumen())
        }
    }

    // C9
    @Test
    fun c9ElRespaldoSinServicioSubeAntesDeSonarYSeDevuelve() {
        SordoAudioManager.barra = { panicos().size }
        panico(c = sinServicio())
        esElRespaldo()
        assertEquals("primero sube y después sale el aviso", listOf(10 to 0), SordoAudioManager.puestos)
        am.setStreamVolume(AudioManager.STREAM_ALARM, 2, 0)
        pasan(1)
        assertEquals("lo cuida AlertSoundService", 10, volumen())
        assertEquals("La sirena de pánico está sonando. Al callarla, el volumen vuelve a como estaba.",
            shadowOf(cuidador!!.get()).lastForegroundNotification.extras.getString(Notification.EXTRA_TITLE))
        callan()
        assertEquals(3, volumen())
        assertTrue(panicos().isEmpty())
    }

    // C10
    @Test
    fun c10SeCallaLaSirenaYLaRojaSigue() {
        alerta("a", "red")
        assertEquals(8, volumen())
        panico()
        assertEquals(10, volumen())
        pasan(5)
        callan()
        assertEquals("baja al de la roja", 8, volumen())
        pasan(60)
        assertEquals(3, volumen())
    }

    // C10
    @Test
    fun c10SiLoMovioDuranteLaRojaElSuyoEsEse() {
        alerta("a", "red")
        am.setStreamVolume(AudioManager.STREAM_ALARM, 5, 0)
        pasan(1)
        panico()
        assertEquals(10, volumen())
        pasan(2)
        callan()
        assertEquals("a la roja no se le vuelve a subir", 5, volumen())
        pasan(60)
        assertEquals(5, volumen())
        assertFalse(AlertVolume.held(app))
    }

    // C11
    @Test
    fun c11LaRojaTerminaMientrasSuenaLaSirena() {
        alerta("a", "red")
        panico()
        pasan(70)
        assertEquals(10, volumen())
        callan()
        assertEquals(3, volumen())
    }

    // C12
    @Test
    fun c12AndroidCierraLaApp() {
        panico()
        muereLaApp()
        assertEquals(10, volumen())
        panico() // Android la revive
        callan()
        assertEquals("la revive", 3, volumen())

        panico()
        muereLaApp()
        AlertSound.release(app) // abre la app
        assertEquals("no la revive", 3, volumen())

        panico()
        muereLaApp()
        am.setStreamVolume(AudioManager.STREAM_ALARM, 6, 0)
        AlertSound.release(app)
        assertEquals("entretanto lo movió ella", 6, volumen())
        assertFalse(AlertVolume.held(app))
    }

    // C13
    @Test
    fun c13CambiaDeSalidaYCadaUnaVuelveALoSuyo() {
        for (altavoz in listOf(3, 10)) { // en el máximo, las dos salidas quedan en el mismo número
            pone(altavoz)
            salida(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER)
            panico()
            pasan(1)
            salida(AudioDeviceInfo.TYPE_WIRED_HEADPHONES)
            am.setStreamVolume(AudioManager.STREAM_ALARM, 5, 0) // el de los audífonos
            pasan(1)
            assertEquals("al máximo, también con audífonos", 10, volumen())
            salida(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER)
            pasan(1)
            callan()
            assertEquals(altavoz, volumen())
            pasan(1)
            AlertSound.release(app)
            assertEquals("el altavoz no recibe lo de los audífonos", altavoz, volumen())
            salida(AudioDeviceInfo.TYPE_WIRED_HEADPHONES)
            am.setStreamVolume(AudioManager.STREAM_ALARM, 10, 0) // como quedaron
            AlertSound.release(app)
            assertEquals(5, volumen())
            assertFalse(AlertVolume.held(app))
        }
    }

    // C14
    @Test
    fun c14AndroidNoHaceCasoAlSubir() {
        SordoAudioManager.sordo = true
        panico()
        assertEquals(3, volumen())
        pasan(3)
        assertTrue("lo guardado sigue", AlertVolume.held(app))
        SordoAudioManager.sordo = false
        pasan(1)
        assertEquals(10, volumen())
        callan()
        assertEquals(3, volumen())
    }

    // C15
    @Test
    fun c15EnSilencioTotalElVolumenNoSeToca() {
        nm.setInterruptionFilter(NotificationManager.INTERRUPTION_FILTER_NONE)
        panico()
        pasan(3)
        callan()
        assertTrue(SordoAudioManager.puestos.isEmpty())
        assertEquals(3, volumen())
    }

    // C19
    @Test
    fun c19ReinicioOActualizacionConElVolumenSubido() {
        for (accion in listOf(Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED)) {
            panico()
            muereLaApp()
            BeatReceiver().onReceive(app, Intent(accion))
            assertEquals(accion, 3, volumen())

            panico()
            muereLaApp()
            SordoAudioManager.sordo = true
            BeatReceiver().onReceive(app, Intent(accion))
            assertEquals(10, volumen())
            assertTrue("lo guardado sigue", AlertVolume.held(app))
            SordoAudioManager.sordo = false
            AlertSound.release(app)
            assertEquals(3, volumen())

            panico()
            muereLaApp()
            am.setStreamVolume(AudioManager.STREAM_ALARM, 6, 0)
            BeatReceiver().onReceive(app, Intent(accion))
            assertEquals("lo movió ella", 6, volumen())
            pone(3)
        }
    }

    // C20
    @Test
    fun c20AndroidNoHaceCasoAlDevolver() {
        fun callanSordo() { panico(); SordoAudioManager.sordo = true; callan(); assertNull("el servicio se apaga igual", sirena); assertFalse(cuenta()) }
        callanSordo()
        SordoAudioManager.sordo = false
        pasan(1)
        assertEquals("una mirada más al segundo", 3, volumen())
        assertFalse(AlertVolume.held(app))

        callanSordo()
        SordoAudioManager.sordo = false
        am.setStreamVolume(AudioManager.STREAM_ALARM, 3, 0)
        pasan(1)
        assertFalse(AlertVolume.held(app))

        callanSordo()
        SordoAudioManager.sordo = false
        am.setStreamVolume(AudioManager.STREAM_ALARM, 7, 0)
        pasan(1)
        assertEquals("en ese segundo lo movió ella", 7, volumen())
        assertFalse(AlertVolume.held(app))
        pone(3)

        val volver = listOf<() -> Unit>({ AlertSound.release(app) }, { alerta("n", "orange") })
        for (como in volver) {
            callanSordo()
            pasan(5)
            assertEquals(10, volumen())
            assertTrue("no se borra", AlertVolume.held(app))
            assertNull("ningún servicio cuidando", shadowOf(app).nextStartedService)
            SordoAudioManager.sordo = false
            pasan(5)
            assertEquals("una sola mirada", 10, volumen())
            como()
            assertEquals(3, volumen())
        }
    }

    // C21
    @Test
    fun c21SeDevuelveAntesDeApagarElServicio() {
        val alApagar = mutableListOf<Int>()
        val c = object : ContextWrapper(app) {
            override fun getApplicationContext(): Context = this
            override fun stopService(name: Intent?): Boolean { alApagar += volumen(); return super.stopService(name) }
        }
        panico()
        callan { PanicAnswerRun.happened(c, datos("p") + ("attended_name" to "Ana"), PanicAnswer.Fact.OTHER) }
        panico()
        callan { PanicAnswerRun.hushed(c) }
        assertEquals(listOf(3, 3), alApagar)
    }

    // ---- El respaldo se mira ----

    // C22
    @Test
    fun c22RespaldoConAlarmaEnCero() {
        pone(0)
        SonidoDeLaSirena.falta = true
        SordoAudioManager.sordo = true
        panico()
        esElRespaldo()
        assertFalse("en cero no cuenta", cuenta())
        alerta("a", "red")
        assertEquals(roja, canal("a"))
        AlertSound.cancel(app, "alert:a".hashCode())
        val mudo = aviso().id
        SordoAudioManager.sordo = false
        pasan(1)
        assertEquals(10, volumen())
        assertNotEquals("se vuelve a poner para que Android lo toque", mudo, aviso().id)
        assertTrue(cuenta())
        suenaComoAlarma(true)
        val suena = aviso().id
        pasan(15)
        assertEquals("una sola vez", suena, aviso().id)
        esElRespaldo()
        callan()
        assertEquals(0, volumen())
    }

    // C23: lo cortan la barra desplegada y el aviso con sonido de otra app. Para la app es lo mismo: dejó de sonar.
    @Test
    fun c23SiLoCortanVuelveASonarEnElActo() {
        for (puerta in listOf("reproductor", "servicio")) {
            SonidoDeLaSirena.falta = true
            panico(c = if (puerta == "servicio") sinServicio() else app)
            suenaComoAlarma(true)
            val antes = aviso().id
            suenaComoAlarma(false) // sin que pase ni un segundo
            assertNotEquals(puerta, antes, aviso().id)
            esElRespaldo()
            // No se oyó: el siguiente intento es a los 5 segundos, no antes.
            val segundo = aviso().id
            pasan(4)
            assertEquals(puerta, segundo, aviso().id)
            assertFalse("$puerta: no se oye, no cuenta", cuenta())
            pasan(1)
            assertNotEquals(puerta, segundo, aviso().id)
            suenaComoAlarma(true)
            // En una llamada Android lo calla: no se toca hasta colgar.
            val tercero = aviso().id
            TelefonoConLlamadas.pasaA(am, AudioManager.MODE_IN_CALL)
            suenaComoAlarma(false)
            pasan(12)
            assertEquals(puerta, tercero, aviso().id)
            TelefonoConLlamadas.pasaA(am, AudioManager.MODE_NORMAL)
            assertNotEquals(puerta, tercero, aviso().id)
            suenaComoAlarma(true)
            callan()
            suenaComoAlarma(false)
            pasan(12)
            assertTrue("$puerta: callada, no vuelve", panicos().isEmpty())
            cuidador?.destroy()
            cuidador = null
        }
    }

    // C24
    @Test
    fun c24NiReproductorNiRespaldo() {
        nm.getNotificationChannel(respaldo).importance = NotificationManager.IMPORTANCE_NONE
        SonidoDeLaSirena.falta = true
        panico()
        assertFalse(cuenta())
        assertEquals("el volumen es el de la persona", 3, volumen())
        assertTrue("sigue habiendo un pánico sin callar", PanicAlarm.ringsFor("p"))
        assertEquals("el aviso se ve", normal, aviso().notification.channelId)
        alerta("a", "red")
        assertEquals(roja, canal("a"))
        assertEquals(8, volumen())
        llegaRonda() // C32: sin ninguna sirena que pueda sonar, la ronda suena
        assertEquals(RoundAlarm.CHANNEL, canalRonda())
        RoundAlarm.stop(app)
        app.getSystemService(Vibrator::class.java).cancel() // la de la roja la reemplazó y terminó
        pasan(62)
        assertEquals(3, volumen())
        assertTrue("sigue vibrando por el pánico", vib.isVibrating)
        nm.getNotificationChannel(respaldo).importance = NotificationManager.IMPORTANCE_HIGH
    }

    // C25
    @Test
    fun c25UnoPorElRespaldoYOtroPorElReproductor() {
        panico("p", sinServicio())
        esElRespaldo()
        panico("q")
        assertEquals(1, seOye())
        assertEquals("los dos a la vista", 2, panicos().size)
        assertTrue("suena uno solo", panicos().none { insiste(it.notification) || it.notification.channelId == respaldo })
        assertNotNull("y se puede abrir", panicos().first { it.notification.channelId == PanicAlarm.QUIET_CHANNEL }.notification.contentIntent)
        // Con el reproductor sonando no se pone otro de respaldo.
        panico("r", sinServicio())
        assertEquals(3, panicos().size)
        assertTrue(panicos().none { it.notification.channelId == respaldo })
        callan()
        assertTrue(panicos().isEmpty())
        assertEquals(0, seOye())
        assertEquals(3, volumen())
    }

    // C26
    @Test
    fun c26SinNingunServicioMiraElRelojDeLaApp() {
        val c = sinServicio(ninguno = true)
        panico(c = c)
        assertEquals(10, volumen())
        suenaComoAlarma(true)
        am.setStreamVolume(AudioManager.STREAM_ALARM, 1, 0)
        pasan(1)
        assertEquals(10, volumen())
        am.setStreamVolume(AudioManager.STREAM_ALARM, 1, 0)
        val pantalla = object : PanicAnswerRun.Screen {
            override val event = "p"
            override fun changed() = Unit
            override fun quit() = Unit
        }
        PanicAnswerRun.shows(c, pantalla)
        assertEquals("al aparecer la pantalla roja, en el acto", 10, volumen())
        PanicAnswerRun.hides(pantalla)
        callan()
        assertEquals(3, volumen())
        pasan(5)
        assertEquals(3, volumen())
    }

    // C27
    @Test
    fun c27SiAndroidTocariaUnAvisoLoDiceUnaSola() {
        val quitar = mapOf<String, (Boolean, String) -> Unit>(
            "permiso" to { no, _ -> shadowOf(nm).setNotificationsEnabled(!no) },
            "canal apagado" to { no, id -> nm.getNotificationChannel(id).importance = if (no) NotificationManager.IMPORTANCE_NONE else NotificationManager.IMPORTANCE_HIGH },
            "importancia baja" to { no, id -> nm.getNotificationChannel(id).importance = if (no) NotificationManager.IMPORTANCE_LOW else NotificationManager.IMPORTANCE_HIGH },
            "silencio total" to { no, _ -> nm.setInterruptionFilter(if (no) NotificationManager.INTERRUPTION_FILTER_NONE else NotificationManager.INTERRUPTION_FILTER_ALL) },
        )
        for ((caso, quita) in quitar) {
            for (id in listOf(respaldo, roja)) {
                assertTrue(caso, AlertSound.canRing(app, id))
                quita(true, id)
                assertFalse("$caso, $id", AlertSound.canRing(app, id))
                quita(false, id)
            }
            // La roja le pregunta a ella: no sube nada.
            quita(true, roja)
            alerta("a", "red")
            assertTrue(caso, SordoAudioManager.puestos.isEmpty())
            quita(false, roja)
            AlertSound.cancel(app, "alert:a".hashCode())
            // Y la de respaldo también.
            quita(true, respaldo)
            panico(c = sinServicio())
            assertFalse(caso, PanicAlarm.standing(app))
            assertTrue(caso, SordoAudioManager.puestos.isEmpty())
            assertTrue(caso, panicos().none { it.notification.channelId == respaldo })
            quita(false, respaldo)
            callan()
        }
        assertFalse("un canal sin sonido", AlertSound.canRing(app, PanicAlarm.CHANNEL))
    }

    // C28
    @Test
    fun c28SiSeOyeSeContestaMirando() {
        panico(c = sinServicio())
        pasan(1)
        assertTrue("recién puesto", PanicAlarm.sounding(app))
        pasan(1)
        assertFalse("pasaron los 2 segundos y nada suena", PanicAlarm.sounding(app))
        TelefonoConLlamadas.pasaA(am, AudioManager.MODE_IN_CALL)
        assertTrue("en una llamada cuenta: vuelve al colgar", PanicAlarm.sounding(app))
        TelefonoConLlamadas.pasaA(am, AudioManager.MODE_NORMAL)
        suenaComoAlarma(true)
        pasan(3)
        assertTrue("Android dice que suena", PanicAlarm.sounding(app))
        suenaComoAlarma(false, avisa = false)
        assertFalse(PanicAlarm.sounding(app))
        alerta("a", "red")
        assertEquals(roja, canal("a"))
        suenaComoAlarma(true, avisa = false)
        assertFalse("lo que suena es nuestra roja", PanicAlarm.sounding(app))
        val antes = aviso().id
        pasan(30)
        assertEquals("se espera a que la roja termine", antes, aviso().id)
        suenaComoAlarma(false, avisa = false)
        pasan(32)
        assertNotEquals("y entonces vuelve", antes, aviso().id)
    }

    // ---- Avisos de Android, despierto y turno de audio ----

    // C29
    @Test
    fun c29AlColgarSeReaccionaConElAvisoDeAndroid() {
        TelefonoConLlamadas.pasaA(am, AudioManager.MODE_IN_CALL)
        panico()
        pasan(2)
        val antes = aviso().id
        TelefonoConLlamadas.pasaA(am, AudioManager.MODE_NORMAL)
        assertNotEquals("sin esperar al reloj", antes, aviso().id)
        callan()
        assertTrue("nadie se queda escuchando", TelefonoConLlamadas.nadieEscucha())
    }

    // C29
    @Test
    fun c29EnAndroid11AlColgarEnLaSiguienteMirada() {
        val real = Build.VERSION.SDK_INT
        ReflectionHelpers.setStaticField(Build.VERSION::class.java, "SDK_INT", 30)
        try {
            am.mode = AudioManager.MODE_IN_CALL
            panico()
            assertTrue("Android 11 no lo avisa", TelefonoConLlamadas.nadieEscucha())
            pasan(2)
            val antes = aviso().id
            am.mode = AudioManager.MODE_NORMAL
            pasan(1)
            assertNotEquals(antes, aviso().id)
            callan()
        } finally {
            ReflectionHelpers.setStaticField(Build.VERSION::class.java, "SDK_INT", real)
        }
    }

    // C30
    @Test
    fun c30NadieAtiendePorCuarentaMinutos() {
        panico()
        pasan(40 * 60)
        val despierto = ShadowPowerManager.getLatestWakeLock()
        assertTrue(despierto.isHeld)
        assertEquals(1, seOye())
        am.setStreamVolume(AudioManager.STREAM_ALARM, 1, 0)
        pasan(1)
        assertEquals(10, volumen())
        // Se renueva en cada mirada: si nadie mirara, se soltaría solo a los pocos segundos.
        ReflectionHelpers.setStaticField(PanicAlarmService::class.java, "on", null)
        assertTrue(shadowOf(despierto).timesHeld > 1000)
        sirena!!.destroy()
        assertFalse("al callarla se suelta", despierto.isHeld)
        sirena = null
    }

    // C31
    @Test
    fun c31PideElTurnoDeAudioYLoSuelta() {
        TelefonoConLlamadas.pasaA(am, AudioManager.MODE_IN_CALL)
        shadowOf(am).setNextFocusRequestResponse(AudioManager.AUDIOFOCUS_REQUEST_FAILED)
        panico()
        assertEquals("negado, suena igual", 1, seOye())
        shadowOf(am).setNextFocusRequestResponse(AudioManager.AUDIOFOCUS_REQUEST_GRANTED)
        val primero = shadowOf(am).lastAudioFocusRequest
        TelefonoConLlamadas.pasaA(am, AudioManager.MODE_NORMAL)
        val pedido = shadowOf(am).lastAudioFocusRequest
        assertTrue("al colgar se pide otra vez", pedido !== primero)
        val f: AudioFocusRequest = pedido.audioFocusRequest
        assertEquals(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT, f.focusGain)
        assertEquals(AudioAttributes.USAGE_ALARM, f.audioAttributes.usage)
        assertEquals(1, seOye())
        assertNull(shadowOf(am).lastAbandonedAudioFocusRequest)
        callan()
        assertEquals(f, shadowOf(am).lastAbandonedAudioFocusRequest)
    }

    // ---- Regla 3: la ronda respeta a la sirena ----

    private val puertas = mapOf<String, () -> Unit>("reproductor" to { panico() }, "respaldo" to { panico(c = sinServicio()) })

    // C32
    @Test
    fun c32LlegaUnaRondaConLaSirenaSonando() {
        for ((puerta, entra) in puertas) {
            entra()
            val antes = aviso().id
            llegaRonda()
            assertEquals("$puerta: se ve y no suena", callada, canalRonda())
            assertFalse(insiste(nm.activeNotifications.first { it.id == ronda }.notification))
            assertEquals("$puerta: no corta", antes, aviso().id)
            assertTrue(cuenta())
            callan()
            assertEquals("$puerta: al callar, suena", RoundAlarm.CHANNEL, canalRonda())
            val n = nm.activeNotifications.first { it.id == ronda }.notification
            assertTrue(insiste(n))
            assertNotNull("y se abre sola, como siempre", n.fullScreenIntent)
            assertEquals(Tone.ROUND, AlertSound.playing(app))
            RoundAlarm.stop(app)
            assertNull(canalRonda())
        }
    }

    // C32
    @Test
    fun c32LaSirenaPuestaQueNoSeOyeTambienHaceEsperarALaRonda() {
        assertEquals(AlertSoundRule.Out.WAIT, AlertSoundRule.out(Tone.ROUND, null, sosOpen = false, audible = true, siren = true))
        assertEquals(AlertSoundRule.Out.SOUND, AlertSoundRule.out(Tone.ROUND, null, sosOpen = false, audible = true, siren = false))
        for ((puerta, entra) in puertas) {
            pone(0)
            SordoAudioManager.sordo = true
            entra()
            assertFalse("$puerta: en cero no se oye", cuenta())
            llegaRonda()
            assertEquals("$puerta: espera igual", callada, canalRonda())
            callan()
            assertEquals("$puerta: al callar, suena", RoundAlarm.CHANNEL, canalRonda())
            RoundAlarm.stop(app)
            SordoAudioManager.sordo = false
        }
    }

    // C33
    @Test
    fun c33SuenaUnaRondaYEntraLaSirena() {
        for ((puerta, entra) in puertas) {
            llegaRonda()
            assertEquals(Tone.ROUND, AlertSound.playing(app))
            pasan(10 * 60)
            SordoAudioManager.puestos.clear()
            entra()
            assertEquals(puerta, callada, canalRonda())
            assertTrue(cuenta())
            pasan(31) // más que las demás esperas no cuenta: la suya es de 30 minutos desde que llegó
            callan()
            assertEquals(puerta, RoundAlarm.CHANNEL, canalRonda())
            val queda = nm.activeNotifications.first { it.id == ronda }.notification.timeoutAfter
            assertEquals("$puerta: conserva su tope", 30 * 60_000L - 10 * 60_000L - 31_000L, queda)
            assertEquals(Tone.ROUND, AlertSound.playing(app))
            RoundAlarm.stop(app)

            llegaRonda()
            entra()
            RoundAlarm.stop(app) // la abrió
            callan()
            assertNull("$puerta: ya no vuelve", canalRonda())
            alerta("r$puerta", "red")
            assertEquals("callado el pánico, la roja suena", roja, canal("r$puerta"))
            pasan(70)
        }
    }

    // C34
    @Test
    fun c34LaVibracionDelPanicoVuelve() {
        SonidoDeLaSirena.falta = true
        shadowOf(nm).setNotificationsEnabled(false)
        PanicTrackStore.follow(app, "sos-1", "llave", "https://x", "k", System.currentTimeMillis())
        panico()
        alerta("a", "red") // con su SOS abierto solo vibra: reemplaza a la del pánico
        assertEquals("la de la alerta no se repite", -1, vib.repeat)
        pasan(AlertSoundRule.ORANGE_SECONDS + 2L)
        assertEquals("la del pánico, en bucle otra vez", 0, vib.repeat)
        assertTrue(vib.isVibrating)
    }
}
