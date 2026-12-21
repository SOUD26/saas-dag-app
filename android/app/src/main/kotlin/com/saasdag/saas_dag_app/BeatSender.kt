package com.saasdag.saas_dag_app

import android.content.Context
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.os.Looper
import android.provider.Settings
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

/**
 * Arma y manda UN latido desde el teléfono, sin la app de Flutter y sin sesión: ubicación (si la hay), batería,
 * lista de preparación y versión. Todo con límite de tiempo: ni el GPS ni la red pueden dejarlo colgado.
 * Si no hay ubicación, el latido sale igual ("estoy vivo, sin ubicación").
 * Se llama siempre desde un hilo de trabajo, nunca desde el hilo de la pantalla.
 */
object BeatSender {
    /** ENDED = el servidor confirmó que este teléfono ya no tiene turno: quien llama apaga el servicio. */
    enum class Result { SENT, OFFLINE, REFUSED, NOT_READY, BUSY, ENDED }

    /** Cuánto debe sostener el servidor "ya no hay turno" antes de apagar: casi una vuelta del reloj. */
    private const val CONFIRM_MS = 150_000L
    /** Dos "ya no hay turno" son seguidos si entre uno y otro pasó a lo más vuelta y media del reloj. */
    private const val FRESH_MS = DutyService.EVERY_MS * 3 / 2
    /** Límite TOTAL de un envío, incluida la búsqueda del nombre del servidor (que no respeta los otros límites). */
    private const val POST_LIMIT_MS = 25_000L
    /** Sin poder enviar por menos de esto no es un corte (queda por debajo de los 6 min de "Sin señales"). */
    private const val MIN_OFFLINE_MS = 240_000L

    private val busy = AtomicBoolean(false)

    /** El último latido que no pudo salir: se reintenta tal cual (mismo id y misma hora) hasta el siguiente. */
    @Volatile private var pending: JSONObject? = null

    /** Latido nuevo. */
    fun beat(c: Context): Result = run(c, fresh = true)

    /** Reintento del que quedó sin salir (sin volver a leer el GPS). Sin pendiente no hace nada. */
    fun retry(c: Context): Result = if (pending == null) Result.SENT else run(c, fresh = false)

    private fun run(c: Context, fresh: Boolean): Result {
        if (!BeatStore.configured(c)) return Result.NOT_READY
        if (!busy.compareAndSet(false, true)) return Result.BUSY
        try {
            val body = if (fresh || pending == null) collect(c).also { pending = it } else pending!!
            // "Estuve dormido desde": viaja en cada intento hasta que el servidor conteste.
            val slept = BeatStore.sleptFrom(c)
            if (slept > 0) body.put("p_slept_from", iso(slept)) else body.remove("p_slept_from")
            // El dato del teléfono (por qué dejó de reportar): viaja en cada intento hasta que el servidor conteste.
            body.put("p_power", BeatStore.power(c, MIN_OFFLINE_MS))
            val r = post(c, body)
            if (r != Result.OFFLINE) pending = null
            if (r == Result.OFFLINE) BeatStore.sendFailed(c, airplaneOn(c))
            return r
        } finally {
            busy.set(false)
        }
    }

    private fun airplaneOn(c: Context): Boolean =
        try { Settings.Global.getInt(c.contentResolver, Settings.Global.AIRPLANE_MODE_ON, 0) == 1 } catch (_: Exception) { false }

