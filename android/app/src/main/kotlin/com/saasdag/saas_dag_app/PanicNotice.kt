package com.saasdag.saas_dag_app

import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.os.Build
import android.os.Bundle

/**
 * UNA regla para el aviso de Android de la sirena: cuándo asoma y enciende la pantalla, cuándo se queda en la barra, y que
 * sea uno solo. Quien suena es PanicAlarmService (o el propio aviso, en la de respaldo): ninguno decide cómo se pone.
 * Diseño: docs/disenos/la-pantalla-roja-dice-la-verdad.md, regla 2.
 */
object PanicNotice {
    /** Qué pasó para volver a mirar el aviso. */
    enum class Cue { RINGS, HUNG_UP, SCREEN_CAME, SCREEN_LEFT, SWIPED }

    /** [FLOAT] asoma y enciende la pantalla. [BAR] se queda en la barra. [STAY]: no se toca. */
    enum class Place { FLOAT, BAR, STAY }

    /**
     * [front]: una pantalla roja enseña ESE pánico. [lit]: el teléfono está encendido. [rings]: el que suena es el aviso, y
     * entonces asoma siempre: en la barra se callaría.
     */
    fun place(cue: Cue, front: Boolean, lit: Boolean, rings: Boolean = false): Place = if (rings) when (cue) {
        Cue.RINGS, Cue.HUNG_UP, Cue.SWIPED -> Place.FLOAT
        Cue.SCREEN_CAME, Cue.SCREEN_LEFT -> Place.STAY
    } else when (cue) {
        Cue.RINGS, Cue.HUNG_UP -> if (front) Place.BAR else Place.FLOAT
        Cue.SCREEN_CAME -> if (front) Place.BAR else Place.STAY
        // Apagado, la persona acaba de tocar su botón: no se le vuelve a encender.
        Cue.SCREEN_LEFT -> if (!front && lit) Place.FLOAT else Place.STAY
        Cue.SWIPED -> Place.BAR
    }

    // Son dos datos: Flutter sigue dibujando con la app detrás de otra, y ahí nadie lo ve.
    private var drawn: String? = null
    private var appOpen = false

    /** El pánico que enseña en grande la app, y se ve. */
    private val inApp: String? get() = drawn.takeIf { appOpen }

    /** ¿Alguna pantalla roja, la nativa o la grande de la app, enseña ese pánico ahora? */
    fun inFront(event: String?): Boolean = !event.isNullOrEmpty() && (PanicAnswerRun.front == event || inApp == event)

    /** Flutter tiene ese pánico en grande, se vea la app o no. Nulo: ninguno. Desde el hilo principal, como lo que sigue. */
    fun appShows(event: String?) = appChanges { drawn = event }

    /** La app está a la vista, o ya no. */
    fun appOpen(yes: Boolean) = appChanges { appOpen = yes }

    private fun appChanges(change: () -> Unit) {
        val before = inApp
        change()
        val now = inApp
        if (before == now) return
        if (now != null) came(now)
        if (before != null) left(before)
    }

    fun came(event: String) = PanicAlarmService.notice(event, Cue.SCREEN_CAME)
    fun left(event: String) = PanicAlarmService.notice(event, Cue.SCREEN_LEFT)

    /**
     * El número que sigue. Android enciende la pantalla y asoma por un aviso nuevo, no por uno que se actualiza; y al
     * cambiar de número, el que asomaba se va. Son dos por pánico y se turnan.
     */
    fun next(event: String?, now: Int): Int = PanicAlarm.idFor(event).let { if (now == it) it + 2 else it }

    /** El aviso de un pánico que se quedó sin servicio. Con qué canal, lo dice PanicAlarm.cannotRing. */
    fun alone(c: Context, data: Map<String, String>, channel: String) {
        val nm = c.getSystemService(NotificationManager::class.java) ?: return
        val old = nm.activeNotifications.filter { PanicAlarm.isSiren(it.notification) && it.notification.extras.getString(EVENT) == data["event_id"] }.map { it.id }
        val id = next(data["event_id"], old.firstOrNull() ?: 0)
        nm.notify(id, build(c, data, channel))
        old.filter { it != id }.forEach { nm.cancel(it) }
    }

