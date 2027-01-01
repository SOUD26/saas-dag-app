package com.saasdag.saas_dag_app

import android.app.Application
import android.content.res.Configuration
import android.graphics.Rect
import android.view.View
import android.widget.Button
import android.widget.ScrollView
import android.widget.TextView
import com.saasdag.saas_dag_app.PanicAnswer.Fact
import com.saasdag.saas_dag_app.PanicAnswer.Step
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
 * Qué queda a la vista de un pánico en la pantalla roja y en su notificación, y que acostado quepa. Los casos C son los de
 * docs/disenos/la-pantalla-roja-dice-la-verdad.md.
 */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class, sdk = [34])
@GraphicsMode(GraphicsMode.Mode.NATIVE) // las letras miden lo que miden en un teléfono
class PanicScreenTest : PantallaRoja() {
    private val cerrado = "PÁNICO CERRADO A LAS ${DutyNotice.hour(app, java.time.Instant.parse("2026-12-27T18:19:05Z").toEpochMilli())}"

    /** El aviso de cierre como lo manda el servidor: solo el número y la hora de la fila. */
    private fun cierran(id: String = event) {
        PanicAnswerRun.happened(app, mapOf("type" to "panic_closed", "event_id" to id, "queued_at" to "2026-12-27T18:19:05.123456+00:00"), Fact.CLOSED)
        idle()
    }

    private fun loAtiendeCarlos() {
        PanicAnswerRun.happened(app, mapOf("event_id" to event, "attended_name" to "Carlos"), Fact.OTHER)
        idle()
    }

    private fun anaVa() {
        suenaLaAlarma()
        tap("ATENDER: VOY EN CAMINO")
        until("quedó") { step() == Step.DONE }
    }

    /** Las notificaciones de este pánico, sean de la sirena, del resultado o de "Pánico atendido". */
    private fun deEstePanico() = nm.activeNotifications.filter { it.id in PanicAlarm.idFor(event)..PanicAlarm.idFor(event) + 3 }

    // C1: la falla 76. Una hora después de cerrado seguía diciendo "USTED VA".
    @Test
    fun c1AnaVaYMiraLaPantallaCuandoSeCierra() {
        anaVa()
        assertTrue(sees("USTED VA"))
        cierran()
        assertTrue(read().toString(), sees(cerrado) && sees("Ya no tiene que ir. Si tiene dudas, llame a la central o a la administración."))
        assertFalse(sees("USTED VA"))
        assertNotNull(button("ENTENDIDO"))
        assertTrue("se lee en la pantalla y no dos veces", deEstePanico().isEmpty())
    }

    // C2
    @Test
    fun c2ConElTelefonoGuardadoQuedaUnaSolaNotificacion() {
        anaVa()
        apaga()
        cierran()
        assertEquals(1, deEstePanico().size)
        assertEquals(cerrado, noticeTitle())
        assertEquals("sin sonido", android.app.NotificationManager.IMPORTANCE_LOW, nm.getNotificationChannel(notice()!!.channelId).importance)
        screen!!.restart().start().resume()
        idle()
        assertTrue(sees(cerrado))
        assertTrue("ya lo leyó", deEstePanico().isEmpty())
    }

    // C3
    @Test
    fun c3SinContestarYSonandoSeCallaYLeeElCierre() {
        suenaLaAlarma()
        cierran()
        assertFalse(suena())
        assertTrue(sees(cerrado))
        assertNull(button("ATENDER: VOY EN CAMINO"))
        assertNull(button(PanicScreens.HUSH))
    }

    // C4
    @Test
    fun c4SiYaNoTeniaNadaALaVistaElCierreNoPoneNada() {
        suenaLaAlarma()
        tap(PanicScreens.HUSH)
        apaga()
        screen!!.destroy()
        screen = null
        assertTrue(deEstePanico().isEmpty())
        cierran()
        assertTrue(deEstePanico().isEmpty())
    }

    // C5: Android cerró la app y solo queda lo guardado.
    @Test
    fun c5AndroidCerroLaAppConSuNotificacionElCierreLaReemplaza() {
        anaVa()
        apaga()
        // Contestó con la pantalla delante; la notificación sale si la respuesta llega con ella guardada.
        PanicAnswerRun.happened(app, alarma(), Fact.RINGS)
        idle()
        screen!!.restart().start().resume()
        val go = CountDownLatch(1)
        says = { go.await(5, TimeUnit.SECONDS); QUEDO }
        tap("ATENDER: VOY EN CAMINO")
        apaga()
        go.countDown()
        until("quedó") { noticeText()?.startsWith("QUEDÓ REGISTRADO") == true }
        screen!!.destroy()
        screen = null
        muereLaApp()
        cierran()
        assertEquals(1, deEstePanico().size)
        assertEquals(cerrado, noticeTitle())
        assertTrue("sigue sabiendo que ella iba", noticeText()!!.startsWith("Ya no tiene que ir"))
    }

