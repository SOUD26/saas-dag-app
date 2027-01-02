package com.saasdag.saas_dag_app

import android.Manifest
import android.app.PendingIntent
import android.content.Context
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.telephony.SmsManager
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.atomic.AtomicReference

/**
 * La red y el SMS del carril del pánico, sin la app de Flutter y sin sesión. Todo con límite de tiempo: nada
 * puede dejar el carril colgado. Se llama desde el hilo de trabajo del servicio.
 */
object PanicLaneNet {
    /** Límite TOTAL de un envío (incluye buscar el nombre del servidor, que no respeta los otros límites). */
    private const val POST_LIMIT_MS = 8_000L

    class Reply(val code: Int, val body: String)

    /** [left]: el envío llegó a salir del teléfono. Con [left] y sin [reply] no se sabe si el servidor lo recibió. */
    class Call(val reply: Reply?, val left: Boolean)

    private enum class Gate { WAITING, LEFT, CLOSED }

    /** El teléfono tiene internet que funciona (Wi-Fi o datos). Sin esto el SMS sale de una vez. */
    fun online(c: Context): Boolean = try {
        val cm = c.getSystemService(ConnectivityManager::class.java)
        val caps = cm?.getNetworkCapabilities(cm.activeNetwork)
        caps != null && caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
    } catch (_: Exception) { true } // si no se puede saber, se intenta por internet y el SMS sale a los 12 s

    fun iso(ms: Long): String =
        SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US).apply { timeZone = TimeZone.getTimeZone("UTC") }.format(Date(ms))

    /** Llama a una función del servidor como visitante (la llave del teléfono es el permiso). null = sin respuesta. */
    fun rpc(c: Context, name: String, body: JSONObject): Reply? =
        send(c, name, body, limitMs = POST_LIMIT_MS, readMs = 6_000, lateToo = true).reply

    /** Lo mismo, con otro límite. Lo que no salió dentro del límite ya no sale: quien llama va a decir que no se mandó. */
    fun call(c: Context, name: String, body: JSONObject, limitMs: Long): Call =
        send(c, name, body, limitMs, readMs = limitMs.toInt(), lateToo = false)

    /** [lateToo]: si se conecta después del límite, sale igual (al SOS le conviene: tarde es mejor que nunca). */
    private fun send(c: Context, name: String, body: JSONObject, limitMs: Long, readMs: Int, lateToo: Boolean): Call {
        val holder = AtomicReference<HttpURLConnection?>(null)
        val out = AtomicReference<Reply?>(null)
        val gate = AtomicReference(Gate.WAITING)
        val t = Thread {
            var conn: HttpURLConnection? = null
            try {
                conn = (URL("${PanicLaneStore.url(c)}/rest/v1/rpc/$name").openConnection() as HttpURLConnection).apply {
                    connectTimeout = 6_000
                    readTimeout = readMs
                    requestMethod = "POST"
                    doOutput = true
                    setRequestProperty("apikey", PanicLaneStore.key(c))
                    setRequestProperty("Content-Type", "application/json")
                }
                holder.set(conn)
                conn.connect()
                if (!gate.compareAndSet(Gate.WAITING, Gate.LEFT)) return@Thread
                conn.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
                val code = conn.responseCode
                val stream = if (code in 200..299) conn.inputStream else conn.errorStream
                out.set(Reply(code, stream?.bufferedReader()?.use { it.readText() } ?: ""))
            } catch (_: Exception) {
                // sin señal o la red se colgó
            } finally {
                try { conn?.disconnect() } catch (_: Exception) {}
            }
        }.apply { isDaemon = true; start() }
        try { t.join(limitMs) } catch (_: InterruptedException) {}
        if (!lateToo) gate.compareAndSet(Gate.WAITING, Gate.CLOSED)
        if (t.isAlive) try { holder.get()?.disconnect() } catch (_: Exception) {}
        return Call(out.get(), gate.get() == Gate.LEFT)
    }

    // ---------- SMS con confirmación de la red ----------

    fun canSms(c: Context): Boolean =
        Build.VERSION.SDK_INT < 23 || c.checkSelfPermission(Manifest.permission.SEND_SMS) == PackageManager.PERMISSION_GRANTED

    /**
     * Entrega UN SMS a Android y vuelve ya: no espera a nadie. La respuesta de la red llega a PanicSmsReceiver cuando
     * llegue (segundos o minutos después, y aunque la app se haya cerrado). null = Android lo recibió. Si no lo recibió,
     * devuelve cómo queda ese número: si se repite o no lo decide PanicLaneRule.smsNotHanded, no este archivo.
     * Antes se esperaban todas las respuestas hasta 20 s: lo que contestaba más tarde se perdía ("a 1 persona" cuando
     * llegaron 3) y mientras tanto el pánico no salía por internet.
     */
    fun handSms(c: Context, id: String, index: Int, attempt: Int, number: String, text: String): PanicLaneRule.SmsState? = try {
        val app = c.applicationContext
        val sm = (if (Build.VERSION.SDK_INT >= 31) app.getSystemService(SmsManager::class.java)
            else @Suppress("DEPRECATION") SmsManager.getDefault())!!
        val answer = PendingIntent.getBroadcast(
            app, 0, PanicSmsReceiver.intent(app, id, index, attempt), PendingIntent.FLAG_ONE_SHOT or PendingIntent.FLAG_IMMUTABLE
        )
        // El texto lo arma la app para caber en un solo mensaje; si aun así se parte, la confirmación que cuenta es la
        // de la última parte.
        val parts = sm.divideMessage(text)
        if (parts.size <= 1) {
            sm.sendTextMessage(number, null, text, answer, null)
        } else {
            val answers = ArrayList<PendingIntent?>(parts.size)
            for (k in parts.indices) answers.add(if (k == parts.size - 1) answer else null)
            sm.sendMultipartTextMessage(number, null, parts, answers, null)
        }
        null
    } catch (e: Exception) { PanicLaneRule.smsNotHanded(e) } // solo ESE número no salió
}
