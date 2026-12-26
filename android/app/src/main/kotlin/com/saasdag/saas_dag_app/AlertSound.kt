package com.saasdag.saas_dag_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.service.notification.StatusBarNotification

/**
 * UNA regla para el sonido y la vibración de todo aviso (Isaac, 2026-12-26: un sonido por color). Regla pura, sin
 * Android, para poder probarla: AlertSoundTest. Quien muestra un aviso pregunta aquí; ningún otro archivo elige
 * sonido, vibración ni canal (lo vigila test/un_solo_dueno_del_sonido_test.dart).
 *
 * Fuera de aquí quedan la sirena (PanicAlarm) y el despertador de la ronda (RoundAlarm), con sus canales de siempre:
 * esta regla solo dice qué aviso va a la ronda y quién puede cortar a quién.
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

    /** SOUND: su sonido. VIBRATE: callado y con vibración directa. WAIT: se muestra ya y suena después. QUIET: se muestra y nada más. */
    enum class Out { SOUND, VIBRATE, WAIT, QUIET }

    /** Lo más que una naranja espera a que se callen las rojas. Android corta a los 3 minutos el servicio que espera. */
    const val WAIT_MAX_MS = 170_000L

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
     * Con la sirena o la ronda sonando no se pide otra vibración: cortaría la de ellas.
     * Una naranja que llega mientras suena una roja espera a que termine (Isaac, 2026-12-26).
     */
    fun out(tone: Tone, playing: Tone?, sosOpen: Boolean, audible: Boolean): Out {
        val hush = when (tone) {
            Tone.RED, Tone.ORANGE -> sosOpen
            Tone.SOS -> !audible
            else -> false
        }
        return when {
            playing == Tone.SIREN || playing == Tone.ROUND -> Out.QUIET
            hush -> Out.VIBRATE
            playing == Tone.RED && tone == Tone.ORANGE -> Out.WAIT
            playing != null && playing.rank > tone.rank -> Out.QUIET
            else -> Out.SOUND
        }
    }
}

/** Hace en Android lo que decide [AlertSoundRule]: canales, mostrar, callar y quitar. */
object AlertSound {
    /** La alerta del aviso (vacío si no es de una): con ella se quita al abrir esa alerta. Solo la llevan los de aquí. */
    private const val EXTRA_ALERT = "saasdag.alert"
    private const val EXTRA_TONE = "saasdag.tone"
    /** Hasta cuándo suena, en el contador del teléfono (no se mueve si alguien cambia la hora). */
    private const val EXTRA_UNTIL = "saasdag.until"
    /** Esta naranja espera a que termine una roja: cuándo llegó, y desde cuándo espera la primera de las que esperan. */
    private const val EXTRA_WAIT = "saasdag.wait"
    private const val EXTRA_WAIT_SINCE = "saasdag.wait_since"

    /** El aviso por el que este teléfono vibra directo, y hasta cuándo. */
    private var buzzId = 0
    private var buzzUntil = 0L

    private fun manager(c: Context) = c.getSystemService(NotificationManager::class.java)
    private fun active(c: Context) = manager(c)?.activeNotifications ?: emptyArray()

    fun ensureChannels(c: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = manager(c) ?: return
        AlertSoundRule.stale(nm.notificationChannels.map { it.id }).forEach { nm.deleteNotificationChannel(it) }
        channel(c, AlertSoundRule.Tone.RED, "Alerta roja", "Timbra como una llamada, también con el teléfono en silencio")
        channel(c, AlertSoundRule.Tone.ORANGE, "Alerta naranja", "Tono fuerte y largo, con vibración")
        channel(c, AlertSoundRule.Tone.SOS, "SOS sin salir", "Avisa si su SOS no ha salido o no se pudo confirmar")
        channel(c, AlertSoundRule.Tone.SHORT, "Avisos de trabajo", "Fotos de punto, solicitudes del cliente y relevo")
        if (nm.getNotificationChannel(AlertSoundRule.WAIT_CHANNEL) == null) {
            nm.createNotificationChannel(
                NotificationChannel(AlertSoundRule.WAIT_CHANNEL, "Alerta en espera", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Mientras una alerta naranja espera a que termine de sonar una roja"
                    setSound(null, null)
                    enableVibration(false)
                }
            )
        }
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
        // Lo que se reemplaza (el mismo aviso) no cuenta como "está sonando": al cambiarlo deja de sonar.
        val out = out(c, tone, setOf(id))
        val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(c, AlertSoundRule.QUIET_CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(c).setPriority(Notification.PRIORITY_HIGH)
        }
        fill(b)
        b.extras.putString(EXTRA_ALERT, alertId ?: "")
        val since = waiting(c, setOf(id)).minOfOrNull { it.notification.extras.getLong(EXTRA_WAIT_SINCE) } ?: now
        if (out == AlertSoundRule.Out.WAIT) {
            b.extras.putLong(EXTRA_WAIT, now)
            b.extras.putLong(EXTRA_WAIT_SINCE, since)
        }
        if (!show(c, id, tone, out, b, now)) return
        if (out == AlertSoundRule.Out.WAIT) AlertWaitService.start(c, untilNextLook(c, now, since, setOf(id)))
    }

