package com.saasdag.saas_dag_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.media.AudioAttributes
import android.media.AudioManager
import android.net.Uri
import android.os.Build

/** Alarma de pánico tipo despertador: suena en bucle hasta que alguien la detiene. */
object PanicAlarm {
    const val CHANNEL = "panic_alarm"
    private const val INFO_CHANNEL = "panic_info"
    const val ACTION_STOP = "com.saasdag.saas_dag_app.PANIC_STOP"

    fun ensureChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(NotificationManager::class.java) ?: return
        if (nm.getNotificationChannel(CHANNEL) == null) {
            val sound = Uri.parse("android.resource://${context.packageName}/raw/siren")
            val attrs = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ALARM)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL, "Alarma de pánico", NotificationManager.IMPORTANCE_HIGH).apply {
                    description = "Aviso inmediato cuando alguien presiona el botón de pánico"
                    setSound(sound, attrs)
                    enableVibration(true)
                    vibrationPattern = longArrayOf(0, 800, 300, 800, 300, 800, 300, 800)
                    enableLights(true)
                    lightColor = Color.RED
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                    setBypassDnd(true)
                }
            )
        }
        if (nm.getNotificationChannel(INFO_CHANNEL) == null) {
            nm.createNotificationChannel(
                NotificationChannel(INFO_CHANNEL, "Pánico atendido", NotificationManager.IMPORTANCE_DEFAULT)
            )
        }
    }

    private fun idFor(eventId: String?) = (eventId ?: "panic").hashCode()

    fun show(context: Context, data: Map<String, String>) {
        ensureChannels(context)
        val eventId = data["event_id"]
        val title = "PÁNICO"
        val body = listOfNotNull(data["sender_name"], data["site_name"]).joinToString(" · ").ifEmpty { "Emergencia" }

        // Volumen de alarma al máximo: es una emergencia.
        try {
            val am = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
            am.setStreamVolume(AudioManager.STREAM_ALARM, am.getStreamMaxVolume(AudioManager.STREAM_ALARM), 0)
        } catch (_: Exception) {
        }

        val open = Intent(context, PanicAlarmActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra("event_id", eventId)
            putExtra("title", title)
            putExtra("body", body)
            putExtra("phone", data["sender_phone"])
        }
        val piFlags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val fullScreen = PendingIntent.getActivity(context, idFor(eventId), open, piFlags)

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context).setPriority(Notification.PRIORITY_MAX)
                .setSound(Uri.parse("android.resource://${context.packageName}/raw/siren"), AudioManager.STREAM_ALARM)
        }
        val n = builder
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setCategory(Notification.CATEGORY_ALARM)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setColor(Color.RED)
            .setOngoing(true)
            .setAutoCancel(false)
            .setContentIntent(fullScreen)
            .setFullScreenIntent(fullScreen, true)
            .build()
        // FLAG_INSISTENT: el sonido se repite sin parar hasta que la notificación se quita.
        n.flags = n.flags or Notification.FLAG_INSISTENT or Notification.FLAG_NO_CLEAR
        context.getSystemService(NotificationManager::class.java)?.notify(idFor(eventId), n)
    }

    /** Alguien tocó Atendiendo: se calla en este teléfono y queda un aviso normal. */
    fun attended(context: Context, data: Map<String, String>) {
        ensureChannels(context)
        val eventId = data["event_id"]
        val nm = context.getSystemService(NotificationManager::class.java) ?: return
        nm.cancel(idFor(eventId))
        context.sendBroadcast(Intent(ACTION_STOP).setPackage(context.packageName).putExtra("event_id", eventId))
        val who = data["attended_name"] ?: "Otra persona"
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, INFO_CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }
        nm.notify(
            idFor(eventId) + 1,
            builder.setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle("Pánico atendido")
                .setContentText("$who lo está atendiendo")
                .setAutoCancel(true)
                .build()
        )
    }

    /** Detiene todas las alarmas de pánico de este teléfono (lo llama la app al atender o detener). */
    fun stopAll(context: Context) {
        val nm = context.getSystemService(NotificationManager::class.java) ?: return
        for (sbn in nm.activeNotifications) {
            if (sbn.notification.flags and Notification.FLAG_INSISTENT != 0) nm.cancel(sbn.id)
        }
        context.sendBroadcast(Intent(ACTION_STOP).setPackage(context.packageName))
    }
}
