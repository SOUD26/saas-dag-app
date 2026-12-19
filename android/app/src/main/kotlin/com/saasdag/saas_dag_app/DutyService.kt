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
import android.Manifest
import android.content.pm.PackageManager
import android.os.IBinder

/**
 * Servicio de turno activo: mientras el guarda está de turno, el teléfono muestra una notificación fija
 * ("Turno activo en Sitio X") y Android no duerme la app. Así la cola de envío, el aviso de pánico por SMS
 * y las revisiones siguen funcionando con la pantalla apagada. No hace trabajo propio: mantiene viva la app.
 * Se enciende al recibir el puesto y se apaga al entregarlo (o al cerrar sesión).
 * Además se declara de tipo "ubicación": sin eso Android 11+ le quita el GPS a la app cuando la pantalla se apaga y
 * el latido del guarda saldría sin posición (falsa alerta de "guarda sin ubicación").
 * Es START_NOT_STICKY a propósito: si Android mata la app, la notificación debe desaparecer con ella (si el
 * servicio resucitara solo, diría "turno activo" sin que nada esté funcionando).
 */
class DutyService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        wanted = false
        super.onDestroy()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopForegroundCompat()
            stopSelf()
            return START_NOT_STICKY
        }
        val site = intent?.getStringExtra(EXTRA_SITE) ?: lastSite ?: "su sitio"
        lastSite = site
        ensureChannel(this)
        val n = buildNotification(this, site)
        try {
            if (Build.VERSION.SDK_INT >= 34) {
                // El tipo "ubicación" solo se puede declarar si el permiso ya está dado; si no, el servicio arranca igual sin él.
                val hasLocation = checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED ||
                    checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
                val type = if (hasLocation) {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE or ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
                } else {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
                }
                startForeground(NOTIF_ID, n, type)
            } else {
                startForeground(NOTIF_ID, n)
            }
        } catch (_: Exception) {
            // Si Android no deja arrancarlo (por ejemplo, sin permiso de notificaciones), la app sigue funcionando normal.
            stopSelf()
            return START_NOT_STICKY
        }
        return START_NOT_STICKY
    }

    private fun stopForegroundCompat() {
        if (Build.VERSION.SDK_INT >= 24) stopForeground(STOP_FOREGROUND_REMOVE) else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
    }

    companion object {
        /** Hay un turno activo: mientras sea cierto, MainActivity deja vivo el motor de la app aunque la deslicen de recientes. */
        @Volatile var wanted = false

        const val CHANNEL = "turno_activo"
        const val NOTIF_ID = 7101
        const val ACTION_STOP = "com.saasdag.saas_dag_app.DUTY_STOP"
        const val EXTRA_SITE = "site_name"
        @Volatile private var lastSite: String? = null

        fun ensureChannel(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val nm = context.getSystemService(NotificationManager::class.java) ?: return
            if (nm.getNotificationChannel(CHANNEL) != null) return
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL, "Turno activo", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Aparece mientras usted está de turno para que el teléfono no duerma la app"
                    setShowBadge(false)
                }
            )
        }

        fun buildNotification(context: Context, site: String): Notification {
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
            return b.setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle("Turno activo en $site")
                .setContentText("SaaS-DAG está al pendiente. Toque para abrir.")
                .setOngoing(true)
                .setCategory(Notification.CATEGORY_SERVICE)
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setContentIntent(pi)
                .build()
        }

        fun start(context: Context, site: String) {
            wanted = true
            val i = Intent(context, DutyService::class.java).putExtra(EXTRA_SITE, site)
            try {
                if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(i) else context.startService(i)
            } catch (_: Exception) {
            }
        }

        fun stop(context: Context) {
            wanted = false
            try {
                context.startService(Intent(context, DutyService::class.java).setAction(ACTION_STOP))
            } catch (_: Exception) {
                context.stopService(Intent(context, DutyService::class.java))
            }
        }
    }
}