    /** Ya suena el reproductor: los de respaldo que sigan puestos se quedan en la barra, sin sonido. Una sola sirena. */
    fun hushBackups(c: Context) {
        val nm = c.getSystemService(NotificationManager::class.java) ?: return
        for (sbn in nm.activeNotifications.filter { PanicAlarm.rangByNotice(it.notification.extras) }) {
            sbn.notification.extras.putAll(PanicAlarm.sirenMarks(byNotice = false))
            @Suppress("DEPRECATION")
            val b = Notification.Builder.recoverBuilder(c, sbn.notification).setFullScreenIntent(null, false)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) b.setChannelId(PanicAlarm.QUIET_CHANNEL)
            else @Suppress("DEPRECATION") b.setPriority(Notification.PRIORITY_LOW).setSound(null).setVibrate(null)
            val n = b.build()
            n.flags = n.flags and Notification.FLAG_INSISTENT.inv()
            nm.notify(sbn.id, n)
        }
    }

    fun build(context: Context, data: Map<String, String>, channel: String): Notification {
        PanicAlarm.ensureChannels(context)
        val event = data["event_id"]
        val rings = channel == PanicAlarm.FALLBACK_CHANNEL
        val floats = channel != PanicAlarm.QUIET_CHANNEL
        val open = PendingIntent.getActivity(
            context, PanicAlarm.idFor(event), PanicAlarm.alarmIntent(context, data),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val marks = PanicAlarm.sirenMarks(rings).apply { putString(EVENT, event) }
        val swiped = Intent(context, PanicSwipedReceiver::class.java).putExtras(marks)
        data.forEach { (k, v) -> swiped.putExtra(k, v) }
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, channel)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context).setPriority(if (floats) Notification.PRIORITY_MAX else Notification.PRIORITY_LOW).apply {
                // Android 7 no tiene canales: la sirena de respaldo va en el aviso.
                if (rings) setSound(AlertSound.uri(context, AlertSoundRule.Tone.SIREN), PanicAlarm.attributes()).setVibrate(AlertSoundRule.vibration(AlertSoundRule.Tone.SIREN))
            }
        }
        if (floats) builder.setFullScreenIntent(open, true)
        return builder
            .addExtras(marks)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(PanicScreens.of("suena", PanicAnswer.who(data["peer"] == "1", data["answer_role"])).title)
            .setContentText("${PanicAlarm.bodyFor(data)} · toque para atender o callar")
            .setCategory(Notification.CATEGORY_ALARM)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setColor(Color.RED)
            .setOngoing(true)
            .setAutoCancel(false)
            .setContentIntent(open)
            .setDeleteIntent(PendingIntent.getBroadcast(
                context, PanicAlarm.idFor(event), swiped, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            ))
            .build().apply { if (rings) flags = flags or Notification.FLAG_INSISTENT }
    }

    /** Deslizó el aviso. Si la sirena sigue, vuelve; la de respaldo vuelve y suena. Callada, no. */
    fun swiped(c: Context, marks: Bundle) {
        val data = marks.keySet().mapNotNull { k -> marks.getString(k)?.let { k to it } }.toMap().filterKeys { !it.startsWith("saasdag.") }
        if (PanicAlarm.rangByNotice(marks)) PanicAlarm.cannotRing(c, data, "deslizaron el aviso de respaldo", Cue.SWIPED)
        else PanicAlarmService.notice(marks.getString(EVENT), Cue.SWIPED)
    }

    private const val EVENT = "saasdag.event"
}

/** Android avisa que la persona deslizó el aviso de la sirena. */
class PanicSwipedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        intent.extras?.let { PanicNotice.swiped(context.applicationContext, it) }
    }
}
