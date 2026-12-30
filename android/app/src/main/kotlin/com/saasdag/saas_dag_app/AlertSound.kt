package com.saasdag.saas_dag_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.service.notification.StatusBarNotification
import android.util.Log

/**
 * UNA regla para el sonido y la vibración de todo aviso (Isaac, 2026-12-26: un sonido por color). Regla pura, sin
 * Android, para poder probarla: AlertSoundTest. Quien muestra un aviso pregunta aquí; ningún otro archivo elige
 * sonido, vibración ni canal (lo vigila test/un_solo_dueno_del_sonido_test.dart).
 *
 * Fuera de aquí quedan los canales de la sirena (PanicAlarm) y del despertador de la ronda (RoundAlarm): esta regla dice
 * a qué volumen suenan, qué aviso va a la ronda y quién puede cortar a quién.
 */
object AlertSoundRule {
    /**
     * PARA CAMBIAR CUÁNTO DURA UN SONIDO: cambiar el número aquí y correr `herramientas/sonidos_de_alerta.py`, que hace
     * los archivos con esta duración. El canal lleva la duración en el nombre: Android no deja cambiar el sonido de un
     * canal ya creado, así que nace otro y el viejo se borra solo.
     */
    const val RED_SECONDS = 60
    const val ORANGE_SECONDS = 10

    /** [rank]: quién corta a quién. Un aviso suena solo si va igual o más arriba que lo que ya está sonando. */
    enum class Tone(val rank: Int) { SIREN(5), ROUND(4), RED(3), ORANGE(2), SOS(2), SHORT(1) }

    /**
     * SOUND: su sonido. VIBRATE: callado y con vibración directa. WAIT: se muestra ya y suena al callarse lo que manda
     * (la naranja espera a la roja; la ronda, a la sirena).
     * HOLD: se muestra ya, vibra directo y suena al colgar. QUIET: se muestra y nada más.
     */
    enum class Out { SOUND, VIBRATE, WAIT, HOLD, QUIET }

    /** Con qué está ocupado el teléfono. CALL: timbra o está en llamada. MIC: otra app usa el micrófono, sin llamada. */
    enum class Busy { NONE, CALL, MIC }

    /** Por qué espera un aviso: a que se calle la roja, a que cuelgue, a que otra app suelte el micrófono, o a la sirena. */
    enum class Wait { RED, CALL, MIC, SIREN }

    /** Lo más que una naranja espera a que se callen las rojas. */
    const val WAIT_MAX_MS = 170_000L

    /** Lo más que un aviso espera a que cuelguen o suelten el micrófono: para entonces la escalera ya siguió. */
    const val HOLD_MAX_MS = 30 * 60_000L

    /**
     * Android (desde la versión 15) baja al 30 % el aviso que llega antes de 60 s del anterior de la misma app. Lo que
     * suena después de otro espera hasta aquí.
     */
    const val COOLDOWN_MS = 61_000L

    /** Lo menos a lo que timbra una roja, sobre el máximo de «Alarma» del teléfono; con audífonos, menos, por el oído. */
    private const val RED_MIN_PERCENT = 80
    private const val RED_MIN_PERCENT_HEADSET = 50

    const val SHORT_CHANNEL = "avisos_trabajo"
    const val QUIET_CHANNEL = "avisos_sin_sonido"
    const val WAIT_CHANNEL = "avisos_en_espera"
    private const val RED_PREFIX = "alerta_roja"
    private const val ORANGE_PREFIX = "alerta_naranja"
    private const val SOS_PREFIX = "sos_sin_salir"

    /** Qué tono lleva un aviso de trabajo. El color ([sev]) lo manda el servidor; sin color, el aviso corto. */
    fun of(kind: String?, sev: String?): Tone = when {
        kind == "patrol_alarm" -> Tone.ROUND
        sev == "red" -> Tone.RED
        sev == "orange" -> Tone.ORANGE
        else -> Tone.SHORT
    }

    /** Cuánto suena, en milisegundos. El corto es el tono del teléfono (un instante): no cuenta como "está sonando". */
    fun durationMs(tone: Tone): Long = when (tone) {
        Tone.RED -> RED_SECONDS * 1000L
        Tone.ORANGE, Tone.SOS -> ORANGE_SECONDS * 1000L
        else -> 0L
    }

    /** Hasta cuándo se da por sonando. La roja, un segundo más: lo que la esperaba sale después de [COOLDOWN_MS]. */
    fun busyMs(tone: Tone): Long = if (tone == Tone.RED) maxOf(durationMs(tone), COOLDOWN_MS) else durationMs(tone)

    /**
     * Con qué categoría sale. Como alarma, Android no lo baja ni lo calla por venir seguido de otro. La naranja no: se
     * saltaría «No molestar». En Android 7 ([sdk] < 26) ninguno, como hasta ahora.
     */
    fun category(tone: Tone, sdk: Int): String = when {
        sdk >= Build.VERSION_CODES.O && (tone == Tone.RED || tone == Tone.SOS) -> Notification.CATEGORY_ALARM
        tone == Tone.SOS -> Notification.CATEGORY_SERVICE
        else -> Notification.CATEGORY_REMINDER
    }

    /** A cuánto hay que subir «Alarma» para que se oiga. La sirena, siempre al máximo. Nulo: no se toca. */
    fun raiseTo(now: Int, max: Int, headset: Boolean, tone: Tone = Tone.RED): Int? {
        if (tone == Tone.SIREN) return max
        val percent = if (headset) RED_MIN_PERCENT_HEADSET else RED_MIN_PERCENT
        val min = (max * percent + 99) / 100
        return min.takeIf { now < min }
    }

    /**
     * Si, al callarse [after], hay que devolverle su volumen a la persona. Después de la sirena siempre: no se calla con el
     * volumen. Después de una roja, solo si sigue donde lo puso la app: si la persona lo movió, el suyo es ese.
     */
    fun giveBack(now: Int, put: Int, after: Tone): Boolean = after == Tone.SIREN || now == put

    /** Si un aviso que espera ya puede salir. [age]: hace cuánto llegó. A la roja no la baja Android (sale como alarma). */
    fun free(why: Wait, tone: Tone, busy: Busy, age: Long): Boolean = when (why) {
        Wait.RED, Wait.SIREN -> true
        Wait.CALL -> busy != Busy.CALL
        Wait.MIC -> busy == Busy.NONE && (tone == Tone.RED || age >= COOLDOWN_MS)
    }

