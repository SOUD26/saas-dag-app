package com.saasdag.saas_dag_app

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.PowerManager
import android.os.SystemClock
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Servicio de turno activo. Mientras el guarda está de turno muestra la notificación fija "Turno activo en Sitio X"
 * y ES QUIEN MANDA EL LATIDO (2026-12-21): tiene su propio reloj, que no se duerme con la pantalla apagada, y
 * manda el latido sin la app de Flutter y sin sesión (ver BeatSender). Antes solo "mantenía viva la app" y el
 * latido lo mandaba la pantalla: si el teléfono cerraba la app, el latido moría con ella.
 *
 * Si Android (o el "limpiador" de Xiaomi) lo cierra, revive por cuatro caminos: el propio Android (START_STICKY),
 * una alarma de guardia (BeatReceiver), el "despertar" que manda el servidor (WakeBeat) y el encendido del
 * teléfono. Al revivir manda con el latido desde cuándo estuvo sin correr (si el teléfono no se apagó): el
 * servidor avisa al supervisor "Sin señales · teléfono".
 *
 * Se enciende al recibir el puesto y se apaga al entregarlo (o al cerrar sesión): eso lo decide la app. Si la app
 * está cerrada y el turno se cierra desde otro lado, lo apaga el servidor: cuando contesta dos veces seguidas que
 * este teléfono ya no tiene turno, el servicio se apaga solo (fuera del turno no se manda nada).
 * Se declara de tipo "ubicación": sin eso Android 11+ le quita el GPS con la pantalla apagada.
 */
class DutyService : Service() {
    private var thread: HandlerThread? = null
    private var handler: Handler? = null
    private var wake: PowerManager.WakeLock? = null
    private val tick = Runnable { runTick() }
    private val retry = Runnable { runRetry() }
    private var retries = 0

