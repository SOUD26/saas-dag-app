package com.saasdag.saas_dag_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.media.AudioAttributes
import android.os.Build
import android.os.Bundle
import android.os.SystemClock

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
                        AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build()
                    )
                    enableVibration(true)
                    vibrationPattern = longArrayOf(0, 900, 400)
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

    /**
     * ¿Está sonando la sirena en este teléfono? Lo dice la sirena, no la barra: la persona puede deslizar "PÁNICO" y la
     * sirena sigue, y al callarla puede quedar un resumen de Android con su canal. Solo la de respaldo se mira en la barra,
     * porque ahí el que suena es el aviso.
     */
    fun sounding(context: Context): Boolean = PanicAlarmService.sounding ||
        context.getSystemService(NotificationManager::class.java)?.activeNotifications.orEmpty().any { rangByNotice(it.notification.extras) }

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
        } catch (_: Exception) {
            // Si el teléfono no deja iniciar el servicio: notificación que suena y vibra hasta que la abran.
            PanicNotice.fallback(context, data)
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
     * suena ni cuenta como que suena.
     */
    fun stopAll(context: Context) {
        quietedAt = maxOf(SystemClock.elapsedRealtime(), shownAt)
        PanicAlarmService.hush()
        try {
            context.stopService(Intent(context, PanicAlarmService::class.java))
        } catch (_: Exception) {
        }
        val nm = context.getSystemService(NotificationManager::class.java)
        nm?.activeNotifications?.forEach { sbn ->
            if (isSiren(sbn.notification)) nm.cancel(sbn.id)
        }
    }
}