    fun channel(tone: Tone): String = when (tone) {
        Tone.RED -> "${RED_PREFIX}_${RED_SECONDS}s"
        Tone.ORANGE -> "${ORANGE_PREFIX}_${ORANGE_SECONDS}s"
        Tone.SOS -> "${SOS_PREFIX}_${ORANGE_SECONDS}s"
        Tone.SHORT -> SHORT_CHANNEL
        Tone.SIREN, Tone.ROUND -> error("La sirena y la ronda tienen su propio canal")
    }

    /** De los canales que tiene el teléfono, los que ya no se usan. */
    fun stale(ids: List<String>): List<String> {
        val now = listOf(Tone.RED, Tone.ORANGE, Tone.SOS).map { channel(it) }
        return ids.filter { id -> id !in now && listOf(RED_PREFIX, ORANGE_PREFIX, SOS_PREFIX).any { id.startsWith(it) } }
    }

    /** Archivo de res/raw, por NOMBRE: el número que le pone la compilación cambia entre versiones. */
    fun sound(tone: Tone): String? = when (tone) {
        Tone.RED -> "alerta_roja"
        Tone.ORANGE, Tone.SOS -> "alerta_naranja"
        Tone.SIREN -> "siren"
        else -> null
    }

    /** Espera, vibra, para, vibra… Suma lo mismo que dura el sonido. */
    fun vibration(tone: Tone): LongArray = when (tone) {
        Tone.RED -> beats(tone, 1000, 500)
        Tone.ORANGE, Tone.SOS -> beats(tone, 700, 300)
        Tone.SIREN -> longArrayOf(0, 900, 400) // se repite hasta que la callen
        else -> longArrayOf(0, 400, 200, 400)
    }

    private fun beats(tone: Tone, on: Long, off: Long): LongArray {
        val out = mutableListOf(0L)
        repeat((durationMs(tone) / (on + off)).toInt()) { out += on; out += off }
        return out.toLongArray()
    }

    /**
     * Cómo sale un aviso ahora mismo.
     *  - [playing]: lo más alto que está sonando en este teléfono.
     *  - [sosOpen]: esta persona pidió auxilio y su SOS sigue abierto; puede estar escondida (Isaac, 2026-12-26: que
     *    solo vibre).
     *  - [audible]: un tono de notificación se oiría ahora (timbre normal, volumen y sin «No molestar»).
     *  - [siren]: hay una sirena puesta, se oiga o no en este momento.
     * Con la sirena o la ronda sonando no se pide otra vibración: cortaría la de ellas. La ronda espera a la sirena puesta:
     * las dos suenan sin parar y Android toca una sola, así que le taparía cada intento de volver a sonar.
     * Una naranja que llega mientras suena una roja espera a que termine (Isaac, 2026-12-26).
     *  - [busy]: en una llamada Android cambia el sonido por un pitido y no vibra. La naranja y la roja vibran y suenan al
     *    colgar (Isaac, 2026-12-26); el SOS vibra. Con el micrófono en uso sale como siempre: no siempre lo calla.
     */
    fun out(tone: Tone, playing: Tone?, sosOpen: Boolean, audible: Boolean, busy: Busy = Busy.NONE, siren: Boolean = false): Out {
        val color = tone == Tone.RED || tone == Tone.ORANGE
        val hush = if (color) sosOpen else tone == Tone.SOS && (!audible || busy == Busy.CALL)
        return when {
            tone == Tone.ROUND -> if (siren) Out.WAIT else Out.SOUND
            playing == Tone.SIREN || playing == Tone.ROUND -> Out.QUIET
            hush -> Out.VIBRATE
            color && busy == Busy.CALL -> Out.HOLD
            playing == Tone.RED && tone == Tone.ORANGE -> Out.WAIT
            playing != null && playing.rank > tone.rank -> Out.QUIET
            else -> Out.SOUND
        }
    }

    /** Si, además de lo que haga ahora, queda esperando para sonar después, y a qué espera. */
    fun waitsFor(tone: Tone, out: Out, busy: Busy): Wait? = when {
        out == Out.WAIT -> if (tone == Tone.ROUND) Wait.SIREN else Wait.RED
        out == Out.HOLD -> Wait.CALL
        out == Out.SOUND && busy == Busy.MIC && (tone == Tone.RED || tone == Tone.ORANGE) -> Wait.MIC
        else -> null
    }

    /** Lo que dice el aviso fijo y mudo mientras algo espera o el volumen está subido. [siren]: hay una sirena puesta. */
    fun waitText(why: Set<Wait>, raised: Boolean, siren: Boolean = false): String = when {
        Wait.CALL in why -> "Le llegó una alerta durante la llamada. Sonará al colgar."
        Wait.RED in why -> "Otra alerta sonará al terminar la roja."
        Wait.MIC in why -> "Hay una alerta y otra app usa el micrófono. Volverá a sonar cuando lo suelte."
        siren -> "La sirena de pánico está sonando. Al callarla, el volumen vuelve a como estaba."
        raised -> "Una alerta roja está timbrando. Al terminar, el volumen vuelve a como estaba."
        else -> "Revisando sus alertas."
    }
}

/** Hace en Android lo que decide [AlertSoundRule]: canales, mostrar, callar y quitar. */
object AlertSound {
    /** La alerta del aviso (vacío si no es de una): con ella se quita al abrir esa alerta. Solo la llevan los de aquí. */
    private const val EXTRA_ALERT = "saasdag.alert"
    private const val EXTRA_TONE = "saasdag.tone"
    /** Hasta cuándo suena, en el contador del teléfono (no se mueve si alguien cambia la hora). */
    private const val EXTRA_UNTIL = "saasdag.until"
    /** Este aviso espera para sonar: cuándo llegó, a qué espera, con qué tono y desde cuándo cuenta el tope de la roja. */
    private const val EXTRA_WAIT = "saasdag.wait"
    private const val EXTRA_WAIT_WHY = "saasdag.wait_why"
    private const val EXTRA_WAIT_TONE = "saasdag.wait_tone"
    private const val EXTRA_WAIT_SINCE = "saasdag.wait_since"
    /** Hasta cuándo vale la alarma de ronda, contado desde que llegó: esperar a la sirena no se lo alarga. */
    private const val EXTRA_ENDS = "saasdag.ends"
    /** Número de esta muestra del aviso: con él se sabe si Android ya lista esta o todavía la anterior. */
    private const val EXTRA_SHOWN = "saasdag.shown"
    private val WAIT_MARKS = arrayOf(EXTRA_WAIT, EXTRA_WAIT_WHY, EXTRA_WAIT_TONE, EXTRA_WAIT_SINCE)

