package com.saasdag.saas_dag_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build

/**
 * Avisos de trabajo (foto de un punto, solicitud del cliente, relevo que no llegó).
 * Llegan como mensaje de datos con prioridad alta (type = "notice"), así se muestran con sonido aunque
 * la pantalla esté bloqueada o la app cerrada. No es la alarma de pánico: suena una vez, como un mensaje.
 * Tocarlo abre la app en la pantalla de inicio, donde está la tarjeta del aviso.
 */
object GuardNotice {
    const val CHANNEL = "avisos_trabajo"
    const val EXTRA_KIND = "notice_kind"
    const val EXTRA_TASK = "notice_task"
    const val EXTRA_SITE = "notice_site"
    const val EXTRA_POST = "notice_post"
    const val EXTRA_ALERT = "notice_alert"
    // "Voy" de un compañero (kind = panic_voy): el pánico al que va y lo que se mostró en la alarma.
    const val EXTRA_EVENT = "notice_event"
    const val EXTRA_INFO = "notice_info"

    /** Último aviso tocado, hasta que Flutter lo recoja con "takeNotice". */
    @Volatile var pending: Map<String, String>? = null

    fun capture(intent: Intent?) {
        if (intent == null) return
        val kind = intent.getStringExtra(EXTRA_KIND) ?: return
        if (kind.isEmpty()) return
        pending = mapOf(
            "kind" to kind,
            "task_id" to (intent.getStringExtra(EXTRA_TASK) ?: ""),
            "site_id" to (intent.getStringExtra(EXTRA_SITE) ?: ""),
            "post_id" to (intent.getStringExtra(EXTRA_POST) ?: ""),
            "alert_id" to (intent.getStringExtra(EXTRA_ALERT) ?: ""),
            "event_id" to (intent.getStringExtra(EXTRA_EVENT) ?: ""),
            "info" to (intent.getStringExtra(EXTRA_INFO) ?: ""),
        )
        intent.removeExtra(EXTRA_KIND)
    }

    fun take(): Map<String, String>? {
        val p = pending
        pending = null
        return p
    }

    fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(NotificationManager::class.java) ?: return
        if (nm.getNotificationChannel(CHANNEL) != null) return
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL, "Avisos de trabajo", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "Fotos de punto, solicitudes del cliente y relevo"
                enableVibration(true)
                vibrationPattern = longArrayOf(0, 400, 200, 400)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                setSound(
                    RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION),
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build()
                )
            }
        )
    }

    /** Quita de la barra los avisos de trabajo ya entregados: al abrir la app sus tarjetas están a la vista. */
    fun clearAll(context: Context) {
        try {
            val nm = context.getSystemService(NotificationManager::class.java) ?: return
            nm.activeNotifications?.forEach { sbn ->
                if (sbn.notification.channelId == CHANNEL) nm.cancel(sbn.id)
            }
        } catch (_: Exception) {
        }
    }

    fun show(context: Context, data: Map<String, String>) {
        // Ronda no hecha / sin empezar: suena como despertador hasta que la abran (no es un aviso que suena una vez).
        if (data["kind"] == "patrol_alarm") {
            RoundAlarm.show(context, data)
            return
        }
        ensureChannel(context)
        val nm = context.getSystemService(NotificationManager::class.java) ?: return
        val open = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            // La app lee esto al abrirse y va directo a la cámara (foto) o a la ficha del sitio (relevo).
            putExtra(EXTRA_KIND, data["kind"] ?: "")
            data["task_id"]?.let { putExtra(EXTRA_TASK, it) }
            data["site_id"]?.let { putExtra(EXTRA_SITE, it) }
            data["post_id"]?.let { putExtra(EXTRA_POST, it) }
            data["alert_id"]?.let { putExtra(EXTRA_ALERT, it) }
        }
        val key = data["key"] ?: data["title"] ?: "aviso"
        val pi = PendingIntent.getActivity(
            context, key.hashCode(), open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val body = data["body"] ?: ""
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
                .setPriority(Notification.PRIORITY_HIGH)
                .setDefaults(Notification.DEFAULT_ALL)
        }
        val n = builder
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(data["title"] ?: "Aviso")
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setCategory(Notification.CATEGORY_REMINDER)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setAutoCancel(true)
            .setContentIntent(pi)
            .build()
        try {
            nm.notify(key.hashCode(), n)
        } catch (_: SecurityException) {
            // Sin permiso de notificaciones: la tarjeta sigue en la app.
        }
    }
}
