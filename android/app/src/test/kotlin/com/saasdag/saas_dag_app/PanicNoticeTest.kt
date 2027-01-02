package com.saasdag.saas_dag_app

import android.app.Application
import android.app.Notification
import android.content.Intent
import android.media.AudioManager
import android.os.PowerManager
import com.saasdag.saas_dag_app.PanicNotice.Cue
import com.saasdag.saas_dag_app.PanicNotice.Place
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowSettings
import java.time.Duration

/**
 * El aviso de Android de la sirena: uno solo, que enciende la pantalla cuando hace falta y no tapa la pantalla roja. Los
 * casos C son los de docs/disenos/la-pantalla-roja-dice-la-verdad.md.
 */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class, sdk = [34])
class PanicNoticeTest : PantallaRoja() {
    private fun avisos() = nm.activeNotifications.filter { PanicAlarm.isSiren(it.notification) }
    private fun aviso() = avisos().single()
    private fun flota() = aviso().notification.let { it.channelId == PanicAlarm.CHANNEL && it.fullScreenIntent != null }
    private fun enLaBarra() = aviso().notification.let { it.channelId == PanicAlarm.QUIET_CHANNEL && it.fullScreenIntent == null }
    private fun encendido(on: Boolean) = shadowOf(app.getSystemService(PowerManager::class.java)).turnScreenOn(on)

    /** El permiso "Mostrar sobre otras apps", puesto o quitado de verdad. */
    private fun sobreOtrasApps(on: Boolean) = ShadowSettings.setCanDrawOverlays(on)

    /** Entra la alarma al servicio, sin abrir la pantalla por la prueba: la abre él, si Android lo deja. */
    private fun entra(data: Map<String, String> = alarma()) {
        started()
        if (sirena == null) sirena = org.robolectric.Robolectric.buildService(PanicAlarmService::class.java).create()
        sirena!!.get().onStartCommand(Intent().apply { data.forEach { (k, v) -> putExtra(k, v) } }, 0, 1)
        idle()
    }

    private fun abreElServicio() = started().filter { it.component?.className == PanicAlarmActivity::class.java.name }

    // C12
    @Test
    fun c12LaTablaCeldaPorCelda() {
        val table = mapOf( // sin la pantalla delante: apagado, encendido; con ella: apagado, encendido
            Cue.RINGS to listOf(Place.FLOAT, Place.FLOAT, Place.BAR, Place.BAR),
            Cue.HUNG_UP to listOf(Place.FLOAT, Place.FLOAT, Place.BAR, Place.BAR),
            Cue.SCREEN_CAME to listOf(Place.STAY, Place.STAY, Place.BAR, Place.BAR),
            Cue.SCREEN_LEFT to listOf(Place.STAY, Place.FLOAT, Place.STAY, Place.STAY),
            Cue.SWIPED to listOf(Place.BAR, Place.BAR, Place.BAR, Place.BAR),
        )
        assertEquals(Cue.entries.toSet(), table.keys)
        for ((cue, want) in table) {
            assertEquals("$cue", want, listOf(false to false, false to true, true to false, true to true).map { (front, lit) -> PanicNotice.place(cue, front, lit) })
        }
    }

    // C30
    @Test
    fun c30EntraElDeLuisConLaPantallaDeBetoYSinPermiso() {
        sobreOtrasApps(false)
        suenaLaAlarma()
        assertTrue("la de Beto está delante", enLaBarra())
        val luis = alarma("event_id" to "luis", "sender_name" to "Luis")
        entra(luis)
        assertTrue("Android no lo deja abrir la pantalla", abreElServicio().isEmpty())
        assertTrue("el de Luis flota", flota())
        assertTrue(aviso().notification.extras.getCharSequence(Notification.EXTRA_TEXT)!!.startsWith("Luis"))
    }