    /** Cada cuánto se mira si colgó, si soltaron el micrófono o si la roja se calló antes de tiempo. */
    const val LOOK_MS = 1_000L

    /** Al terminar la roja: por si el servicio no arranca o nunca llega. */
    val RED_LOOK_MS = AlertSoundRule.busyMs(AlertSoundRule.Tone.RED) + 500L

    /** El aviso por el que este teléfono vibra directo, y hasta cuándo. */
    private var buzzId = 0
    private var buzzUntil = 0L

    /** Cuántas veces ha vibrado el teléfono por un aviso de aquí: así sabe la sirena que le quitaron su vibración. */
    var shook = 0
        private set

    /** El reloj de la app: lo que mira cuando ningún servicio lo hace. Con la pantalla apagada Android puede congelarlo. */
    private val clock = Handler(Looper.getMainLooper())
    private var pending: Runnable? = null

    /** Hasta cuándo se cree lo que la app acaba de hacer aunque Android no lo liste. Después manda la lista. */
    private const val LIST_MS = 5_000L

    /** Lo último que la app hizo con un aviso: mostrarlo, o quitarlo ([notification] nulo). */
    private class Recent(val notification: Notification?, val shown: Long, val at: Long)

    private val recent = mutableMapOf<Int, Recent>()
    private var lastShown = 0L

    /** Un aviso como está ahora. [sbn]: el de Android; nulo si todavía no lista esta muestra. [listed]: lista alguna. */
    private class InBar(val id: Int, val notification: Notification, val sbn: StatusBarNotification?, val listed: Boolean)

    private fun manager(c: Context) = c.getSystemService(NotificationManager::class.java)

    /** Lo que Android lista en la mirada que está corriendo ([release]): se le pide una sola vez. */
    private var look: List<StatusBarNotification>? = null

    /** Los avisos de la app que lista Android. */
    @Synchronized
    fun listed(c: Context): List<StatusBarNotification> = look ?: manager(c)?.activeNotifications.orEmpty().toList()

    /**
     * La única que dice qué avisos hay. Android lista un aviso un instante después de mostrarlo, y lo quita un instante
     * después de quitarlo: hasta que se ponga al día vale lo que la app acaba de hacer.
     */
    @Synchronized
    private fun bar(c: Context): List<InBar> {
        val now = SystemClock.elapsedRealtime()
        val listed = listed(c)
        recent.entries.removeAll { (id, r) ->
            now - r.at !in 0L until LIST_MS || r.notification != null &&
                listed.any { it.id == id && it.notification.extras.getLong(EXTRA_SHOWN) == r.shown }
        }
        val ids = listed.map { it.id }.toSet()
        return listed.filter { it.id !in recent }.map { InBar(it.id, it.notification, it, true) } +
            recent.mapNotNull { (id, r) -> r.notification?.let { InBar(id, it, null, id in ids) } }
    }

    fun ensureChannels(c: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = manager(c) ?: return
        AlertSoundRule.stale(nm.notificationChannels.map { it.id }).forEach { nm.deleteNotificationChannel(it) }
        channel(c, AlertSoundRule.Tone.RED, "Alerta roja", "Timbra como una llamada, también con el teléfono en silencio")
        channel(c, AlertSoundRule.Tone.ORANGE, "Alerta naranja", "Tono fuerte y largo, con vibración")
        channel(c, AlertSoundRule.Tone.SOS, "SOS sin salir", "Avisa si su SOS no ha salido o no se pudo confirmar")
        channel(c, AlertSoundRule.Tone.SHORT, "Avisos de trabajo", "Fotos de punto, solicitudes del cliente y relevo")
        // Sin preguntar si existe: a un canal ya creado, Android solo le cambia el nombre y la descripción.
        nm.createNotificationChannel(
            NotificationChannel(AlertSoundRule.WAIT_CHANNEL, "Alerta en espera", NotificationManager.IMPORTANCE_LOW).apply {
                description = "Mientras una alerta espera para sonar, o una roja timbra con el volumen subido"
                setSound(null, null)
                enableVibration(false)
            }
        )
        if (nm.getNotificationChannel(AlertSoundRule.QUIET_CHANNEL) != null) return
        // Importancia alta aunque no suene: con una baja no asoma en pantalla y puede no verse en la bloqueada.
        nm.createNotificationChannel(
            NotificationChannel(AlertSoundRule.QUIET_CHANNEL, "Avisos sin sonido", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "Avisos que llegan mientras suena otro más importante, o con su SOS abierto"
                setSound(null, null)
                enableVibration(false)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
        )
    }

    private fun channel(c: Context, tone: AlertSoundRule.Tone, name: String, about: String) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = manager(c) ?: return
        val id = AlertSoundRule.channel(tone)
        if (nm.getNotificationChannel(id) != null) return
        nm.createNotificationChannel(
            NotificationChannel(id, name, NotificationManager.IMPORTANCE_HIGH).apply {
                description = about
                enableVibration(true)
                vibrationPattern = AlertSoundRule.vibration(tone)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                setSound(uri(c, tone), attributes(tone))
            }
        )
    }

