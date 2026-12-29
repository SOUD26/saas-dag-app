package com.saasdag.saas_dag_app

import android.Manifest
import android.app.Application
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.content.Context
import android.content.Intent
import android.database.sqlite.SQLiteOpenHelper
import android.location.Location
import android.location.LocationManager
import android.net.ConnectivityManager
import android.os.BatteryManager
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowLog
import org.robolectric.shadows.ShadowSystemClock
import org.robolectric.util.ReflectionHelpers
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.time.Duration
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread

/**
 * El servicio de turno de verdad, con Android simulado, contra un servidor en este equipo: el recorrido no le cambia nada al latido
 * ni al pánico, y lo que falta por mandar sale después sin leer el GPS. No reemplaza medir la batería en el Redmi.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class TrackLaneServiceTest {
    private val app: Application get() = RuntimeEnvironment.getApplication()
    private val lm get() = app.getSystemService(LocationManager::class.java)
    private val jobs get() = app.getSystemService(JobScheduler::class.java)

    private class Call(val name: String, val body: JSONObject, val up: Long)
    private val calls = CopyOnWriteArrayList<Call>()
    private val beats = AtomicInteger()
    private lateinit var server: ServerSocket

    /** Qué contesta la base al recorrido. null = recibe y no contesta nunca. */
    @Volatile private var track: ((JSONObject) -> String?)? = null
    @Volatile private var gps = true
    /** La ubicación la pone una app de ubicación falsa. */
    @Volatile private var falsa = false
    /** Alguien pidió el GPS. */
    @Volatile private var asked = false
    @Volatile private var alive = true

    private val limites = """"leer_s":20,"mandar_s":60,"quieto_s":120,"sin_sensor_s":60,"reintento_s":900,"bateria_min":20,"cola_max":3000,"envio_max":100,"vive_s":86400"""
    private fun orden(modo: String, extra: String = "") = """{"modo":"$modo",$limites$extra}"""
    private fun guarda(b: JSONObject, says: String = "guardada", orden: String): String {
        val r = b.getJSONArray("p_reads")
        val all = (0 until r.length()).joinToString(",") { "\"${r.getJSONObject(it).getString("id")}\":\"$says\"" }
        return """{"orden":$orden,"aviso":1,"lecturas":{$all}}"""
    }

    @Before
    fun deTurno() {
        // Cada prueba empieza con la cola vacía: la conexión a la de antes vive en el objeto.
        TrackStore::class.java.getDeclaredField("helper").apply { isAccessible = true }.set(null, null)
        for (f in listOf("saasdag_track", "saasdag_beat", "saasdag_panic")) app.getSharedPreferences(f, Context.MODE_PRIVATE).edit().clear().commit()
        jobs.cancelAll()
        Settings.Global.putInt(app.contentResolver, Settings.Global.BOOT_COUNT, 1)
        shadowOf(app).grantPermissions(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_BACKGROUND_LOCATION)
        shadowOf(lm).setLocationEnabled(true)
        for (p in lm.allProviders) shadowOf(lm).setProviderEnabled(p, p == LocationManager.GPS_PROVIDER)
        shadowOf(app.getSystemService(BatteryManager::class.java)).setIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY, 80)
        server = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
        thread(isDaemon = true) {
            while (true) {
                val x = try { server.accept() } catch (_: Exception) { return@thread } // se cerró al terminar la prueba
                thread(isDaemon = true) { reply(x) }
            }
        }
        // El GPS contesta a quien lo pida, siempre desde el mismo lugar.
        thread(isDaemon = true) {
            while (alive) {
                if (shadowOf(lm).getLocationRequests(LocationManager.GPS_PROVIDER).isNotEmpty()) {
                    asked = true
                    if (gps) shadowOf(lm).simulateLocation(here())
                }
                Thread.sleep(5)
            }
        }
        BeatStore.configure(app, "http://127.0.0.1:${server.localPort}", "clave", "llave-a", "tel", "1")
        BeatStore.setActive(app, "Sitio de prueba")
    }

    @After
    fun fin() {
        stop()
        alive = false
        server.close()
    }

    private fun here() = Location(LocationManager.GPS_PROVIDER).apply {
        latitude = 14.6; longitude = -90.5; accuracy = 8f; time = System.currentTimeMillis(); elapsedRealtimeNanos = SystemClock.elapsedRealtimeNanos()
        isMock = falsa
    }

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
        val o = JSONObject(String(sent))
        calls.add(Call(name, o, SystemClock.elapsedRealtime()))
        // El latido 11 (el que sale cuando la media hora ya se midió) tarda en recibir respuesta, como en un equipo ocupado: sigue a
        // medias al apagar el servicio y no puede estorbar a la media hora siguiente.
        if (name == "guard_beat_ticket" && beats.incrementAndGet() % 11 == 0) Thread.sleep(2_000)
        val body = when (name) {
            "guard_beat_ticket" -> """{"stored":true,"on_post":true}"""
            "guard_track_send" -> (track ?: { _ -> null })(o) ?: return // sin contestar: la conexión queda abierta
            else -> """{"id":"p"}"""
        }
        if (body == "401") x.getOutputStream().write("HTTP/1.1 401 No\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".toByteArray())
        else x.getOutputStream().write("HTTP/1.1 200 OK\r\nContent-Length: ${body.length}\r\nConnection: close\r\n\r\n$body".toByteArray())
        x.close()
    }

    private var service: DutyService? = null
    private fun start() {
        service = Robolectric.buildService(DutyService::class.java, Intent()).create().startCommand(0, 1).get()
    }
    /** Apaga el servicio y espera a su hilo: un latido a medias tiene ocupado el envío (es uno para todo el proceso) y el servicio
     *  siguiente se quedaría sin mandar el suyo, con el reloj de la prueba detenido. */
    private fun stop() {
        // Se toma antes de apagar, porque al apagar el servicio lo suelta.
        val hilo = service?.let { ReflectionHelpers.getField<HandlerThread?>(it, "thread") }
        service?.onDestroy()
        service = null
        hilo?.join(30_000)
    }

    private fun reloj() = ReflectionHelpers.getField<HandlerThread>(service, "thread")

    private fun until(what: String, seconds: Long = 30, ok: () -> Boolean) {
        val end = System.nanoTime() + seconds * 1_000_000_000L
        while (!ok()) {
            assertTrue("no pasó en $seconds s: $what", System.nanoTime() < end)
            shadowOf(Looper.getMainLooper()).idle()
            Thread.sleep(5)
        }
    }
    private fun pass(seconds: Long) = ShadowSystemClock.advanceBy(Duration.ofSeconds(seconds))
    private fun of(name: String) = calls.filter { it.name == name }
    private fun reads() = of("guard_track_send").flatMap { c -> c.body.getJSONArray("p_reads").let { a -> (0 until a.length()).map { a.getJSONObject(it) } } }

    /** Media hora de turno: a qué hora salió cada latido, contada desde el primero, y con qué. */
    private fun latidos(): List<String> {
        calls.clear()
        start()
        for (i in 1..10) {
            until("latido $i") { of("guard_beat_ticket").size == i }
            // El reloj solo avanza con la siguiente vuelta ya puesta, que es lo único que espera tanto: en un equipo ocupado tarda más, y la prueba no depende de cuánto.
            until("la vuelta después del latido $i") { shadowOf(reloj().looper).nextScheduledTaskTime.toMillis() - SystemClock.uptimeMillis() > DutyService.EVERY_MS / 2 }
            repeat(9) { pass(20); Thread.sleep(8) }
        }
        val b = of("guard_beat_ticket").take(10)
        stop()
        return b.map { c ->
            val o = JSONObject(c.body.toString())
            for (k in listOf("p_id", "p_at")) assertTrue(o.remove(k) != null)
            "${(c.up - b[0].up + 10_000) / 20_000} $o"
        }
    }

    // C512
    @Test
    fun c512ElLatidoEsIgualConElRecorridoApagadoEncendidoOColgado() {
        TrackLane.configure(app, "guarda-a", "llave-a")
        track = { """{"orden":{"modo":"apagado","reintento_s":900},"lecturas":{}}""" }
        val apagado = latidos()
        assertEquals(10, apagado.size)
        assertEquals(0, reads().size)

        track = { guarda(it, orden = orden("seguir", ""","motivo":"ronda","por_s":86400""")) }
        val encendido = latidos()
        assertTrue("de verdad iba siguiendo: ${reads().size}", reads().size > 10)

        track = { null } // recibe y no contesta nunca
        val colgado = latidos()
        assertTrue(of("guard_track_send").isNotEmpty())

        assertEquals(apagado, encendido)
        assertEquals(apagado, colgado)
    }

    @Test
    fun c512ConElGpsOcupadoElPanicoSaleIgualYConSuUbicacion() {
        TrackLane.configure(app, "guarda-a", "llave-a")
        track = { guarda(it, orden = orden("seguir", ""","motivo":"ronda","por_s":86400""")) }
        start()
        until("siguiendo") { TrackLane.following }
        gps = false // el recorrido pide el GPS y se queda esperando
        until("GPS ocupado") { pass(20); shadowOf(lm).getLocationRequests(LocationManager.GPS_PROVIDER).isNotEmpty() }
        PanicLaneStore.configure(app, "http://127.0.0.1:${server.localPort}", "clave", "llave-a", "guarda-a")
        PanicLaneStore.add(app, JSONObject().put("id", "p").put("pressed_at", System.currentTimeMillis()).put("lat", 14.6).put("lng", -90.5))
        thread { PanicLaneWork.pass(app) }
        until("salió el pánico", 8) { of("panic_lane").isNotEmpty() }
        assertEquals(14.6, of("panic_lane")[0].body.getDouble("p_lat"), 1e-9)
        // Y quien lea la posición para un pánico tiene su propio pedido: no hace fila detrás del recorrido.
        gps = true
        var l: Location? = null
        thread { l = BeatSender.readLocation(app) }
        until("ubicación del pánico", 8) { l != null }
    }

    @Test
    fun c511ConLaColaLlenaSalenLasMasViejas() {
        val o = TrackRule.order(JSONObject("""{"modo":"latido","cola_max":3,"envio_max":10,"reintento_s":900,"vive_s":86400}"""), 0, 1, null)
        for (i in 1..5) TrackStore.add(app, "guarda-a", 1000L * i, 1000L * i, 0, null, false, "con", 3, "Claro", o)
        assertEquals(listOf(3000L, 4000L, 5000L), TrackStore.batch(app, "guarda-a", 9000, o).map { it.at })
    }

    @Test
    fun loQueNoAceptoElAvisoNoSeGuardaYAlAceptarSi() {
        TrackLane.configure(app, "guarda-a", "llave-a")
        track = { b -> if (b.getInt("p_notice") < 1) """{"orden":{"modo":"aviso"},"aviso":1,"lecturas":{}}""" else guarda(b, orden = orden("latido")) }
        start()
        until("pidió el aviso") { TrackStore.noticeFor(app, "guarda-a") == 1 }
        until("dos latidos") { pass(20); Thread.sleep(40); of("guard_beat_ticket").size >= 2 }
        assertEquals(0, reads().size + TrackStore.count(app))
        TrackStore.accept(app, "guarda-a", 1)
        TrackLane.ask()
        until("ya no lo pide") { TrackStore.noticeFor(app, "guarda-a") == 0 && TrackStore.order(app, "guarda-a")?.mode == "latido" }
        until("se guarda la del latido") { pass(20); Thread.sleep(40); reads().isNotEmpty() }
        val r = reads()[0]
        assertEquals(14.6, r.getDouble("lat"), 1e-9)
        assertEquals("con", r.getString("net"))
        assertTrue(r.getInt("age_s") < 60)
    }

    private fun runJob() {
        val job = Robolectric.buildService(TrackJob::class.java).create().get()
        asked = false
        job.onStartJob(ReflectionHelpers.newInstance(JobParameters::class.java))
        until("terminó el envío pendiente") { shadowOf(job).isJobFinished }
        assertFalse("el envío pendiente pidió el GPS", asked)
    }

    // C545
    @Test
    fun c545LoPendienteSaleDespuesDeEntregarSinLeerElGps() {
        TrackLane.configure(app, "guarda-a", "llave-a")
        track = { guarda(it, orden = orden("seguir", ""","motivo":"ronda","por_s":86400""")) }
        start()
        until("siguiendo") { TrackLane.following }
        track = { null } // se fue la señal: no contesta nadie
        until("lecturas esperando") { pass(20); Thread.sleep(40); TrackStore.count(app) >= 3 }
        stop()
        val n = TrackStore.count(app)
        val job = jobs.allPendingJobs.single()
        assertEquals(TrackJob::class.java.name, job.service.className)
        assertEquals("espera a que haya internet", android.app.job.JobInfo.NETWORK_TYPE_ANY, @Suppress("DEPRECATION") job.networkType)
        // Volvió el internet, con la app cerrada.
        until("el GPS quedó suelto") { shadowOf(lm).getLocationRequests(LocationManager.GPS_PROVIDER).isEmpty() }
        gps = false
        calls.clear()
        track = { guarda(it, orden = orden("no", ""","motivo":"sin_turno"""")) }
        runJob()
        assertEquals(n, reads().size)
        assertEquals(0, TrackStore.count(app))
        until("el trabajo se quitó") { jobs.allPendingJobs.isEmpty() }
        TrackJob.schedule(app)
        assertEquals("sin nada por mandar, no existe", 0, jobs.allPendingJobs.size)
    }

    private fun leave(owner: String, n: Int) {
        val o = TrackRule.order(JSONObject(orden("latido")), SystemClock.elapsedRealtime(), BeatStore.bootCount(app), null)
        TrackStore.setOrder(app, owner, o)
        repeat(n) { TrackStore.add(app, owner, System.currentTimeMillis() - 1000 + it, SystemClock.elapsedRealtime(), 0, null, false, "sin", null, null, o) }
    }

    // C546
    @Test
    fun c546CadaGuardaConSuLlave() {
        TrackLane.configure(app, "guarda-a", "llave-a")
        leave("guarda-a", 2)
        TrackLane.configure(app, "guarda-b", "llave-b")
        leave("guarda-b", 3)
        track = { b -> if (b.getString("p_ticket") == "llave-a") "401" else guarda(b, orden = orden("latido")) }
        runJob()
        val porLlave = of("guard_track_send").associate { it.body.getString("p_ticket") to it.body.getJSONArray("p_reads").length() }
        assertEquals(mapOf("llave-a" to 2, "llave-b" to 3), porLlave)
        assertEquals("lo de A espera", 2, TrackStore.count(app, "guarda-a"))
        assertNull(TrackStore.ticket(app, "guarda-a"))
        // Otra vuelta: con la llave vencida ni se intenta, y no sale con la de B.
        calls.clear()
        runJob()
        assertEquals(0, calls.size)
        // A vuelve a entrar en este teléfono: sale lo suyo, con su llave nueva.
        TrackLane.configure(app, "guarda-a", "llave-a2")
        runJob()
        assertEquals(listOf("llave-a2"), of("guard_track_send").map { it.body.getString("p_ticket") })
        assertEquals(0, TrackStore.count(app))
    }

    @Test
    fun c547TodaviaNoSeQuedaYNoSeRepiteEnseguida() {
        TrackLane.configure(app, "guarda-a", "llave-a")
        leave("guarda-a", 2)
        track = { guarda(it, says = "todavia_no", orden = orden("no", ""","motivo":"sin_turno"""")) }
        runJob()
        runJob()
        assertEquals(1, of("guard_track_send").size)
        assertEquals(2, TrackStore.count(app))
        leave("guarda-a", 1)
        runJob()
        assertEquals("la nueva sale sola", 1, of("guard_track_send").last().body.getJSONArray("p_reads").length())
        pass(900)
        runJob()
        assertEquals(3, of("guard_track_send").last().body.getJSONArray("p_reads").length())
    }

    @Test
    fun lasQueVencieronSeBorranAunqueSuGuardaNoVuelva() {
        TrackLane.configure(app, "guarda-a", "llave-a")
        val o = TrackRule.order(JSONObject(orden("latido")), 0, 1, null)
        TrackStore.setOrder(app, "guarda-a", o)
        TrackStore.add(app, "guarda-a", System.currentTimeMillis() - 86_400_001, 0, 0, null, false, "sin", null, null, o)
        TrackStore.refused(app, "guarda-a")
        TrackJob.schedule(app)
        assertEquals(0, TrackStore.count(app))
    }

    // C506, lado del teléfono: con esa marca la base no la usa para nada y la ficha dice "manda una ubicación falsa"
    @Test
    fun c506UnaUbicacionFalsaSaleMarcadaComoFalsa() {
        TrackLane.configure(app, "guarda-a", "llave-a")
        track = { guarda(it, orden = orden("seguir", ""","motivo":"ronda","por_s":86400""")) }
        start()
        until("salió una verdadera") { pass(20); Thread.sleep(40); reads().isNotEmpty() }
        assertFalse(reads().any { it.getBoolean("mocked") })
        falsa = true
        until("salió la falsa") { pass(20); Thread.sleep(40); reads().any { it.getBoolean("mocked") } }
        assertEquals("con su lugar", 14.6, reads().first { it.getBoolean("mocked") }.getDouble("lat"), 1e-9)
        val n = reads().size
        falsa = false
        until("y otra vez las verdaderas") { pass(20); Thread.sleep(40); reads().drop(n).any { !it.getBoolean("mocked") } }
    }

    // C515, lado del teléfono: el contador vuelve a cero al reiniciar, así que "hace cuánto" ya no se sabe
    @Test
    fun c515DespuesDeReiniciarLaEdadVaVacia() {
        TrackLane.configure(app, "guarda-a", "llave-a")
        track = { guarda(it, orden = orden("latido")) }
        val o = TrackRule.order(JSONObject(orden("latido")), SystemClock.elapsedRealtime(), 1, null)
        TrackStore.setOrder(app, "guarda-a", o)
        val okAt = System.currentTimeMillis() - 5000
        fun lectura() = TrackStore.add(app, "guarda-a", System.currentTimeMillis() - 1000, SystemClock.elapsedRealtime(), okAt, null, false, "sin", null, null, o)
        lectura()
        pass(60)
        runJob()
        assertEquals("sin reiniciar, lo que pasó de verdad", 60, reads().single().getInt("age_s"))

        calls.clear()
        lectura()
        pass(60) // el contador ya pasó del de la lectura: solo el número de encendido dice que se reinició
        Settings.Global.putInt(app.contentResolver, Settings.Global.BOOT_COUNT, 2)
        runJob()
        assertTrue("no se inventa", reads().single().isNull("age_s"))
        assertEquals("va la última hora que se supo bien", BeatSender.iso(okAt), reads().single().getString("good_at"))
    }

    // C512: en Android, un error que nadie atrapa en cualquier hilo cierra la app entera, con el servicio de turno adentro
    @Test
    fun c512UnErrorDelRecorridoNoTumbaElServicioDeTurno() {
        TrackLane.configure(app, "guarda-a", "llave-a")
        track = { guarda(it, orden = orden("seguir", ""","motivo":"ronda","por_s":86400""")) }
        val sinAtrapar = CopyOnWriteArrayList<Throwable>()
        val antes = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { _, e -> sinAtrapar.add(e) }
        try {
            start()
            until("siguiendo") { TrackLane.following }
            // Se dañó el archivo del recorrido: guardar, contar y mandar fallan.
            ReflectionHelpers.getField<SQLiteOpenHelper>(TrackStore, "helper").writableDatabase.execSQL("drop table reads")
            fun fallas() = ShadowLog.getLogsForTag("saasdag").count { it.msg.startsWith("Recorrido: SQLite") }
            until("falló al leer y al mandar") { pass(20); Thread.sleep(40); fallas() >= 4 }
            val n = of("guard_beat_ticket").size
            until("los latidos siguen") { pass(20); Thread.sleep(40); of("guard_beat_ticket").size >= n + 2 }
            stop() // al entregar también falla: deja lo pendiente
            assertEquals(emptyList<Throwable>(), sinAtrapar)
        } finally {
            Thread.setDefaultUncaughtExceptionHandler(antes)
        }
    }
}
