package com.saasdag.saas_dag_app

import android.Manifest
import android.app.Application
import android.app.Notification
import android.app.NotificationManager
import android.content.Intent
import android.location.LocationManager
import android.os.Looper
import android.provider.Settings
import com.saasdag.saas_dag_app.DutyNoticeRule.Go
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** La notificación fija dice lo que pasa ahora. Casos C12 a C15, C33, C40, C44, C46 y C47 de docs/disenos/avisos-de-las-pruebas-6-y-7.md. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class DutyNoticeTest {
    private val app: Application get() = RuntimeEnvironment.getApplication()
    private val lm get() = shadowOf(app.getSystemService(LocationManager::class.java))
    private val at = System.currentTimeMillis()

    @Before
    fun deTurno() {
        shadowOf(app).grantPermissions(Manifest.permission.ACCESS_FINE_LOCATION)
        lm.setLocationEnabled(true)
        BeatStore.setActive(app, "Casa")
    }

    @After
    fun fin() = BeatStore.clearDuty(app)

    private fun texto(n: Notification) = n.extras.getCharSequence(Notification.EXTRA_TEXT).toString()
    private fun abre(n: Notification): Intent = shadowOf(n.contentIntent).savedIntent
    private fun sinPermiso() =
        shadowOf(app).denyPermissions(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)

    // C12
    @Test
    fun c12UbicacionApagadaLoDiceYLlevaASusAjustes() {
        lm.setLocationEnabled(false)
        val n = DutyNotice.build(app, "Casa", at)
        assertEquals("Ubicación apagada. Toque para activarla.", texto(n))
        assertEquals(Settings.ACTION_LOCATION_SOURCE_SETTINGS, abre(n).action)
        lm.setLocationEnabled(true)
        val otra = DutyNotice.build(app, "Casa", at)
        assertTrue(texto(otra).startsWith("Último reporte: "))
        assertEquals(MainActivity::class.java.name, abre(otra).component?.className)
    }

    // C12
    @Test
    fun c12SeRepintaAlMomentoConLaAppCerrada() {
        val s = Robolectric.buildService(DutyService::class.java, Intent().putExtra(DutyService.EXTRA_SITE, "Casa")).create().startCommand(0, 1)
        try {
            shadowOf(Looper.getMainLooper()).idle()
            lm.setLocationEnabled(false)
            app.sendBroadcast(Intent(LocationManager.MODE_CHANGED_ACTION))
            shadowOf(Looper.getMainLooper()).idle()
            val n = app.getSystemService(NotificationManager::class.java).activeNotifications.first { it.id == DutyService.NOTIF_ID }.notification
            assertEquals("Ubicación apagada. Toque para activarla.", texto(n))
        } finally {
            s.destroy()
        }
    }

    // C13
    @Test
    fun c13SinPermisoLoDiceAunqueAdemasEsteApagada() {
        sinPermiso()
        lm.setLocationEnabled(false)
        val n = DutyNotice.build(app, "Casa", at)
        assertEquals("Falta el permiso de ubicación. Toque para darlo.", texto(n))
        assertEquals(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, abre(n).action)
        assertEquals("package:${app.packageName}", abre(n).dataString)
    }

    // C14
    @Test
    fun c14LaLlaveRechazadaMandaSobreLoDemas() {
        val n = DutyNoticeRule.of(authBad = true, hasLocation = false, gpsOn = false, lastReport = "09:46")
        assertEquals(DutyNoticeRule.Notice("Abra la app: hay que volver a entrar para seguir reportando.", Go.APP), n)
    }

    // C15
    @Test
    fun c15UnSoloPunto() {
        fun con(hora: String?) = DutyNoticeRule.of(authBad = false, hasLocation = true, gpsOn = true, lastReport = hora).text
        assertEquals("Último reporte: 9:46 a.m. Toque para abrir.", con("9:46 a.m."))
        assertEquals("Último reporte: 9:46 AM. Toque para abrir.", con("9:46 AM"))
        assertEquals("Último reporte: 09:46. Toque para abrir.", con("09:46"))
        assertEquals("SaaS-DAG está al pendiente. Toque para abrir.", con(null))
    }

    // C33
    @Test
    fun c33AlRevivirSinPermisoArrancaConSuTexto() {
        sinPermiso()
        val s = Robolectric.buildService(DutyService::class.java, Intent()).create().startCommand(0, 1)
        try {
            assertEquals("Falta el permiso de ubicación. Toque para darlo.", texto(shadowOf(s.get()).lastForegroundNotification))
        } finally {
            s.destroy()
        }
    }

    private fun contesta(body: String) = BeatStore.delivered(app, body, stored = false, onDuty = false, at = at)

    // C40
    @Test
    fun c40LaMarcaQuedaHastaQueSeEnciende() {
        assertEquals(0L, BeatStore.endedAt(app))
        contesta("""{"ok":true,"stored":false,"off_turn":true}""")
        DutyService.endedByServer(app)
        val marca = BeatStore.endedAt(app)
        assertTrue(marca >= at)
        DutyService.stop(app) // la app también lo apaga: eso no la borra
        assertEquals(marca, BeatStore.endedAt(app))
        // Vive en el archivo del teléfono, no en la memoria de la app.
        assertEquals(marca, app.getSharedPreferences("saasdag_beat", 0).getLong("endedAt", 0L))
        BeatStore.setActive(app, "Casa")
        assertEquals(0L, BeatStore.endedAt(app))
    }

    // C40
    @Test
    fun c40ElPuestoLoRecibioElRelevoTambienMarca() {
        contesta("""{"ok":true,"stored":true,"on_post":false}""")
        DutyService.endedByServer(app)
        assertTrue(BeatStore.endedAt(app) > 0L)
    }

    // C44
    @Test
    fun c44EnOtroTelefonoNoQuedaMarca() {
        contesta("""{"ok":true,"stored":false,"other_phone":true}""")
        DutyService.endedByServer(app)
        assertEquals(0L, BeatStore.endedAt(app))
    }

    // C44
    @Test
    fun c44LaLlaveRechazadaNoDiceQueNoHayTurno() {
        contesta("""{"ok":true,"stored":false,"off_turn":true}""")
        BeatStore.refused(app)
        DutyService.endedByServer(app)
        assertEquals(0L, BeatStore.endedAt(app))
    }

    private fun enLaBarra() = shadowOf(app.getSystemService(NotificationManager::class.java)).getNotification(DutyService.NOTIF_ID)

    // C46
    @Test
    fun c46UnaVueltaQueTerminaDespuesDelApagadoNoDejaElLetrero() {
        val s = Robolectric.buildService(DutyService::class.java, Intent()).create().startCommand(0, 1)
        // La vuelta estaba leyendo el GPS (hasta 25 s) cuando apagaron el turno, y al terminar vuelve a pintar.
        BeatStore.clearDuty(app)
        s.get().onStartCommand(Intent(app, DutyService::class.java).setAction(DutyService.ACTION_STOP), 0, 2)
        DutyService::class.java.getDeclaredMethod("refreshNotification").apply { isAccessible = true }.invoke(s.get())
        assertEquals(null, enLaBarra())
        s.destroy()
    }

    // C47
    @Test
    fun c47ApagarQuitaUnLetreroPegadoSinServicio() {
        app.getSystemService(NotificationManager::class.java).notify(DutyService.NOTIF_ID, DutyNotice.build(app, "Casa", at))
        DutyService.stop(app)
        assertEquals(null, enLaBarra())
    }

    // El recorrido (docs/disenos/ubicacion-real-del-guarda.md): se suma a la frase, y calla cuando algo le impide guardarse.
    @Test
    fun siguiendoElCaminoLoDiceSoloSiTodoLoDemasAndaBien() {
        fun dice(authBad: Boolean = false, permiso: Boolean = true, gps: Boolean = true, sigue: Boolean = true) =
            DutyNoticeRule.of(authBad, permiso, gps, "9:46 a.m.", sigue).text
        assertEquals("Último reporte: 9:46 a.m. Toque para abrir. Guardando su recorrido.", dice())
        assertEquals("Último reporte: 9:46 a.m. Toque para abrir.", dice(sigue = false))
        assertEquals("Abra la app: hay que volver a entrar para seguir reportando.", dice(authBad = true))
        assertEquals("Falta el permiso de ubicación. Toque para darlo.", dice(permiso = false))
        assertEquals("Ubicación apagada. Toque para activarla.", dice(gps = false))
    }
}