    /** La dirección de un sonido nuestro para un canal. Se arma solo aquí; la sirena de respaldo (PanicAlarm) también la pide. */
    fun uri(c: Context, tone: AlertSoundRule.Tone): Uri =
        AlertSoundRule.sound(tone)?.let { Uri.parse("android.resource://${c.packageName}/raw/$it") }
            ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)

    /** La roja va por el volumen de ALARMA: por eso suena con el teléfono en silencio, como un despertador. */
    private fun attributes(tone: AlertSoundRule.Tone): AudioAttributes = AudioAttributes.Builder()
        .setUsage(if (tone == AlertSoundRule.Tone.RED) AudioAttributes.USAGE_ALARM else AudioAttributes.USAGE_NOTIFICATION)
        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
        .build()

    /** Muestra un aviso con el sonido que le toca ahora. [fill] pone el texto y a dónde lleva. */
    @Synchronized
    fun post(c: Context, id: Int, tone: AlertSoundRule.Tone, alertId: String?, fill: (Notification.Builder) -> Unit) {
        ensureChannels(c)
        val now = SystemClock.elapsedRealtime()
        val busy = busy(c)
        // Lo que se reemplaza (el mismo aviso) no cuenta como "está sonando": al cambiarlo deja de sonar.
        val out = out(c, tone, setOf(id), busy)
        val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(c, AlertSoundRule.QUIET_CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(c).setPriority(Notification.PRIORITY_HIGH)
        }
        fill(b)
        b.setCategory(AlertSoundRule.category(tone, Build.VERSION.SDK_INT))
        if (tone == AlertSoundRule.Tone.ROUND) b.extras.putLong(EXTRA_ENDS, RoundAlarm.endsAt(now))
        else b.extras.putString(EXTRA_ALERT, alertId ?: "")
        val since = waiting(c).filter { it.id != id && why(it) == AlertSoundRule.Wait.RED }
            .minOfOrNull { it.notification.extras.getLong(EXTRA_WAIT_SINCE) } ?: now
        if (!show(c, id, tone, out, b, now, busy, since)) {
            release(c)
            return
        }
        // A la ronda que espera a la sirena la suelta quien cuida a la sirena: no hace falta otro servicio.
        val waits = AlertSoundRule.waitsFor(tone, out, busy).let { it != null && it != AlertSoundRule.Wait.SIREN }
        if (!waits && !AlertVolume.held(c)) return
        // Nada espera ni timbra: es un volumen que quedó subido porque la app se cerró a la mitad.
        if (!waits && ringing(c).isEmpty()) release(c)
        else if (!AlertSoundService.start(c)) cannotWait(c)
    }

    /** Le pregunta a la dueña cómo sale un aviso ahora. [gone]: los que se van a reemplazar. */
    private fun out(c: Context, tone: AlertSoundRule.Tone, gone: Set<Int>, busy: AlertSoundRule.Busy) =
        AlertSoundRule.out(tone, playing(c, gone), PanicTrackStore.id(c) != null, audible(c), busy, PanicAlarm.standing(c))

    /**
     * Pone el aviso en la barra como diga [out] y, si queda esperando, lo anota en él. Una roja que va a sonar sube antes
     * el volumen. false: sin permiso de notificaciones (la tarjeta sigue en la app).
     */
    private fun show(
        c: Context, id: Int, tone: AlertSoundRule.Tone, out: AlertSoundRule.Out, b: Notification.Builder, now: Long,
        busy: AlertSoundRule.Busy, since: Long = now, came: Long = now
    ): Boolean {
        AlertSoundRule.waitsFor(tone, out, busy)?.let {
            b.extras.putLong(EXTRA_WAIT, came)
            b.extras.putString(EXTRA_WAIT_WHY, it.name)
            b.extras.putString(EXTRA_WAIT_TONE, tone.name)
            b.extras.putLong(EXTRA_WAIT_SINCE, since)
        }
        val loud = out == AlertSoundRule.Out.SOUND
        val round = tone == AlertSoundRule.Tone.ROUND
        val channel = if (!loud) AlertSoundRule.QUIET_CHANNEL else if (round) RoundAlarm.CHANNEL else AlertSoundRule.channel(tone)
        val made = if (round) b.build() else null // al rehacerlo, los datos del original solo se ven en el aviso ya armado
        val ends = made?.extras?.getLong(EXTRA_ENDS) ?: 0L
        if (made != null) RoundAlarm.dress(b, made.contentIntent, loud, ends - now)
        else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            b.setChannelId(channel)
        } else {
            // Android 7 no tiene canales: el sonido, su volumen y la vibración van en el aviso.
            @Suppress("DEPRECATION")
            if (loud) b.setSound(uri(c, tone), attributes(tone)).setVibrate(AlertSoundRule.vibration(tone)) else b.setSound(null).setVibrate(null)
        }
        if (loud && (round || AlertSoundRule.durationMs(tone) > 0L)) {
            b.extras.putString(EXTRA_TONE, tone.name)
            b.extras.putLong(EXTRA_UNTIL, if (round) ends else now + AlertSoundRule.busyMs(tone))
        }
        // En una llamada Android no la toca: no se sube nada.
        if (loud && tone == AlertSoundRule.Tone.RED && !inCall(c) && canRing(c, channel)) AlertVolume.raise(c)
        lastShown = maxOf(lastShown + 1, SystemClock.elapsedRealtimeNanos())
        b.extras.putLong(EXTRA_SHOWN, lastShown)
        val n = b.build()
        if (round) n.flags = if (loud) n.flags or Notification.FLAG_INSISTENT else n.flags and Notification.FLAG_INSISTENT.inv()
        try {
            manager(c)?.notify(id, n)
        } catch (_: SecurityException) {
            return false
        }
        // Sin permiso o con su canal apagado Android no lo va a mostrar nunca.
        if (shows(c, channel)) recent[id] = Recent(n, lastShown, now)
        else recent.remove(id)
        if (loud) shook++
        if (out == AlertSoundRule.Out.VIBRATE || out == AlertSoundRule.Out.HOLD) buzz(c, id, now)
        return true
    }

    /** Android mostraría un aviso de este canal: hay permiso y la persona no lo apagó. */
    private fun shows(c: Context, channel: String): Boolean {
        val nm = manager(c) ?: return false
        return nm.areNotificationsEnabled() && (Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            nm.getNotificationChannel(channel)?.importance != NotificationManager.IMPORTANCE_NONE)
    }

    /**
     * ¿Android tocaría un aviso de este canal? La única que lo contesta, para la roja y para la sirena de respaldo: hay
     * permiso, el canal está encendido y con sonido, y «No molestar» no lo calla todo.
     */
    fun canRing(c: Context, channel: String): Boolean {
        val nm = manager(c) ?: return false
        if (silenced(c) || !nm.areNotificationsEnabled()) return false
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true
        val ch = nm.getNotificationChannel(channel) ?: return false
        return ch.importance >= NotificationManager.IMPORTANCE_DEFAULT && ch.sound != null
    }

    /** «No molestar» en silencio total: no suena nada, ni la sirena. */
    private fun silenced(c: Context) = manager(c)?.currentInterruptionFilter == NotificationManager.INTERRUPTION_FILTER_NONE

    /** Timbra o hay una llamada. Android 12 además lo avisa: ver PanicAlarm. */
    fun inCall(c: Context): Boolean = c.getSystemService(AudioManager::class.java)?.let { it.mode != AudioManager.MODE_NORMAL } ?: false

    /** Con qué está ocupado el teléfono, sin pedir permisos. Una grabación que Android ya calló no cuenta. */
    private fun busy(c: Context): AlertSoundRule.Busy {
        val am = c.getSystemService(AudioManager::class.java) ?: return AlertSoundRule.Busy.NONE
        return when {
            inCall(c) -> AlertSoundRule.Busy.CALL
            am.activeRecordingConfigurations.any { Build.VERSION.SDK_INT < 29 || !it.isClientSilenced } -> AlertSoundRule.Busy.MIC
            else -> AlertSoundRule.Busy.NONE
        }
    }

    private fun waiting(c: Context) = bar(c).filter { it.notification.extras.containsKey(EXTRA_WAIT) }

    private fun why(sbn: InBar) = AlertSoundRule.Wait.valueOf(sbn.notification.extras.getString(EXTRA_WAIT_WHY)!!)
    private fun waitTone(sbn: InBar) = AlertSoundRule.Tone.valueOf(sbn.notification.extras.getString(EXTRA_WAIT_TONE)!!)

    /** Las rojas que están timbrando (su aviso). */
    private fun ringing(c: Context): Set<Int> = loud(c).filter { tone(it) == AlertSoundRule.Tone.RED }.map { it.id }.toSet()

    /** Los avisos de aquí que están sonando. */
    private fun loud(c: Context) = SystemClock.elapsedRealtime().let { now ->
        bar(c).filter { it.notification.extras.getLong(EXTRA_UNTIL, 0L) > now }
    }

    private fun tone(sbn: InBar) = sbn.notification.extras.getString(EXTRA_TONE)?.let { AlertSoundRule.Tone.valueOf(it) }

    /** Cuándo empezó la última roja que timbra. Nulo: ninguna. */
    @Synchronized
    fun redSince(c: Context): Long? = loud(c).filter { tone(it) == AlertSoundRule.Tone.RED }
        .maxOfOrNull { it.notification.extras.getLong(EXTRA_UNTIL) - AlertSoundRule.busyMs(AlertSoundRule.Tone.RED) }

    /** ¿El teléfono vibra ahora por un aviso de aquí? */
    @Synchronized
    fun shaking(c: Context): Boolean = buzzUntil > SystemClock.elapsedRealtime() || loud(c).isNotEmpty()

    /**
     * La única que suelta a los que esperan y la única que devuelve el volumen. Contesta en cuánto volver a mirar; nulo:
     * ya nadie espera y el volumen está como lo tenía la persona, o lo cuida el servicio de la sirena.
     */
    @Synchronized
    fun release(c: Context): Long? {
        if (look != null) return releaseNow(c)
        look = listed(c)
        return try { releaseNow(c) } finally { look = null }
    }

    private fun releaseNow(c: Context): Long? {
        if (PanicAlarm.standing(c)) tune(c) // primero el volumen: la de respaldo se vuelve a poner cuando ya se puede oír
        PanicAlarm.look(c)
        val waits = releaseWaiting(c)
        val volume = tune(c)
        val siren = PanicAlarm.standing(c)
        val look = if (siren) !PanicAlarm.hasService || ringing(c).isNotEmpty() else volume
        val next = listOfNotNull(waits, if (look) LOOK_MS else null).minOrNull()
        if (next == null) AlertSoundService.finish()
        else if (!AlertSoundService.alive && !PanicAlarm.hasService) {
            if (siren) lookLater(c, LOOK_MS) else redSince(c)?.let { lookLater(c, it + RED_LOOK_MS - SystemClock.elapsedRealtime()) }
        }
        return next
    }

    /** Pone «Alarma» donde diga la regla para lo más alto que haya. Contesta si hay que seguir mirando. */
    private fun tune(c: Context): Boolean {
        val red = ringing(c)
        val tone = when {
            PanicAlarm.standing(c) && !silenced(c) -> AlertSoundRule.Tone.SIREN
            red.isNotEmpty() -> AlertSoundRule.Tone.RED
            else -> null
        }
        return AlertVolume.look(c, tone) {
            // Con «Alarma» en cero Android no la tocó. Ya hay volumen: que suene.
            bar(c).filter { it.id in red }.maxByOrNull { it.notification.extras.getLong(EXTRA_UNTIL) }?.let { again(c, it) }
        }
    }

    /** Va a sonar la sirena: antes de que empiece, la ronda se calla y espera, y «Alarma» sube. */
    @Synchronized
    fun sirenRings(c: Context) {
        val now = SystemClock.elapsedRealtime()
        for (sbn in loud(c).filter { tone(it) == AlertSoundRule.Tone.ROUND }) {
            val b = rebuild(c, sbn, EXTRA_TONE, EXTRA_UNTIL).setOnlyAlertOnce(true)
            show(c, sbn.id, AlertSoundRule.Tone.ROUND, AlertSoundRule.Out.WAIT, b, now, AlertSoundRule.Busy.NONE)
        }
        if (!silenced(c)) AlertVolume.look(c, AlertSoundRule.Tone.SIREN) {}
    }

    /** La sirena de respaldo suena sin su servicio: la cuida el de las alertas y, si Android tampoco lo deja, el reloj de la app. */
    fun keepSiren(c: Context) {
        if (!AlertSoundService.alive) AlertSoundService.start(c)
        lookLater(c, LOOK_MS)
    }

    /** Vuelve a mirar en [ms] con el reloj de la app. Uno solo a la vez. */
    @Synchronized
    fun lookLater(c: Context, ms: Long) {
        val app = c.applicationContext
        pending?.let { clock.removeCallbacks(it) }
        pending = Runnable { release(app) }.also { clock.postDelayed(it, ms) }
    }

    private fun again(c: Context, sbn: InBar) {
        val b = rebuild(c, sbn, EXTRA_TONE, EXTRA_UNTIL).setOnlyAlertOnce(false)
        show(c, sbn.id, AlertSoundRule.Tone.RED, AlertSoundRule.Out.SOUND, b, SystemClock.elapsedRealtime(), AlertSoundRule.Busy.NONE)
    }

    /**
     * De los que ya pueden salir suena la última roja y después la última naranja; los demás quedan a la vista. Cada uno se
     * vuelve a preguntar como si llegara ahora.
     */
    private fun releaseWaiting(c: Context): Long? {
        val now = SystemClock.elapsedRealtime()
        val busy = busy(c)
        fun came(sbn: InBar) = sbn.notification.extras.getLong(EXTRA_WAIT)
        var next: Long? = null
        fun place(sbn: InBar, tone: AlertSoundRule.Tone, out: AlertSoundRule.Out) {
            val b = rebuild(c, sbn, EXTRA_TONE, EXTRA_UNTIL, *WAIT_MARKS).setOnlyAlertOnce(out != AlertSoundRule.Out.SOUND)
            show(c, sbn.id, tone, out, b, now, busy)
            if (AlertSoundRule.waitsFor(tone, out, busy) != null) next = LOOK_MS
        }
        val (old, all) = waiting(c).sortedBy { came(it) }
            .partition { why(it) in listOf(AlertSoundRule.Wait.CALL, AlertSoundRule.Wait.MIC) && now - came(it) >= AlertSoundRule.HOLD_MAX_MS }
        old.forEach { place(it, waitTone(it), AlertSoundRule.Out.QUIET) }
        val (free, held) = all.partition { AlertSoundRule.free(why(it), waitTone(it), busy, now - came(it)) }
        if (held.isNotEmpty()) next = LOOK_MS

        // La ronda va primero: las alertas que esperaban una llamada se contestan con ella ya sonando.
        val (rounds, alerts) = free.partition { waitTone(it) == AlertSoundRule.Tone.ROUND }
        for (sbn in rounds) {
            val out = out(c, AlertSoundRule.Tone.ROUND, setOf(sbn.id), busy)
            if (out != AlertSoundRule.Out.WAIT) place(sbn, AlertSoundRule.Tone.ROUND, out)
        }

        val reds = alerts.filter { waitTone(it) == AlertSoundRule.Tone.RED }
        for (sbn in reds) {
            val out = if (sbn === reds.last()) out(c, AlertSoundRule.Tone.RED, setOf(sbn.id), busy) else AlertSoundRule.Out.QUIET
            place(sbn, AlertSoundRule.Tone.RED, out)
        }

        val oranges = alerts - reds.toSet()
        if (oranges.isEmpty()) return next
        val since = oranges.filter { why(it) == AlertSoundRule.Wait.RED }
            .minOfOrNull { it.notification.extras.getLong(EXTRA_WAIT_SINCE) } ?: now
        val late = now - since >= AlertSoundRule.WAIT_MAX_MS
        val out = out(c, AlertSoundRule.Tone.ORANGE, oranges.map { it.id }.toSet(), busy)
        if (out == AlertSoundRule.Out.WAIT && !late) {
            for (sbn in oranges) {
                if (why(sbn) == AlertSoundRule.Wait.RED) continue
                val came = came(sbn)
                val b = rebuild(c, sbn, EXTRA_TONE, EXTRA_UNTIL, *WAIT_MARKS).setOnlyAlertOnce(true)
                show(c, sbn.id, AlertSoundRule.Tone.ORANGE, out, b, now, busy, since, came)
            }
            val end = bar(c).maxOfOrNull { it.notification.extras.getLong(EXTRA_UNTIL, 0L) } ?: now
            val look = (minOf(end, since + AlertSoundRule.WAIT_MAX_MS) - now).coerceAtLeast(1L)
            return if (held.isEmpty()) look else minOf(look, LOOK_MS)
        }
        for (sbn in oranges) {
            val mine = if (late || sbn !== oranges.last()) AlertSoundRule.Out.QUIET else out
            place(sbn, AlertSoundRule.Tone.ORANGE, mine)
        }
        return next
    }

    /**
     * Android no dejó arrancar el servicio que espera: lo que aguardaba a que colgaran sale ahora como siempre, con el
     * pitido que Android deja en una llamada. La naranja que aguarda a la roja queda a la vista, y lo que salió con el
     * micrófono en uso ya salió. El volumen que se subió lo devuelve el reloj de la app (AlertVolume).
     */
    @Synchronized
    fun cannotWait(c: Context) {
        val now = SystemClock.elapsedRealtime()
        for (sbn in waiting(c).filter { why(it) == AlertSoundRule.Wait.CALL }) {
            val tone = waitTone(sbn)
            val b = rebuild(c, sbn, *WAIT_MARKS).setOnlyAlertOnce(false)
            show(c, sbn.id, tone, AlertSoundRule.Out.SOUND, b, now, AlertSoundRule.Busy.NONE)
        }
    }

    /**
     * El mismo aviso, sin esas marcas. Se quitan antes: al rehacerlo, Android vuelve a poner los datos del original. Sobre
     * una copia: el original sigue siendo lo que Android lista en esta mirada.
     */
    private fun rebuild(c: Context, sbn: InBar, vararg marks: String): Notification.Builder {
        val n = sbn.notification.clone()
        (marks.toList() + EXTRA_SHOWN).forEach { n.extras.remove(it) }
        return Notification.Builder.recoverBuilder(c, n)
    }

    /** Lo que se ve mientras algo espera o el volumen está subido: Android obliga a mostrar el servicio que lo cuida. */
    fun waitNotice(c: Context): Notification {
        ensureChannels(c)
        val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) Notification.Builder(c, AlertSoundRule.WAIT_CHANNEL)
        else {
            @Suppress("DEPRECATION")
            Notification.Builder(c).setPriority(Notification.PRIORITY_LOW)
        }
        return b.setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(AlertSoundRule.waitText(waiting(c).map { why(it) }.toSet(), AlertVolume.held(c), PanicAlarm.standing(c)))
            .setOnlyAlertOnce(true)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setContentIntent(PendingIntent.getActivity(c, 0, Intent(c, MainActivity::class.java), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
            .build()
    }

    /** Lo más alto que suena ahora en este teléfono. */
    fun playing(c: Context, except: Set<Int> = emptySet()): AlertSoundRule.Tone? {
        if (PanicAlarm.sounding(c)) return AlertSoundRule.Tone.SIREN // la que más manda: nada se le compara
        return loud(c).filter { it.id !in except }.mapNotNull { tone(it) }.maxByOrNull { it.rank }
    }

    private fun audible(c: Context): Boolean {
        val am = c.getSystemService(AudioManager::class.java) ?: return true
        val dnd = manager(c)?.currentInterruptionFilter ?: NotificationManager.INTERRUPTION_FILTER_UNKNOWN
        return am.ringerMode == AudioManager.RINGER_MODE_NORMAL && am.getStreamVolume(AudioManager.STREAM_NOTIFICATION) > 0 &&
            (dnd == NotificationManager.INTERRUPTION_FILTER_ALL || dnd == NotificationManager.INTERRUPTION_FILTER_UNKNOWN)
    }

    /**
     * La persona ya está en la app, o acaba de pedir auxilio: lo que suena se calla y el aviso se queda en la barra.
     * La naranja que esperaba a la roja sale ahora: nadie la ha oído. La que salió con el micrófono en uso ya no se repite.
     * Android deja de sonar cuando el mismo aviso pasa a un canal sin sonido. El que Android no lista no se rehace: pudo
     * quitarse solo, porque la persona lo tocó para abrir la app.
     */
    @Synchronized
    fun silence(c: Context) {
        stopBuzz(c)
        val now = SystemClock.elapsedRealtime()
        val sounding = bar(c).filter {
            // La ronda no: se calla al abrirla o cuando la app ya la enseña (RoundAlarm.stop).
            it.listed && tone(it) != AlertSoundRule.Tone.ROUND && (it.notification.extras.getLong(EXTRA_UNTIL, 0L) > now ||
                it.notification.extras.getString(EXTRA_WAIT_WHY) == AlertSoundRule.Wait.MIC.name)
        }
        for (sbn in sounding) {
            val b = rebuild(c, sbn, EXTRA_TONE, EXTRA_UNTIL, *WAIT_MARKS).setOnlyAlertOnce(true)
            show(c, sbn.id, AlertSoundRule.Tone.SHORT, AlertSoundRule.Out.QUIET, b, now, AlertSoundRule.Busy.NONE)
        }
        release(c)
    }

    /** Se abrió esa alerta: su aviso ya no hace falta. Los de otras alertas siguen, y la que esperaba a esa suena. */
    @Synchronized
    fun seen(c: Context, alertId: String) {
        if (alertId.isEmpty()) return
        bar(c).filter { it.notification.extras.getString(EXTRA_ALERT) == alertId }.forEach { cancel(c, it.id) }
        release(c)
    }

    /** Quita un aviso, su sonido y, si vibraba directo por él, la vibración. */
    @Synchronized
    fun cancel(c: Context, id: Int) {
        manager(c)?.cancel(id)
        recent[id] = Recent(null, 0L, SystemClock.elapsedRealtime())
        if (buzzId == id) stopBuzz(c)
    }

    /** Los avisos de trabajo que están en la barra (los de esta versión y los que dejó una anterior). */
    fun clearWork(c: Context) = bar(c).filter {
        it.notification.extras.containsKey(EXTRA_ALERT) ||
            (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && it.notification.channelId == AlertSoundRule.SHORT_CHANNEL)
    }.forEach { cancel(c, it.id) }

    /** Vibración que no depende de la notificación (en silencio Android no la dejaría): se pide como alarma. */
    private fun buzz(c: Context, id: Int, now: Long) {
        vibrate(c, AlertSoundRule.Tone.SOS, forever = false)
        shook++
        buzzId = id
        buzzUntil = now + AlertSoundRule.durationMs(AlertSoundRule.Tone.SOS)
    }

    /** El único lugar que pide vibrar. Como alarma: así Android la deja con la app cerrada, en «No molestar» y en llamada. */
    fun vibrate(c: Context, tone: AlertSoundRule.Tone, forever: Boolean) {
        val v = vibrator(c) ?: return
        val pattern = AlertSoundRule.vibration(tone)
        val repeat = if (forever) 0 else -1
        val alarm = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build()
        if (Build.VERSION.SDK_INT >= 33) {
            v.vibrate(VibrationEffect.createWaveform(pattern, repeat), VibrationAttributes.createForUsage(VibrationAttributes.USAGE_ALARM))
        } else if (Build.VERSION.SDK_INT >= 26) {
            @Suppress("DEPRECATION")
            v.vibrate(VibrationEffect.createWaveform(pattern, repeat), alarm)
        } else {
            @Suppress("DEPRECATION")
            v.vibrate(pattern, repeat, alarm)
        }
    }

    fun stopVibrating(c: Context) { vibrator(c)?.cancel() }

    private fun vibrator(c: Context): Vibrator? =
        if (Build.VERSION.SDK_INT >= 31) c.getSystemService(VibratorManager::class.java)?.defaultVibrator
        else c.getSystemService(Vibrator::class.java)

    private fun stopBuzz(c: Context) {
        val on = buzzUntil > SystemClock.elapsedRealtime()
        buzzId = 0
        buzzUntil = 0L
        // Si entretanto empezó la sirena o la ronda, la vibración de ahora es de ellas.
        val p = if (on) playing(c) else return
        if (p != AlertSoundRule.Tone.SIREN && p != AlertSoundRule.Tone.ROUND) stopVibrating(c)
    }
}

