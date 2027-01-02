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
import org.robolectric.android.controller.ServiceController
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
 * La pantalla roja en un Android simulado, con la alarma que manda el servidor y un servidor de verdad en este equipo. La
 * usan PanicAnswerTest (contestar), PanicScreenTest (qué queda a la vista) y PanicNoticeTest (el aviso de la sirena).
 */
abstract class PantallaRoja {
    protected val app: Application get() = RuntimeEnvironment.getApplication()
    protected val nm get() = app.getSystemService(NotificationManager::class.java)
    protected val event = UUID.randomUUID().toString()
    protected val calls = CopyOnWriteArrayList<JSONObject>()
    protected lateinit var server: ServerSocket
    protected var screen: ActivityController<PanicAlarmActivity>? = null
    protected var sirena: ServiceController<PanicAlarmService>? = null

    /** Qué contesta el servidor en el intento número n (desde 1). Nulo: recibe y no contesta nunca. */
    @Volatile protected var says: (Int) -> Pair<Int, String>? = { QUEDO }
    protected val never = CountDownLatch(1)

    @Before
    fun preparar() {
        server = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
        thread(isDaemon = true) {
            while (true) {
                val x = try { server.accept() } catch (_: Exception) { return@thread } // se cerró al terminar la prueba
                thread(isDaemon = true) { x.use { serve(it) } }
            }
        }
        PanicLaneStore.setServer(app, "http://127.0.0.1:${server.localPort}", "clave")
    }

    @After
    fun cerrar() {
        never.countDown()
        server.close()
        screen?.pause()?.stop()?.destroy()
        PanicAlarm.stopAll(app)
        PanicNotice.appShows(null)
        PanicNotice.appOpen(false)
        idle()
        sirena?.destroy()
        muereLaApp()
        app.getSharedPreferences("saasdag_panic_answers", 0).edit().clear().commit()
        nm.cancelAll()
    }

    protected fun serve(x: Socket) {
        val input = x.getInputStream().buffered()
        fun line(): String {
            val b = StringBuilder()
            while (true) { val c = input.read(); if (c < 0 || c == '\n'.code) return b.toString().trim(); b.append(c.toChar()) }
        }
        val name = line().split(" ").getOrNull(1)?.substringAfterLast('/') ?: return
        assertEquals("panic_answer", name)
        var length = 0
        while (true) {
            val h = line()
            if (h.isEmpty()) break
            if (h.startsWith("Content-Length:", ignoreCase = true)) length = h.substringAfter(':').trim().toInt()
        }
        val sent = ByteArray(length)
        var n = 0
        while (n < length) { val k = input.read(sent, n, length - n); if (k < 0) return; n += k }
        calls.add(JSONObject(String(sent)))
        val answer = says(calls.size)
        if (answer == null) { never.await(60, TimeUnit.SECONDS); return }
        val body = answer.second.toByteArray()
        x.getOutputStream().write("HTTP/1.1 ${answer.first} X\r\nContent-Length: ${body.size}\r\nConnection: close\r\n\r\n".toByteArray() + body)
    }

    protected fun idle() = shadowOf(Looper.getMainLooper()).idle()

    protected fun until(what: String, seconds: Long = 8, ok: () -> Boolean) {
        val end = System.nanoTime() + seconds * 1_000_000_000L
        while (true) {
            idle()
            if (ok()) return
            assertTrue("no pasó en $seconds s: $what. Se lee: ${read()}", System.nanoTime() < end)
            Thread.sleep(20)
        }
    }

    protected fun red(on: Boolean) {
        val cm = app.getSystemService(ConnectivityManager::class.java)
        val caps = ShadowNetworkCapabilities.newInstance()
        if (on) {
            shadowOf(caps).addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            shadowOf(caps).addCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
        }
        shadowOf(cm).setNetworkCapabilities(cm.activeNetwork, caps)
        assertEquals(on, PanicLaneNet.online(app))
    }

    protected fun sinInternet() { red(false); server.close() }

    protected fun alarma(vararg more: Pair<String, String>) = mapOf(
        "type" to "panic", "event_id" to event, "ring" to "1", "sender_name" to "Beto", "site_name" to "Casa", "site_id" to "s",
        "sender_phone" to "5550", "answer_key" to "ana.firma", "answer_role" to "supervisor",
    ) + more

    protected val pedro = arrayOf("peer" to "1", "post_name" to "Portón", "lat" to "14.6", "lng" to "-90.5", "answer_role" to "guard")

    /** Llega la alarma: arranca la sirena y se abre (o vuelve al frente) la pantalla roja, como en el teléfono. */
    protected fun suenaLaAlarma(data: Map<String, String> = alarma()) {
        PanicAlarm.show(app, data)
        idle()
        while (true) {
            val i = shadowOf(app).nextStartedService ?: break
            if (i.component?.className == PanicAlarmService::class.java.name) {
                val s = sirena ?: Robolectric.buildService(PanicAlarmService::class.java).create().also { sirena = it }
                s.get().onStartCommand(i, 0, 1)
            }
        }
        val i = PanicAlarm.alarmIntent(app, data)
        val now = screen
        if (now != null && !now.get().isFinishing) now.newIntent(i) else abre(i)
        assertTrue("la sirena suena", suena())
    }

    protected fun abre(i: Intent) { screen = Robolectric.buildActivity(PanicAlarmActivity::class.java, i).setup() }

    protected fun suena() = PanicAlarm.sounding(app)
    protected fun step() = PanicAnswerRun.of(app, event)?.step

    /** Android cierra la app: de la memoria no queda nada, y de los avisos y lo guardado, todo. */
    protected fun muereLaApp() = PanicAnswerRun.forgetMemory()

    protected fun views(v: View): List<View> = listOf(v) + if (v is ViewGroup) (0 until v.childCount).flatMap { views(v.getChildAt(it)) } else emptyList()
    protected fun all() = views(screen!!.get().findViewById(android.R.id.content))
    protected fun read(): List<String> = if (screen == null) emptyList() else all().filterIsInstance<TextView>().map { it.text.toString() }
    protected fun sees(words: String) = read().any { it.contains(words) }
    protected fun button(label: String) = all().filterIsInstance<Button>().firstOrNull { it.text.toString() == label }
    protected fun tap(label: String) { (button(label) ?: error("no está el botón $label: ${read()}")).performClick(); idle() }
    protected fun closed() = screen!!.get().isFinishing

    /** La notificación con el resultado (no la de "avisando" ni la de la sirena). */
    protected fun notice(): Notification? = nm.activeNotifications.firstOrNull { it.id == PanicAlarm.idFor(event) + 3 }?.notification
    protected fun noticeText() = notice()?.extras?.getCharSequence(Notification.EXTRA_TEXT)?.toString()

    protected fun noticeTitle() = notice()?.extras?.getCharSequence(Notification.EXTRA_TITLE)?.toString()

    /** El botón de encender: la pantalla roja deja de verse. */
    protected fun apaga() { screen!!.pause().stop(); idle() }

    protected fun started(): List<Intent> = generateSequence { shadowOf(app).nextStartedActivity }.toList()

    protected companion object {
        val QUEDO = 200 to """{"result":"registrado","sender_name":"Beto","goes":true}"""
    }
}
