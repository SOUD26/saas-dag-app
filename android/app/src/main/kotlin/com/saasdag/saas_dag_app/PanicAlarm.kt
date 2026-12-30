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
import android.media.AudioPlaybackConfiguration
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log

/** Alarma de pánico tipo despertador: suena en bucle hasta que alguien la detiene. */
object PanicAlarm {
    // Canal nuevo (v2) y SIN sonido propio: el sonido lo pone PanicAlarmService en bucle.
    // Los canales de Android no se pueden cambiar una vez creados, por eso cambia el nombre.
    const val CHANNEL = "panic_alarm_v2"
    const val ANSWER_TITLE = "Pánico"
    // Respaldo si el teléfono no deja arrancar la sirena: aquí el sonido lo pone la notificación.
    const val FALLBACK_CHANNEL = "panic_alarm_fallback_v2"
    // La sirena suena y la pantalla roja ya está delante: el aviso se queda en la barra, sin tapar el nombre ni el sitio.
    const val QUIET_CHANNEL = "panic_alarm_quiet"
    // Los que ya no se usan. El de respaldo guardaba la sirena por número, y al agregar sonidos quedó apuntando a otro.
    private val OLD_CHANNELS = listOf("panic_alarm", "panic_alarm_fallback")
    private const val INFO_CHANNEL = "panic_info"
    // Mientras se avisa que alguien va, y cuando quedó registrado: se lee, no suena.
    private const val ANSWER_CHANNEL = "panic_answer"

    // Todo aviso de la sirena lleva una de estas dos: la normal (el sonido lo pone el servicio) o la de respaldo (lo pone el aviso).
    private const val EXTRA_SIREN = "saasdag.siren"
    private const val BY_SERVICE = "servicio"
    private const val BY_NOTICE = "respaldo"
    private const val EXTRA_SIREN_AT = "saasdag.siren_at"
    // Los avisos de respaldo puestos hasta aquí ya se callaron, aunque Android los siga listando un instante.
    @Volatile private var quietedAt = -1L
    @Volatile private var shownAt = -1L

    /** Lo que Android tarda, como mucho, en empezar a tocar el aviso de respaldo recién puesto. */
    private const val START_MS = 2_000L
    /** Entre dos intentos que no sonaron: cada uno enciende la pantalla. */
    const val RETRY_MS = 5_000L

    /** El último aviso de respaldo que se puso. [heard]: Android llegó a tocarlo. [mute]: «Alarma» estaba en cero. */
    private class Backup(val data: Map<String, String>, val at: Long, var mute: Boolean) { var heard = false }
    private var backup: Backup? = null

    /** Lo que Android avisa solo mientras hay una sirena. Un juego para las dos puertas. */
    private class Ears(val playing: AudioManager.AudioPlaybackCallback?, val mode: AudioManager.OnModeChangedListener?)
    private var ears: Ears? = null
    private var wasInCall = false