/**
 * El volumen de «Alarma» mientras suena una roja o la sirena: lo sube hasta donde diga [AlertSoundRule] y después lo deja
 * como lo tenía la persona. Lo guardado vive en el teléfono: si Android cierra la app a la mitad, se devuelve al abrirla o
 * con el siguiente aviso. Unos teléfonos llevan un volumen por salida (altavoz, audífonos) y otros uno solo para las dos: lo
 * guardado va por salida, y pasa a la otra si el volumen es el mismo ([current]).
 */
object AlertVolume {
    /**
     * [mine]: el de la persona. [put]: el que puso la app. [took]: Android hizo caso. [moved]: la persona lo cambió durante
     * la roja, y [mine] es ese. [apart]: el teléfono lleva un volumen por salida, y este no vale para la otra.
     */
    private data class Saved(val mine: Int, val put: Int, val took: Boolean, val moved: Boolean = false, val apart: Boolean = false)

    private const val STREAM = AudioManager.STREAM_ALARM
    private const val SPEAKER = "altavoz"
    private const val HEADSET = "audifonos"
    private val headsets = setOf(
        AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
        AudioDeviceInfo.TYPE_BLUETOOTH_SCO, AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_BLE_HEADSET,
        AudioDeviceInfo.TYPE_HEARING_AID
    )

