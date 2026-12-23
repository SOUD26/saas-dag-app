package com.saasdag.saas_dag_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.PowerManager
import android.os.SystemClock
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

/**
 * SOS en ruta (supervisor y administrador): mientras su pánico siga abierto y la ayuda no haya llegado, este servicio
 * manda la posición del teléfono cada 20 s, con la pantalla apagada o la app cerrada, y muestra una notificación fija
 * que lo dice. Quien pidió auxilio puede estar herido: no se le pide que mantenga la app abierta.
 *
 * Manda sin sesión, con la llave de ESE pánico (la app la crea al apretar SOS y el servidor guarda solo su huella): la
 * llave no sirve para nada más y deja de servir cuando la ayuda llega o el caso se cierra.
 * Hasta cuándo se manda lo decide PanicTrackRule. Lo que está siguiendo se guarda en el teléfono: si Android cierra
 * el servicio, al revivir sigue con el mismo pánico.
 */
class PanicTrackService : Service() {
    private var thread: HandlerThread? = null
    private var handler: Handler? = null
    private var wake: PowerManager.WakeLock? = null
    private val tick = Runnable { runTick() }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP || PanicTrackStore.id(this) == null) {
            finish()
            return START_NOT_STICKY
        }
        ensureChannel(this)
        if (!enterForeground(buildNotification(this))) {
            // Android no deja arrancarlo ahora: lo guardado queda, y la app lo vuelve a encender al abrirse.
            stopSelf()
            return START_NOT_STICKY
        }
        if (thread == null) {
            val t = HandlerThread("saasdag-sos-ruta").also { it.start() }
            thread = t
            handler = Handler(t.looper).also { it.post(tick) }
        }
        return START_STICKY
    }

    override fun onDestroy() {
        stopLoop()
        super.onDestroy()
    }

    /** Con tipo "ubicación" si se puede; si Android lo niega (revivido sin "todo el tiempo"), sin él. */
    private fun enterForeground(n: Notification): Boolean {
        if (Build.VERSION.SDK_INT < 34) {
            return try { startForeground(NOTIF_ID, n); true } catch (_: Exception) { false }
        }
        if (PhoneReady.hasLocation(this)) {
            try {
                startForeground(NOTIF_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE or ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION)
                return true
            } catch (_: Exception) {
                // sigue abajo, sin el tipo "ubicación": así al menos se entera de cuándo dejar de mandar
            }
        }
        return try {
            startForeground(NOTIF_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE); true
        } catch (_: Exception) { false }
    }

    private fun stopLoop() {
        handler?.removeCallbacksAndMessages(null)
        handler = null
        thread?.quitSafely()
        thread = null
        try { if (wake?.isHeld == true) wake?.release() } catch (_: Exception) {}
        wake = null
    }

    /** Ya no hay nada que seguir: se olvida la llave, se quita la notificación y el servicio se apaga. */
    private fun finish() {
        PanicTrackStore.clear(this)
        stopLoop()
        try {
            if (Build.VERSION.SDK_INT >= 24) stopForeground(STOP_FOREGROUND_REMOVE) else @Suppress("DEPRECATION") stopForeground(true)
        } catch (_: Exception) {
        }
        stopSelf()
    }

    /** Mantiene el procesador despierto hasta la siguiente vuelta: con la pantalla apagada el reloj no se congela. */
    private fun holdWake() {
        try {
            val w = wake ?: getSystemService(PowerManager::class.java)
                ?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "saasdag:sos-ruta")
                ?.also { it.setReferenceCounted(false); wake = it }
            w?.acquire(PanicTrackRule.EVERY_MS + 60_000L)
        } catch (_: Exception) {
        }
    }

    private fun runTick() {
        val h = handler ?: return
        val id = PanicTrackStore.id(this)
        if (id == null) {
            finish()
            return
        }
        val started = SystemClock.elapsedRealtime()
        holdWake()
        val last = send(id)
        val now = System.currentTimeMillis()
        val refused = PanicTrackRule.refusedSince(PanicTrackStore.refusedSince(this), now, last)
        PanicTrackStore.setRefusedSince(this, refused)
        // Mientras salía esta vuelta pudieron apretar otro SOS: ese sigue, aunque el anterior ya se haya cerrado.
        if (PanicTrackStore.id(this) == id && !PanicTrackRule.goOn(PanicTrackStore.startedAt(this), now, refused, last)) {
            finish()
            return
        }
        // De inicio a inicio: lo que tardó el GPS no atrasa la siguiente posición.
        val spent = SystemClock.elapsedRealtime() - started
        h.removeCallbacks(tick)
        h.postDelayed(tick, (PanicTrackRule.EVERY_MS - spent).coerceAtLeast(5_000L))
    }

    /** Lee la posición (con límite de tiempo) y la manda. Sin posición manda igual: así sabe cuándo dejar de mandar. */
    private fun send(id: String): PanicTrackRule.Answer {
        val loc = if (PhoneReady.hasLocation(this) && PhoneReady.gpsOn(this)) BeatSender.readLocation(this) else null
        val body = JSONObject()
        body.put("p_key", PanicTrackStore.key(this))
        body.put("p_id", id)
        body.put("p_lat", loc?.latitude ?: JSONObject.NULL)
        body.put("p_lng", loc?.longitude ?: JSONObject.NULL)
        body.put("p_accuracy_m", if (loc != null && loc.hasAccuracy()) loc.accuracy.toDouble() else JSONObject.NULL)
        body.put("p_at", BeatSender.iso(loc?.time?.takeIf { it > 0L } ?: System.currentTimeMillis()))
        var conn: HttpURLConnection? = null
        return try {
            conn = (URL("${PanicTrackStore.url(this)}/rest/v1/rpc/panic_position_key").openConnection() as HttpURLConnection).apply {
                connectTimeout = 8_000
                readTimeout = 8_000
                requestMethod = "POST"
                doOutput = true
                // Como visitante: la sesión del teléfono puede estar vencida o cerrada y no debe estorbar.
                setRequestProperty("apikey", PanicTrackStore.apiKey(this@PanicTrackService))
                setRequestProperty("Content-Type", "application/json")
            }
            conn.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
            val code = conn.responseCode
            val text = if (code in 200..299) conn.inputStream.bufferedReader().use { it.readText() } else null
            PanicTrackRule.answer(code, text)
        } catch (_: Exception) {
            PanicTrackRule.Answer.OFFLINE // sin señal, o la red se colgó y venció el límite
        } finally {
            try { conn?.disconnect() } catch (_: Exception) {}
        }
    }

    companion object {
        private const val CHANNEL = "sos_ubicacion"
        private const val NOTIF_ID = 7301
        private const val ACTION_STOP = "com.saasdag.saas_dag_app.SOS_TRACK_STOP"

        private fun ensureChannel(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val nm = context.getSystemService(NotificationManager::class.java) ?: return
            if (nm.getNotificationChannel(CHANNEL) != null) return
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL, "SOS: ubicación compartida", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Aparece después de un SOS: el teléfono comparte su ubicación con quienes van a ayudarle"
                    setShowBadge(false)
                }
            )
        }

        private fun buildNotification(context: Context): Notification {
            val open = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val pi = PendingIntent.getActivity(context, 0, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, CHANNEL)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context).setPriority(Notification.PRIORITY_LOW)
            }
            val text = "Su ubicación se comparte con quienes van a ayudarle, hasta que lleguen o se cierre el caso."
            return b.setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle("SOS enviado: compartiendo su ubicación")
                .setContentText(text)
                .setStyle(Notification.BigTextStyle().bigText(text))
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setCategory(Notification.CATEGORY_SERVICE)
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setContentIntent(pi)
                .build()
        }

        /** Empieza (o sigue) el seguimiento de un pánico. false = faltan datos o Android no dejó arrancar el servicio. */
        fun start(context: Context, id: String?, key: String?, url: String?, apiKey: String?): Boolean {
            if (id.isNullOrEmpty() || key.isNullOrEmpty() || url.isNullOrEmpty() || apiKey.isNullOrEmpty()) return false
            PanicTrackStore.follow(context, id, key, url, apiKey, System.currentTimeMillis())
            return launch(context)
        }

        /** Al abrir la app: si quedó un pánico en seguimiento y Android había cerrado el servicio, se enciende otra vez. */
        fun resume(context: Context): Boolean = PanicTrackStore.id(context) != null && launch(context)

        /** El pánico [id] ya no se sigue (el servidor lo rechazó para siempre). Otro que se esté siguiendo no se toca. */
        fun stop(context: Context, id: String?) {
            if (PanicTrackStore.id(context) != id) return
            PanicTrackStore.clear(context)
            try {
                context.startService(Intent(context, PanicTrackService::class.java).setAction(ACTION_STOP))
            } catch (_: Exception) {
                // el servicio no está corriendo: lo guardado ya se borró, no hay nada más que apagar
            }
        }

        private fun launch(context: Context): Boolean {
            val i = Intent(context, PanicTrackService::class.java)
            return try {
                if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(i) else context.startService(i)
                true
            } catch (_: Exception) {
                false
            }
        }
    }
}

/** Lo que el servicio está siguiendo, guardado en el teléfono (un pánico a la vez: el más reciente). */
object PanicTrackStore {
    private fun p(c: Context) = c.applicationContext.getSharedPreferences("sos_ruta", Context.MODE_PRIVATE)

    fun follow(c: Context, id: String, key: String, url: String, apiKey: String, now: Long) {
        val same = id(c) == id
        p(c).edit().putString("id", id).putString("key", key).putString("url", url).putString("api_key", apiKey)
            .putLong("started", if (same) startedAt(c) else now).putLong("refused", if (same) refusedSince(c) else 0L).apply()
    }

    fun clear(c: Context) = p(c).edit().clear().apply()
    fun id(c: Context): String? = p(c).getString("id", null)
    fun key(c: Context): String = p(c).getString("key", "") ?: ""
    fun url(c: Context): String = p(c).getString("url", "") ?: ""
    fun apiKey(c: Context): String = p(c).getString("api_key", "") ?: ""
    fun startedAt(c: Context): Long = p(c).getLong("started", 0L)
    fun refusedSince(c: Context): Long = p(c).getLong("refused", 0L)
    fun setRefusedSince(c: Context, v: Long) = p(c).edit().putLong("refused", v).apply()
}
