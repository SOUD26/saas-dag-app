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
 * Su aviso de Android lo pone PanicNotice: aquí solo se le dice qué pasó.
 * Se anota al empezar a sonar ([on]) y se borra al callarse: así la app sabe si suena sin mirar la barra. Si la app muere,
 * la anotación muere con ella.
 */
class PanicAlarmService : Service() {
    private var player: MediaPlayer? = null
    private var wake: PowerManager.WakeLock? = null
    private var data: Map<String, String> = emptyMap()
    private var noticeId = 0
    private var place = PanicNotice.Place.STAY
    private var busy = false // había llamada la última vez que se miró
    private val handler = Handler(Looper.getMainLooper())

    // Se mira el modo de audio del teléfono (no pide permiso): al terminar la llamada se vuelve a mostrar.
    private val callWatch = object : Runnable {
        override fun run() {
            synchronized(lock) {
                if (on !== this@PanicAlarmService) return
                val now = inCall()
                if (busy && !now) afterCall()
                busy = now
                handler.postDelayed(this, 1000)
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val extras = HashMap<String, String>()
        intent?.extras?.keySet()?.forEach { k -> intent.getStringExtra(k)?.let { extras[k] = it } }
        data = extras
        putNotice(PanicNotice.Cue.RINGS)
        synchronized(lock) {
            on = this
            startSiren()
        }
        openScreen()
        handler.removeCallbacks(callWatch)
        busy = inCall()
        handler.postDelayed(callWatch, 1000)
        return START_STICKY
    }

    /** Pone el aviso donde diga PanicNotice, y quita el anterior: queda uno solo. */
    private fun putNotice(cue: PanicNotice.Cue) {
        val event = data["event_id"]
        val lit = getSystemService(PowerManager::class.java)?.isInteractive ?: true
        val to = PanicNotice.place(cue, PanicNotice.inFront(event), lit)
        if (to == PanicNotice.Place.STAY) return
        val old = noticeId
        val same = old == PanicAlarm.idFor(event) || old == PanicAlarm.idFor(event) + 2
        // Ya estaba en la barra: es el mismo. Si asoma, o si asomaba, es otro número.
        val id = if (same && to == place && to == PanicNotice.Place.BAR) old else PanicNotice.next(event, old)
        val n = PanicNotice.build(this, data, if (to == PanicNotice.Place.BAR) PanicAlarm.QUIET_CHANNEL else PanicAlarm.CHANNEL)
        if (Build.VERSION.SDK_INT >= 29) startForeground(id, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
        else startForeground(id, n)
        noticeId = id
        place = to
        if (old != 0 && old != id) getSystemService(NotificationManager::class.java)?.cancel(old)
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

    /** Se colgó y nadie ha detenido la alarma: volumen, vibración, aviso y pantalla. */
    private fun afterCall() {
        maxVolume()
        vibrate()
        putNotice(PanicNotice.Cue.HUNG_UP) // asoma aunque falte el permiso para abrir la pantalla sola
        openScreen()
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
        quiet()
        super.onDestroy()
    }

    /** Calla esta sirena. Si ya la callaron, no toca la vibración: puede ser de otra alerta, o de la sirena que sigue. */
    private fun quiet() = synchronized(lock) {
        val mine = on === this
        if (mine) on = null
        handler.removeCallbacks(callWatch)
        try {
            player?.stop()
            player?.release()
        } catch (_: Exception) {
        }
        player = null
        try {
            if (wake?.isHeld == true) wake?.release()
        } catch (_: Exception) {
        }
        if (mine) {
            try {
                (getSystemService(Context.VIBRATOR_SERVICE) as Vibrator).cancel()
            } catch (_: Exception) {
            }
            // Por su número, porque Android lo lista un instante después de mostrarlo.
            getSystemService(NotificationManager::class.java)?.cancel(noticeId)
        }
    }

    companion object {
        private val lock = Any()
        // La sirena que está sonando.
        @Volatile private var on: PanicAlarmService? = null

        /** Lo pregunta solo PanicAlarm.sounding, que además mira la de respaldo. */
        val sounding: Boolean get() = on != null

        /** ¿Suena por ese pánico? */
        fun ringsFor(event: String): Boolean = on?.data?.get("event_id") == event

        /** Pasó algo con el aviso o con la pantalla de [event]. Falso: no es el que está sonando. Desde el hilo principal. */
        fun notice(event: String?, cue: PanicNotice.Cue): Boolean = synchronized(lock) {
            val s = on
            if (s == null || s.data["event_id"] != event) return false
            s.putNotice(cue)
            true
        }

        /** Calla la que suene, ahí mismo y desde cualquier hilo. Android apaga el servicio un instante después. */
        fun hush() = synchronized(lock) { on?.quiet() }
    }
}