    /** La salida que estaba en uso la última vez que se miró: solo al cambiar se vuelve a preguntar si hay que subir. */
    private var lastOutput: String? = null
    /** Manda la sirena: lo que la persona mueva mientras tanto no cuenta como suyo. Si la app muere, muere con ella. */
    private var insisting = false
    /** Ya se miró una vez más después de que Android no dejara devolverlo. */
    private var retried = false

    private fun audio(c: Context) = c.getSystemService(AudioManager::class.java)
    private fun prefs(c: Context) = c.getSharedPreferences("alert_volume", Context.MODE_PRIVATE)
    private fun other(output: String) = if (output == HEADSET) SPEAKER else HEADSET

    private fun output(am: AudioManager) =
        if (am.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any { it.type in headsets }) HEADSET else SPEAKER

    /** Lo guardado por una versión anterior no trae [Saved.apart]. */
    private fun saved(c: Context, output: String): Saved? = prefs(c).getString(output, null)?.split(",")?.let {
        Saved(it[0].toInt(), it[1].toInt(), it[2].toBoolean(), it[3].toBoolean(), it.getOrNull(4).toBoolean())
    }

    /** Se escribe en el momento (commit): si Android cierra la app justo después de subir, no puede faltar. */
    private fun save(c: Context, output: String, s: Saved?) {
        val e = prefs(c).edit()
        fun put(output: String, s: Saved) = e.putString(output, "${s.mine},${s.put},${s.took},${s.moved},${s.apart}")
        if (s == null) {
            e.remove(output)
        } else {
            // Las dos salidas tienen el suyo a la vez: son dos volúmenes, aunque después queden en el mismo número.
            val that = saved(c, other(output))
            put(output, if (that == null) s else s.copy(apart = true))
            if (that != null && !that.apart) put(other(output), that.copy(apart = true))
        }
        e.commit()
    }

