package com.saasdag.saas_dag_app

import android.app.Notification
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.provider.Settings
import android.util.Log

/**
 * Sirena de pánico como un despertador: la app misma reproduce el sonido en bucle, por el volumen de alarma, y vibra hasta
 * que alguien la detiene o la atienden. No depende del sonido de la notificación (que algunos teléfonos silencian).
 * Nunca falla callada: si el reproductor no puede, se lo dice a PanicAlarm.cannotRing y suena el aviso de respaldo.
 * Si entra en medio de una llamada, vuelve a mostrar la pantalla roja al colgar.
 * Cuánto volumen lleva y cuándo se devuelve lo decide AlertSoundRule; dónde se ve su aviso, PanicNotice.
 * Se anota al empezar ([on]) y se borra al callarse: así la app sabe si suena sin mirar la barra. Si la app muere, la
 * anotación muere con ella. Todo lo que suena comparte un solo candado, el de AlertSound.
 */
class PanicAlarmService : Service() {
    /** Solo mientras suena sano: si falla, se suelta. */
    @Volatile private var player: MediaPlayer? = null
    private var focus: AudioFocusRequest? = null
    private var wake: PowerManager.WakeLock? = null
    private var data: Map<String, String> = emptyMap()
    private var noticeId = 0
    private var place = PanicNotice.Place.STAY
    /** El que suena es el aviso, no el reproductor. */
    private var byNotice = false
    /** Queda una vez de rehacer el reproductor en el acto: una por cada pánico que entra o se repite. */
    private var redo = false
    private var triedAt = 0L
    private var shook = 0
    private val handler = Handler(Looper.getMainLooper())
    private val tick = Runnable { tick() }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val extras = HashMap<String, String>()
        intent?.extras?.keySet()?.forEach { k -> intent.getStringExtra(k)?.let { extras[k] = it } }
        val visible = synchronized(AlertSound) {
            data = extras
            rings()
        }
        openScreen()
        if (!visible) {
            stopSelf(startId)
            return START_NOT_STICKY
        }
        tick()
        return START_STICKY
    }

    /** Entra un pánico, o se repite. Falso: Android no deja este servicio a la vista. */
    private fun rings(): Boolean {
        val again = on === this
        on = this
        // Primero a la vista: sin eso, desde Android 17 no se mueve el volumen.
        if (!again && !putNotice(PanicNotice.Cue.RINGS)) {
            on = null
            PanicAlarm.cannotRing(this, data, "Android no dejó la sirena a la vista")
            return false
        }
        PanicAlarm.listen(this)
        redo = true
        if (player == null && !play()) PanicAlarm.cannotRing(this, data, "el reproductor no arrancó")
        else if (again) putNotice(PanicNotice.Cue.RINGS)
        vibrate()
        return true
    }

    /** Cada segundo: el volumen no tiene aviso de Android, y en Android 11 o anterior la llamada tampoco. */
    private fun tick(): Unit = synchronized(AlertSound) {
        handler.removeCallbacks(tick)
        if (on !== this) return
        // Se renueva en cada mirada: no vence con la sirena sonando ni se queda tomado si algo falla.
        val lock = wake ?: getSystemService(PowerManager::class.java)
            ?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "saasdag:panic")?.apply { setReferenceCounted(false) }
        wake = lock
        lock?.acquire(AlertSound.LOOK_MS + 5_000L)
        AlertSound.release(this)
        handler.postDelayed(tick, AlertSound.LOOK_MS)
    }

    /** Lo suyo de cada mirada. Contesta si ya se encargó de que vuelva a sonar. */
    private fun look(hungUp: Boolean): Boolean {
        if (hungUp) {
            afterCall()
            return true
        }
        if (shook != AlertSound.shook && !AlertSound.shaking(this)) vibrate() // la de una alerta la había reemplazado
        if (player != null) return false
        val can = AlertSound.canRing(this, PanicAlarm.FALLBACK_CHANNEL)
        return when {
            can != byNotice -> {
                PanicAlarm.cannotRing(this, data, if (can) "el aviso de respaldo ya puede sonar" else "el aviso de respaldo ya no puede sonar")
                true
            }
            // Última red: ni reproductor ni respaldo. El teléfono está mudo y Android no avisa cuando el audio vuelve a servir.
            !can && SystemClock.elapsedRealtime() - triedAt >= PanicAlarm.RETRY_MS && play() -> putNotice(PanicNotice.Cue.RINGS)
            else -> false
        }
    }

    /** Se colgó y nadie ha detenido la alarma: sonido, vibración, aviso y pantalla. */
    private fun afterCall() {
        vibrate()
        if (player == null && !play()) {
            PanicAlarm.cannotRing(this, data, "colgaron y el reproductor sigue sin poder", PanicNotice.Cue.HUNG_UP)
        } else {
            askFocus()
            putNotice(PanicNotice.Cue.HUNG_UP) // asoma aunque falte el permiso para abrir la pantalla sola
        }
        openScreen()
    }

    /** Pone el aviso donde diga PanicNotice, y quita el anterior: queda uno solo. Falso: Android no lo dejó a la vista. */
    private fun putNotice(cue: PanicNotice.Cue): Boolean {
        val event = data["event_id"]
        val lit = getSystemService(PowerManager::class.java)?.isInteractive ?: true
        val to = PanicNotice.place(cue, PanicNotice.inFront(event), lit, byNotice)
        if (to == PanicNotice.Place.STAY) return true
        val old = noticeId
        val same = old == PanicAlarm.idFor(event) || old == PanicAlarm.idFor(event) + 2
        // Ya estaba en la barra: es el mismo. Si asoma, o si asomaba, es otro número.
        val id = if (same && to == place && to == PanicNotice.Place.BAR) old else PanicNotice.next(event, old)
        val n = PanicNotice.build(this, data, when {
            byNotice -> PanicAlarm.FALLBACK_CHANNEL
            to == PanicNotice.Place.BAR -> PanicAlarm.QUIET_CHANNEL
            else -> PanicAlarm.CHANNEL
        })
        val nm = getSystemService(NotificationManager::class.java)
        if (!foreground(id, n)) {
            // Ya estaba a la vista con el número anterior: se queda con él y se le cambia lo que dice.
            if (old != 0) nm?.notify(old, n)
            return old != 0
        }
        noticeId = id
        place = to
        if (old != 0 && old != id) nm?.cancel(old)
        return true
    }

    private fun foreground(id: Int, n: Notification): Boolean = try {
        if (Build.VERSION.SDK_INT >= 29) startForeground(id, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
        else startForeground(id, n)
        true
    } catch (e: Exception) {
        Log.w(TAG, "Android no dejó poner a la vista la sirena", e)
        false
    }

    // Con "Mostrar sobre otras apps", la pantalla roja se abre sola aunque el teléfono esté bloqueado.
    private fun openScreen() {
        if (!Settings.canDrawOverlays(this)) return
        try {
            startActivity(PanicAlarm.alarmIntent(this, data))
        } catch (e: Exception) {
            Log.w(TAG, "Android no dejó abrir la pantalla roja; queda el aviso", e)
        }
    }

    private fun vibrate() {
        shook = AlertSound.shook
        AlertSound.vibrate(this, AlertSoundRule.Tone.SIREN, forever = true)
    }

    /** Arranca el reproductor. Falso: no pudo, y queda dicho por qué. */
    private fun play(): Boolean {
        triedAt = SystemClock.elapsedRealtime()
        val p = MediaPlayer()
        try {
            p.setAudioAttributes(PanicAlarm.attributes())
            p.setOnErrorListener { mp, what, extra -> died(mp, what, extra); true }
            resources.openRawResourceFd(R.raw.siren).use { p.setDataSource(it.fileDescriptor, it.startOffset, it.length) }
            p.isLooping = true
            p.prepare()
            AlertSound.sirenRings(this)
            p.start()
        } catch (e: Exception) {
            Log.w(TAG, "El reproductor de la sirena no arrancó", e)
            p.release()
            return false
        }
        player = p
        byNotice = false
        askFocus()
        PanicNotice.hushBackups(this)
        return true
    }

    /** El reproductor murió a la mitad (por ejemplo, se cayó el servicio de audio de Android): se rehace en el acto, una vez. */
    private fun died(mp: MediaPlayer, what: Int, extra: Int): Unit = synchronized(AlertSound) {
        if (player !== mp) return
        Log.w(TAG, "El reproductor de la sirena murió: $what, $extra")
        mp.release()
        player = null
        val retry = redo
        redo = false
        if (!retry || !play()) PanicAlarm.cannotRing(this, data, "el reproductor murió")
    }

    /**
     * El turno de audio, como un despertador: la música o el video de otra app se pausan. Es un pedido, no una condición: si
     * Android lo niega (en una llamada lo niega) o se lo da a otra app, la sirena sigue igual.
     */
    private fun askFocus() {
        val am = getSystemService(AudioManager::class.java) ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val f = focus ?: AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT).setAudioAttributes(PanicAlarm.attributes()).build()
            focus = f
            am.requestAudioFocus(f)
        } else {
            @Suppress("DEPRECATION")
            am.requestAudioFocus(null, AudioManager.STREAM_ALARM, AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
        }
    }

    private fun dropFocus() {
        val am = getSystemService(AudioManager::class.java) ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) focus?.let { am.abandonAudioFocusRequest(it) }
        else @Suppress("DEPRECATION") am.abandonAudioFocus(null)
        focus = null
    }

    override fun onDestroy() {
        synchronized(AlertSound) {
            val mine = on === this
            quiet()
            if (mine) { // la apagó Android, no la persona: el volumen vuelve igual
                PanicAlarm.over(this)
                AlertSound.release(this)
            }
        }
        super.onDestroy()
    }

    /** Calla esta sirena. Si ya la callaron, no toca la vibración: puede ser de otra alerta, o de la sirena que sigue. */
    private fun quiet() {
        val mine = on === this
        if (mine) on = null
        handler.removeCallbacks(tick)
        player?.release()
        player = null
        byNotice = false
        wake?.takeIf { it.isHeld }?.release()
        if (!mine) return
        dropFocus()
        AlertSound.stopVibrating(this)
        // Por su número, porque Android lo lista un instante después de mostrarlo.
        getSystemService(NotificationManager::class.java)?.cancel(noticeId)
        noticeId = 0
    }

    companion object {
        private const val TAG = "PanicAlarmService"

        // La sirena que está puesta.
        @Volatile private var on: PanicAlarmService? = null

        /** Hay un pánico sin callar y este servicio lo cuida, suene como suene. */
        val alive: Boolean get() = on != null

        /** El reproductor arrancó y no ha dado error. Lo pregunta solo PanicAlarm. */
        val playing: Boolean get() = on?.player != null

        /** ¿Hay sin callar una sirena por ese pánico? */
        fun ringsFor(event: String): Boolean = on?.data?.get("event_id") == event

        /** Pasó algo con el aviso o con la pantalla de [event]. Falso: no es el que está sonando. Desde el hilo principal. */
        fun notice(event: String?, cue: PanicNotice.Cue): Boolean = synchronized(AlertSound) { by(event)?.putNotice(cue) != null }

        /** El aviso de [event] es el que suena, o ya no ([rings]). Falso: ese pánico no lo lleva este servicio. Solo PanicAlarm.cannotRing. */
        fun byNotice(event: String?, rings: Boolean, cue: PanicNotice.Cue): Boolean {
            val s = by(event) ?: return false
            s.byNotice = rings
            s.putNotice(cue)
            return true
        }

        private fun by(event: String?) = on?.takeIf { it.data["event_id"] == event }

        /** Lo suyo de cada mirada: ver PanicAlarm.look. */
        fun look(hungUp: Boolean): Boolean = on?.look(hungUp) ?: false

        /** Calla la que suene, ahí mismo y desde cualquier hilo. Android apaga el servicio un instante después. */
        fun hush() = synchronized(AlertSound) { on?.quiet() }
    }
}
