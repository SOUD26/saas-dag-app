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

/** La notificación fija dice lo que pasa ahora. Casos C12 a C15 y C33 de docs/disenos/avisos-de-las-pruebas-6-y-7.md. */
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
}