    @Test
    fun c5AndroidCerroLaAppConLaPantallaAbiertaAlVolverDiceCerrado() {
        anaVa()
        val i = screen!!.get().intent
        apaga()
        muereLaApp()
        screen = null
        cierran()
        assertTrue("no tenía nada a la vista", deEstePanico().isEmpty())
        muereLaApp()
        abre(i) // Android la vuelve a crear con lo que tenía
        assertTrue(read().toString(), sees(cerrado))
        assertNull(button("ATENDER: VOY EN CAMINO"))
    }

    @Test
    fun c5LoGuardadoNoLlevaLaLlaveConLaQueSeContesta() {
        anaVa()
        val saved = app.getSharedPreferences("saasdag_panic_answers", 0).all.toString()
        assertTrue(saved, saved.contains(event) && saved.contains("Beto"))
        for (secret in listOf("ana.firma", "answer_key", "5550", "sender_phone")) assertFalse("$secret en $saved", saved.contains(secret))
    }

    @Test
    fun c5MurioMientrasAvisabaNoAfirmaQueQuedo() {
        says = { null }
        suenaLaAlarma()
        tap("ATENDER: VOY EN CAMINO")
        assertEquals(Step.SENDING, step())
        muereLaApp()
        assertEquals("nadie sabe si entró", Step.LOST, step())
    }

    // C6
    @Test
    fun c6SeCierraMientrasAvisaYLaRespuestaTardiaNoLoCambia() {
        val go = CountDownLatch(1)
        says = { go.await(5, TimeUnit.SECONDS); QUEDO }
        suenaLaAlarma()
        tap("ATENDER: VOY EN CAMINO")
        until("salió") { calls.size == 1 }
        cierran()
        assertTrue(sees(cerrado))
        go.countDown()
        val end = System.nanoTime() + 700_000_000L
        while (System.nanoTime() < end) { idle(); Thread.sleep(20) }
        assertEquals(Step.CLOSED, step())
        assertTrue(sees(cerrado))
        assertFalse(sees("QUEDÓ REGISTRADO"))
    }

    // C8
    @Test
    fun c8AnaIbaYLoAtiendeCarlosLeeQueLlame() {
        anaVa()
        loAtiendeCarlos()
        assertTrue(read().toString(), sees("Ahora lo atiende Carlos. Llame a la central o a la administración para saber si usted sigue yendo."))
        cierran()
        assertTrue("y luego lee que se cerró", sees(cerrado))
    }

    @Test
    fun c8APedroNoLeCambiaNada() {
        suenaLaAlarma(alarma(*pedro))
        tap("VOY")
        until("quedó") { step() == Step.DONE }
        val before = read()
        loAtiendeCarlos()
        assertEquals(before, read())
    }

    // C9
    @Test
    fun c9SeCierraUnoMientrasLaPantallaEnsenaOtro() {
        anaVa()
        suenaLaAlarma(alarma("event_id" to "luis", "sender_name" to "Luis"))
        assertTrue(sees("Luis · Casa"))
        cierran()
        assertTrue(sees("Luis · Casa"))
        assertNotNull(button("ATENDER: VOY EN CAMINO"))
        assertFalse(sees("CERRADO"))
        PanicAnswerRun.happened(app, mapOf("event_id" to "luis"), Fact.HUSHED)
    }

    // C11
    @Test
    fun c11LaHoraEsLaDeLaRespuestaYNoCambia() {
        anaVa()
        val said = read().first { it.startsWith("QUEDÓ REGISTRADO") }
        assertTrue(said, Regex("""^QUEDÓ REGISTRADO A LAS \d{1,2}:\d\d.*: USTED VA\..*""").matches(said))
        val at = PanicAnswerRun.of(app, event)!!.at!!
        assertTrue(System.currentTimeMillis() - at in 0..30_000)
        apaga()
        muereLaApp()
        screen!!.restart().start().resume()
        assertEquals("la misma al volver a abrir", at, PanicAnswerRun.of(app, event)!!.at)
        assertTrue(sees(said))
    }

    // ---------- C19 y C21: la falla 72, acostado salía cortada ----------

    private fun cabe(v: View): Boolean {
        val r = Rect()
        return v.getGlobalVisibleRect(r) && r.width() == v.width && r.height() == v.height && v.height > 0
    }

