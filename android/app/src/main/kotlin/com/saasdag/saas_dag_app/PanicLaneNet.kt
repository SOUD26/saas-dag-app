package com.saasdag.saas_dag_app

import android.Manifest
import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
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
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

/**
 * La red y el SMS del carril del pánico, sin la app de Flutter y sin sesión. Todo con límite de tiempo: nada
 * puede dejar el carril colgado. Se llama desde el hilo de trabajo del servicio.
 */
object PanicLaneNet {
    /** Límite TOTAL de un envío (incluye buscar el nombre del servidor, que no respeta los otros límites). */
    private const val POST_LIMIT_MS = 8_000L

    class Reply(val code: Int, val body: String)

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
    fun rpc(c: Context, name: String, body: JSONObject): Reply? {
        val holder = AtomicReference<HttpURLConnection?>(null)
        val out = AtomicReference<Reply?>(null)
        val t = Thread {
            var conn: HttpURLConnection? = null
            try {
                conn = (URL("${PanicLaneStore.url(c)}/rest/v1/rpc/$name").openConnection() as HttpURLConnection).apply {
                    connectTimeout = 6_000
                    readTimeout = 6_000
                    requestMethod = "POST"
                    doOutput = true
                    setRequestProperty("apikey", PanicLaneStore.key(c))
                    setRequestProperty("Content-Type", "application/json")
                }
                holder.set(conn)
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
        try { t.join(POST_LIMIT_MS) } catch (_: InterruptedException) {}
        if (t.isAlive) try { holder.get()?.disconnect() } catch (_: Exception) {}
        return out.get()
    }

    // ---------- SMS con confirmación de Android ----------

    enum class SmsFail { NONE, NO_PERMISSION, NO_NUMBERS, NO_SERVICE, OTHER }
    class SmsResult(val sent: Int, val fail: SmsFail)

    private val seq = AtomicInteger(0)

    /**
     * Manda el SMS a cada número y ESPERA a que Android diga si salió (hasta 20 s). "Enviado" solo cuenta los que
     * Android confirmó: antes se contaba el intento, y con la línea apagada la pantalla decía "enviado" sin serlo.
     */
    fun sms(c: Context, numbers: List<String>, text: String): SmsResult {
        if (numbers.isEmpty()) return SmsResult(0, SmsFail.NO_NUMBERS)
        if (Build.VERSION.SDK_INT >= 23 && c.checkSelfPermission(Manifest.permission.SEND_SMS) != PackageManager.PERMISSION_GRANTED) {
            return SmsResult(0, SmsFail.NO_PERMISSION)
        }
        val sm: SmsManager = try {
            if (Build.VERSION.SDK_INT >= 31) c.getSystemService(SmsManager::class.java) else @Suppress("DEPRECATION") SmsManager.getDefault()
        } catch (_: Exception) { return SmsResult(0, SmsFail.OTHER) } ?: return SmsResult(0, SmsFail.OTHER)
        val action = "com.saasdag.saas_dag_app.PANIC_SMS_SENT." + seq.incrementAndGet()
        val latch = CountDownLatch(numbers.size)
        val ok = AtomicInteger(0)
        val noService = AtomicInteger(0)
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                when (resultCode) {
                    Activity.RESULT_OK -> ok.incrementAndGet()
                    SmsManager.RESULT_ERROR_RADIO_OFF, SmsManager.RESULT_ERROR_NO_SERVICE -> noService.incrementAndGet()
                }
                latch.countDown()
            }
        }
        val app = c.applicationContext
        try {
            if (Build.VERSION.SDK_INT >= 33) {
                app.registerReceiver(receiver, IntentFilter(action), Context.RECEIVER_NOT_EXPORTED)
            } else {
                @Suppress("UnspecifiedRegisterReceiverFlag")
                app.registerReceiver(receiver, IntentFilter(action))
            }
        } catch (_: Exception) { return SmsResult(0, SmsFail.OTHER) }
        try {
            for ((i, num) in numbers.withIndex()) {
                try {
                    val pi = PendingIntent.getBroadcast(
                        app, i, Intent(action).setPackage(app.packageName),
                        PendingIntent.FLAG_ONE_SHOT or PendingIntent.FLAG_IMMUTABLE
                    )
                    // El texto lo arma la app para caber en un solo mensaje; si aun así se parte, la confirmación
                    // que cuenta es la de la última parte.
                    val parts = sm.divideMessage(text)
                    if (parts.size <= 1) {
                        sm.sendTextMessage(num, null, text, pi, null)
                    } else {
                        val pis = ArrayList<PendingIntent?>(parts.size)
                        for (k in parts.indices) pis.add(if (k == parts.size - 1) pi else null)
                        sm.sendMultipartTextMessage(num, null, parts, pis, null)
                    }
                } catch (_: Exception) {
                    latch.countDown() // número inválido: sigue con el siguiente
                }
            }
            try { latch.await(20, TimeUnit.SECONDS) } catch (_: InterruptedException) {}
        } finally {
            try { app.unregisterReceiver(receiver) } catch (_: Exception) {}
        }
        val n = ok.get()
        return SmsResult(n, if (n > 0) SmsFail.NONE else if (noService.get() > 0) SmsFail.NO_SERVICE else SmsFail.OTHER)
    }
}