    /** Android avisa que el teléfono se apaga o reinicia (solo a quien está corriendo): se anota para "¿Qué pasó?". */
    private val shutdown = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent?) {
            if (intent?.action == Intent.ACTION_SHUTDOWN && BeatStore.active(context)) BeatStore.noteShutdown(context)
        }
    }
    private var shutdownOn = false

    /** Lo que cambia en el teléfono avisa al momento, aunque la app esté cerrada: no espera a la vuelta de 3 min. */
    private val watch = PhoneWatch(this) { beatNow() }

    /** El recorrido va por su propio carril: hilo, conexión y GPS aparte. Si se cuelga, el latido sigue. */
    private val track = TrackLane(this) { refreshNotification() }

    /** Pidieron un latido inmediato que todavía no empieza. Se toca solo con [clock]. */
    private var again = false
    private val clock = Any()

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        try {
            val f = IntentFilter(Intent.ACTION_SHUTDOWN)
            if (Build.VERSION.SDK_INT >= 33) registerReceiver(shutdown, f, Context.RECEIVER_NOT_EXPORTED) else registerReceiver(shutdown, f)
            shutdownOn = true
        } catch (_: Exception) {
        }
    }

    override fun onDestroy() {
        // Lo cierra el fin del turno o el sistema. La alarma de guardia NO se quita aquí: si fue el sistema, ella lo revive.
        stopLoop()
        if (shutdownOn) {
            try { unregisterReceiver(shutdown) } catch (_: Exception) {}
            shutdownOn = false
        }
        if (instance === this) instance = null
        wanted = BeatStore.active(this)
        super.onDestroy()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopLoop()
            cancelWatchdog(this)
            stopForegroundCompat()
            stopSelf()
            return START_NOT_STICKY
        }
        // Revivido por Android (sin orden de la app): solo sigue si de verdad hay un turno guardado.
        if (!BeatStore.active(this)) {
            stopSelf()
            return START_NOT_STICKY
        }
        wanted = true
        val site = intent?.getStringExtra(EXTRA_SITE) ?: BeatStore.site(this)
        ensureChannel(this)
        if (!enterForeground(buildNotification(this, site, BeatStore.lastStoredAt(this)))) {
            // Android no deja arrancarlo ahora (por ejemplo, sin permiso de notificaciones). La alarma de guardia
            // lo vuelve a intentar y, mientras tanto, manda ella el latido.
            armWatchdog(this)
            stopSelf()
            return START_NOT_STICKY
        }
        startLoop()
        if (intent?.action == ACTION_BEAT_NOW) beatNow()
        return START_STICKY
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
                // sigue abajo, sin el tipo "ubicación": el latido sale igual, sin posición
            }
        }
        return try {
            startForeground(NOTIF_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE); true
        } catch (_: Exception) { false }
    }

    private fun stopForegroundCompat() {
        if (Build.VERSION.SDK_INT >= 24) stopForeground(STOP_FOREGROUND_REMOVE) else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
    }

    // ---------- El reloj del latido ----------

    private fun startLoop() {
        if (thread != null) return
        // ¿Venía corriendo y lo cerraron? (una sola regla: BeatStore.markGap)
        BeatStore.markGap(this, GAP_MS)
        val t = HandlerThread("saasdag-latido").also { it.start() }
        thread = t
        handler = Handler(t.looper).also { it.post(tick) }
        watch.start()
        track.start()
    }

    private fun stopLoop() {
        watch.stop()
        track.stop()
        handler?.removeCallbacksAndMessages(null)
        handler = null
        thread?.quitSafely()
        thread = null
        try { if (wake?.isHeld == true) wake?.release() } catch (_: Exception) {}
        wake = null
    }

    /** Mantiene el procesador despierto hasta la siguiente vuelta: con la pantalla apagada el reloj no se congela. */
    private fun holdWake() {
        try {
            val w = wake ?: getSystemService(PowerManager::class.java)
                ?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "saasdag:latido")
                ?.also { it.setReferenceCounted(false); wake = it }
            w?.acquire(EVERY_MS + 120_000L)
        } catch (_: Exception) {
        }
    }

    private fun runTick() {
        val h = handler ?: return
        val started = SystemClock.elapsedRealtime()
        h.removeCallbacks(retry)
        synchronized(clock) { again = false } // lo que se pida desde aquí necesita otro latido
        retries = 0
        holdWake()
        armWatchdog(this)
        BeatStore.tickNow(this)
        val r = BeatSender.beat(this)
        // El servidor confirmó que este teléfono ya no tiene turno (lo cerraron desde otro lado con la app cerrada),
        // o el turno quedó abandonado: el servicio se apaga solo. Fuera del turno no se lee ni se manda la ubicación.
        if (r == BeatSender.Result.ENDED || abandoned()) {
            endedByServer(this)
            return
        }
        if (r == BeatSender.Result.OFFLINE) h.postDelayed(retry, RETRY_MS)
        refreshNotification()
        // De inicio a inicio: lo que tardó el GPS no atrasa el siguiente latido.
        val spent = SystemClock.elapsedRealtime() - started
        // Un solo reloj: si mientras salía este pidieron otro, va ese ahora y no queda una segunda vuelta en paralelo.
        synchronized(clock) {
            h.removeCallbacks(tick)
            h.postDelayed(tick, if (again) 0L else (EVERY_MS - spent).coerceAtLeast(30_000L))
        }
    }

    /** Sin señal: el mismo latido se reintenta dos veces antes del siguiente. */
    private fun runRetry() {
        val h = handler ?: return
        retries++
        val r = BeatSender.retry(this)
        if (r == BeatSender.Result.ENDED) {
            endedByServer(this)
            return
        }
        if (r == BeatSender.Result.OFFLINE && retries < 2) h.postDelayed(retry, RETRY_MS)
        refreshNotification()
    }

    private fun beatNow() {
        val h = handler ?: return
        synchronized(clock) {
            again = true
            h.removeCallbacks(tick)
            h.post(tick)
        }
    }

    /**
     * La app ya no está y hace 24 h que el servidor no cuenta ningún latido de este turno. Se cuenta desde que el
     * turno empezó en este teléfono (guardado en BeatStore): la memoria del servicio se pierde cada vez que revive.
     */
    private fun abandoned(): Boolean {
        if (MainActivity.current != null) return false
        val ref = maxOf(BeatStore.lastStoredAt(this), BeatStore.dutySince(this))
        return ref > 0L && System.currentTimeMillis() - ref > 24 * 3600_000L
    }

    private fun refreshNotification() {
        try {
            getSystemService(NotificationManager::class.java)
                ?.notify(NOTIF_ID, buildNotification(this, BeatStore.site(this), BeatStore.lastStoredAt(this)))
        } catch (_: Exception) {
        }
    }

    companion object {
        /** Hay un turno activo: mientras sea cierto, MainActivity deja vivo el motor de la app aunque la deslicen de recientes. */
        @Volatile var wanted = false
        @Volatile private var instance: DutyService? = null

        /** Cada cuánto sale el latido. "Sin señales" (6 min como mínimo) = dos latidos perdidos (contrato v2). */
        const val EVERY_MS = 180_000L
        /**
         * Sin vuelta del reloj por más de esto (una vuelta y un tercio, 4 min) = la app estuvo cerrada. Queda por
         * debajo de la alarma de guardia (vuelta y media) para que esta siempre lo note.
         */
        const val GAP_MS = EVERY_MS * 4 / 3
        private const val RETRY_MS = 40_000L

        const val CHANNEL = "turno_activo"
        const val NOTIF_ID = 7101
        private const val NOTIF_REOPEN_ID = 7103
        const val ACTION_STOP = "com.saasdag.saas_dag_app.DUTY_STOP"
        const val ACTION_BEAT_NOW = "com.saasdag.saas_dag_app.DUTY_BEAT_NOW"
        const val EXTRA_SITE = "site_name"

        /** El reloj del latido está corriendo en este momento. */
        fun running(): Boolean = instance?.thread != null

        fun ensureChannel(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val nm = context.getSystemService(NotificationManager::class.java) ?: return
            if (nm.getNotificationChannel(CHANNEL) != null) return
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL, "Turno activo", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Aparece mientras usted está de turno: desde aquí el teléfono avisa que sigue activo"
                    setShowBadge(false)
                }
            )
        }

        fun buildNotification(context: Context, site: String, lastStoredAt: Long): Notification {
            val open = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val pi = PendingIntent.getActivity(
                context, 0, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, CHANNEL)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context).setPriority(Notification.PRIORITY_LOW)
            }
            // Dice la verdad: cuándo fue el último reporte que el servidor recibió, no un "todo bien" fijo.
            val text = when {
                BeatStore.authBad(context) -> "Abra la app: hay que volver a entrar para seguir reportando."
                lastStoredAt > 0 -> "Último reporte: " +
                    SimpleDateFormat(if (android.text.format.DateFormat.is24HourFormat(context)) "HH:mm" else "h:mm a", Locale.getDefault())
                        .format(Date(lastStoredAt)) + ". Toque para abrir."
                else -> "SaaS-DAG está al pendiente. Toque para abrir."
            } + if (TrackLane.following) " Guardando su recorrido." else ""
            return b.setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle("Turno activo en $site")
                .setContentText(text)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setCategory(Notification.CATEGORY_SERVICE)
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setContentIntent(pi)
                .build()
        }

        /** Enciende (o deja encendido) el servicio. false = Android no dejó arrancarlo ahora. */
        fun start(context: Context, site: String? = null, beatNow: Boolean = false): Boolean {
            wanted = true
            val i = Intent(context, DutyService::class.java)
            if (site != null) i.putExtra(EXTRA_SITE, site)
            if (beatNow) i.action = ACTION_BEAT_NOW
            return try {
                if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(i) else context.startService(i)
                true
            } catch (_: Exception) {
                false
            }
        }

        /** Fin del turno: se apaga el servicio, su reloj y la alarma de guardia, y se olvida el turno. */
        fun stop(context: Context) {
            wanted = false
            BeatStore.clearDuty(context)
            cancelWatchdog(context)
            try {
                context.startService(Intent(context, DutyService::class.java).setAction(ACTION_STOP))
            } catch (_: Exception) {
                context.stopService(Intent(context, DutyService::class.java))
            }
        }

        /**
         * El servidor confirmó que este teléfono ya no tiene turno. Se apaga todo igual que al entregar el puesto.
         * Si fue porque rechazó la llave (hay que volver a entrar), queda un aviso normal que lo dice: sin él, la
         * notificación fija desaparecería sin explicación.
         */
        fun endedByServer(context: Context) {
            val reopen = BeatStore.authBad(context)
            stop(context)
            if (!reopen) return
            try {
                ensureChannel(context)
                val pi = PendingIntent.getActivity(
                    context, 1,
                    Intent(context, MainActivity::class.java).apply {
                        flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                    },
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
                val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    Notification.Builder(context, CHANNEL)
                } else {
                    @Suppress("DEPRECATION")
                    Notification.Builder(context)
                }
                context.getSystemService(NotificationManager::class.java)?.notify(
                    NOTIF_REOPEN_ID,
                    b.setSmallIcon(R.mipmap.ic_launcher)
                        .setContentTitle("SaaS-DAG dejó de reportar")
                        .setContentText("Abra la app y vuelva a entrar para seguir reportando.")
                        .setAutoCancel(true)
                        .setContentIntent(pi)
                        .build()
                )
            } catch (_: Exception) {
            }
        }

        // ---------- Alarma de guardia: si el reloj del servicio deja de dar vueltas, ella lo revive ----------

        private fun watchdogIntent(context: Context): PendingIntent = PendingIntent.getBroadcast(
            context, 7102, Intent(context, BeatReceiver::class.java).setAction(BeatReceiver.ACTION_WATCHDOG),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        /**
         * Cada vuelta del reloj la vuelve a poner para dentro de vuelta y media (4 min y medio): solo suena si el reloj
         * se detuvo, y revive la app ANTES de los 6 min en que el servidor abre "Sin señales".
         */
        fun armWatchdog(context: Context) {
            try {
                val am = context.getSystemService(AlarmManager::class.java) ?: return
                am.setAndAllowWhileIdle(
                    AlarmManager.ELAPSED_REALTIME_WAKEUP, SystemClock.elapsedRealtime() + EVERY_MS * 3 / 2, watchdogIntent(context)
                )
            } catch (_: Exception) {
            }
        }

        fun cancelWatchdog(context: Context) {
            try {
                context.getSystemService(AlarmManager::class.java)?.cancel(watchdogIntent(context))
            } catch (_: Exception) {
            }
        }
    }
}
