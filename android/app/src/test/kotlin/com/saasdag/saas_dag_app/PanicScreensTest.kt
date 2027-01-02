package com.saasdag.saas_dag_app

import android.app.Application
import android.app.Notification
import android.app.NotificationManager
import android.graphics.Color
import android.graphics.Rect
import android.graphics.drawable.ColorDrawable
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.TextView
import com.saasdag.saas_dag_app.PanicAnswer.Fact
import com.saasdag.saas_dag_app.PanicAnswer.Step
import com.saasdag.saas_dag_app.PanicAnswer.Who
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * La pantalla del teléfono se dibuja con la tabla (PanicScreens): color, título, texto y botón de cada estado. Los casos C son los
 * de docs/disenos/la-pantalla-del-panico-en-un-solo-lugar.md; lo de la app y la web está en test/pantallas_del_panico_test.dart.
 */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class, sdk = [34])
@GraphicsMode(GraphicsMode.Mode.NATIVE) // las letras miden lo que miden en un teléfono
class PanicScreensTest : PantallaRoja() {
    private val rojo = Color.parseColor("#C62828")
    private val naranja = Color.parseColor("#F57C00")
    private val azul = Color.parseColor("#0D47A1")
    private val shut = "2026-12-27T18:19:05Z"
    private val cerrado = "PÁNICO CERRADO A LAS ${hora(java.time.Instant.parse(shut).toEpochMilli())}"

    private fun hora(at: Long) = DutyNotice.hour(app, at)
    private fun pasa(what: Fact, vararg more: Pair<String, String>) {
        PanicAnswerRun.happened(app, mapOf("event_id" to event) + more, what)
        idle()
    }

    private fun cierran() = pasa(Fact.CLOSED, "queued_at" to shut)
    private fun va(data: Map<String, String> = alarma(), boton: String = "ATENDER: VOY EN CAMINO") {
        suenaLaAlarma(data)
        tap(boton)
        until("quedó") { step() == Step.DONE }
    }

    /** El fondo de la página: el primero que trae color, de afuera hacia adentro. */
    private fun fondo() = all().firstNotNullOf { (it.background as? ColorDrawable)?.color?.takeIf { c -> Color.alpha(c) == 255 && it is ViewGroup } }
    private fun titulo() = all().filterIsInstance<TextView>().first()

    /** Lo que se ve es la fila: ni un color, ni una palabra, ni un botón de otro lado. */
    private fun esLaFila(row: PanicScreens.Row, caso: String) {
        assertEquals("$caso: color", row.tone.background, fondo())
        assertEquals("$caso: título", row.title, titulo().text.toString())
        assertEquals("$caso: letra", row.tone.ink, titulo().currentTextColor)
        if (row.text.isNotEmpty()) assertTrue("$caso: ${read()}", read().contains(row.text))
        for (t in all().filterIsInstance<TextView>().filter { it !is Button }) assertEquals("$caso: ${t.text}", row.tone.ink, t.currentTextColor)
        val quita = all().filterIsInstance<Button>().filter { it.text.toString() == "ENTENDIDO" }
        assertEquals("$caso: el botón que la quita", if (row.leave == null) 0 else 1, quita.size)
        assertEquals("$caso: el que solo calla", row.leave == null, button(PanicScreens.HUSH) != null)
        if (row.leave != null) {
            val b = all().filterIsInstance<Button>().first()
            assertEquals("$caso: va primero", row.leave, b.text.toString())
            assertEquals("$caso: y blanco", Color.WHITE, (b.background as ColorDrawable).color)
            assertEquals(row.tone.strong, b.currentTextColor)
        }
    }

    // C1
    @Test
    fun c1AnaVaEnNaranjaYAlCerrarsePasaAAzulHastaENTENDIDO() {
        suenaLaAlarma()
        assertEquals(rojo, fondo())
        assertEquals("PÁNICO", titulo().text.toString())
        tap("ATENDER: VOY EN CAMINO")
        until("quedó") { step() == Step.DONE }
        assertEquals(naranja, fondo())
        assertEquals("USTED VA EN CAMINO", titulo().text.toString())
        cierran()
        assertEquals(azul, fondo())
        assertEquals(cerrado, titulo().text.toString())
        assertFalse(closed())
        tap("ENTENDIDO")
        assertTrue(closed())
    }

    // C4 y C8: toda la tabla.
    @Test
    fun c4CadaEstadoParaCadaQuienEsSuFila() {
        says = { null }
        val at = System.currentTimeMillis()
        val quienes = mapOf(Who.GOES to alarma(), Who.REMOTE to alarma("answer_role" to "monitoreo"), Who.PEER to alarma(*pedro))
        var vistas = 0
        for ((who, base) in quienes) for (sitio in listOf(true, false)) {
            val data = if (sitio) base else base + ("site_id" to "")
            suenaLaAlarma(data)
            esLaFila(PanicScreens.of("suena", who), "$who, suena")
            for (st in Step.entries) for (iba in listOf(false, true)) {
                if (iba && st != Step.OTHER) continue
                pasa(Fact.RINGS)
                PanicAnswerRun.start(app, data)
                val a = PanicAnswerRun.of(app, event)!!
                a.step = st
                a.name = "Carlos"
                a.at = at
                a.was = iba
                screen!!.get().changed()
                esLaFila(PanicScreens.of(if (iba) "ahora_otro" else st.key, who, "Carlos", hora(at), sitio), "$who, $st, sitio $sitio")
                assertFalse("$who, $st", read().any { it.contains("{") })
                vistas++
            }
        }
        assertEquals(3 * 2 * (Step.entries.size + 1), vistas)
    }