    fun iso(ms: Long): String =
        SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US).apply { timeZone = TimeZone.getTimeZone("UTC") }.format(Date(ms))

    private fun collect(c: Context): JSONObject {
        val perms = JSONObject()
        for ((k, v) in PhoneReady.read(c)) perms.put(k, v)
        val loc = if (PhoneReady.hasLocation(c) && PhoneReady.gpsOn(c)) readLocation(c) else null
        val bm = c.getSystemService(BatteryManager::class.java)
        val pct = bm?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY) ?: -1
        val o = JSONObject()
        o.put("p_ticket", BeatStore.ticket(c))
        o.put("p_id", UUID.randomUUID().toString())
        o.put("p_at", iso(System.currentTimeMillis()))
        o.put("p_lat", loc?.latitude ?: JSONObject.NULL)
        o.put("p_lng", loc?.longitude ?: JSONObject.NULL)
        o.put("p_accuracy_m", if (loc != null && loc.hasAccuracy()) loc.accuracy.toDouble() else JSONObject.NULL)
        o.put("p_is_mocked", if (loc != null) isMock(loc) else JSONObject.NULL)
        o.put("p_battery", if (pct in 0..100) pct else JSONObject.NULL)
        o.put("p_charging", bm?.isCharging ?: JSONObject.NULL)
        o.put("p_perms", perms)
        o.put("p_phone_key", BeatStore.phone(c) ?: JSONObject.NULL)
        o.put("p_app_build", BeatStore.build(c) ?: JSONObject.NULL)
        // Telemetría del aparato (no de la persona): para medir intervalos y cierres de la app por modelo.
        o.put("p_phone_model", "${Build.MANUFACTURER} ${Build.MODEL}".trim())
        o.put("p_android", Build.VERSION.RELEASE ?: JSONObject.NULL)
        return o
    }

    private fun isMock(l: Location): Boolean =
        if (Build.VERSION.SDK_INT >= 31) l.isMock else @Suppress("DEPRECATION") l.isFromMockProvider

    private fun post(c: Context, body: JSONObject): Result {
        val conn = AtomicReference<HttpURLConnection?>(null)
        val out = AtomicReference(Result.OFFLINE)
        val t = Thread { out.set(send(c, body, conn)) }.apply { isDaemon = true; start() }
        try { t.join(POST_LIMIT_MS) } catch (_: InterruptedException) {}
        if (t.isAlive) {
            // Se venció el límite total: se corta y cuenta como sin señal (el mismo latido se reintenta).
            try { conn.get()?.disconnect() } catch (_: Exception) {}
            return Result.OFFLINE
        }
        return out.get()
    }

    private fun send(c: Context, body: JSONObject, holder: AtomicReference<HttpURLConnection?>): Result {
        var conn: HttpURLConnection? = null
        try {
            conn = (URL("${BeatStore.url(c)}/rest/v1/rpc/guard_beat_ticket").openConnection() as HttpURLConnection).apply {
                connectTimeout = 10_000
                readTimeout = 10_000
                requestMethod = "POST"
                doOutput = true
                // Como visitante: la sesión del teléfono puede estar vencida o cerrada y no debe estorbar.
                setRequestProperty("apikey", BeatStore.key(c))
                setRequestProperty("Content-Type", "application/json")
            }
            holder.set(conn)
            conn.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
            val code = conn.responseCode
            if (code in 200..299) {
                val text = conn.inputStream.bufferedReader().use { it.readText() }
                val o = try { JSONObject(text) } catch (_: Exception) { JSONObject() }
                // Sin turno, de turno en otro teléfono, o el puesto ya no es suyo (lo recibió el relevo o lo cerraron
                // desde la web): fuera del turno NO se manda nada, la ubicación tampoco.
                val noDuty = o.optBoolean("off_turn", false) || o.optBoolean("other_phone", false) ||
                    !o.optBoolean("on_post", true)
                BeatStore.delivered(c, text, o.optBoolean("stored", false), !noDuty, System.currentTimeMillis())
                return if (noDuty && BeatStore.serverSaysNoDuty(c, CONFIRM_MS, FRESH_MS)) Result.ENDED else Result.SENT
            }
            // 401/403 = la llave ya no vale (vencida o cuenta desactivada): tampoco se sigue mandando.
            // Otro 4xx = el servidor no lo acepta: reintentar lo mismo no lo arregla.
            if (code == 401 || code == 403) {
                BeatStore.refused(c)
                if (BeatStore.serverSaysNoDuty(c, CONFIRM_MS, FRESH_MS)) return Result.ENDED
            }
            return if (code >= 500 || code == 408 || code == 429) Result.OFFLINE else Result.REFUSED
        } catch (_: Exception) {
            return Result.OFFLINE // sin señal, o la red se colgó y venció el límite
        } finally {
            try { conn?.disconnect() } catch (_: Exception) {}
        }
    }

    // ---------- Ubicación con límite de tiempo ----------

    /** Hasta ~25 s en total. Prefiere una lectura de 100 m o mejor; si no llega, la mejor que hubo; si no, nada. */
    private fun readLocation(c: Context): Location? {
        val lm = c.getSystemService(LocationManager::class.java) ?: return null
        val plan = ArrayList<Pair<String, Long>>()
        try {
            if (Build.VERSION.SDK_INT >= 31 && lm.isProviderEnabled(LocationManager.FUSED_PROVIDER)) {
                plan.add(LocationManager.FUSED_PROVIDER to 8_000L)
            }
            if (lm.isProviderEnabled(LocationManager.GPS_PROVIDER)) plan.add(LocationManager.GPS_PROVIDER to 12_000L)
            if (lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER)) plan.add(LocationManager.NETWORK_PROVIDER to 5_000L)
        } catch (_: Exception) {
            return null
        }
        var best: Location? = null
        for ((provider, ms) in plan) {
            val l = one(lm, provider, ms) ?: continue
            val b = best
            if (b == null || !b.hasAccuracy() || (l.hasAccuracy() && l.accuracy < b.accuracy)) best = l
            if (l.hasAccuracy() && l.accuracy <= 100f) return l
        }
        if (best != null) return best
        // Última conocida, solo si es de hace menos de 2 min (una vieja diría que el guarda sigue donde ya no está).
        for ((provider, _) in plan) {
            try {
                val l = lm.getLastKnownLocation(provider) ?: continue
                if (System.currentTimeMillis() - l.time < 120_000L) return l
            } catch (_: SecurityException) {
                return null
            }
        }
        return null
    }

    private val direct = Executor { it.run() }

    private fun one(lm: LocationManager, provider: String, ms: Long): Location? {
        val latch = CountDownLatch(1)
        val out = AtomicReference<Location?>(null)
        try {
            if (Build.VERSION.SDK_INT >= 30) {
                val cancel = CancellationSignal()
                lm.getCurrentLocation(provider, cancel, direct) { l ->
                    out.set(l)
                    latch.countDown()
                }
                if (!latch.await(ms, TimeUnit.MILLISECONDS)) cancel.cancel()
            } else {
                val listener = object : LocationListener {
                    override fun onLocationChanged(l: Location) {
                        out.set(l)
                        latch.countDown()
                    }
                    @Deprecated("Deprecated in Java")
                    override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
                    override fun onProviderEnabled(provider: String) {}
                    override fun onProviderDisabled(provider: String) { latch.countDown() }
                }
                @Suppress("DEPRECATION")
                lm.requestSingleUpdate(provider, listener, Looper.getMainLooper())
                try {
                    latch.await(ms, TimeUnit.MILLISECONDS)
                } finally {
                    lm.removeUpdates(listener) // SIEMPRE se suelta el GPS, también al vencer el plazo
                }
            }
        } catch (_: SecurityException) {
            return null // Android no deja leer la ubicación ahora (servicio revivido sin "todo el tiempo")
        } catch (_: Exception) {
            return null
        }
        return out.get()
    }
}