    /** Hay un volumen por devolver, en cualquier salida. */
    fun held(c: Context): Boolean = prefs(c).all.isNotEmpty()

    /** Pone el volumen y contesta el que quedó: Android puede no hacer caso sin decir nada. */
    private fun set(am: AudioManager, level: Int): Int {
        try {
            if (am.getStreamVolume(STREAM) != level) am.setStreamVolume(STREAM, level, 0)
        } catch (e: SecurityException) {
            Log.w("AlertVolume", "Android no dejó mover el volumen de «Alarma»", e)
        }
        return am.getStreamVolume(STREAM)
    }

    /**
     * Lo guardado que vale para esta salida, y si viene de la otra. Si al cambiar de salida el volumen sigue donde se dejó,
     * el teléfono lleva uno solo para las dos: lo que tenía la persona sigue valiendo.
     */
    private fun current(c: Context, output: String, now: Int): Pair<Saved?, Boolean> {
        val own = saved(c, output)
        val that = saved(c, other(output))
        if (that == null || that.apart || that.put != now || own != null && (own.put == now || !own.took && own.mine == now)) return own to false
        save(c, other(output), null)
        save(c, output, that)
        return that to true
    }

    /** Pone el volumen de [tone] en esta salida, partiendo del de la persona. Si no hace falta subir, deja el de ella. */
    private fun level(c: Context, am: AudioManager, output: String, tone: AlertSoundRule.Tone, mine: Int, moved: Boolean = false) {
        retried = false
        val to = AlertSoundRule.raiseTo(mine, am.getStreamMaxVolume(STREAM), output == HEADSET, tone)
        if (to == null) {
            val got = set(am, mine)
            save(c, output, if (got == mine) null else Saved(mine, got, took = true))
            return
        }
        save(c, output, Saved(mine, to, took = false, moved))
        val got = set(am, to)
        // Ni donde se pidió ni donde lo tenía la persona: ahí lo había dejado la app, y de ahí se devuelve.
        if (got == to || got != mine) save(c, output, Saved(mine, got, took = true, moved))
    }