    @Test
    fun c8NadaQueSuenaTraeUnBotonQueLoQuite() {
        for (r in PanicScreens.ROWS) assertEquals("${r.state}, ${r.who}", r.tone == PanicScreens.Tone.RED, r.leave == null)
        for (w in Who.entries) for (st in Step.entries) assertFalse(PanicScreens.of(st.key, w, site = false).text.contains("llame al sitio"))
    }

    // C18
    @Test
    fun c18LoTomaCarlosMientrasAnaIba() {
        va()
        pasa(Fact.OTHER, "attended_name" to "Carlos")
        assertEquals(azul, fondo())
        assertEquals("LO ATIENDE OTRA PERSONA", titulo().text.toString())
        assertTrue(sees("Ahora lo atiende Carlos. Llame a la central o a la administración para saber si usted sigue yendo."))
        assertNotNull(button("ENTENDIDO"))
    }

    // C19
    @Test
    fun c19VuelveASonarConLaNaranjaOLaAzulAbierta() {
        for (azulada in listOf(false, true)) {
            va()
            if (azulada) cierran()
            assertEquals(if (azulada) azul else naranja, fondo())
            suenaLaAlarma(alarma("ring" to "2"))
            assertEquals(rojo, fondo())
            assertEquals("PÁNICO", titulo().text.toString())
            assertNotNull(button("ATENDER: VOY EN CAMINO"))
            assertNotNull(button(PanicScreens.HUSH))
            assertNull(button("ENTENDIDO"))
        }
    }

    // C20
    @Test
    fun c20GuardadoLaNotificacionTraeElTituloYElTextoDeLaTabla() {
        val go = CountDownLatch(1)
        says = { go.await(5, TimeUnit.SECONDS); QUEDO }
        suenaLaAlarma()
        tap("ATENDER: VOY EN CAMINO")
        apaga()
        go.countDown()
        until("quedó") { noticeTitle() == "USTED VA EN CAMINO" }
        val at = hora(PanicAnswerRun.of(app, event)!!.at!!)
        assertEquals(PanicScreens.of("quedo", Who.GOES, "Beto", at).text, noticeText())
        cierran()
        assertEquals(cerrado, noticeTitle())
        assertEquals(PanicScreens.of("cerrado", Who.GOES, at = "x").text, noticeText())
        val suyas = nm.activeNotifications.filter { it.id in PanicAlarm.idFor(event)..PanicAlarm.idFor(event) + 3 }
        assertEquals("una sola", 1, suyas.size)
        assertEquals("sin sonido", NotificationManager.IMPORTANCE_LOW, nm.getNotificationChannel(notice()!!.channelId).importance)
    }

    @Test
    fun c20LaDeLaSirenaDiceElMismoTituloQueLaPantalla() {
        for ((data, who) in listOf(alarma() to Who.GOES, alarma(*pedro) to Who.PEER)) {
            suenaLaAlarma(data)
            val titulos = nm.activeNotifications.map { it.notification.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString() }
            assertTrue("$titulos", titulos.contains(PanicScreens.of("suena", who).title))
        }
    }

    // C23
    @Test
    fun c23PedroCerradoYaNoVeLaUbicacion() {
        va(alarma(*pedro), "VOY")
        assertNotNull(button("VER UBICACIÓN"))
        cierran()
        assertNull(button("VER UBICACIÓN"))
        assertTrue(sees("Ya no tiene que ir."))
    }

    // C21: ninguna palabra del título partida ni recortada, y se ve entero sin deslizar.
    private fun losTitulosCaben() {
        says = { null }
        val m = app.resources.displayMetrics
        for (data in listOf(alarma(), alarma("answer_role" to "monitoreo"), alarma(*pedro))) {
            suenaLaAlarma(data)
            for (st in listOf(null) + Step.entries) {
                pasa(Fact.RINGS)
                if (st != null) {
                    PanicAnswerRun.start(app, data)
                    PanicAnswerRun.of(app, event)!!.apply { step = st; name = "Carlos"; at = System.currentTimeMillis() }
                }
                screen!!.get().changed()
                val root = screen!!.get().window.decorView
                root.measure(View.MeasureSpec.makeMeasureSpec(m.widthPixels, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(m.heightPixels, View.MeasureSpec.EXACTLY))
                root.layout(0, 0, m.widthPixels, m.heightPixels)
                val t = titulo()
                val words = t.text.split(" ")
                for (w in words) assertTrue("$st: \"$w\" no cabe en ${t.width}", t.paint.measureText(w) <= t.width - t.paddingLeft - t.paddingRight)
                val r = Rect()
                assertTrue("$st: ${t.text}", t.getGlobalVisibleRect(r) && r.height() == t.height && r.width() == t.width)
            }
        }
    }

    @Test
    @Config(qualifiers = "w360dp-h800dp-port-mdpi")
    fun c21Parado() = losTitulosCaben()

    @Test
    @Config(qualifiers = "w800dp-h360dp-land-mdpi")
    fun c21Acostado() = losTitulosCaben()

    @Test
    @Config(qualifiers = "w360dp-h800dp-port-mdpi")
    fun c21ParadoConLetraGrande() { RuntimeEnvironment.setFontScale(1.5f); losTitulosCaben() }

    @Test
    @Config(qualifiers = "w800dp-h360dp-land-mdpi")
    fun c21AcostadoConLetraGrande() { RuntimeEnvironment.setFontScale(1.5f); losTitulosCaben() }
}
