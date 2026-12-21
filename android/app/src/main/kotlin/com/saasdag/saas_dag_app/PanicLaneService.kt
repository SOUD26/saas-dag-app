package com.saasdag.saas_dag_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.PowerManager
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * EL CARRIL PROPIO DEL PÁNICO (PR 4 del plan de arreglos, 2026-12-21).
 *
 * Antes el pánico del guarda salía por la misma cola que los registros normales: un intento de 8 s y, si fallaba,
 * a esperar su turno detrás de todo (barrido cada 45 s; un registro trabado frenaba la cola). El SMS de respaldo
 * lo mandaba la pantalla a los 28 s y se anotaba "enviado" sin confirmar.
 *
 * Ahora cada pánico presionado se guarda en un archivo propio (PanicLaneStore) y ESTE servicio lo saca:
 *  - con la llave del teléfono, como visitante (`panic_lane`): no depende de la sesión;
 *  - con su propio reloj y el procesador despierto: no depende de la pantalla ni de que la app siga abierta;
 *  - reintento cada 10 s; SMS a toda la cadena a los 12 s, o ya si no hay internet; SMS a los 2 min sin atender;
 *  - anota solo lo que de verdad pasó (el servidor contestó, Android confirmó el SMS): eso lee la pantalla.
 * Qué toca en cada momento lo decide UNA regla: PanicLaneRule.
 *
 * Si Android cierra la app con un pánico a medias, revive solo (START_STICKY) y sigue donde quedó.
 */
