package com.saasdag.saas_dag_app

import android.Manifest
import android.app.Application
import android.content.Context
import android.content.Intent
import android.location.LocationManager
import android.net.ConnectivityManager
import android.os.BatteryManager
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/**
 * Lo que se cambia en el teléfono en turno avisa al momento, sin la app de Flutter (aquí no existe: solo el servicio).
 * Con Android simulado: no reemplaza la prueba en el Redmi con la app cerrada de recientes.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class PhoneWatchTest {
    private val app: Application get() = RuntimeEnvironment.getApplication()
    private val lm get() = shadowOf(app.getSystemService(LocationManager::class.java))
    private val cm get() = app.getSystemService(ConnectivityManager::class.java)
    private var beats = 0
    private lateinit var watch: PhoneWatch

    @Before
    fun deTurno() {
        BeatStore.clearDuty(app)
        shadowOf(app).grantPermissions(Manifest.permission.ACCESS_FINE_LOCATION)
        lm.setLocationEnabled(true)
        switches(airplane = 0, data = 1, wifi = 1)
        watch = PhoneWatch(app) { beats++ }.also { it.start() }
        idle()
        beats = 0
    }

    @After
    fun fin() = watch.stop()

    private fun idle() = shadowOf(Looper.getMainLooper()).idle()
    private fun say(action: String) { app.sendBroadcast(Intent(action)); idle() }
    private fun switches(airplane: Int, data: Int, wifi: Int) {
        val r = app.contentResolver
        Settings.Global.putInt(r, Settings.Global.AIRPLANE_MODE_ON, airplane)
        Settings.Global.putInt(r, Settings.Global.WIFI_ON, wifi)
        shadowOf(app.getSystemService(android.telephony.TelephonyManager::class.java)).setDataEnabled(data == 1)
    }
    private fun lost() { val n = cm.activeNetwork!!; shadowOf(cm).setActiveNetworkInfo(null); callbacks { it.onLost(n) } }
    private fun back() {
        val i = org.robolectric.shadows.ShadowNetworkInfo.newInstance(android.net.NetworkInfo.DetailedState.CONNECTED, ConnectivityManager.TYPE_MOBILE, 0, true, true)
        shadowOf(cm).setActiveNetworkInfo(i)
        callbacks { it.onAvailable(cm.activeNetwork!!) }
    }
    private fun callbacks(f: (ConnectivityManager.NetworkCallback) -> Unit) = shadowOf(cm).networkCallbacks.toList().forEach(f)

    /** Pasan [min] minutos: se envejece lo anotado (el código usa la hora real). */
    private fun pass(min: Int) {
        val sp = app.getSharedPreferences("saasdag_beat", Context.MODE_PRIVATE)
        val e = sp.edit()
        for (k in listOf("failSince", "cutFrom", "cutOn", "cutTo", "lastTick", "offAt")) {
            val v = sp.getLong(k, 0L)
            if (v > 0L) e.putLong(k, v - min * 60_000L)
        }
        e.commit()
    }
    private fun reason(): String = BeatStore.power(app).optString("reason")

    @Test
    fun apagarElGpsAvisaYaYUnaSolaVez() {
        lm.setLocationEnabled(false)
        say(LocationManager.PROVIDERS_CHANGED_ACTION)
        say(LocationManager.MODE_CHANGED_ACTION) // Android repite el aviso por cada proveedor
        say(LocationManager.PROVIDERS_CHANGED_ACTION)
        assertEquals(1, beats)
        lm.setLocationEnabled(true)
        say(LocationManager.MODE_CHANGED_ACTION)
        assertEquals("al encenderlo también", 2, beats)
    }

    @Test
    fun quitarElPermisoDeUbicacionAvisaYa() {
        shadowOf(app).denyPermissions(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)
        val ops = app.getSystemService(android.app.AppOpsManager::class.java)
        shadowOf(ops).setMode(android.app.AppOpsManager.OPSTR_FINE_LOCATION, android.os.Process.myUid(), app.packageName, android.app.AppOpsManager.MODE_IGNORED)
        idle()
        assertEquals(1, beats)
    }

    @Test
    fun ahorroDeBateriaAvisaYaYViajaEnElLatido() {
        shadowOf(app.getSystemService(PowerManager::class.java)).setIsPowerSaveMode(true)
        say(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED)
        assertEquals(1, beats)
        assertEquals(true, PhoneReady.read(app)["power_save"])
    }

    @Test
    fun bateriaBajaAvisaYa() {
        say(Intent.ACTION_BATTERY_LOW)
        say(Intent.ACTION_BATTERY_LOW)
        assertEquals(1, beats)
    }

    @Test
    fun modoAvionQuedaAnotadoYSaleAlVolver() {
        switches(airplane = 1, data = 1, wifi = 0)
        lost()
        say(Intent.ACTION_AIRPLANE_MODE_CHANGED)
        assertEquals("sin internet no se intenta avisar", 0, beats)
        pass(18)
        switches(airplane = 0, data = 1, wifi = 1)
        say(Intent.ACTION_AIRPLANE_MODE_CHANGED)
        back()
        assertEquals("al volver la señal sale ya", 1, beats)
        val p = BeatStore.power(app)
        assertEquals("modo_avion", p.getString("reason"))
        assertTrue("trae desde cuándo y hasta cuándo", p.has("from") && p.has("to"))
    }

    @Test
    fun datosYWifiApagadosQuedaAnotado() {
        switches(airplane = 0, data = 0, wifi = 0)
        lost()
        pass(9)
        assertEquals("datos_apagados", reason())
    }

    @Test
    fun soloLosDatosApagadosQuedaAnotadoSinAcusar() {
        switches(airplane = 0, data = 0, wifi = 1) // el Wi-Fi encendido, pero sin ninguna red cerca
        lost()
        pass(9)
        assertEquals("sin_datos", reason())
        // Y si después sí corta a mano, manda eso.
        switches(airplane = 1, data = 0, wifi = 0)
        say(Intent.ACTION_AIRPLANE_MODE_CHANGED)
        pass(7)
        assertEquals("modo_avion", reason())
    }

    @Test
    fun perderLaCoberturaNoAcusaANadie() {
        lost()
        pass(9)
        assertEquals("sin_internet", reason())
        // Prueba a recuperar la señal con el modo avión unos segundos: sigue siendo la cobertura.
        switches(airplane = 1, data = 1, wifi = 0)
        say(Intent.ACTION_AIRPLANE_MODE_CHANGED)
        switches(airplane = 0, data = 1, wifi = 1)
        say(Intent.ACTION_AIRPLANE_MODE_CHANGED)
        pass(5)
        assertEquals("sin_internet", reason())
    }

    @Test
    fun quitarYPonerElModoAvionNoLoEsconde() {
        switches(airplane = 1, data = 1, wifi = 0)
        lost()
        pass(8)
        BeatStore.online(app) // lo quitó un segundo y lo volvió a poner antes de que saliera un latido
        BeatStore.offline(app, "modo_avion")
        pass(20)
        assertEquals("modo_avion", reason())
    }

    @Test
    fun modoAvionConWifiNoEsUnCorte() {
        switches(airplane = 1, data = 1, wifi = 2)
        say(Intent.ACTION_AIRPLANE_MODE_CHANGED)
        pass(9)
        assertEquals("", reason())
    }

    @Test
    fun loRecibidoPorElServidorSeOlvida() {
        switches(airplane = 1, data = 1, wifi = 0)
        lost()
        pass(9)
        BeatStore.delivered(app, "{}", stored = true, onDuty = true, at = System.currentTimeMillis())
        assertFalse(BeatStore.waiting(app))
        assertEquals("", reason())
    }

    @Test
    fun enchufadoAUnCargadorLentoEstaCargando() {
        app.sendStickyBroadcast(Intent(Intent.ACTION_BATTERY_CHANGED).putExtra(BatteryManager.EXTRA_PLUGGED, BatteryManager.BATTERY_PLUGGED_USB)
            .putExtra(BatteryManager.EXTRA_STATUS, BatteryManager.BATTERY_STATUS_NOT_CHARGING))
        assertEquals(true, PhoneReady.pluggedIn(app))
        app.sendStickyBroadcast(Intent(Intent.ACTION_BATTERY_CHANGED).putExtra(BatteryManager.EXTRA_PLUGGED, 0))
        assertEquals(false, PhoneReady.pluggedIn(app))
    }

    @Test
    fun fueraDeTurnoNoEscucha() {
        watch.stop()
        lm.setLocationEnabled(false)
        say(LocationManager.MODE_CHANGED_ACTION)
        assertEquals(0, beats)
    }
}
