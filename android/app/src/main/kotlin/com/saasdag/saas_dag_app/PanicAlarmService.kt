package com.saasdag.saas_dag_app

import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.os.VibrationEffect
import android.os.Vibrator
import android.provider.Settings

/**
 * Sirena de pánico como un despertador: la app misma reproduce el sonido en bucle (volumen de alarma al
 * máximo, suena aunque el teléfono esté en silencio) y vibra, hasta que alguien la detiene o la atienden.
 * No depende del sonido de la notificación (que algunos teléfonos silencian).
 */
class PanicAlarmService : Service() {
    private var player: MediaPlayer? = null
    private var wake: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP_SERVICE) {
            stopSelf()
            return START_NOT_STICKY
        }
        val data = HashMap<String, String>()
        intent?.extras?.keySet()?.forEach { k -> intent.getStringExtra(k)?.let { data[k] = it } }
        val eventId = data["event_id"]
        val n = PanicAlarm.buildNotification(this, data)
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(PanicAlarm.idFor(eventId), n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
        } else {
            startForeground(PanicAlarm.idFor(eventId), n)
        }
        startSiren()
        // Con "Mostrar sobre otras apps", la pantalla roja se abre sola aunque el teléfono esté bloqueado.
        if (Build.VERSION.SDK_INT < 23 || Settings.canDrawOverlays(this)) {
            try {
                startActivity(PanicAlarm.alarmIntent(this, data))
            } catch (_: Exception) {
            }
        }
        return START_STICKY
    }

    private fun startSiren() {
        if (player != null) return
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            wake = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "saasdag:panic").apply { acquire(30 * 60 * 1000L) }
        } catch (_: Exception) {
        }
        try {
            val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            am.setStreamVolume(AudioManager.STREAM_ALARM, am.getStreamMaxVolume(AudioManager.STREAM_ALARM), 0)
        } catch (_: Exception) {
        }
        try {
            val afd = resources.openRawResourceFd(R.raw.siren)
            player = MediaPlayer().apply {
                setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ALARM)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build()
                )
                setDataSource(afd.fileDescriptor, afd.startOffset, afd.length)
                afd.close()
                isLooping = true
                prepare()
                start()
            }
        } catch (_: Exception) {
        }
        try {
            val v = getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
            val pattern = longArrayOf(0, 900, 400)
            if (Build.VERSION.SDK_INT >= 26) v.vibrate(VibrationEffect.createWaveform(pattern, 0))
            else @Suppress("DEPRECATION") v.vibrate(pattern, 0)
        } catch (_: Exception) {
        }
    }

    override fun onDestroy() {
        try {
            player?.stop()
            player?.release()
        } catch (_: Exception) {
        }
        player = null
        try {
            (getSystemService(Context.VIBRATOR_SERVICE) as Vibrator).cancel()
        } catch (_: Exception) {
        }
        try {
            if (wake?.isHeld == true) wake?.release()
        } catch (_: Exception) {
        }
        super.onDestroy()
    }

    companion object {
        const val ACTION_STOP_SERVICE = "com.saasdag.saas_dag_app.PANIC_SERVICE_STOP"
    }
}
