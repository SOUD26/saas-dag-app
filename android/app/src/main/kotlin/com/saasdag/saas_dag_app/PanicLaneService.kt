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
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * EL CARRIL PROPIO DEL PÁNICO (PR 4 del plan de arreglos, 2026-12-21).
 *
 * Antes el pánico del guarda salía por la misma cola que los registros normales: un intento de 8 s y, si fallaba,
 * a esperar su turno detrás de todo (barrido cada 45 s; un registro trabado frenaba la cola). El SMS de respaldo
 * lo mandaba la pantalla a los 28 s y se anotaba "enviado" sin confirmar.
 *
 * Ahora cada pánico presionado se guarda en un archivo propio (PanicLaneStore) y ESTE servicio lo saca:
 *  - con la llave del teléfono, como visitante (`panic_lane`): no depende de la sesión;
 *  - con su propio reloj y el procesador despierto: no depende de la pantalla ni de que la app siga abierta;
 *  - reintento cada 10 s; un SMS a cada número de la cadena a los 12 s, o ya si no hay internet, o a los 2 min sin atender;
 *    solo se repite si no había línea; el SMS y el internet no se esperan entre sí;
 *  - anota solo lo que de verdad pasó (el servidor contestó, Android confirmó el SMS): eso lee la pantalla.
 * Qué toca en cada momento lo decide UNA regla: PanicLaneRule.
 *
 * Si Android cierra la app con un pánico a medias lo reviven, sin depender de que haya turno: Android mismo
 * (START_STICKY), la alarma propia del carril ([armAlarm]), el encendido del teléfono y la app al abrirse.
 * El trabajo está en PanicLaneWork: si Android no deja arrancar el servicio, la alarma lo hace sin él.
 */
