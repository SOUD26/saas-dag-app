package com.saasdag.saas_dag_app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.media.AudioAttributes
import android.net.Uri
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        crearCanalDePanico()
    }

    // Canal "panic_alarm": sirena propia, volumen de alarma, vibración larga y visible con el teléfono
    // bloqueado. Debe existir ANTES de que llegue la primera notificación de pánico.
    private fun crearCanalDePanico() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java) ?: return
        val sonido = Uri.parse("android.resource://$packageName/raw/siren")
        val atributos = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_ALARM)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
        val canal = NotificationChannel(
            "panic_alarm", "Alarma de pánico", NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "Aviso inmediato cuando alguien presiona el botón de pánico"
            setSound(sonido, atributos)
            enableVibration(true)
            vibrationPattern = longArrayOf(0, 800, 300, 800, 300, 800, 300, 800)
            enableLights(true)
            lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
            setBypassDnd(true) // solo surte efecto si el usuario dio acceso a "No molestar"
        }
        manager.createNotificationChannel(canal)
    }
}
