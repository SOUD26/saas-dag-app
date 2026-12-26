package com.saasdag.saas_dag_app

import android.app.AlarmManager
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
import android.util.Log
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
 * el servicio, lo reviven su alarma propia ([armAlarm]), el encendido del teléfono y la app al abrirse (BeatReceiver);
 * si Android no deja encender el servicio en ese momento, la vuelta se hace desde el receptor ([revive]).
 * La notificación no dice "recibido" hasta que el servidor contestó por ese pánico (PanicTrackRule.title).
 */
class PanicTrackService : Service() {
    private var thread: HandlerThread? = null
    private var handler: Handler? = null
    private var wake: PowerManager.WakeLock? = null
    private val tick = Runnable { runTick() }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // Siempre primero a primer plano: Android cierra la app si un servicio pedido así termina sin haberlo hecho.
        ensureChannel(this)
        val shown = enterForeground(buildNotification(this))
        // "Parar" solo avisa: lo que se sigue está en lo guardado. Si mientras tanto apretaron otro SOS, ese sigue.
        if (PanicTrackStore.id(this) == null) {
            finish()
            return START_NOT_STICKY
        }
        if (!shown) {
            // Android no deja arrancarlo ahora: lo guardado queda, y la alarma o la app lo vuelven a intentar.
            stopSelf()
            return START_NOT_STICKY
        }
        armAlarm(this)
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

    /** Ya no hay nada que seguir: se quita la notificación y el servicio se apaga (lo guardado ya lo borró [step]). */
    private fun finish() {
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
        val started = SystemClock.elapsedRealtime()
        holdWake()
        if (!step(this)) {
            finish()
            return
        }
        armAlarm(this)
        // De inicio a inicio: lo que tardó el GPS no atrasa la siguiente posición.
        val spent = SystemClock.elapsedRealtime() - started
        h.removeCallbacks(tick)
        h.postDelayed(tick, (PanicTrackRule.EVERY_MS - spent).coerceAtLeast(5_000L))
    }

