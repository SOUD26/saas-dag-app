package com.saasdag.saas_dag_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import android.service.notification.StatusBarNotification

/**
 * Alarma de RONDA (no hecha, o sin empezar a la mitad del plazo). Distinta del pánico a propósito:
 * suena con el tono de DESPERTADOR del teléfono (no la sirena), en naranja (no la pantalla roja) y sin servicio propio.
 * Suena en bucle (FLAG_INSISTENT, volumen de alarma) hasta que el guarda la toca o abre la app; se apaga sola a los 30 min.
 * El servidor la manda como aviso de trabajo con kind = "patrol_alarm" (un APK viejo la muestra como aviso normal).
 */
object RoundAlarm {
    const val CHANNEL = "ronda_alarma_v1"
    private const val ID = 0x524f4e44 // "ROND": una sola alarma de ronda a la vez (la nueva reemplaza a la anterior)

    fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(NotificationManager::class.java) ?: return
        if (nm.getNotificationChannel(CHANNEL) != null) return
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL, "Alarma de ronda", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "Suena como despertador cuando una ronda no se hizo o no ha empezado"
                setSound(
                    RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
                        ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE),
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ALARM)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build()
                )
                enableVibration(true)
                vibrationPattern = longArrayOf(0, 700, 300, 700)
                enableLights(true)
                lightColor = Color.rgb(255, 140, 0)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                setBypassDnd(true)
            }
        )
    }

    fun show(context: Context, data: Map<String, String>) {
        ensureChannel(context)
        val nm = context.getSystemService(NotificationManager::class.java) ?: return
        val open = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra(GuardNotice.EXTRA_KIND, data["kind"] ?: "patrol_alarm")
            data["site_id"]?.let { putExtra(GuardNotice.EXTRA_SITE, it) }
        }
        val pi = PendingIntent.getActivity(context, ID, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val body = data["body"] ?: "Abra la app."
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
                .setPriority(Notification.PRIORITY_MAX)
                .setSound(RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM))
                .setVibrate(longArrayOf(0, 700, 300, 700))
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) builder.setTimeoutAfter(30 * 60 * 1000L)
        val n = builder
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(data["title"] ?: "RONDA NO HECHA")
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setCategory(Notification.CATEGORY_ALARM)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setColor(Color.rgb(255, 140, 0))
            .setAutoCancel(true)
            .setOngoing(true)
            .setContentIntent(pi)
            .setFullScreenIntent(pi, true)
            .build()
        n.flags = n.flags or Notification.FLAG_INSISTENT
        try {
            nm.notify(ID, n)
        } catch (_: SecurityException) {
            // Sin permiso de notificaciones: la tarjeta roja sigue en la app.
        }
    }

    /** ¿Ese aviso de la barra es la alarma de ronda? Mientras siga ahí, está sonando. */
    fun isAlarm(sbn: StatusBarNotification): Boolean = sbn.id == ID

    /** La app está a la vista con la ronda en pantalla: se calla. */
    fun stop(context: Context) {
        try {
            context.getSystemService(NotificationManager::class.java)?.cancel(ID)
        } catch (_: Exception) {
        }
    }
}
