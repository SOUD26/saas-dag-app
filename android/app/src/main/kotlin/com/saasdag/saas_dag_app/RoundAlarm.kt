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

/**
 * Alarma de RONDA (no hecha, o sin empezar a la mitad del plazo). Distinta del pánico a propósito:
 * suena con el tono de DESPERTADOR del teléfono (no la sirena), en naranja (no la pantalla roja) y sin servicio propio.
 * Suena en bucle (FLAG_INSISTENT, volumen de alarma) hasta que el guarda la toca o abre la app; se apaga sola a los 30 min.
 * El servidor la manda como aviso de trabajo con kind = "patrol_alarm" (un APK viejo la muestra como aviso normal).
 */
object RoundAlarm {
    const val CHANNEL = "ronda_alarma_v1"
    const val ID = 0x524f4e44 // "ROND": una sola alarma de ronda a la vez (la nueva reemplaza a la anterior)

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

    /** Se apaga sola a los 30 minutos de haber llegado. Android 7 no sabe quitar un aviso solo. */
    fun endsAt(came: Long): Long = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) came + 30 * 60 * 1000L else Long.MAX_VALUE

    /** Arma el aviso. Si suena ya o espera a que callen la sirena lo dice AlertSoundRule.out. */
    fun show(context: Context, data: Map<String, String>) {
        ensureChannel(context)
        val open = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra(GuardNotice.EXTRA_KIND, data["kind"] ?: "patrol_alarm")
            data["site_id"]?.let { putExtra(GuardNotice.EXTRA_SITE, it) }
        }
        val pi = PendingIntent.getActivity(context, ID, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val body = data["body"] ?: "Abra la app."
        AlertSound.post(context, ID, AlertSoundRule.Tone.ROUND, null) {
            it.setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle(data["title"] ?: "RONDA NO HECHA")
                .setContentText(body)
                .setStyle(Notification.BigTextStyle().bigText(body))
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setColor(Color.rgb(255, 140, 0))
                .setAutoCancel(true)
                .setOngoing(true)
                .setContentIntent(pi)
        }
    }

    /** Sonando, como despertador y abriendo la app ([open]); en espera, solo en la barra. [left]: lo que le queda antes de quitarse. */
    fun dress(b: Notification.Builder, open: PendingIntent, loud: Boolean, left: Long) {
        b.setCategory(Notification.CATEGORY_ALARM).setFullScreenIntent(if (loud) open else null, loud)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            b.setChannelId(if (loud) CHANNEL else AlertSoundRule.QUIET_CHANNEL).setTimeoutAfter(maxOf(left, 1L))
            return
        }
        @Suppress("DEPRECATION")
        b.setPriority(Notification.PRIORITY_MAX)
            .setSound(if (loud) RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM) else null)
            .setVibrate(if (loud) longArrayOf(0, 700, 300, 700) else null)
    }

    /** La app está a la vista con la ronda en pantalla: se calla, y si esperaba, ya no suena. */
    fun stop(context: Context) = AlertSound.cancel(context, ID)
}