class PanicLaneService : Service() {
    private var thread: HandlerThread? = null
    private var handler: Handler? = null
    private var wake: PowerManager.WakeLock? = null
    private val work = Runnable { runWork() }
    @Volatile private var lastStart = 0

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        lastStart = startId
        // Siempre primero la notificación: Android cierra la app si el servicio pedido "en primer plano" no la muestra.
        // Si Android no deja mostrarla ahora, el trabajo se hace igual mientras el proceso viva (y queda la alarma).
        ensureChannel(this)
        enterForeground()
        if (thread == null) {
            val t = HandlerThread("saasdag-panico").also { it.start() }
            thread = t
            handler = Handler(t.looper)
        }
        handler?.removeCallbacks(work)
        handler?.post(work)
        return START_STICKY
    }

    override fun onDestroy() {
        handler?.removeCallbacksAndMessages(null)
        handler = null
        thread?.quitSafely()
        thread = null
        try { if (wake?.isHeld == true) wake?.release() } catch (_: Exception) {}
        wake = null
        super.onDestroy()
    }

    private fun enterForeground(): Boolean = try {
        val n = notification(this, summary(this))
        if (Build.VERSION.SDK_INT >= 34) startForeground(NOTIF_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        else startForeground(NOTIF_ID, n)
        true
    } catch (_: Exception) { false }

    private fun holdWake() {
        try {
            val w = wake ?: getSystemService(PowerManager::class.java)
                ?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "saasdag:panico")
                ?.also { it.setReferenceCounted(false); wake = it }
            w?.acquire(60_000L)
        } catch (_: Exception) {
        }
    }

    private fun runWork() {
        val h = handler ?: return
        val start = lastStart
        holdWake()
        val r = PanicLaneWork.pass(this)
        showNotice(this, ongoing = true)
        if (r.pending) {
            h.postDelayed(work, PanicLaneRule.tickMs(r.oldestAge))
            return
        }
        // Al terminar, la notificación se queda (ya no fija) diciendo qué pasó: el guarda puede no tener la app abierta.
        try {
            if (Build.VERSION.SDK_INT >= 24) stopForeground(STOP_FOREGROUND_DETACH) else @Suppress("DEPRECATION") stopForeground(false)
        } catch (_: Exception) {
        }
        // Solo se apaga si nadie pidió otra cosa mientras tanto: un pánico presionado justo al terminar el anterior
        // encuentra el servicio encendido, no apagándose.
        if (stopSelfResult(start)) showNotice(this, ongoing = false) else enterForeground()
    }

    companion object {
        private const val CHANNEL = "panico_envio"
        private const val NOTIF_ID = 7201
        /** La alarma suena si pasa este tiempo sin que una vuelta del carril la mueva. */
        private const val ALARM_MS = 60_000L
        private const val REARM_MS = 20_000L
        /** Sin servicio (Android no lo dejó arrancar) se trabaja este rato por alarma: un receptor tiene ~60 s. */
        private const val DIRECT_MS = 15_000L
        @Volatile private var armedAt = 0L

        /**
         * Hay pánicos a medias: que salgan, por el camino que Android permita. Deja puesta la alarma, enciende el
         * servicio y, si Android no lo deja arrancar, trabaja un rato aquí mismo. [done] = ya se puede soltar.
         */
        fun kick(context: Context, done: () -> Unit = {}) {
            val c = context.applicationContext
            armAlarm(c)
            if (start(c)) {
                done()
                return
            }
            Thread {
                val wake = try {
                    c.getSystemService(PowerManager::class.java)
                        ?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "saasdag:panico-directo")
                        ?.also { it.acquire(60_000L) }
                } catch (_: Exception) { null }
                try {
                    ensureChannel(c)
                    val until = SystemClock.elapsedRealtime() + DIRECT_MS
                    while (PanicLaneWork.pass(c).pending && SystemClock.elapsedRealtime() < until) Thread.sleep(1_000L)
                    // Lo que va saliendo por internet tiene su propio límite (8 s): no se le corta a la mitad.
                    while (PanicLaneWork.busy() && SystemClock.elapsedRealtime() < until + 10_000L) Thread.sleep(200L)
                    showNotice(c, ongoing = false)
                } finally {
                    try { if (wake?.isHeld == true) wake.release() } catch (_: Exception) {}
                    done()
                }
            }.start()
        }

        private fun alarmIntent(c: Context): PendingIntent = PendingIntent.getBroadcast(
            c, 3, Intent(c, BeatReceiver::class.java).setAction(BeatReceiver.ACTION_PANIC),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        /**
         * Alarma PROPIA del carril mientras quede un pánico por sacar (la de guardia del turno no sirve: sin turno
         * no existe). Cada vuelta la empuja a dentro de un minuto, así que solo suena si el carril se murió.
         * Con el teléfono dormido Android puede atrasarla a unos 9 min; "Forzar detención" la borra.
         */
        fun armAlarm(c: Context) {
            val now = SystemClock.elapsedRealtime()
            if (armedAt != 0L && now - armedAt < REARM_MS) return
            try {
                val am = c.getSystemService(AlarmManager::class.java) ?: return
                am.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, now + ALARM_MS, alarmIntent(c))
                armedAt = now
            } catch (_: Exception) {
            }
        }

        fun cancelAlarm(c: Context) {
            armedAt = 0L
            try { c.getSystemService(AlarmManager::class.java)?.cancel(alarmIntent(c)) } catch (_: Exception) {}
        }

        /** Pone la notificación al día con el estado real. */
        fun showNotice(c: Context, ongoing: Boolean) {
            try {
                ensureChannel(c)
                c.getSystemService(NotificationManager::class.java)?.notify(NOTIF_ID, notification(c, summary(c), ongoing))
            } catch (_: Exception) {
            }
        }

        /** Hay pánicos a medias: enciende el servicio. false = Android no dejó arrancarlo ahora. */
        private fun start(context: Context): Boolean = try {
            val i = Intent(context, PanicLaneService::class.java)
            if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(i) else context.startService(i)
            true
        } catch (_: Exception) { false }

        private fun ensureChannel(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val nm = context.getSystemService(NotificationManager::class.java) ?: return
            if (nm.getNotificationChannel(CHANNEL) != null) return
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL, "Envío del pánico", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Aparece mientras el teléfono envía un pánico: dice si ya llegó o si salió por mensaje"
                    setShowBadge(false)
                }
            )
        }

        private fun hm(context: Context, at: Long): String =
            SimpleDateFormat(if (android.text.format.DateFormat.is24HourFormat(context)) "HH:mm" else "h:mm a", Locale.getDefault())
                .format(Date(at))

        /** Una línea con el estado real (PanicLaneRule.notice): primero el que sigue sin llegar; si no, el último. */
        private fun summary(context: Context): String {
            val now = System.currentTimeMillis()
            val all = PanicLaneStore.all(context)
            val o = all.lastOrNull { PanicLaneRule.unresolved(PanicLaneStore.rule(it, now), now) } ?: all.lastOrNull()
                ?: return "Sin pánicos pendientes."
            return PanicLaneRule.notice(PanicLaneStore.rule(o, now), now, o.optString("attended_name"), own = PanicLaneStore.isOwn(context, o)) { hm(context, it) }
        }

        private fun notification(context: Context, text: String, ongoing: Boolean = true): Notification {
            val pi = PendingIntent.getActivity(
                context, 2,
                Intent(context, MainActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                },
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, CHANNEL)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context).setPriority(Notification.PRIORITY_LOW)
            }
            return b.setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle("Pánico")
                .setContentText(text)
                .setStyle(Notification.BigTextStyle().bigText(text))
                .setOngoing(ongoing)
                .setAutoCancel(!ongoing)
                .setOnlyAlertOnce(true)
                .setVisibility(Notification.VISIBILITY_PRIVATE)
                .setContentIntent(pi)
                .build()
        }
    }
}