    @Test
    fun c30ConElPermisoLaPantallaPasaALuisYElAvisoQuedaEnLaBarra() {
        sobreOtrasApps(true)
        suenaLaAlarma()
        entra(alarma("event_id" to "luis", "sender_name" to "Luis"))
        screen!!.newIntent(abreElServicio().single())
        idle()
        assertTrue(sees("Luis · Casa"))
        assertTrue(enLaBarra())
    }

    @Test
    fun c30LoMismoConLaPantallaGrandeDeLaApp() {
        sobreOtrasApps(false)
        entra()
        PanicNotice.appOpen(true)
        PanicNotice.appShows(event)
        assertTrue(enLaBarra())
        entra(alarma("event_id" to "luis", "sender_name" to "Luis"))
        assertTrue("la app enseña el de Beto", flota())
        PanicNotice.appShows("luis")
        assertTrue("ahora enseña el de Luis", enLaBarra())
        PanicNotice.appShows(null)
    }

    // C13
    @Test
    fun c13VuelveASonarApagadoYSinPermisoEnciendeConNumeroNuevo() {
        sobreOtrasApps(false)
        encendido(false)
        entra()
        val first = aviso()
        assertTrue(flota())
        entra() // la base vuelve a llamar y la sirena seguía
        assertTrue(abreElServicio().isEmpty())
        assertNotEquals("uno que se actualiza no enciende la pantalla", first.id, aviso().id)
        assertTrue(flota())
    }

    // C14
    @Test
    fun c14CuelgaApagadoYSinPermiso() {
        sobreOtrasApps(false)
        encendido(false)
        val am = app.getSystemService(AudioManager::class.java)
        am.mode = AudioManager.MODE_IN_CALL
        entra()
        val during = aviso().id
        shadowOf(android.os.Looper.getMainLooper()).idleFor(Duration.ofSeconds(3))
        assertEquals("durante la llamada no cambia", during, aviso().id)
        am.mode = AudioManager.MODE_NORMAL
        shadowOf(android.os.Looper.getMainLooper()).idleFor(Duration.ofSeconds(2))
        assertNotEquals(during, aviso().id)
        assertTrue(flota())
        assertTrue(abreElServicio().isEmpty())
    }

    // C15: la falla 72, el aviso tapaba el nombre y el sitio.
    @Test
    fun c15ConLaPantallaDelanteEnLaBarraYAlIrseFlota() {
        encendido(true)
        suenaLaAlarma()
        assertTrue(enLaBarra())
        apaga() // se fue a otra app, con el teléfono encendido
        assertTrue(suena())
        assertTrue(flota())
        screen!!.restart().start().resume()
        idle()
        assertTrue("al volver, a la barra", enLaBarra())
    }

    @Test
    fun c15SiApagoElTelefonoNoSeLoVuelveAEncender() {
        encendido(true)
        suenaLaAlarma()
        val before = aviso().id
        encendido(false)
        apaga()
        assertEquals(before, aviso().id)
        assertTrue(enLaBarra())
    }

    // C16
    @Test
    fun c16ConLaPantallaGrandeDeLaAppIgual() {
        encendido(true)
        PanicNotice.appOpen(true)
        entra()
        assertTrue(flota())
        PanicNotice.appShows(event)
        assertTrue(enLaBarra())
        PanicNotice.appShows(null)
        assertTrue(flota())
    }

    // C15 y C16: lo que mostró el emulador. La app está detrás, se entera del pánico y lo dibuja: nadie lo ve.
    @Test
    fun c16LaAppDetrasDeOtraNoCuentaComoPantallaDelante() {
        encendido(true)
        PanicNotice.appOpen(false)
        entra()
        PanicNotice.appShows(event)
        assertTrue("nadie lo ve: flota", flota())
        PanicNotice.appOpen(true)
        assertTrue("abre la app, sin que Flutter lo repita: a la barra", enLaBarra())
        PanicNotice.appOpen(false)
        assertTrue("se va: flota", flota())
    }