    /** Una roja va a sonar: la deja al menos en el mínimo. Si ya estaba subido por otra, sigue valiendo el de la persona. */
    fun raise(c: Context) {
        if (insisting) return // hay una sirena puesta, y manda
        val am = audio(c) ?: return
        val output = output(am)
        lastOutput = output
        val now = am.getStreamVolume(STREAM)
        val (s, carried) = current(c, output, now)
        val ours = s != null && !s.moved && s.put == now // también si Android hizo caso tarde
        if (!ours || !s!!.took || carried) level(c, am, output, AlertSoundRule.Tone.RED, if (ours) s!!.mine else now)
        if (held(c)) AlertSound.lookLater(c, AlertSound.RED_LOOK_MS)
    }

    /**
     * Cómo va el volumen con lo más alto que haya: [tone] SIREN, RED o nada. Contesta si hay que volver a mirar. [again]:
     * Android no tocó la roja por estar en cero y ahora sí puede.
     */
    fun look(c: Context, tone: AlertSoundRule.Tone?, again: () -> Unit): Boolean {
        val before = lastOutput
        if (tone != AlertSoundRule.Tone.SIREN && !held(c)) {
            insisting = false
            return false
        }
        val am = audio(c) ?: return false
        val output = output(am)
        lastOutput = output
        val now = am.getStreamVolume(STREAM)
        val (s, carried) = current(c, output, now)
        if (tone == AlertSoundRule.Tone.SIREN) {
            siren(c, am, output, s, now)
            return true
        }
        val after = if (insisting) AlertSoundRule.Tone.SIREN else AlertSoundRule.Tone.RED
        insisting = false
        when {
            tone == null -> if (s != null) giveBack(c, am, output, s, now, after)
            s == null -> if (before != null && before != output) raise(c)
            // Se calló la sirena y la roja sigue: baja a lo suyo, o a donde la persona la había dejado.
            after == AlertSoundRule.Tone.SIREN && s.moved ->
                set(am, s.mine).let { save(c, output, s.copy(put = it, took = true, moved = it == s.mine)) }
            after == AlertSoundRule.Tone.SIREN -> level(c, am, output, tone, s.mine)
            s.moved || s.took && now != s.put -> save(c, output, s.copy(mine = now, put = now, moved = true))
            s.took -> if (carried) level(c, am, output, tone, s.mine)
            now == s.mine || now == s.put -> if (now == s.put || set(am, s.put) == s.put) {
                save(c, output, s.copy(took = true))
                if (s.mine == 0) again()
            }
            else -> save(c, output, s.copy(mine = now, put = now, moved = true))
        }
        return tone != null
    }

    /** Suena la sirena: al máximo, y vuelve a subir si la bajan. El de la persona es el de antes del primer sonido. */
    private fun siren(c: Context, am: AudioManager, output: String, s: Saved?, now: Int) {
        val ours = s != null && (insisting || s.put == now)
        if (insisting && s != null && s.took && s.put == now) return
        insisting = true
        val moved = s != null && (s.moved || !ours && s.took) // lo había movido durante la roja
        level(c, am, output, AlertSoundRule.Tone.SIREN, if (ours) s!!.mine else now, moved)
    }

    /** Lo guardado se borra solo cuando se ve que quedó devuelto. Si no, se mira una vez más por si Android hizo caso tarde. */
    private fun giveBack(c: Context, am: AudioManager, output: String, s: Saved, now: Int, after: AlertSoundRule.Tone) {
        val got = if (AlertSoundRule.giveBack(now, s.put, after)) set(am, s.mine) else s.mine
        if (got == s.mine) {
            save(c, output, null)
            return
        }
        save(c, output, s.copy(put = got, took = true))
        Log.w("AlertVolume", "Android no dejó devolver el volumen de «Alarma»: se intenta al abrir la app")
        if (retried) return
        retried = true
        AlertSound.lookLater(c, AlertSound.LOOK_MS)
    }
}
