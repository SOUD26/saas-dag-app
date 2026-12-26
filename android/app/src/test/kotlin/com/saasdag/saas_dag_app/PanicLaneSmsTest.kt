package com.saasdag.saas_dag_app

import android.Manifest
import android.app.Activity
import android.app.Application
import android.app.PendingIntent
import android.content.Context
import android.content.IntentFilter
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Looper
import android.telephony.SmsManager
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.shadows.ShadowNetworkCapabilities
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.concurrent.thread

/**
 * El SMS del pánico con Android simulado y un servidor de verdad en este equipo (prueba real del 2026-12-22 en el
 * Redmi: llegaron 3 SMS y la app dijo "a 1 persona"; el pánico tardó 30 s en salir por internet). No reemplaza el
 * teléfono: la red de llamadas aquí contesta lo que la prueba le dice.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE, shadows = [PanicLaneSmsTest.Linea::class])
class PanicLaneSmsTest {
    private val app: Application get() = RuntimeEnvironment.getApplication()

    class Sent(val number: String, val text: String, val answer: PendingIntent)

    /** La línea del teléfono: anota cada SMS que Android recibió para mandar. */
    @Implements(SmsManager::class)
    class Linea {
        @Implementation fun divideMessage(text: String): ArrayList<String> = arrayListOf(text)
        @Implementation fun sendTextMessage(to: String, sc: String?, text: String, sent: PendingIntent, delivered: PendingIntent?) {
            noRecibe?.let { tried.add(to); throw it() }
            out.add(Sent(to, text, sent))
            if (dieAfterFirst) { dieAfterFirst = false; throw Muerte() }
        }
        companion object {
            val out = CopyOnWriteArrayList<Sent>()
            /** Números que la app le dio a Android y Android NO recibió (lanzó el error de [noRecibe]). */
            val tried = CopyOnWriteArrayList<String>()
            @Volatile var dieAfterFirst = false
            /** Android no recibe ningún SMS y lanza este error en vez de contestar por la red. null = recibe. */
            @Volatile var noRecibe: (() -> Exception)? = null
        }
        /** El proceso muere: no es un error que el carril pueda atrapar y seguir. */
        class Muerte : Error()
    }

    private val calls = CopyOnWriteArrayList<Pair<String, JSONObject>>()
    @Volatile private var attended = false
    private lateinit var server: ServerSocket
    private val id = UUID.randomUUID().toString()

    @Before
    fun preparar() {
        Linea.out.clear()
        Linea.tried.clear()
        Linea.dieAfterFirst = false
        Linea.noRecibe = null
        server = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
        thread(isDaemon = true) {
            while (true) {
                val x = try { server.accept() } catch (_: Exception) { return@thread } // se cerró al terminar la prueba
                thread(isDaemon = true) { x.use { reply(it) } }
            }
        }
        shadowOf(app).grantPermissions(Manifest.permission.SEND_SMS)
        // En el teléfono lo registra el manifiesto; aquí no hay manifiesto.
        app.registerReceiver(PanicSmsReceiver(), IntentFilter().apply { addDataScheme("panico-sms") }, Context.RECEIVER_NOT_EXPORTED)
    }

    @After
    fun cerrar() = server.close()

    /** Contesta una llamada como el servidor de verdad (el Android de las pruebas no trae un servidor HTTP hecho). */
    private fun reply(x: Socket) {
        val input = x.getInputStream().buffered()
        fun line(): String {
            val b = StringBuilder()
            while (true) { val c = input.read(); if (c < 0 || c == '\n'.code) return b.toString().trim(); b.append(c.toChar()) }
        }
        val name = line().split(" ")[1].substringAfterLast('/')
        var length = 0
        while (true) {
            val h = line()
            if (h.isEmpty()) break
            if (h.startsWith("Content-Length:", ignoreCase = true)) length = h.substringAfter(':').trim().toInt()
        }
        val sent = ByteArray(length)
        var n = 0
        while (n < length) { val k = input.read(sent, n, length - n); if (k < 0) return; n += k }
        calls.add(name to JSONObject(String(sent)))
        val body = when (name) {
            "panic_lane" -> """{"id":"$id","site_name":"Casa"}"""
            "panic_lane_state" -> """{"found":true,"attended":$attended,"attended_name":"Sahir","closed":false,"cancelled":false}"""
            else -> "null"
        }
        x.getOutputStream().write("HTTP/1.1 200 OK\r\nContent-Length: ${body.length}\r\nConnection: close\r\n\r\n$body".toByteArray())
    }

    /** Pánico presionado hace [ageMs] con tres personas en la cadena. */
    private fun press(ageMs: Long, url: String = "http://127.0.0.1:${server.localPort}") {
        PanicLaneStore.configure(app, url, "clave", "llave", "guarda-a")
        PanicLaneStore.setContacts(app, listOf("1", "2", "3"))
        PanicLaneStore.add(app, JSONObject().put("id", id).put("pressed_at", System.currentTimeMillis() - ageMs)
            .put("sms_not_received", "No llego al sistema").put("sms_unattended", "Sin atender"))
    }

    /** Sin esto el teléfono simulado dice que no tiene internet (aunque el servidor de la prueba conteste). */
    private fun conInternet() {
        val cm = app.getSystemService(ConnectivityManager::class.java)
        val caps = ShadowNetworkCapabilities.newInstance()
        shadowOf(caps).addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        shadowOf(caps).addCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
        shadowOf(cm).setNetworkCapabilities(cm.activeNetwork, caps)
        assertTrue(PanicLaneNet.online(app))
    }

    /** Una vuelta del carril en su propio hilo, como en el servicio. */
    private fun pass(): Thread = Thread { PanicLaneWork.pass(app) }.apply { start() }

    private fun until(what: String, seconds: Long = 5, ok: () -> Boolean) {
        val end = System.nanoTime() + seconds * 1_000_000_000L
        while (!ok()) {
            assertTrue("no pasó en $seconds s: $what", System.nanoTime() < end)
            shadowOf(Looper.getMainLooper()).idle()
            Thread.sleep(20)
        }
    }

    private fun answer(s: Sent, code: Int) {
        s.answer.send(app, code, null)
        shadowOf(Looper.getMainLooper()).idle()
    }

    private fun confirmed(): Int {
        val o = PanicLaneStore.get(app, id)!!
        val a = o.optJSONArray("sms") ?: return o.optInt("sms_count")
        return (0 until a.length()).count { a.getJSONObject(it).optString("st") == "OK" }
    }

    private fun called(name: String) = calls.count { it.first == name }

    /** Pasan [seconds]: el carril usa la hora real, así que en vez de adelantar el reloj se envejece lo guardado. */
    private fun later(seconds: Long) {
        val ms = seconds * 1000
        fun older(o: JSONObject, vararg fields: String) = fields.forEach { if (o.optLong(it) > 0L) o.put(it, o.getLong(it) - ms) }
        PanicLaneStore.update(app, id) { o ->
            older(o, "pressed_at", "sent_at", "tried_at", "asked_at", "report_tried_at", "sms_at", "sms_from")
            val a = o.optJSONArray("sms") ?: return@update
            for (i in 0 until a.length()) older(a.getJSONObject(i), "at")
        }
    }

    @Test
    fun esperarLaRespuestaDelSmsNoFrenaElInternet() {
        press(13_000)
        pass()
        until("SMS entregados") { Linea.out.size == 3 }
        // Nadie contesta por los SMS: el pánico tiene que salir igual, ya.
        val end = System.nanoTime() + 5_000_000_000L
        while (called("panic_lane") == 0) {
            assertTrue("el pánico esperó a los SMS", System.nanoTime() < end)
            pass().join(200)
        }
    }

    @Test
    fun unaRedTrabadaNoAtrasaElSms() {
        // Un servidor que acepta y no contesta nunca.
        ServerSocket(0, 50, InetAddress.getByName("127.0.0.1")).use { mudo ->
            press(11_000, "http://127.0.0.1:${mudo.localPort}")
            conInternet()
            pass()
            until("empezó a salir por internet") { PanicLaneStore.get(app, id)!!.optLong("tried_at") > 0L }
            later(1) // se cumplen los 12 s con el envío todavía colgado
            pass()
            until("SMS a los 12 s", seconds = 3) { Linea.out.size == 3 }
        }
    }

    @Test
    fun laConfirmaciónQueLlegaTardeTambiénCuenta() {
        press(13_000)
        val p = pass()
        until("SMS entregados") { Linea.out.size == 3 }
        answer(Linea.out[0], Activity.RESULT_OK)
        p.join(25_000) // la versión anterior dejaba de escuchar a los 20 s
        assertEquals(1, confirmed())
        later(40)
        answer(Linea.out[1], Activity.RESULT_OK)
        answer(Linea.out[2], Activity.RESULT_OK)
        assertEquals(3, confirmed())
    }

    @Test
    fun unSoloSmsPorNúmeroSalvoQueNoHubieraLínea() {
        press(13_000)
        val p = pass()
        until("SMS entregados") { Linea.out.size == 3 }
        answer(Linea.out[0], SmsManager.RESULT_ERROR_GENERIC_FAILURE) // error ambiguo: pudo haber llegado
        answer(Linea.out[1], SmsManager.RESULT_ERROR_NO_SERVICE) // no salió, seguro; y el tercero no contesta
        p.join(25_000)
        until("recibido por el servidor") { pass().join(500); PanicLaneStore.get(app, id)!!.optLong("sent_at") > 0L }
        repeat(12) { later(40); pass().join(2_000) }
        assertEquals(listOf("1", "2", "3", "2"), Linea.out.map { it.number })
        // Ya llegó al sistema: el repetido no puede decir "No llego al sistema".
        assertEquals("Sin atender", Linea.out[3].text)
        assertEquals(3, PanicLaneStore.smsStatus(PanicLaneStore.get(app, id)!!, System.currentTimeMillis())["sms_sent"])
    }

    @Test
    fun siYaLoAtiendenNoSeRepite() {
        conInternet()
        press(13_000)
        pass()
        until("SMS entregados") { Linea.out.size == 3 }
        Linea.out.forEach { answer(it, SmsManager.RESULT_ERROR_NO_SERVICE) } // lo único que se repetiría
        until("recibido por el servidor") { pass().join(500); PanicLaneStore.get(app, id)!!.optLong("sent_at") > 0L }
        until("nada saliendo") { !PanicLaneWork.busy() } // una pregunta de antes de que lo atendieran
        attended = true
        later(40)
        until("preguntó") { pass().join(500); PanicLaneStore.get(app, id)!!.optBoolean("attended") }
        repeat(5) { later(60); pass().join(2_000) }
        assertEquals(3, Linea.out.size)
    }

    @Test
    fun elCasoRecibeLaCuentaYLaCorrigeSiCambia() {
        press(13_000)
        pass()
        until("SMS entregados") { Linea.out.size == 3 }
        answer(Linea.out[0], Activity.RESULT_OK)
        fun last() = calls.lastOrNull { it.first == "panic_lane_sms" }?.second
        until("cuenta: 1 enviado y 2 saliendo") { later(1); pass().join(500); last()?.optInt("p_confirmed") == 1 }
        assertEquals(1, last()!!.getInt("p_total"))
        assertEquals(listOf(2, 0), listOf(last()!!.getInt("p_sending"), last()!!.getInt("p_missing")))
        attended = true // aunque ya lo atiendan, la confirmación tardía corrige la cuenta
        answer(Linea.out[1], Activity.RESULT_OK)
        answer(Linea.out[2], Activity.RESULT_OK)
        val before = last()!!.getInt("p_rev")
        until("cuenta 3 de 3") { later(1); pass().join(500); last()?.optInt("p_confirmed") == 3 }
        assertEquals(listOf(3, 0), listOf(last()!!.getInt("p_total"), last()!!.getInt("p_missing")))
        assertTrue("el orden sube", last()!!.getInt("p_rev") > before)
        until("sin nada pendiente") { !PanicLaneWork.busy() && !PanicLaneStore.hasWork(app) }
    }

    @Test
    fun elCasoSabeQueADosNoLesSalióPorFaltaDeLínea() {
        press(13_000)
        pass()
        until("SMS entregados") { Linea.out.size == 3 }
        answer(Linea.out[0], Activity.RESULT_OK)
        answer(Linea.out[1], SmsManager.RESULT_ERROR_NO_SERVICE)
        answer(Linea.out[2], SmsManager.RESULT_ERROR_NO_SERVICE)
        fun reports() = calls.filter { it.first == "panic_lane_sms" }.map { it.second }
        until("la cuenta llegó al caso") { later(1); pass().join(500); reports().isNotEmpty() }
        until("nada saliendo") { !PanicLaneWork.busy() }
        repeat(4) { later(15); pass().join(2_000) } // se les repite: nadie contesta todavía
        assertTrue("se repitió", Linea.out.size > 3)
        until("nada saliendo") { !PanicLaneWork.busy() }
        assertEquals("nunca más de los que salieron, y sin repetir la misma cuenta", listOf(listOf(1, 1, 2)),
            reports().filter { it.getInt("p_sending") == 0 }.map { listOf(it.getInt("p_confirmed"), it.getInt("p_total"), it.getInt("p_missing")) })
    }

    private fun estados(): List<String> =
        PanicLaneStore.get(app, id)!!.getJSONArray("sms").let { a -> (0 until a.length()).map { a.getJSONObject(it).getString("st") } }

    @Test
    fun sinLíneaAndroid14LanzaUnErrorDePermisoYElSmsSeRepiteHastaQueSale() {
        // Caso real (2026-12-23, Android 14, modo avión con Wi-Fi): sin línea Android no contesta "sin línea" por la red;
        // lanza un error de permiso suyo al recibir el SMS. Antes eso contaba como "rechazado" y no se repetía nunca.
        Linea.noRecibe = { SecurityException("getSubscriptionUserHandle: Neither user 10190 nor current process has android.permission.MANAGE_SUBSCRIPTION_USER_ASSOCIATION") }
        press(13_000)
        pass().join(2_000)
        assertEquals("se intentó con los tres", listOf("1", "2", "3"), Linea.tried.toList())
        assertEquals("quedan por repetir, no rechazados", listOf("NO_LINE", "NO_LINE", "NO_LINE"), estados())
        assertTrue("el carril sigue vivo para repetirlos", PanicLaneStore.hasWork(app))
        assertEquals("y lo dice: faltan los tres", 3, status()["sms_missing"])
        later(15)
        pass().join(2_000)
        assertEquals("se repite mientras no haya línea", 6, Linea.tried.size)
        // Vuelve la línea: salen los tres, una sola vez cada uno.
        Linea.noRecibe = null
        later(15)
        pass().join(2_000)
        assertEquals(listOf("1", "2", "3"), Linea.out.map { it.number })
        Linea.out.forEach { answer(it, Activity.RESULT_OK) }
        assertEquals(3, confirmed())
        later(15)
        pass().join(2_000)
        assertEquals("confirmados no se repiten", 3, Linea.out.size)
    }

    @Test
    fun unNúmeroMalEscritoSíEsRechazoYNoSeRepite() {
        Linea.noRecibe = { IllegalArgumentException("Invalid destinationAddress") }
        press(13_000)
        pass().join(2_000)
        assertEquals(listOf("REJECTED", "REJECTED", "REJECTED"), estados())
        later(15)
        pass().join(2_000)
        assertEquals("no se insiste con un número inválido", 3, Linea.tried.size)
    }

    @Test
    fun unErrorAmbiguoAlEntregarNoSeRepite() {
        // Android 14 puede fallar DESPUÉS de pasar el SMS a la radio (p. ej. al revisar si es número de emergencia): no se
        // sabe si salió. Repetirlo podría mandar dos al mismo número; la regla es uno por número.
        Linea.noRecibe = { IllegalStateException("isEmergencyNumber") }
        press(13_000)
        pass().join(2_000)
        assertEquals(listOf("1", "2", "3"), Linea.tried.toList())
        assertEquals("ni falta ni rechazado: no se sabe", listOf("HANDING", "HANDING", "HANDING"), estados())
        assertEquals("no se cuentan como 'faltan'", 0, status()["sms_missing"])
        later(15)
        pass().join(2_000)
        later(100)
        pass().join(2_000)
        assertEquals("no se repite ninguno", 3, Linea.tried.size)
    }

    private fun status() = PanicLaneStore.smsStatus(PanicLaneStore.get(app, id)!!, System.currentTimeMillis())

    @Test
    fun siLaAppMuereAlEntregarElPrimeroLosDemásSalenAlRevivir() {
        press(13_000)
        // Revisión del PR 201 (F3): la línea recibe el primero y la app muere ahí mismo, antes de seguir con los demás.
        Linea.dieAfterFirst = true
        try { PanicLaneWork.pass(app) } catch (_: Linea.Muerte) {}
        assertEquals(listOf("1"), Linea.out.map { it.number })
        until("nada saliendo") { !PanicLaneWork.busy() }
        pass().join(2_000)
        assertEquals("salen los que faltaban y el primero no se repite", listOf("1", "2", "3"), Linea.out.map { it.number })
        answer(Linea.out[1], Activity.RESULT_OK)
        answer(Linea.out[2], Activity.RESULT_OK)
        later(100)
        assertEquals("del primero no se afirma nada", listOf<Any?>(2, 0, 1), status().let { listOf(it["sms_sent"], it["sms_missing"], it["sms_unknown"]) })
        answer(Linea.out[0], Activity.RESULT_OK) // Android sí lo tenía: su respuesta tardía lo corrige
        assertEquals(listOf<Any?>(3, 0), status().let { listOf(it["sms_sent"], it["sms_unknown"]) })
    }

    @Test
    fun duranteElSegundoIntentoLaAppSabeQueQuedaAlgoPorEsperar() {
        // SOS del supervisor sin línea (revisión del PR 201, F1): vuelve la línea y sale el segundo intento.
        val now = System.currentTimeMillis()
        PanicLaneStore.add(app, JSONObject().put("id", id).put("sms_only", true).put("pressed_at", now).put("sms_from", now)
            .put("numbers", org.json.JSONArray(listOf("7", "8", "9"))).put("sms_not_received", "A").put("sms_unattended", "B"))
        pass().join(2_000)
        Linea.out.toList().forEach { answer(it, SmsManager.RESULT_ERROR_NO_SERVICE) }
        later(15)
        pass().join(2_000)
        assertEquals(6, Linea.out.size)
        assertEquals("la app no puede irse todavía", true, status()["sms_pending"])
        assertEquals("no ha salido, y se le sigue intentando", listOf<Any?>(3, 3, true), status().let { listOf(it["sms_missing"], it["sms_no_line"], it["sms_retrying"]) })
        Linea.out.drop(3).forEach { answer(it, Activity.RESULT_OK) }
        assertEquals(listOf<Any?>(3, 0, false), status().let { listOf(it["sms_sent"], it["sms_missing"], it["sms_pending"]) })
    }

    @Test
    fun unSinLíneaQueLlegaDespuésDe90sSeRepiteYSeFrenaSiYaAtienden() {
        // Menor m2 de la revisión del PR 201, con el SOS del supervisor: a los 90 s el carril daba el SMS por terminado y
        // borraba los números; un "sin línea" posterior quedaba como "se sigue intentando" sin poder repetirse, y la app
        // ya no lo seguía.
        val now = System.currentTimeMillis()
        PanicLaneStore.add(app, JSONObject().put("id", id).put("sms_only", true).put("pressed_at", now).put("sms_from", now)
            .put("sent_at", now).put("numbers", org.json.JSONArray(listOf("7", "8", "9"))).put("sms_not_received", "A").put("sms_unattended", "B"))
        pass().join(2_000)
        assertEquals(listOf("7", "8", "9"), Linea.out.map { it.number })
        answer(Linea.out[0], Activity.RESULT_OK)
        later(100) // pasaron los 90 s: ya no "están saliendo"
        pass().join(2_000)
        assertEquals(listOf<Any?>(3, 0), status().let { listOf(it["sms_sent"], it["sms_sending"]) })
        assertEquals("la app no puede irse: la red todavía puede decir 'sin línea'", true, status()["sms_pending"])
        answer(Linea.out[1], SmsManager.RESULT_ERROR_NO_SERVICE)
        until("se le repite al que no tuvo línea") { pass().join(500); Linea.out.size == 4 }
        assertEquals("8", Linea.out[3].number)
        assertEquals("ya estaba en el sistema", "B", Linea.out[3].text)
        assertEquals(true, status()["sms_pending"])
        // La app, que sigue ahí, ve que ya lo atienden y se lo dice al teléfono. Otro "sin línea" tardío ya no se repite.
        PanicLaneStore.update(app, id) { it.put("attended", true) }
        answer(Linea.out[2], SmsManager.RESULT_ERROR_NO_SERVICE)
        answer(Linea.out[3], SmsManager.RESULT_ERROR_NO_SERVICE)
        repeat(3) { later(15); pass().join(2_000) }
        assertEquals("atendido: no sale ninguno más", 4, Linea.out.size)
        assertEquals("y la cuenta dice la verdad", listOf<Any?>(1, 1, 2, false), status().let { listOf(it["sms_ok"], it["sms_sent"], it["sms_missing"], it["sms_retrying"]) })
        later(700)
        pass().join(2_000)
        assertEquals("pasado el plazo no queda nada por esperar", false, status()["sms_pending"])
    }

    @Test
    fun elSmsDelSupervisorUsaLaMismaCuentaYNoMandaElPánicoPorElCarril() {
        PanicLaneStore.configure(app, "http://127.0.0.1:${server.localPort}", "clave", "llave", "guarda-a")
        val now = System.currentTimeMillis()
        PanicLaneStore.add(app, JSONObject().put("id", id).put("sms_only", true).put("pressed_at", now).put("sms_from", now)
            .put("numbers", org.json.JSONArray(listOf("7", "8"))).put("sms_not_received", "A").put("sms_unattended", "B"))
        pass().join(2_000)
        assertEquals(listOf("7", "8"), Linea.out.map { it.number })
        answer(Linea.out[0], Activity.RESULT_OK)
        answer(Linea.out[1], SmsManager.RESULT_ERROR_RADIO_OFF)
        later(40)
        pass().join(2_000)
        assertEquals(listOf("7", "8", "8"), Linea.out.map { it.number })
        assertEquals("la app lo retoma si se cerró", listOf(id), PanicLaneStore.smsForApp(app).map { it.getString("id") })
        val s = PanicLaneStore.smsStatus(PanicLaneStore.get(app, id)!!, System.currentTimeMillis())
        assertEquals(1, s["sms_ok"])
        assertEquals("al que no tenía línea no le ha salido", 1, s["sms_sent"])
        assertEquals(1, s["sms_missing"])
        assertEquals(1, s["sms_no_line"])
        later(700)
        pass().join(2_000)
        assertEquals("a los 10 min se deja de repetir", 3, Linea.out.size)
        assertEquals("ya terminó: no hay nada que retomar", 0, PanicLaneStore.smsForApp(app).size)
        assertEquals(0, calls.size)
    }
}