    @Test
    fun c15LaAppDetrasNoEstorbaAlSalirDeLaPantallaRoja() {
        encendido(true)
        PanicNotice.appOpen(false)
        suenaLaAlarma()
        PanicNotice.appShows(event)
        assertTrue(enLaBarra())
        apaga()
        assertTrue(flota())
    }

    private fun desliza() {
        val n = aviso()
        nm.cancel(n.id)
        assertTrue(avisos().isEmpty())
        PanicSwipedReceiver().onReceive(app, shadowOf(n.notification.deleteIntent).savedIntent)
        idle()
    }

    // C17
    @Test
    fun c17DeslizaElAvisoYVuelveSoloSiSuena() {
        entra()
        desliza()
        assertTrue("vuelve, sin saltarle encima", enLaBarra())
        val again = aviso().notification.deleteIntent
        PanicAlarm.stopAll(app)
        idle()
        assertTrue(avisos().isEmpty())
        PanicSwipedReceiver().onReceive(app, shadowOf(again).savedIntent)
        assertTrue("callada, no vuelve", avisos().isEmpty())
    }

    @Test
    fun c17LaDeRespaldoVuelveYSuena() {
        PanicAlarm.cannotRing(app, alarma(), "prueba")
        assertTrue(suena())
        desliza()
        val n = aviso().notification
        assertEquals(PanicAlarm.FALLBACK_CHANNEL, n.channelId)
        assertNotEquals("no deja de sonar", 0, n.flags and Notification.FLAG_INSISTENT)
        assertTrue(suena())
        // Y tocarla lleva a la misma pantalla, con sus datos.
        abre(shadowOf(n.contentIntent).savedIntent)
        assertTrue(sees("Beto · Casa"))
    }

    // C16 de la-sirena-nunca-falla-callada.md
    @Test
    fun c16LaDeRespaldoNoSeMueveConLaPantallaRojaYVuelveASonarSiLaDeslizan() {
        val suena = listOf(
            Cue.RINGS to Place.FLOAT, Cue.HUNG_UP to Place.FLOAT, Cue.SWIPED to Place.FLOAT,
            Cue.SCREEN_CAME to Place.STAY, Cue.SCREEN_LEFT to Place.STAY,
        )
        assertEquals(Cue.entries.toSet(), suena.map { it.first }.toSet())
        for ((cue, want) in suena) for (front in listOf(false, true)) for (lit in listOf(false, true)) {
            assertEquals("$cue", want, PanicNotice.place(cue, front, lit, rings = true))
        }
        encendido(true)
        SonidoDeLaSirena.falta = true
        try {
            entra()
            val puesto = aviso()
            assertEquals(PanicAlarm.FALLBACK_CHANNEL, puesto.notification.channelId)
            PanicNotice.appOpen(true)
            PanicNotice.appShows(event)
            PanicNotice.appShows(null)
            assertEquals("ni al aparecer la pantalla ni al irse", puesto.id, aviso().id)
            desliza()
            assertEquals(PanicAlarm.FALLBACK_CHANNEL, aviso().notification.channelId)
            assertNotEquals("suena otra vez", 0, aviso().notification.flags and Notification.FLAG_INSISTENT)
        } finally {
            SonidoDeLaSirena.falta = false
        }
    }

    // C18
    @Test
    fun c18TocarElAvisoAbreLaPantallaYNoCalla() {
        entra()
        val n = aviso().notification
        assertNull("sin botones que callen sin explicar", n.actions)
        assertTrue(n.extras.getCharSequence(Notification.EXTRA_TEXT)!!.endsWith("toque para atender o callar"))
        assertTrue(shadowOf(n.contentIntent).isActivityIntent)
        shadowOf(app.getSystemService(android.app.KeyguardManager::class.java)).setKeyguardLocked(true)
        abre(shadowOf(n.contentIntent).savedIntent)
        assertNotNull(button("ATENDER: VOY EN CAMINO"))
        assertTrue("se ve con el teléfono bloqueado", shadowOf(screen!!.get()).showWhenLocked)
        assertTrue(suena())
        assertFalse(closed())
    }
}
