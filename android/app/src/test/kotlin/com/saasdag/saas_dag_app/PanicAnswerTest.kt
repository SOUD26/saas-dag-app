package com.saasdag.saas_dag_app

import android.app.Application
import android.app.KeyguardManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.media.AudioAttributes
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.TextView
import com.saasdag.saas_dag_app.PanicAnswer.Step
import com.saasdag.saas_dag_app.PanicAnswer.Who
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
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
import org.robolectric.android.controller.ActivityController
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowNetworkCapabilities
import java.io.File
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

/**
 * La pantalla roja avisa antes de callar (docs/disenos/atender-avisa-antes-de-callar.md), con Android simulado y un
 * servidor de verdad en este equipo. "Suena" es la notificación de la sirena puesta: así lo mide también AlertSound. No
 * reemplaza el teléfono: la pantalla bloqueada de verdad se ve en el Redmi.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class PanicAnswerTest : PantallaRoja() {
    // C1, C3, C13: la app estaba cerrada (no hay nada de Flutter en esta prueba) y todo lo que hace falta viene en la alarma.
    @Test
    fun c1c3c13RegistraSinDesbloquearYDespuesSeCalla() {
        shadowOf(app.getSystemService(KeyguardManager::class.java)).setKeyguardLocked(true)
        val go = CountDownLatch(1)
        says = { go.await(5, TimeUnit.SECONDS); QUEDO }
        suenaLaAlarma()
        tap("ATENDER: VOY EN CAMINO")
        until("llegó al servidor") { calls.size == 1 }
        assertTrue("mientras avisa, sigue sonando", suena())
        assertTrue(sees("AVISANDO QUE USTED VA… La sirena se calla cuando quede registrado."))
        assertNull("no se puede tocar otra vez", button("ATENDER: VOY EN CAMINO"))
        go.countDown()
        until("quedó") { step() == Step.DONE }
        assertFalse("ya se calló", suena())
        assertTrue(sees(": USTED VA. A Beto se le avisa. Al llegar, abra la app y marque «Llegué»."))
        assertEquals(event, calls[0].getString("p_event"))
        assertEquals("ana.firma", calls[0].getString("p_key"))
        assertEquals("attend", calls[0].getString("p_answer"))
        assertTrue("no le pide nada a la app", started().isEmpty())
    }

    // C4, C7
    @Test
    fun c4c7SinInternetLoDiceDeInmediatoYDespuesNoMandaNadaSolo() {
        suenaLaAlarma()
        sinInternet()
        val from = System.nanoTime()
        tap("ATENDER: VOY EN CAMINO")
        until("lo dijo") { step() == Step.OFFLINE }
        assertTrue("de inmediato", System.nanoTime() - from < 3_000_000_000L)
        assertTrue(suena())
        assertTrue(sees("este teléfono no tiene internet"))
        assertNotNull(button("REINTENTAR"))
        // Vuelve la señal y Ana no toca nada.
        server = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
        PanicLaneStore.setServer(app, "http://127.0.0.1:${server.localPort}", "clave")
        red(true)
        server.soTimeout = 3_000
        val came = try { server.accept().close(); true } catch (_: java.net.SocketTimeoutException) { false }
        assertFalse("no se manda nada solo", came)
        assertEquals(Step.OFFLINE, step())
    }

    // C5, C33
    @Test
    fun c5c33SinRespuestaNoAfirmaNadaYReintentarLoConfirma() {
        red(true)
        says = { null }
        suenaLaAlarma()
        val from = System.nanoTime()
        tap("ATENDER: VOY EN CAMINO")
        until("se rindió", 26) { step() != Step.SENDING }
        assertTrue("no antes de dos intentos", System.nanoTime() - from > 18_000_000_000L)
        assertEquals(Step.LOST, step())
        assertEquals("dos intentos completos, ninguno encima de otro", 2, calls.size)
        assertTrue(suena())
        assertTrue(sees("No hubo respuesta: puede que haya quedado registrado que usted va, o que no."))
        says = { QUEDO }
        tap("REINTENTAR")
        until("lo confirmó") { step() == Step.DONE }
        assertFalse(suena())
        assertTrue(sees(": USTED VA. A Beto se le avisa."))
    }

    // C10
    @Test
    fun c10YaLoAtiendeOtro() {
        says = { 200 to """{"result":"otro","attended_name":"Carlos"}""" }
        suenaLaAlarma()
        tap("ATENDER: VOY EN CAMINO")
        until("contestó") { step() == Step.OTHER }
        assertFalse(suena())
        assertTrue(sees("Ya lo atiende Carlos. La sirena se calló aquí."))
        tap("QUITAR ESTA PANTALLA")
        assertTrue(closed())
    }

    // C12
    @Test
    fun c12DosToquesUnSoloAviso() {
        val go = CountDownLatch(1)
        says = { go.await(5, TimeUnit.SECONDS); QUEDO }
        suenaLaAlarma()
        val b = button("ATENDER: VOY EN CAMINO")!!
        b.performClick()
        b.performClick()
        go.countDown()
        until("quedó") { step() == Step.DONE }
        assertEquals(1, calls.size)
    }

    // C14
    @Test
    fun c14ApagaLaPantallaYElAvisoSigue() {
        val go = CountDownLatch(1)
        says = { go.await(5, TimeUnit.SECONDS); QUEDO }
        suenaLaAlarma()
        tap("ATENDER: VOY EN CAMINO")
        val i = generateSequence { shadowOf(app).nextStartedService }.first { it.component?.className == PanicAnswerService::class.java.name }
        val service = Robolectric.buildService(PanicAnswerService::class.java, i).create().startCommand(0, 1)
        val shown = nm.activeNotifications.first { it.id == PanicAnswerService.NOTICE_ID }.notification
        assertEquals("Avisando que usted va… Todavía no está registrado.", shown.extras.getCharSequence(Notification.EXTRA_TEXT).toString())
        apaga()
        assertFalse(shadowOf(service.get()).isStoppedBySelf)
        go.countDown()
        until("quedó") { step() == Step.DONE }
        assertTrue("el servicio se apaga solo", shadowOf(service.get()).isStoppedBySelf)
        assertFalse(suena())
        assertTrue(noticeText()!!.startsWith("QUEDÓ REGISTRADO"))
        assertEquals("se lee sin sonido", NotificationManager.IMPORTANCE_LOW, nm.getNotificationChannel(notice()!!.channelId).importance)
        screen!!.restart().start().resume()
        assertTrue(sees("QUEDÓ REGISTRADO"))
        assertNull("ya lo leyó en la pantalla", notice())
        service.destroy()
    }

    // C15
    @Test
    fun c15AbrirLaAppNoCalla() {
        val km = shadowOf(app.getSystemService(KeyguardManager::class.java))
        km.setKeyguardLocked(true)
        suenaLaAlarma()
        assertTrue(sees("La sirena sigue hasta que quede registrado que usted va o toque SOLO CALLAR ESTE TELÉFONO. Abrir la app no la calla."))
        tap("ABRIR LA APP")
        assertFalse("pide la huella y la pantalla roja sigue", closed())
        assertTrue(started().isEmpty())
        shadowOf(screen!!.get().getSystemService(KeyguardManager::class.java)).setKeyguardLocked(true)
        assertTrue("canceló la huella: sigue sonando", suena())
        tap("ABRIR LA APP")
        km.setKeyguardLocked(false)
        idle()
        assertEquals(MainActivity::class.java.name, started().last().component?.className)
        assertTrue(closed())
        assertTrue("la sirena sigue", suena())
        assertTrue("no contestó por nadie", calls.isEmpty())
    }

    // C16
    @Test
    fun c16AtenderYEnseguidaCallar() {
        val go = CountDownLatch(1)
        says = { go.await(5, TimeUnit.SECONDS); QUEDO }
        suenaLaAlarma()
        tap("ATENDER: VOY EN CAMINO")
        tap("SOLO CALLAR ESTE TELÉFONO")
        assertFalse(suena())
        assertTrue(closed())
        apaga()
        assertEquals("el aviso sigue", Step.SENDING, step())
        go.countDown()
        until("quedó") { step() == Step.DONE }
        assertTrue(noticeText()!!.startsWith("QUEDÓ REGISTRADO"))
    }

    @Test
    fun c16SiNoQuedoAvisaYAlTocarlaSaleReintentar() {
        sinInternet()
        suenaLaAlarma()
        // Los dos toques seguidos, antes de que el teléfono sepa que no hay internet.
        button("ATENDER: VOY EN CAMINO")!!.performClick()
        button("SOLO CALLAR ESTE TELÉFONO")!!.performClick()
        apaga()
        until("no quedó") { step() == Step.OFFLINE }
        assertFalse("no se le enciende la sirena encima", suena())
        assertTrue(noticeText()!!.contains("no tiene internet"))
        assertEquals("suena como aviso normal", AlertSoundRule.SHORT_CHANNEL, notice()!!.channelId)
        abre(shadowOf(notice()!!.contentIntent).savedIntent)
        assertNotNull(button("REINTENTAR"))
        assertTrue("vuelve con sus datos", sees("Beto · Casa") && button("LLAMAR") != null)
        assertNull(notice())
    }

    @Test
    fun c16CallarSinHaberTocadoAtenderNoAtiende() {
        suenaLaAlarma()
        tap("SOLO CALLAR ESTE TELÉFONO")
        assertFalse(suena())
        assertTrue(closed())
        assertNull(step())
        assertTrue(calls.isEmpty())
    }

    // C17
    @Test
    fun c17LaConfirmacionNoSeCierraSola() {
        suenaLaAlarma()
        tap("ATENDER: VOY EN CAMINO")
        until("quedó") { step() == Step.DONE }
        idle()
        assertFalse("la sirena se calló y la confirmación sigue", closed())
        // Sin haber contestado, que otro atienda sí la cierra (como hoy).
        PanicAnswerRun.happened(app, alarma(), PanicAnswer.Fact.RINGS)
        idle()
        PanicAnswerRun.happened(app, mapOf("event_id" to event, "attended_name" to "Carlos"), PanicAnswer.Fact.OTHER)
        idle()
        assertTrue(closed())
    }

    @Test
    fun c17SiNoQuedoYOtroLoAtiendeLaPantallaSeCierra() {
        sinInternet()
        suenaLaAlarma()
        tap("ATENDER: VOY EN CAMINO")
        until("no quedó") { step() == Step.OFFLINE }
        PanicAnswerRun.happened(app, mapOf("event_id" to event, "attended_name" to "Carlos"), PanicAnswer.Fact.OTHER)
        idle()
        assertTrue(closed())
        assertNull("REINTENTAR ya no aplica", step())
    }

    // C18
    @Test
    fun c18VuelveASonarYEmpiezaDeCero() {
        suenaLaAlarma()
        tap("ATENDER: VOY EN CAMINO")
        until("quedó") { step() == Step.DONE }
        suenaLaAlarma(alarma("ring" to "2"))
        assertNull(step())
        assertFalse(sees("QUEDÓ REGISTRADO"))
        tap("ATENDER: VOY EN CAMINO")
        until("quedó otra vez") { step() == Step.DONE }
        assertEquals(2, calls.size)
        assertFalse(suena())
    }

    // C41
    @Test
    fun c41VuelveASonarConUnAvisoEnCamino() {
        val go = CountDownLatch(1)
        says = { go.await(5, TimeUnit.SECONDS); QUEDO }
        suenaLaAlarma()
        tap("ATENDER: VOY EN CAMINO")
        until("salió") { calls.size == 1 }
        suenaLaAlarma(alarma("ring" to "2"))
        assertEquals("el aviso no se corta", Step.SENDING, step())
        assertTrue(sees("AVISANDO QUE USTED VA"))
        go.countDown()
        until("quedó") { step() == Step.DONE }
        assertFalse("su respuesta calla también esta vez", suena())
        assertEquals(1, calls.size)
    }

    // C20
    @Test
    fun c20ElVoyDelCompanero() {
        suenaLaAlarma(alarma(*pedro))
        tap("VOY")
        until("quedó") { step() == Step.DONE }
        assertEquals("coming", calls[0].getString("p_answer"))
        assertTrue(sees("Su supervisor y la central ya lo saben. El aviso a ellos no se detiene."))
        assertFalse(suena())
    }

    // C21, y lo que pidió la revisión: la app abierta no calla, y desde la notificación se vuelve a callar.
    @Test
    fun c21ElVoySinInternetPasaALaColaDeLaApp() {
        sinInternet()
        suenaLaAlarma(alarma(*pedro))
        tap("VOY")
        until("no quedó") { step() == Step.OFFLINE }
        assertTrue(sees("su «Voy» se guarda y se manda solo cuando vuelva la señal"))
        tap("ABRIR LA APP")
        val open = started().last()
        assertEquals("panic_voy", open.getStringExtra(GuardNotice.EXTRA_KIND))
        assertEquals(event, open.getStringExtra(GuardNotice.EXTRA_EVENT))
        val info = JSONObject(open.getStringExtra(GuardNotice.EXTRA_INFO)!!)
        assertEquals("Beto 5550 Portón", "${info.get("sender_name")} ${info.get("phone")} ${info.get("post_name")}")
        assertTrue("sigue sonando hasta que quede", suena())
        apaga()
        val siren = nm.activeNotifications.single { PanicAlarm.isSiren(it.notification) }.notification
        abre(shadowOf(siren.contentIntent).savedIntent)
        tap("SOLO CALLAR ESTE TELÉFONO")
        assertFalse(suena())
    }

    @Test
    fun c21AbrirLaAppSinHaberTocadoVoyNoDiceVoy() {
        suenaLaAlarma(alarma(*pedro))
        tap("ABRIR LA APP")
        assertNull(started().last().getStringExtra(GuardNotice.EXTRA_KIND))
    }

    // C23
    @Test
    fun c23ElRechazoSeDiceConNuestraFraseYSigueSonando() {
        says = { 401 to """{"code":"42501","message":"permission denied for table alerts"}""" }
        suenaLaAlarma()
        tap("ATENDER: VOY EN CAMINO")
        until("rechazado") { step() == Step.REFUSED }
        assertTrue(sees("Usted no puede atender este pánico"))
        assertFalse(sees("permission denied"))
        assertTrue(suena())
        assertNull("insistir no sirve", button("REINTENTAR"))
        assertEquals(1, calls.size)
    }

    // C26
    @Test
    fun c26SinLlaveOSinHaberAbiertoLaAppMandaAAbrirla() {
        suenaLaAlarma(alarma("answer_key" to ""))
        tap("ATENDER: VOY EN CAMINO")
        assertEquals(Step.NO_KEY, step())
        assertTrue(sees("Toque ABRIR LA APP y atiéndalo ahí."))
        assertTrue(suena())
        app.getSharedPreferences("saasdag_panic", 0).edit().clear().commit()
        suenaLaAlarma()
        tap("ATENDER: VOY EN CAMINO")
        assertEquals("la app no se ha abierto desde que se actualizó", Step.NO_KEY, step())
        assertTrue(suena())
        assertTrue(calls.isEmpty())
    }

    // C29
    @Test
    fun c29LaPruebaDeSonidoNoLlamaAlServidor() {
        for (peer in listOf("", "1")) {
            suenaLaAlarma(mapOf("event_id" to "prueba", "sender_name" to "PRUEBA", "site_name" to "Este teléfono", "peer" to peer))
            tap(if (peer == "1") "VOY" else "ATENDER: VOY EN CAMINO")
            assertTrue(sees("Era una prueba: la alarma de pánico funciona en este teléfono."))
            assertFalse(suena())
            tap("QUITAR ESTA PANTALLA")
        }
        assertTrue(calls.isEmpty())
    }

    // C30
    @Test
    fun c30LasFrasesSonLasDelAcuerdo() {
        var d: File? = File("").absoluteFile
        while (d != null && !File(d, "pubspec.yaml").exists()) d = d.parentFile
        val rows = File(d ?: error("no se encontró la raíz del proyecto"), "test/fixtures/panico_respuesta_frases.txt").readLines()
        var texts = 0
        var replies = 0
        for (row in rows) {
            val p = row.split("|")
            when (p[0]) {
                "texto" -> {
                    val s = Step.entries.first { it.key == p[1].removePrefix("ahora_").removeSuffix("_sin_hora") }
                    val at = when (p[1]) { "quedo" -> "12:05"; "cerrado" -> "12:19"; else -> "" }
                    val said = PanicAnswer.text(s, Who.entries.first { it.key == p[2] }, if (s == Step.OTHER) "Carlos" else "Beto", p[3] == "sitio", at, p[1] == "ahora_otro")
                    assertEquals(row, p[4], said)
                    texts++
                }
                "respuesta" -> {
                    assertEquals(row, p[3], PanicAnswer.read(p[1].toInt(), p[2]).step.key)
                    replies++
                }
            }
        }
        assertTrue("se leyó el archivo", texts >= 18 && replies >= 12)
        for (s in Step.entries) for (w in Who.entries) assertFalse("$s sin sitio", PanicAnswer.text(s, w, "Beto", false).contains("llame al sitio"))
        assertEquals(Who.REMOTE, PanicAnswer.who(false, "monitoreo"))
    }

    // C7 de docs/disenos/la-pantalla-roja-dice-la-verdad.md: qué queda a la vista, celda por celda.
    @Test
    fun c7QueQuedaALaVistaEsLaTablaDelAcuerdo() {
        var d: File? = File("").absoluteFile
        while (d != null && !File(d, "pubspec.yaml").exists()) d = d.parentFile
        val rows = File(d!!, "test/fixtures/panico_respuesta_frases.txt").readLines().map { it.split("|") }.filter { it[0] == "queda" }
        for ((_, had, who, what, left) in rows) {
            val step = if (had == "nada") null else Step.entries.first { it.key == had }
            val got = PanicAnswer.after(step, Who.entries.first { it.key == who }, PanicAnswer.Fact.entries.first { it.key == what })
            assertEquals("$had, $who, $what", left, got.key)
        }
        // Nada contestado y los diez estados, por tres personas y cuatro cosas; a la prueba de sonidos solo le llegan dos.
        assertEquals((1 + Step.entries.size) * 3 * 4 - 3 * 2, rows.size)
    }

    // C10 de ese diseño: el cierre viene sin hora, o con algo que no es una hora.
    @Test
    fun c10ElCierreSinHoraLoDiceSinInventarla() {
        for (hora in listOf(null, "", "ayer")) {
            suenaLaAlarma()
            PanicAnswerRun.happened(app, mapOf("event_id" to event) + if (hora == null) emptyMap() else mapOf("queued_at" to hora), PanicAnswer.Fact.CLOSED)
            idle()
            assertTrue("$hora: ${read()}", sees("ESTE PÁNICO YA SE CERRÓ. Ya no tiene que ir. Si tiene dudas, llame a la central o a la administración."))
            assertFalse(sees("A LAS"))
        }
    }

    // C31
    @Test
    fun c31UnError500SeReintentaSolo() {
        red(true)
        says = { n -> if (n == 1) 500 to """{"code":"57014","message":"canceling statement due to statement timeout"}""" else QUEDO }
        suenaLaAlarma()
        tap("ATENDER: VOY EN CAMINO")
        until("primer intento") { calls.size == 1 }
        assertTrue(suena())
        until("quedó sin tocar otra vez") { step() == Step.DONE }
        assertEquals(2, calls.size)
        assertFalse(suena())
    }

    // C35
    @Test
    fun c35AtenderYEnseguidaLlamar() {
        val go = CountDownLatch(1)
        says = { go.await(5, TimeUnit.SECONDS); QUEDO }
        suenaLaAlarma()
        tap("ATENDER: VOY EN CAMINO")
        tap("LLAMAR")
        val dial = started().last()
        assertEquals("${Intent.ACTION_DIAL} tel:5550", "${dial.action} ${dial.dataString}")
        apaga()
        go.countDown()
        until("quedó") { step() == Step.DONE }
        assertTrue(noticeText()!!.startsWith("QUEDÓ REGISTRADO"))
    }

    // C36
    @Test
    fun c36SinElServicioDeLaSirenaAvisaIgual() {
        // La notificación de respaldo es la que suena; la pantalla roja la abre la persona al tocarla.
        nm.notify(PanicAlarm.idFor(event), PanicNotice.build(app, alarma(), PanicAlarm.FALLBACK_CHANNEL))
        abre(PanicAlarm.alarmIntent(app, alarma()))
        assertTrue(suena())
        tap("ATENDER: VOY EN CAMINO")
        until("quedó") { step() == Step.DONE }
        assertFalse(suena())
    }

    // C37
    @Test
    fun c37AndroidDiceQueNoHayInternetPeroLaRedSirve() {
        red(false)
        suenaLaAlarma()
        tap("ATENDER: VOY EN CAMINO")
        until("quedó") { step() == Step.DONE }
        assertEquals(1, calls.size)
    }

    // C44
    @Test
    fun c44LaSirenaDeRespaldoSuenaComoSirenaYSeCalla() {
        // Un teléfono actualizado: ya tenía el canal viejo, con el sonido guardado por número.
        nm.createNotificationChannel(NotificationChannel("panic_alarm_fallback", "viejo", NotificationManager.IMPORTANCE_HIGH))
        val noDeja = object : ContextWrapper(app) {
            override fun startForegroundService(service: Intent): ComponentName? = throw IllegalStateException("Android no deja arrancar la sirena")
            override fun getApplicationContext(): Context = this
        }
        PanicAlarm.show(noDeja, alarma())
        val aviso = nm.activeNotifications.single { it.id == PanicAlarm.idFor(event) }
        assertEquals("panic_alarm_fallback_v2", aviso.notification.channelId)
        val canal = nm.getNotificationChannel("panic_alarm_fallback_v2")
        assertEquals("android.resource://${app.packageName}/raw/siren", canal.sound.toString())
        assertEquals(AudioAttributes.USAGE_ALARM, canal.audioAttributes.usage)
        assertTrue(canal.shouldVibrate())
        assertNull(nm.getNotificationChannel("panic_alarm_fallback"))
        assertTrue("cuenta como sirena: nada suena encima", suena())
        PanicAlarm.stopAll(app)
        assertFalse(suena())
    }

    // C45
    @Test
    fun c45NingunCanalGuardaUnSonidoNuestroPorNumero() {
        PanicAlarm.ensureChannels(app)
        RoundAlarm.ensureChannel(app)
        AlertSound.ensureChannels(app)
        val nuestros = nm.notificationChannels.mapNotNull { c -> c.sound?.toString()?.takeIf { it.startsWith("android.resource") }?.let { c.id to it } }
        assertTrue(nuestros.any { it.first.startsWith("panic_alarm_fallback") })
        for ((id, sonido) in nuestros) {
            assertTrue("$id guarda $sonido", Regex("android\\.resource://${Regex.escape(app.packageName)}/raw/[a-z_]+").matches(sonido))
        }
        val codigo = File("src/main/kotlin").walkTopDown().filter { it.extension == "kt" }.toList()
        assertTrue(codigo.any { it.name == "PanicAlarm.kt" })
        assertEquals(listOf("AlertSound.kt"), codigo.filter { "android.resource:" in it.readText() }.map { it.name })
    }
}