    companion object {
        private const val CHANNEL = "sos_ubicacion"
        private const val NOTIF_ID = 7301
        private const val NOTICE_ID = 7302
        private const val ACTION_STOP = "com.saasdag.saas_dag_app.SOS_TRACK_STOP"
        private const val ALARM_MS = 60_000L
        private const val REARM_MS = 15_000L
        @Volatile private var armedAt = 0L
        @Volatile private var shownState = -1

        /**
         * Una vuelta: lee la posición, la manda y aplica la regla. true = hay que seguir. Si ya no (la ayuda llegó,
         * el caso se cerró, pasaron 12 h o la llave lleva 30 min rechazada) borra lo guardado y quita la alarma.
         * La usan el servicio y, cuando Android no deja encenderlo, el receptor.
         */
        fun step(context: Context): Boolean {
            val c = context.applicationContext
            val id = PanicTrackStore.id(c) ?: run { cancelAlarm(c); return false }
            val last = send(c, id)
            val now = System.currentTimeMillis()
            // Mientras salía esta vuelta pudieron apretar otro SOS: ese sigue, aunque el anterior ya se haya cerrado.
            if (PanicTrackStore.id(c) != id) return true
            val refused = PanicTrackRule.refusedSince(PanicTrackStore.refusedSince(c), now, last)
            PanicTrackStore.setRefusedSince(c, refused)
            val wasReceived = PanicTrackStore.received(c)
            val received = PanicTrackRule.received(wasReceived, last)
            if (received != wasReceived) PanicTrackStore.setReceived(c, true)
            val alive = MainActivity.appAlive()
            if (PanicTrackRule.goOn(PanicTrackStore.startedAt(c), now, refused, last)) {
                // La notificación fija dice lo que pasa AHORA: "Enviando" (app viva), "recibido" o "NO ha salido".
                val state = (if (received) 2 else 0) + (if (alive) 1 else 0)
                if (state != shownState) {
                    shownState = state
                    show(c, NOTIF_ID, buildNotification(c))
                }
                // Nadie lo está enviando: se avisa con sonido, y se repite mientras siga así.
                if (PanicTrackRule.mustWarn(received, alive, PanicTrackStore.warnedAt(c), now)) {
                    PanicTrackStore.setWarnedAt(c, now)
                    warn(c, PanicTrackRule.title(received, alive), PanicTrackRule.text(received, alive))
                } else if (received || alive) {
                    PanicTrackStore.setWarnedAt(c, 0L)
                    AlertSound.cancel(c, NOTICE_ID)
                }
                // Confirmado: la app ya no hace falta en segundo plano por este SOS.
                if (received) MainActivity.releaseEngineIfIdle(c)
                return true
            }
            PanicTrackStore.clear(c)
            cancelAlarm(c)
            shownState = -1
            // Se apaga sin que el servidor haya recibido nunca ese SOS: se dice con sonido, no se calla.
            if (!received) warn(c, PanicTrackRule.GAVE_UP_TITLE, PanicTrackRule.GAVE_UP_TEXT) else AlertSound.cancel(c, NOTICE_ID)
            MainActivity.releaseEngineIfIdle(c)
            return false
        }

        /**
         * El SOS no ha salido, no se confirmó o lo rechazaron. Cómo se oye lo decide AlertSoundRule: con el teléfono
         * callado solo vibra, porque quien pidió auxilio puede estar escondido.
         */
        private fun warn(c: Context, title: String, text: String) {
            try {
                AlertSound.post(c, NOTICE_ID, AlertSoundRule.Tone.SOS, null) { fill(c, it, title, text).setAutoCancel(true) }
            } catch (e: Exception) {
                // Un aviso que el teléfono no deja mostrar no puede tumbar el servicio que está mandando el SOS.
                android.util.Log.e("saasdag", "SOS: no se pudo avisar que no ha salido", e)
            }
        }

        private fun show(c: Context, id: Int, n: Notification) {
            try {
                ensureChannel(c)
                c.getSystemService(NotificationManager::class.java)?.notify(id, n)
            } catch (_: Exception) {
            }
        }

        /** Lee la posición (con límite de tiempo) y la manda. Sin posición manda igual: así sabe cuándo dejar de mandar. */
        private fun send(c: Context, id: String): PanicTrackRule.Answer {
            val loc = if (PhoneReady.hasLocation(c) && PhoneReady.gpsOn(c)) BeatSender.readLocation(c) else null
            val body = JSONObject()
            body.put("p_key", PanicTrackStore.key(c))
            body.put("p_id", id)
            body.put("p_lat", loc?.latitude ?: JSONObject.NULL)
            body.put("p_lng", loc?.longitude ?: JSONObject.NULL)
            body.put("p_accuracy_m", if (loc != null && loc.hasAccuracy()) loc.accuracy.toDouble() else JSONObject.NULL)
            body.put("p_at", BeatSender.iso(loc?.time?.takeIf { it > 0L } ?: System.currentTimeMillis()))
            var conn: HttpURLConnection? = null
            return try {
                conn = (URL("${PanicTrackStore.url(c)}/rest/v1/rpc/panic_position_key").openConnection() as HttpURLConnection).apply {
                    connectTimeout = 8_000
                    readTimeout = 8_000
                    requestMethod = "POST"
                    doOutput = true
                    // Como visitante: la sesión del teléfono puede estar vencida o cerrada y no debe estorbar.
                    setRequestProperty("apikey", PanicTrackStore.apiKey(c))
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

        private fun alarmIntent(c: Context): PendingIntent = PendingIntent.getBroadcast(
            c, 4, Intent(c, BeatReceiver::class.java).setAction(BeatReceiver.ACTION_SOS_TRACK),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        /**
         * Alarma PROPIA del seguimiento mientras haya un SOS en ruta que seguir. Cada vuelta la empuja a dentro de un
         * minuto, así que solo suena si el servicio se murió. Con el teléfono dormido Android puede atrasarla a unos
         * 9 min; "Forzar detención" la borra.
         */
        fun armAlarm(context: Context) {
            val c = context.applicationContext
            val now = SystemClock.elapsedRealtime()
            if (armedAt != 0L && now - armedAt < REARM_MS) return
            try {
                val am = c.getSystemService(AlarmManager::class.java) ?: return
                am.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, now + ALARM_MS, alarmIntent(c))
                armedAt = now
            } catch (_: Exception) {
            }
        }

        fun cancelAlarm(context: Context) {
            armedAt = 0L
            try { context.getSystemService(AlarmManager::class.java)?.cancel(alarmIntent(context.applicationContext)) } catch (_: Exception) {}
        }

        /**
         * La alarma sonó, el teléfono se encendió o la app se actualizó, y hay un SOS en ruta guardado: se enciende
         * el servicio y, si Android no deja, se manda una posición desde aquí. [done] = ya se puede soltar.
         */
        fun revive(context: Context, done: () -> Unit = {}) {
            val c = context.applicationContext
            armedAt = 0L // la alarma que nos despertó ya se gastó (o el teléfono se reinició): se pone otra
            armAlarm(c)
            if (launch(c)) {
                done()
                return
            }
            Thread {
                val wake = try {
                    c.getSystemService(PowerManager::class.java)
                        ?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "saasdag:sos-ruta-directo")
                        ?.also { it.acquire(40_000L) }
                } catch (_: Exception) { null }
                try {
                    step(c)
                } finally {
                    try { if (wake?.isHeld == true) wake.release() } catch (_: Exception) {}
                    done()
                }
            }.start()
        }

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

        /** La notificación fija, sin sonido. */
        private fun buildNotification(context: Context): Notification {
            val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, CHANNEL)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context).setPriority(Notification.PRIORITY_LOW)
            }
            val received = PanicTrackStore.received(context)
            val alive = MainActivity.appAlive()
            return fill(context, b, PanicTrackRule.title(received, alive), PanicTrackRule.text(received, alive))
                .setOngoing(true).setOnlyAlertOnce(true).build()
        }