class PanicLaneService : Service() {
    private var thread: HandlerThread? = null
    private var handler: Handler? = null
    private var wake: PowerManager.WakeLock? = null
    private val work = Runnable { runWork() }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!PanicLaneStore.hasWork(this)) {
            stopSelf()
            return START_NOT_STICKY
        }
        ensureChannel(this)
        if (!enterForeground()) {
            // Android no deja mostrar la notificación ahora: el trabajo se hace igual mientras el proceso viva.
        }
        if (thread == null) {
            val t = HandlerThread("saasdag-panico").also { it.start() }
            thread = t
            handler = Handler(t.looper)
        }
        handler?.removeCallbacks(work)
        handler?.post(work)
        return START_STICKY
    }

    override fun onDestroy() {
        handler?.removeCallbacksAndMessages(null)
        handler = null
        thread?.quitSafely()
        thread = null
        try { if (wake?.isHeld == true) wake?.release() } catch (_: Exception) {}
        wake = null
        super.onDestroy()
    }

    private fun enterForeground(): Boolean = try {
        val n = notification(this, "Enviando pánico…")
        if (Build.VERSION.SDK_INT >= 34) startForeground(NOTIF_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        else startForeground(NOTIF_ID, n)
        true
    } catch (_: Exception) { false }

    private fun holdWake() {
        try {
            val w = wake ?: getSystemService(PowerManager::class.java)
                ?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "saasdag:panico")
                ?.also { it.setReferenceCounted(false); wake = it }
            w?.acquire(60_000L)
        } catch (_: Exception) {
        }
    }

    private fun runWork() {
        val h = handler ?: return
        holdWake()
        var pending = false
        var oldest = 0L
        for (o in PanicLaneStore.all(this)) {
            val id = o.optString("id")
            val now = System.currentTimeMillis()
            when (PanicLaneRule.next(PanicLaneStore.rule(o), now, PanicLaneNet.online(this))) {
                PanicLaneRule.Step.SEND -> { send(o); pending = true }
                PanicLaneRule.Step.SMS_NOT_RECEIVED -> { sms(o, o.optString("sms_not_received")); pending = true }
                PanicLaneRule.Step.SMS_UNATTENDED -> { sms(o, o.optString("sms_unattended")); pending = true }
                PanicLaneRule.Step.ASK -> { ask(id); pending = true }
                PanicLaneRule.Step.WAIT -> pending = true
                PanicLaneRule.Step.DONE -> continue
            }
            oldest = maxOf(oldest, now - o.optLong("pressed_at"))
        }
        refreshNotification()
        if (pending) {
            h.postDelayed(work, PanicLaneRule.tickMs(oldest))
        } else {
            stopForegroundKeepNotice()
            stopSelf()
        }
    }

    private fun send(o: JSONObject) {
        val id = o.optString("id")
        PanicLaneStore.update(this, id) { it.put("tried_at", System.currentTimeMillis()) }
        if (!PanicLaneStore.configured(this)) {
            // Sin llave en este teléfono: el carril no puede mandarlo; lo manda la app con la sesión.
            PanicLaneStore.update(this, id) { it.put("key_bad", true) }
            return
        }
        val body = JSONObject().apply {
            put("p_ticket", PanicLaneStore.ticket(this@PanicLaneService))
            put("p_id", id)
            put("p_site_id", if (o.isNull("site_id")) JSONObject.NULL else o.optString("site_id"))
            put("p_post_id", if (o.isNull("post_id")) JSONObject.NULL else o.optString("post_id"))
            put("p_lat", if (o.isNull("lat")) JSONObject.NULL else o.optDouble("lat"))
            put("p_lng", if (o.isNull("lng")) JSONObject.NULL else o.optDouble("lng"))
            put("p_happened_at", PanicLaneNet.iso(o.optLong("pressed_at")))
            put("p_no_session", o.optBoolean("no_session"))
        }
        val r = PanicLaneNet.rpc(this, "panic_lane", body) ?: return // sin respuesta: se reintenta en 10 s
        val now = System.currentTimeMillis()
        when {
            r.code in 200..299 -> {
                val site = try { JSONObject(r.body).optString("site_name", "") } catch (_: Exception) { "" }
                PanicLaneStore.update(this, id) { it.put("sent_at", now).put("site_name", site) }
            }
            // El servidor contestó "no autorizado": la llave ya no vale (o la cuenta está desactivada).
            r.code == 401 || r.code == 403 ->
                PanicLaneStore.update(this, id) { it.put("key_bad", true).put("server_message", message(r.body)) }
            // Rechazo definitivo (p. ej. se presionó con la cuenta desactivada): reintentar lo mismo no lo arregla.
            r.code in 400..499 && r.code != 408 && r.code != 429 ->
                PanicLaneStore.update(this, id) { it.put("refused", true).put("server_message", message(r.body)) }
            // 5xx, 408, 429: el servidor no pudo ahora; se reintenta.
        }
    }

    private fun message(body: String): String = try { JSONObject(body).optString("message", "") } catch (_: Exception) { "" }

    private fun ask(id: String) {
        val now = System.currentTimeMillis()
        PanicLaneStore.update(this, id) { it.put("asked_at", now) }
        val r = PanicLaneNet.rpc(this, "panic_lane_state",
            JSONObject().put("p_ticket", PanicLaneStore.ticket(this)).put("p_id", id)) ?: return
        if (r.code !in 200..299) return
        val s = try { JSONObject(r.body) } catch (_: Exception) { return }
        if (!s.optBoolean("found", false)) return
        PanicLaneStore.update(this, id) {
            if (s.optBoolean("attended") || s.optBoolean("closed")) {
                it.put("attended", true).put("attended_name", s.optString("attended_name", ""))
            }
            if (s.optBoolean("cancelled")) it.put("cancelled", true)
        }
    }

    private fun sms(o: JSONObject, text: String) {
        val id = o.optString("id")
        PanicLaneStore.update(this, id) { it.put("sms_tried_at", System.currentTimeMillis()).put("sms_sending", true) }
        val numbers = PanicLaneStore.contacts(this)
        val r = if (text.isBlank()) PanicLaneNet.SmsResult(0, PanicLaneNet.SmsFail.NO_NUMBERS) else PanicLaneNet.sms(this, numbers, text)
        val now = System.currentTimeMillis()
        PanicLaneStore.update(this, id) {
            it.put("sms_sending", false).put("sms_tried_at", now)
            when (r.fail) {
                PanicLaneNet.SmsFail.NONE -> it.put("sms_at", now).put("sms_count", r.sent).put("sms_fail", "")
                PanicLaneNet.SmsFail.NO_PERMISSION -> it.put("sms_impossible", true).put("sms_fail", "permiso")
                PanicLaneNet.SmsFail.NO_NUMBERS -> it.put("sms_impossible", true).put("sms_fail", "numeros")
                PanicLaneNet.SmsFail.NO_SERVICE -> it.put("sms_fail", "linea")
                PanicLaneNet.SmsFail.OTHER -> it.put("sms_fail", "otro")
            }
        }
    }

    private fun refreshNotification() {
        try {
            getSystemService(NotificationManager::class.java)?.notify(NOTIF_ID, notification(this, summary(this)))
        } catch (_: Exception) {
        }
    }

    /** Al terminar, la notificación se queda (ya no fija) diciendo qué pasó: el guarda puede no tener la app abierta. */
    private fun stopForegroundKeepNotice() {
        try {
            if (Build.VERSION.SDK_INT >= 24) stopForeground(STOP_FOREGROUND_DETACH) else @Suppress("DEPRECATION") stopForeground(false)
            getSystemService(NotificationManager::class.java)?.notify(NOTIF_ID, notification(this, summary(this), ongoing = false))
        } catch (_: Exception) {
        }
    }

    companion object {
        private const val CHANNEL = "panico_envio"
        private const val NOTIF_ID = 7201

        /** Hay pánicos a medias: enciende el servicio. false = Android no dejó arrancarlo ahora. */
        fun start(context: Context): Boolean = try {
            val i = Intent(context, PanicLaneService::class.java)
            if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(i) else context.startService(i)
            true
        } catch (_: Exception) { false }

        private fun ensureChannel(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val nm = context.getSystemService(NotificationManager::class.java) ?: return
            if (nm.getNotificationChannel(CHANNEL) != null) return
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL, "Envío del pánico", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Aparece mientras el teléfono envía un pánico: dice si ya llegó o si salió por mensaje"
                    setShowBadge(false)
                }
            )
        }

        private fun hm(context: Context, at: Long): String =
            SimpleDateFormat(if (android.text.format.DateFormat.is24HourFormat(context)) "HH:mm" else "h:mm a", Locale.getDefault())
                .format(Date(at))

        /** Una línea con el estado real del pánico más reciente (la misma verdad que lee la pantalla). */
        private fun summary(context: Context): String {
            val o = PanicLaneStore.all(context).lastOrNull() ?: return "Sin pánicos pendientes."
            val sent = o.optLong("sent_at")
            val sms = o.optLong("sms_at")
            return when {
                sent > 0 && sms > 0 -> "Recibido a las ${hm(context, sent)}. Mensaje enviado a las ${hm(context, sms)}."
                sent > 0 -> "Pánico recibido a las ${hm(context, sent)}."
                o.optBoolean("refused") -> "El pánico no se pudo enviar. Llame a su supervisor."
                sms > 0 -> "Mensaje enviado a las ${hm(context, sms)}. Se sigue intentando por internet."
                o.optString("sms_fail") == "linea" -> "Sin señal: no ha salido. Se sigue intentando. Llame si puede."
                else -> "Enviando pánico…"
            }
        }

        private fun notification(context: Context, text: String, ongoing: Boolean = true): Notification {
            val pi = PendingIntent.getActivity(
                context, 2,
                Intent(context, MainActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                },
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, CHANNEL)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context).setPriority(Notification.PRIORITY_LOW)
            }
            return b.setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle("Pánico")
                .setContentText(text)
                .setOngoing(ongoing)
                .setAutoCancel(!ongoing)
                .setOnlyAlertOnce(true)
                .setVisibility(Notification.VISIBILITY_PRIVATE)
                .setContentIntent(pi)
                .build()
        }
    }
}
