package com.saasdag.saas_dag_app

import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.provider.Settings

/**
 * Sirena de pánico como un despertador: la app misma reproduce el sonido en bucle (volumen de alarma al
 * máximo, suena aunque el teléfono esté en silencio) y vibra, hasta que alguien la detiene o la atienden.
 * No depende del sonido de la notificación (que algunos teléfonos silencian).
 * Si entra en medio de una llamada, vuelve a mostrar la pantalla roja al colgar.
 */
class PanicAlarmService : Service() {
    private var player: MediaPlayer? = null
    private var wake: PowerManager.WakeLock? = null
    private var data: Map<String, String> = emptyMap()
    private var busy = false // había llamada la última vez que se miró
    private val handler = Handler(Looper.getMainLooper())

    // Se mira el modo de audio del teléfono (no pide permiso): al terminar la llamada se vuelve a mostrar.
    private val callWatch = object : Runnable {
        override fun run() {
            val now = inCall()
            if (busy && !now) afterCall()
            busy = now
            handler.postDelayed(this, 1000)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP_SERVICE) {
            stopSelf()
            return START_NOT_STICKY
        }
        val extras = HashMap<String, String>()
        intent?.extras?.keySet()?.forEach { k -> intent.getStringExtra(k)?.let { extras[k] = it } }
        data = extras
        val eventId = data["event_id"]
        val n = PanicAlarm.buildNotification(this, data)
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(PanicAlarm.idFor(eventId), n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
        } else {
            startForeground(PanicAlarm.idFor(eventId), n)
        }
        startSiren()
        openScreen()
        handler.removeCallbacks(callWatch)
        busy = inCall()
        handler.postDelayed(callWatch, 1000)
        return START_STICKY
    }

    // Con "Mostrar sobre otras apps", la pantalla roja se abre sola aunque el teléfono esté bloqueado.
    private fun openScreen() {
        if (Build.VERSION.SDK_INT >= 23 && !Settings.canDrawOverlays(this)) return
        try {
            startActivity(PanicAlarm.alarmIntent(this, data))
        } catch (_: Exception) {
        }
    }

    private fun inCall(): Boolean =
        (getSystemService(Context.AUDIO_SERVICE) as AudioManager).mode != AudioManager.MODE_NORMAL

    /** Se colgó y nadie ha detenido la alarma: volumen, vibración, pantalla y un aviso nuevo. */
    private fun afterCall() {
        maxVolume()
        vibrate()
        openScreen()
        // Un aviso nuevo (otro id) vuelve a asomar aunque falte el permiso para abrir la pantalla sola.
        val nm = getSystemService(NotificationManager::class.java) ?: return
        val id = PanicAlarm.idFor(data["event_id"]) + 2
        nm.cancel(id)
        nm.notify(id, PanicAlarm.buildNotification(this, data))
    }

    private fun maxVolume() {
        try {
            val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            am.setStreamVolume(AudioManager.STREAM_ALARM, am.getStreamMaxVolume(AudioManager.STREAM_ALARM), 0)
        } catch (_: Exception) {
        }
    }

    // Marcada como alarma: así Android la deja vibrar con la app cerrada, en "No molestar" y en llamada.
    private fun vibrate() {
        try {
            val v = getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
            val pattern = longArrayOf(0, 900, 400)
            val alarm = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build()
            if (Build.VERSION.SDK_INT >= 33) {
                v.vibrate(
                    VibrationEffect.createWaveform(pattern, 0),
                    VibrationAttributes.createForUsage(VibrationAttributes.USAGE_ALARM)
                )
            } else if (Build.VERSION.SDK_INT >= 26) {
                @Suppress("DEPRECATION")
                v.vibrate(VibrationEffect.createWaveform(pattern, 0), alarm)
            } else {
                @Suppress("DEPRECATION")
                v.vibrate(pattern, 0, alarm)
            }
        } catch (_: Exception) {
        }
    }

    private fun startSiren() {
        if (player != null) return
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            wake = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "saasdag:panic").apply { acquire(30 * 60 * 1000L) }
        } catch (_: Exception) {
        }
        maxVolume()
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
        vibrate()
    }

    override fun onDestroy() {
        handler.removeCallbacks(callWatch)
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