        private fun fill(context: Context, b: Notification.Builder, title: String, text: String): Notification.Builder {
            val open = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val pi = PendingIntent.getActivity(context, 0, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            return b.setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle(title)
                .setContentText(text)
                .setStyle(Notification.BigTextStyle().bigText(text))
                .setCategory(Notification.CATEGORY_SERVICE)
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setContentIntent(pi)
        }

        /** Empieza (o sigue) el seguimiento de un pánico. false = faltan datos o Android no dejó arrancar el servicio. */
        fun start(context: Context, id: String?, key: String?, url: String?, apiKey: String?): Boolean {
            if (id.isNullOrEmpty() || key.isNullOrEmpty() || url.isNullOrEmpty() || apiKey.isNullOrEmpty()) return false
            PanicTrackStore.follow(context, id, key, url, apiKey, System.currentTimeMillis())
            armAlarm(context)
            val running = launch(context)
            // Si una roja ya timbraba, se calla: puede estar escondido. Va después: el SOS no depende de un aviso.
            try {
                AlertSound.silence(context)
            } catch (e: Exception) {
                Log.w("PanicTrackService", "No se pudo callar lo que sonaba; el SOS sigue", e)
            }
            return running
        }

        /** Al abrir la app: si quedó un pánico en seguimiento y Android había cerrado el servicio, se enciende otra vez. */
        fun resume(context: Context): Boolean {
            if (PanicTrackStore.id(context) == null) return false
            armAlarm(context)
            return launch(context)
        }

        /** El pánico [id] ya no se sigue (el servidor lo rechazó para siempre). Otro que se esté siguiendo no se toca. */
        fun stop(context: Context, id: String?) {
            if (PanicTrackStore.id(context) != id) return
            val received = PanicTrackStore.received(context)
            PanicTrackStore.clear(context)
            cancelAlarm(context)
            shownState = -1
            // El servidor lo rechazó para siempre y nunca lo recibió: no hay SOS. Se dice con sonido (la pantalla
            // puede estar cerrada) y la app ya no tiene por qué seguir viva por él.
            if (!received) warn(context, PanicTrackRule.REFUSED_TITLE, PanicTrackRule.REFUSED_TEXT)
            MainActivity.releaseEngineIfIdle(context)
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
            .putLong("started", if (same) startedAt(c) else now).putLong("refused", if (same) refusedSince(c) else 0L)
            .putBoolean("received", same && received(c)).apply()
    }

    fun clear(c: Context) = p(c).edit().clear().apply()
    fun id(c: Context): String? = p(c).getString("id", null)
    fun key(c: Context): String = p(c).getString("key", "") ?: ""
    fun url(c: Context): String = p(c).getString("url", "") ?: ""
    fun apiKey(c: Context): String = p(c).getString("api_key", "") ?: ""
    fun startedAt(c: Context): Long = p(c).getLong("started", 0L)
    fun refusedSince(c: Context): Long = p(c).getLong("refused", 0L)
    fun setRefusedSince(c: Context, v: Long) = p(c).edit().putLong("refused", v).apply()
    /** ¿El servidor ya contestó por este pánico? (mientras no, la notificación dice "Enviando", no "recibido") */
    fun received(c: Context): Boolean = p(c).getBoolean("received", false)
    fun setReceived(c: Context, v: Boolean) = p(c).edit().putBoolean("received", v).apply()
    /** Hay un SOS que el servidor todavía no confirmó: la app debe seguir viva para enviarlo. */
    fun pending(c: Context): Boolean = id(c) != null && !received(c)
    /** Cuándo se avisó por última vez, con sonido, que el SOS no ha salido (0 = no se ha avisado). */
    fun warnedAt(c: Context): Long = p(c).getLong("warned", 0L)
    fun setWarnedAt(c: Context, v: Long) = p(c).edit().putLong("warned", v).apply()
}