    /** Le pregunta a la dueña cómo sale un aviso ahora. [gone]: avisos que se acaban de quitar o callar y Android aún puede listar. */
    private fun out(c: Context, tone: AlertSoundRule.Tone, gone: Set<Int>) =
        AlertSoundRule.out(tone, playing(c, gone), PanicTrackStore.id(c) != null, audible(c))

    /** Pone el aviso en la barra como diga [out]. false: sin permiso de notificaciones (la tarjeta sigue en la app). */
    private fun show(c: Context, id: Int, tone: AlertSoundRule.Tone, out: AlertSoundRule.Out, b: Notification.Builder, now: Long): Boolean {
        val loud = out == AlertSoundRule.Out.SOUND
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            b.setChannelId(if (loud) AlertSoundRule.channel(tone) else AlertSoundRule.QUIET_CHANNEL)
        } else {
            // Android 7 no tiene canales: el sonido, su volumen y la vibración van en el aviso.
            @Suppress("DEPRECATION")
            if (loud) b.setSound(uri(c, tone), attributes(tone)).setVibrate(AlertSoundRule.vibration(tone)) else b.setSound(null).setVibrate(null)
        }
        if (loud && AlertSoundRule.durationMs(tone) > 0L) {
            b.extras.putString(EXTRA_TONE, tone.name)
            b.extras.putLong(EXTRA_UNTIL, now + AlertSoundRule.durationMs(tone))
        }
        try {
            manager(c)?.notify(id, b.build())
        } catch (_: SecurityException) {
            return false
        }
        if (out == AlertSoundRule.Out.VIBRATE) buzz(c, id, now)
        return true
    }

    private fun waiting(c: Context, gone: Set<Int> = emptySet()) =
        active(c).filter { it.id !in gone && it.notification.extras.containsKey(EXTRA_WAIT) }

    /** En cuánto volver a mirar: cuando termine la última roja, o al cumplirse el tope. */
    private fun untilNextLook(c: Context, now: Long, since: Long, gone: Set<Int> = emptySet()): Long {
        val end = active(c).filter { it.id !in gone }.maxOfOrNull { it.notification.extras.getLong(EXTRA_UNTIL, 0L) } ?: now
        return (minOf(end, since + AlertSoundRule.WAIT_MAX_MS) - now).coerceAtLeast(1L)
    }

    /**
     * La única que suelta a las naranjas que esperan a una roja. Si la roja sigue, contesta en cuánto volver a mirar; si
     * no, suena la última, las demás quedan a la vista, y contesta nulo: ya nadie espera.
     */
    @Synchronized
    fun release(c: Context, gone: Set<Int> = emptySet()): Long? {
        val now = SystemClock.elapsedRealtime()
        val all = waiting(c, gone).sortedBy { it.notification.extras.getLong(EXTRA_WAIT) }
        if (all.isNotEmpty()) {
            val since = all.minOf { it.notification.extras.getLong(EXTRA_WAIT_SINCE) }
            val late = now - since >= AlertSoundRule.WAIT_MAX_MS
            val out = out(c, AlertSoundRule.Tone.ORANGE, gone)
            if (out == AlertSoundRule.Out.WAIT && !late) return untilNextLook(c, now, since, gone)
            for (sbn in all) {
                val mine = if (late || sbn !== all.last()) AlertSoundRule.Out.QUIET else out
                val b = rebuild(c, sbn, EXTRA_WAIT, EXTRA_WAIT_SINCE).setOnlyAlertOnce(mine != AlertSoundRule.Out.SOUND)
                show(c, sbn.id, AlertSoundRule.Tone.ORANGE, mine, b, now)
            }
        }
        AlertWaitService.finish()
        return null
    }

    /** El mismo aviso, sin esas marcas. Se quitan antes: al rehacerlo, Android vuelve a poner los datos del original. */
    private fun rebuild(c: Context, sbn: StatusBarNotification, vararg marks: String): Notification.Builder {
        marks.forEach { sbn.notification.extras.remove(it) }
        return Notification.Builder.recoverBuilder(c, sbn.notification)
    }

    /** Lo que se ve mientras una naranja espera: Android obliga a mostrar el servicio que lleva la cuenta. */
    fun waitNotice(c: Context): Notification {
        ensureChannels(c)
        val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) Notification.Builder(c, AlertSoundRule.WAIT_CHANNEL)
        else {
            @Suppress("DEPRECATION")
            Notification.Builder(c).setPriority(Notification.PRIORITY_LOW)
        }
        return b.setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("Otra alerta sonará al terminar la roja.")
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setContentIntent(PendingIntent.getActivity(c, 0, Intent(c, MainActivity::class.java), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
            .build()
    }

    /** Lo más alto que suena ahora en este teléfono, leído de la barra. */
    fun playing(c: Context, except: Set<Int> = emptySet()): AlertSoundRule.Tone? {
        val now = SystemClock.elapsedRealtime()
        return active(c).filter { it.id !in except }.mapNotNull { sbn ->
            when {
                PanicAlarm.isAlarm(sbn) -> AlertSoundRule.Tone.SIREN
                RoundAlarm.isAlarm(sbn) -> AlertSoundRule.Tone.ROUND
                sbn.notification.extras.getLong(EXTRA_UNTIL, 0L) > now ->
                    sbn.notification.extras.getString(EXTRA_TONE)?.let { AlertSoundRule.Tone.valueOf(it) }
                else -> null
            }
        }.maxByOrNull { it.rank }
    }

    private fun audible(c: Context): Boolean {
        val am = c.getSystemService(AudioManager::class.java) ?: return true
        val dnd = manager(c)?.currentInterruptionFilter ?: NotificationManager.INTERRUPTION_FILTER_UNKNOWN
        return am.ringerMode == AudioManager.RINGER_MODE_NORMAL && am.getStreamVolume(AudioManager.STREAM_NOTIFICATION) > 0 &&
            (dnd == NotificationManager.INTERRUPTION_FILTER_ALL || dnd == NotificationManager.INTERRUPTION_FILTER_UNKNOWN)
    }

    /**
     * La persona ya está en la app, o acaba de pedir auxilio: lo que suena se calla y el aviso se queda en la barra.
     * La naranja que esperaba a la roja sale ahora: nadie la ha oído.
     * Android deja de sonar cuando el mismo aviso pasa a un canal sin sonido.
     */
    @Synchronized
    fun silence(c: Context) {
        stopBuzz(c)
        val now = SystemClock.elapsedRealtime()
        val sounding = active(c).filter { it.notification.extras.getLong(EXTRA_UNTIL, 0L) > now }
        for (sbn in sounding) {
            val b = rebuild(c, sbn, EXTRA_TONE, EXTRA_UNTIL).setOnlyAlertOnce(true)
            show(c, sbn.id, AlertSoundRule.Tone.SHORT, AlertSoundRule.Out.QUIET, b, now)
        }
        release(c, sounding.map { it.id }.toSet())
    }

    /** Se abrió esa alerta: su aviso ya no hace falta. Los de otras alertas siguen, y la que esperaba a esa suena. */
    @Synchronized
    fun seen(c: Context, alertId: String) {
        if (alertId.isEmpty()) return
        val gone = active(c).filter { it.notification.extras.getString(EXTRA_ALERT) == alertId }.map { it.id }.toSet()
        gone.forEach { cancel(c, it) }
        release(c, gone)
    }

    /** Quita un aviso, su sonido y, si vibraba directo por él, la vibración. */
    @Synchronized
    fun cancel(c: Context, id: Int) {
        manager(c)?.cancel(id)
        if (buzzId == id) stopBuzz(c)
    }

    /** Los avisos de trabajo que están en la barra (los de esta versión y los que dejó una anterior). */
    fun clearWork(c: Context) = active(c).filter {
        it.notification.extras.containsKey(EXTRA_ALERT) ||
            (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && it.notification.channelId == AlertSoundRule.SHORT_CHANNEL)
    }.forEach { cancel(c, it.id) }

    /** Vibración que no depende de la notificación (en silencio Android no la dejaría): se pide como alarma. */
    private fun buzz(c: Context, id: Int, now: Long) {
        val v = c.getSystemService(Vibrator::class.java) ?: return
        val pattern = AlertSoundRule.vibration(AlertSoundRule.Tone.SOS)
        val alarm = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build()
        if (Build.VERSION.SDK_INT >= 33) {
            v.vibrate(VibrationEffect.createWaveform(pattern, -1), VibrationAttributes.createForUsage(VibrationAttributes.USAGE_ALARM))
        } else if (Build.VERSION.SDK_INT >= 26) {
            @Suppress("DEPRECATION")
            v.vibrate(VibrationEffect.createWaveform(pattern, -1), alarm)
        } else {
            @Suppress("DEPRECATION")
            v.vibrate(pattern, -1, alarm)
        }
        buzzId = id
        buzzUntil = now + AlertSoundRule.durationMs(AlertSoundRule.Tone.SOS)
    }

    private fun stopBuzz(c: Context) {
        val on = buzzUntil > SystemClock.elapsedRealtime()
        buzzId = 0
        buzzUntil = 0L
        // Si entretanto empezó la sirena o la ronda, la vibración de ahora es de ellas.
        val p = if (on) playing(c) else return
        if (p != AlertSoundRule.Tone.SIREN && p != AlertSoundRule.Tone.ROUND) c.getSystemService(Vibrator::class.java)?.cancel()
    }
}
