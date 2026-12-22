package com.saasdag.saas_dag_app

import android.app.AlarmManager
import android.app.Application
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Looper
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowSystemClock
import java.time.Duration

/**
 * Android mató la app con un pánico sin salir y NO hay turno: ¿quién lo revive? (revisión del PR 188, falla 2).
 * Con Android simulado: no reemplaza la prueba en un teléfono (Xiaomi, modo dormido, forzar detención).
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class PanicLaneReviveTest {
    private val app: Application get() = RuntimeEnvironment.getApplication()

    /** Android niega arrancar un servicio en primer plano desde el fondo (Android 12 o más). */
    class SinServicio : Application() {
        override fun startForegroundService(service: Intent): ComponentName? = throw IllegalStateException("no permitido")
    }

    @Before
    fun sinTurno() {
        assertFalse(BeatStore.active(app))
        PanicLaneService.cancelAlarm(app) // las pruebas comparten proceso
    }

    private fun pending(ageMs: Long = 0L) {
        PanicLaneStore.configure(app, "http://127.0.0.1:9", "clave", "llave", "guarda-a") // nadie contesta en ese puerto
        PanicLaneStore.add(app, JSONObject().put("id", "p").put("pressed_at", System.currentTimeMillis() - ageMs))
    }

    private fun receive(action: String) {
        app.registerReceiver(BeatReceiver(), IntentFilter(action), Context.RECEIVER_NOT_EXPORTED)
        app.sendBroadcast(Intent(action))
        shadowOf(Looper.getMainLooper()).idle()
    }

    private fun laneStarted() = generateSequence { shadowOf(app).nextStartedService }
        .any { it.component?.className == PanicLaneService::class.java.name }

    private fun alarms() = shadowOf(app.getSystemService(AlarmManager::class.java)).scheduledAlarms.size

    private fun waitFor(what: String, ok: () -> Boolean) {
        val until = System.nanoTime() + 10_000_000_000L
        while (!ok()) {
            assertTrue("no pasó en 10 s: $what", System.nanoTime() < until)
            Thread.sleep(20)
        }
    }

    @Test
    fun laAlarmaDeGuardiaNoSaltaElPánico() {
        pending()
        receive(BeatReceiver.ACTION_WATCHDOG)
        assertTrue(laneStarted())
    }

    @Test
    fun alEncenderElTeléfonoRevive() {
        pending()
        receive(Intent.ACTION_BOOT_COMPLETED)
        assertTrue(laneStarted())
        assertEquals(1, alarms())
    }

    @Test
    fun laAlarmaPropiaReviveElCarrilYVuelveAQuedarPuesta() {
        pending()
        receive(BeatReceiver.ACTION_PANIC)
        assertTrue(laneStarted())
        assertEquals(1, alarms())
    }

    @Test
    fun elServicioTrabajandoDejaSuAlarmaPuesta() {
        pending()
        val service = Robolectric.buildService(PanicLaneService::class.java).create().startCommand(0, 1)
        waitFor("alarma del carril") { alarms() == 1 }
        service.destroy()
    }

    @Test
    @Config(application = SinServicio::class)
    fun siAndroidNoDejaArrancarElServicioLaAlarmaTrabajaSinÉl() {
        pending()
        receive(BeatReceiver.ACTION_PANIC)
        waitFor("intento de envío") { PanicLaneStore.get(app, "p")!!.optLong("tried_at") > 0L }
        assertEquals(1, alarms())
        ShadowSystemClock.advanceBy(Duration.ofSeconds(30)) // termina su rato de trabajo
    }

    @Test
    fun loQueYaTerminóNiReviveNiDejaAlarma() {
        pending(ageMs = 13 * 3600_000L)
        receive(BeatReceiver.ACTION_PANIC)
        assertFalse(laneStarted())
        assertEquals(0, alarms())
    }
}
