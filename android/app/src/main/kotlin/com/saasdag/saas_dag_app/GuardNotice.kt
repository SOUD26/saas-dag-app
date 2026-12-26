package com.saasdag.saas_dag_app

import android.app.Notification
import android.app.PendingIntent
import android.content.Context
import android.content.Intent

/**
 * Avisos de trabajo (alertas, foto de un punto, solicitud del cliente, relevo que no llegó).
 * Llegan como mensaje de datos con prioridad alta (type = "notice"), así se muestran con sonido aunque
 * la pantalla esté bloqueada o la app cerrada. No es la alarma de pánico. Cómo suena cada uno, según
 * su color, lo decide AlertSoundRule.
 * Tocarlo abre la app en la pantalla de inicio, donde está la tarjeta del aviso.
 */
object GuardNotice {
    const val EXTRA_KIND = "notice_kind"
    const val EXTRA_TASK = "notice_task"
    const val EXTRA_SITE = "notice_site"
    const val EXTRA_POST = "notice_post"
    const val EXTRA_ALERT = "notice_alert"
    // "Voy" de un compañero (kind = panic_voy): el pánico al que va y lo que se mostró en la alarma.
    const val EXTRA_EVENT = "notice_event"
    const val EXTRA_INFO = "notice_info"

    /** Último aviso tocado, hasta que Flutter lo recoja con "takeNotice". */
    @Volatile var pending: Map<String, String>? = null

    fun capture(intent: Intent?) {
        if (intent == null) return
        val kind = intent.getStringExtra(EXTRA_KIND) ?: return
        if (kind.isEmpty()) return
        pending = mapOf(
            "kind" to kind,
            "task_id" to (intent.getStringExtra(EXTRA_TASK) ?: ""),
            "site_id" to (intent.getStringExtra(EXTRA_SITE) ?: ""),
            "post_id" to (intent.getStringExtra(EXTRA_POST) ?: ""),
            "alert_id" to (intent.getStringExtra(EXTRA_ALERT) ?: ""),
            "event_id" to (intent.getStringExtra(EXTRA_EVENT) ?: ""),
            "info" to (intent.getStringExtra(EXTRA_INFO) ?: ""),
        )
        intent.removeExtra(EXTRA_KIND)
    }

    fun take(): Map<String, String>? {
        val p = pending
        pending = null
        return p
    }

    /** Quita de la barra los avisos de trabajo ya entregados: al abrir la app sus tarjetas están a la vista. */
    fun clearAll(context: Context) = AlertSound.clearWork(context)

    fun show(context: Context, data: Map<String, String>) {
        val tone = AlertSoundRule.of(data["kind"], data["sev"])
        if (tone == AlertSoundRule.Tone.ROUND) {
            RoundAlarm.show(context, data)
            return
        }
        val open = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            // La app lee esto al abrirse y va directo a la cámara (foto) o a la ficha del sitio (relevo).
            putExtra(EXTRA_KIND, data["kind"] ?: "")
            data["task_id"]?.let { putExtra(EXTRA_TASK, it) }
            data["site_id"]?.let { putExtra(EXTRA_SITE, it) }
            data["post_id"]?.let { putExtra(EXTRA_POST, it) }
            data["alert_id"]?.let { putExtra(EXTRA_ALERT, it) }
        }
        val key = data["key"] ?: data["title"] ?: "aviso"
        val pi = PendingIntent.getActivity(
            context, key.hashCode(), open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val body = data["body"] ?: ""
        AlertSound.post(context, key.hashCode(), tone, data["alert_id"]) {
            it.setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle(data["title"] ?: "Aviso")
                .setContentText(body)
                .setStyle(Notification.BigTextStyle().bigText(body))
                .setCategory(Notification.CATEGORY_REMINDER)
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setAutoCancel(true)
                .setContentIntent(pi)
        }
    }
}