    private fun mide() {
        val root = screen!!.get().window.decorView
        val m = root.resources.displayMetrics
        root.measure(View.MeasureSpec.makeMeasureSpec(m.widthPixels, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(m.heightPixels, View.MeasureSpec.EXACTLY))
        root.layout(0, 0, m.widthPixels, m.heightPixels)
    }

    /** Cada estado para cada quién, con nombres largos como los de verdad. */
    private fun cadaEstado(mira: (String) -> Unit) {
        val largos = arrayOf("sender_name" to "José Alejandro Hernández", "site_name" to "Residenciales Prados de San Cristóbal")
        val quienes = mapOf("Ana" to alarma(*largos), "monitoreo" to alarma(*largos, "answer_role" to "monitoreo"),
            "Pedro" to alarma(*largos, *pedro, "post_name" to "Garita principal", "pos_at" to java.time.OffsetDateTime.now().minusMinutes(3).toString()))
        for ((quien, data) in quienes) {
            suenaLaAlarma(data)
            for (st in listOf(null) + Step.entries) {
                PanicAnswerRun.happened(app, data, Fact.RINGS)
                idle()
                if (st != null) {
                    PanicAnswerRun.start(app, data)
                    val a = PanicAnswerRun.of(app, event)!!
                    a.step = st
                    a.name = "María Fernanda Castellanos"
                    a.at = System.currentTimeMillis()
                    a.was = st == Step.OTHER
                }
                screen!!.get().changed()
                mide()
                mira("$quien, $st")
            }
        }
    }

    @Test
    @Config(qualifiers = "w800dp-h360dp-land-mdpi")
    fun c19AcostadoCabeEnteroEnCadaEstado() {
        says = { null }
        cadaEstado { caso ->
            val v = all()
            val title = v.filterIsInstance<TextView>().first() // va arriba de todo; cuál es, en PanicScreensTest.kt
            val who = v.filterIsInstance<TextView>().first { it.text.contains("José Alejandro") }
            assertTrue("$caso: el título", cabe(title))
            assertTrue("$caso: quién y dónde", cabe(who))
            val buttons = v.filterIsInstance<Button>()
            for (b in buttons.take(2)) assertTrue("$caso: ${b.text}", cabe(b))
            assertEquals("$caso: dos columnas", 2, v.filterIsInstance<ScrollView>().size)
        }
    }

    @Test
    @Config(qualifiers = "w800dp-h360dp-land-mdpi")
    fun c19LaCamaraAUnLadoNoTapaNada() {
        suenaLaAlarma()
        val insets = android.view.WindowInsets.Builder()
            .setInsets(android.view.WindowInsets.Type.displayCutout(), android.graphics.Insets.of(40, 0, 0, 0))
            .setInsets(android.view.WindowInsets.Type.systemBars(), android.graphics.Insets.of(0, 24, 48, 0)).build()
        val page = all().first { it is ScrollView }.parent as View
        page.dispatchApplyWindowInsets(insets)
        mide()
        val r = Rect()
        for (t in all().filterIsInstance<TextView>()) {
            t.getGlobalVisibleRect(r)
            assertTrue("${t.text}: $r", r.left >= 40 && r.right <= 800 - 48)
        }
        assertTrue(cabe(all().filterIsInstance<TextView>().first { it.text == "PÁNICO" }))
        for (b in all().filterIsInstance<Button>().take(2)) assertTrue("${b.text}", cabe(b))
    }

    private fun conLetraGrande() {
        RuntimeEnvironment.setFontScale(1.5f)
        says = { null }
        cadaEstado { caso ->
            for (s in all().filterIsInstance<ScrollView>()) {
                assertFalse("$caso: la barra no se esconde", s.isScrollbarFadingEnabled)
                assertTrue(s.isVerticalScrollBarEnabled)
            }
            for (b in all().filterIsInstance<Button>()) {
                val s = generateSequence(b.parent) { it.parent }.first { it is ScrollView } as ScrollView
                s.scrollTo(0, 0)
                b.requestRectangleOnScreen(Rect(0, 0, b.width, b.height), true)
                assertTrue("$caso: se llega a ${b.text}", cabe(b))
            }
        }
    }

    // C21
    @Test
    @Config(qualifiers = "w360dp-h800dp-port-mdpi")
    fun c21LetraGrandeParado() = conLetraGrande()

    @Test
    @Config(qualifiers = "w800dp-h360dp-land-mdpi")
    fun c21LetraGrandeAcostado() = conLetraGrande()

    @Test
    fun c19AlGirarElTelefonoSeAcomodaSinPerderLaRespuesta() {
        anaVa()
        val c = Configuration(app.resources.configuration).apply { screenWidthDp = 800; screenHeightDp = 360; orientation = Configuration.ORIENTATION_LANDSCAPE }
        screen!!.configurationChange(c)
        assertEquals(2, all().filterIsInstance<ScrollView>().size)
        assertTrue(sees("USTED VA"))
    }

    // C27: la falla 73, no se sabía cómo callar.
    @Test
    fun c27SoloCallarDiceQueHaceCallaYNoAtiende() {
        suenaLaAlarma()
        assertTrue(sees("La sirena sigue hasta que quede registrado que usted va o toque SOLO CALLAR ESTE TELÉFONO."))
        val words = read()
        assertEquals("debajo del botón", PanicScreens.HUSHES, words[words.indexOf("SOLO CALLAR ESTE TELÉFONO") + 1])
        tap("SOLO CALLAR ESTE TELÉFONO")
        assertFalse(suena())
        assertTrue(closed())
        assertTrue("a nadie se le dijo que va", calls.isEmpty())
    }

    // Diseño avisos-y-botones-de-las-pantallas.md, C9: la frase larga sale una sola vez.
    @Test
    fun c9LaFraseLargaDeCallarSaleUnaVez() {
        suenaLaAlarma(alarma() + ("sender_phone" to "55550000"))
        val words = read()
        assertEquals(1, words.count { it == PanicScreens.HUSHES })
        assertEquals("debajo de LLAMAR", PanicScreens.ALSO_HUSHES, words[words.indexOf("LLAMAR") + 1])
    }
}