    fun ensureChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(NotificationManager::class.java) ?: return
        OLD_CHANNELS.filter { nm.getNotificationChannel(it) != null }.forEach { nm.deleteNotificationChannel(it) }
        if (nm.getNotificationChannel(CHANNEL) == null) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL, "Alarma de pánico", NotificationManager.IMPORTANCE_HIGH).apply {
                    description = "Pantalla de alarma cuando alguien presiona el botón de pánico"
                    setSound(null, null)
                    enableVibration(false)
                    enableLights(true)
                    lightColor = Color.RED
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                    setBypassDnd(true)
                }
            )
        }
        if (nm.getNotificationChannel(QUIET_CHANNEL) == null) {
            nm.createNotificationChannel(
                NotificationChannel(QUIET_CHANNEL, "Pánico con la pantalla roja abierta", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "La sirena está sonando y la pantalla roja ya se ve: este aviso solo queda en la barra"
                    setSound(null, null)
                    enableVibration(false)
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                }
            )
        }
        if (nm.getNotificationChannel(FALLBACK_CHANNEL) == null) {
            nm.createNotificationChannel(
                NotificationChannel(FALLBACK_CHANNEL, "Alarma de pánico (respaldo)", NotificationManager.IMPORTANCE_HIGH).apply {
                    setSound(
                        AlertSound.uri(context, AlertSoundRule.Tone.SIREN),
                        attributes()
                    )
                    enableVibration(true)
                    vibrationPattern = AlertSoundRule.vibration(AlertSoundRule.Tone.SIREN)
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
        if (nm.getNotificationChannel(ANSWER_CHANNEL) == null) {
            nm.createNotificationChannel(
                NotificationChannel(ANSWER_CHANNEL, "Su respuesta a un pánico", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Mientras se registra que usted va, y cuando quedó registrado"
                    setSound(null, null)
                    enableVibration(false)
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                }
            )
        }
    }

    /** ¿La sirena que suena aquí es por ese pánico? */
    fun ringsFor(event: String): Boolean = PanicAlarmService.ringsFor(event)

    /** Por el volumen de alarma: suena con el teléfono en silencio, como un despertador. */
    fun attributes(): AudioAttributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_ALARM)
        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
        .build()

    /**
     * ¿Hay una sirena puesta que pueda sonar? La pregunta quien sube el volumen: si preguntara si se oye, con «Alarma» en
     * cero nunca subiría.
     */
    fun standing(c: Context): Boolean = PanicAlarmService.playing || backupAt(c) != null && AlertSound.canRing(c, FALLBACK_CHANNEL)

    /** ¿La cuida su propio servicio? Él mira cada segundo; sin él, mira AlertSoundService o el reloj de la app. */
    val hasService: Boolean get() = PanicAlarmService.alive

    /**
     * ¿Se oye la sirena en este teléfono? La única respuesta, y mirando: con «Alarma» en cero no se oye nada; el
     * reproductor suena si arrancó y no ha dado error; al aviso de respaldo lo toca Android, y él dice si algo suena como
     * alarma. No dice qué: con el respaldo puesto lo nuestro sale callado, salvo una roja que haya empezado después.
     */
    fun sounding(c: Context): Boolean {
        if (!standing(c) || mute(c)) return false
        if (PanicAlarmService.playing || AlertSound.inCall(c)) return true // en llamada Android no lo toca entero, y vuelve al colgar
        val at = backupAt(c) ?: return false
        return SystemClock.elapsedRealtime() - at < START_MS || heard(c, at)
    }

    private fun mute(c: Context) = c.getSystemService(AudioManager::class.java)?.getStreamVolume(AudioManager.STREAM_ALARM) == 0

    /** Android toca algo como alarma, y no es una roja nuestra. En Android 7 no se puede mirar: se supone. */
    private fun heard(c: Context, since: Long): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true
        val alarm = c.getSystemService(AudioManager::class.java)?.activePlaybackConfigurations.orEmpty()
            .any { it.audioAttributes.usage == AudioAttributes.USAGE_ALARM }
        return alarm && AlertSound.redSince(c).let { it == null || it < since }
    }

    /** Cuándo se puso el último aviso de respaldo que sigue ahí. Recién puesto, Android puede no listarlo todavía. */
    private fun backupAt(c: Context): Long? = synchronized(AlertSound) {
        val put = backup?.at?.takeIf { SystemClock.elapsedRealtime() - it < START_MS }
        put ?: c.getSystemService(NotificationManager::class.java)?.activeNotifications.orEmpty()
            .map { it.notification.extras }.filter { rangByNotice(it) }.maxOfOrNull { it.getLong(EXTRA_SIREN_AT) }
    }

    /**
     * La sirena no puede sonar con su reproductor: suena el aviso de respaldo, que lo toca Android. La única que lo pone,
     * falle lo que falle. Si tampoco puede, o si ya suena el reproductor de otro pánico, el aviso queda a la vista sin sonido.
     */
    fun cannotRing(c: Context, data: Map<String, String>, why: String, cue: PanicNotice.Cue = PanicNotice.Cue.RINGS) = synchronized(AlertSound) {
        ensureChannels(c)
        listen(c)
        val rings = !PanicAlarmService.playing && AlertSound.canRing(c, FALLBACK_CHANNEL)
        Log.w(TAG, "$why: ${if (rings) "suena el aviso de respaldo" else "el aviso queda sin sonido"}")
        if (rings) AlertSound.sirenRings(c)
        val own = PanicAlarmService.byNotice(data["event_id"], rings, cue)
        if (!own) PanicNotice.alone(c, data, if (rings) FALLBACK_CHANNEL else if (PanicAlarmService.playing) QUIET_CHANNEL else CHANNEL)
        if (!rings) return@synchronized
        backup = Backup(data, SystemClock.elapsedRealtime(), mute(c))
        if (!own) AlertSound.keepSiren(c)
    }

    /**
     * Mira la sirena: si lo que falló ya puede, si colgaron, o si al aviso de respaldo lo cortaron. Lo cortan desplegar la
     * barra y el aviso de otra app: vuelve en el acto. Entre intentos que no sonaron pasan [RETRY_MS]. La llama
     * AlertSound.release, cada segundo y cuando Android avisa.
     */
    fun look(c: Context) {
        val call = AlertSound.inCall(c)
        val hungUp = wasInCall && !call
        wasInCall = call
        if (PanicAlarmService.look(hungUp)) return
        val b = backup ?: return
        if (PanicAlarmService.playing) {
            PanicNotice.hushBackups(c)
            if (SystemClock.elapsedRealtime() - b.at >= RETRY_MS) backup = null // Android ya listó todo lo que había
            return
        }
        if (call || !standing(c)) return
        val red = AlertSound.redSince(c) != null
        when {
            mute(c) -> b.mute = true
            hungUp -> cannotRing(c, b.data, "colgaron", PanicNotice.Cue.HUNG_UP)
            b.mute -> cannotRing(c, b.data, "«Alarma» ya no está en cero")
            heard(c, b.at) -> b.heard = true
            red -> Unit // una roja está timbrando: se espera a que termine
            b.heard -> cannotRing(c, b.data, "cortaron el aviso de respaldo")
            SystemClock.elapsedRealtime() - b.at >= RETRY_MS -> cannotRing(c, b.data, "el aviso de respaldo no se oyó")
        }
    }

    /** Desde que hay sirena, Android avisa cuando cambia lo que suena (versión 8) y cuando empieza o termina una llamada (12). */
    fun listen(context: Context) {
        if (ears != null) return
        val c = context.applicationContext
        val am = c.getSystemService(AudioManager::class.java) ?: return
        wasInCall = AlertSound.inCall(c)
        val playing = if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) null else object : AudioManager.AudioPlaybackCallback() {
            override fun onPlaybackConfigChanged(configs: MutableList<AudioPlaybackConfiguration>?) { AlertSound.release(c) }
        }.also { am.registerAudioPlaybackCallback(it, Handler(Looper.getMainLooper())) }
        val mode = if (Build.VERSION.SDK_INT < 31) null else AudioManager.OnModeChangedListener { AlertSound.release(c) }
            .also { am.addOnModeChangedListener(c.mainExecutor, it) }
        ears = Ears(playing, mode)
    }

    /** Ya no hay sirena: lo puesto hasta aquí no cuenta, y nadie se queda escuchando. */
    fun over(c: Context) {
        quietedAt = maxOf(SystemClock.elapsedRealtime(), shownAt)
        backup = null
        val e = ears ?: return
        ears = null
        val am = c.getSystemService(AudioManager::class.java) ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) e.playing?.let { am.unregisterAudioPlaybackCallback(it) }
        if (Build.VERSION.SDK_INT >= 31) e.mode?.let { am.removeOnModeChangedListener(it) }
    }

    /** ¿Es el aviso de respaldo, y nadie lo ha callado? */
    fun rangByNotice(marks: Bundle): Boolean = marks.getString(EXTRA_SIREN) == BY_NOTICE && marks.getLong(EXTRA_SIREN_AT) > quietedAt

    fun isSiren(n: Notification): Boolean = n.extras.containsKey(EXTRA_SIREN)

    /** Con qué se reconoce el aviso de la sirena. Siempre después de lo último que se calló, aunque sea en el mismo milisegundo. */
    fun sirenMarks(byNotice: Boolean) = Bundle().apply {
        putString(EXTRA_SIREN, if (byNotice) BY_NOTICE else BY_SERVICE)
        shownAt = maxOf(SystemClock.elapsedRealtime(), quietedAt + 1)
        putLong(EXTRA_SIREN_AT, shownAt)
    }

    fun idFor(eventId: String?) = (eventId ?: "panic").hashCode()

    /** Texto de la alarma: para un compañero lleva también el puesto del que pidió ayuda. */
    fun bodyFor(data: Map<String, String>): String {
        val post = data["post_name"]?.takeIf { it.isNotBlank() }?.let { "puesto $it" }
        val parts = if (data["peer"] == "1") listOfNotNull(data["sender_name"], post, data["site_name"])
                    else listOfNotNull(data["sender_name"], data["site_name"])
        return parts.joinToString(" · ").ifEmpty { "Emergencia" }
    }

    fun alarmIntent(context: Context, data: Map<String, String>): Intent {
        return Intent(context, PanicAlarmActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            // Todo lo que trae la alarma: quién, dónde, y con qué contesta esta persona sin desbloquear.
            data.forEach { (k, v) -> putExtra(k, v) }
        }
    }

    /** Aviso que no suena: "Avisando que usted va…" y "QUEDÓ REGISTRADO". */
    fun answerNotice(context: Context, text: String, open: PendingIntent): Notification {
        ensureChannels(context)
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, ANSWER_CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context).setPriority(Notification.PRIORITY_LOW)
        }
        return builder.setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(ANSWER_TITLE)
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setAutoCancel(true)
            .setContentIntent(open)
            .build()
    }

    /** Llega un pánico: arranca la sirena (servicio en primer plano) y la pantalla roja. */
    fun show(context: Context, data: Map<String, String>) {
        ensureChannels(context)
        PanicAnswerRun.happened(context, data, PanicAnswer.Fact.RINGS)
        val i = Intent(context, PanicAlarmService::class.java)
        data.forEach { (k, v) -> i.putExtra(k, v) }
        try {
            if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(i) else context.startService(i)
        } catch (e: Exception) {
            Log.w(TAG, "Android no dejó arrancar la sirena", e)
            cannotRing(context, data, "sin servicio")
        }
    }

    /** Otra persona lo atiende, y esta no había contestado: queda dicho por qué se calló. */
    fun attendedNotice(context: Context, name: String): Notification {
        ensureChannels(context)
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, INFO_CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }
        return builder.setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("Pánico atendido")
            .setContentText("${name.ifBlank { "Otra persona" }} lo está atendiendo (desde la web u otro teléfono). Por eso la sirena se calló aquí.")
            .setAutoCancel(true)
            .build()
    }

    /**
     * Apaga la sirena en este teléfono, y nada más: qué queda a la vista lo decide PanicAnswer. Al volver, la sirena ya no
     * suena ni cuenta como que suena. El volumen se devuelve ANTES de apagar el servicio: desde Android 17, sin una pantalla
     * o un servicio a la vista, moverlo no hace nada y no avisa.
     */
    fun stopAll(context: Context) {
        synchronized(AlertSound) {
            val last = backup
            over(context)
            PanicAlarmService.hush()
            val nm = context.getSystemService(NotificationManager::class.java)
            nm?.activeNotifications?.filter { isSiren(it.notification) }?.forEach { nm.cancel(it.id) }
            // Recién puesto, Android puede no listarlo todavía.
            if (last != null) idFor(last.data["event_id"]).let { nm?.cancel(it); nm?.cancel(it + 2) }
            AlertSound.release(context)
        }
        try {
            context.stopService(Intent(context, PanicAlarmService::class.java))
        } catch (e: Exception) {
            Log.w(TAG, "Android no dejó apagar el servicio de la sirena; ya está callada", e)
        }
    }

    private const val TAG = "PanicAlarm"
}
