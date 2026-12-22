package com.saasdag.saas_dag_app

import android.content.Context
import org.json.JSONObject

/**
 * Una vuelta del carril del pánico: por cada pánico guardado hace el paso que dice PanicLaneRule y anota lo que de
 * verdad pasó. No sabe quién la llama (el servicio o la alarma, cuando Android no deja arrancar el servicio); el
 * candado evita que dos vueltas a la vez manden el mismo SMS dos veces.
 */
object PanicLaneWork {
    class Result(val pending: Boolean, val oldestAge: Long)

    @Synchronized
    fun pass(c: Context): Result {
        PanicLaneService.armAlarm(c) // antes de trabajar: si el proceso muere a media vuelta, la alarma ya está puesta
        var pending = false
        var oldest = 0L
        for (o in PanicLaneStore.all(c)) {
            val now = System.currentTimeMillis()
            when (PanicLaneRule.next(PanicLaneStore.rule(o), now, PanicLaneNet.online(c))) {
                PanicLaneRule.Step.SEND -> send(c, o)
                PanicLaneRule.Step.SMS_NOT_RECEIVED -> sms(c, o, o.optString("sms_not_received"))
                PanicLaneRule.Step.SMS_UNATTENDED -> sms(c, o, o.optString("sms_unattended"))
                PanicLaneRule.Step.ASK -> ask(c, o)
                PanicLaneRule.Step.WAIT -> {}
                PanicLaneRule.Step.DONE -> {
                    PanicLaneStore.forgetKey(c, o) // terminado para el carril: su llave y los teléfonos no se guardan de más
                    continue
                }
            }
            pending = true
            oldest = maxOf(oldest, now - o.optLong("pressed_at"))
        }
        if (!pending && !PanicLaneStore.hasWork(c)) PanicLaneService.cancelAlarm(c)
        return Result(pending, oldest)
    }

    private fun send(c: Context, o: JSONObject) {
        val id = o.optString("id")
        PanicLaneStore.update(c, id) { it.put("tried_at", System.currentTimeMillis()) }
        val ticket = PanicLaneStore.ticketFor(c, o)
        if (ticket.isNullOrEmpty()) {
            // Sin llave en este teléfono: el carril no puede mandarlo; lo manda la app con la sesión.
            PanicLaneStore.update(c, id) { it.put("key_bad", true) }
            return
        }
        val body = JSONObject().apply {
            put("p_ticket", ticket)
            put("p_id", id)
            put("p_site_id", if (o.isNull("site_id")) JSONObject.NULL else o.optString("site_id"))
            put("p_post_id", if (o.isNull("post_id")) JSONObject.NULL else o.optString("post_id"))
            put("p_lat", if (o.isNull("lat")) JSONObject.NULL else o.optDouble("lat"))
            put("p_lng", if (o.isNull("lng")) JSONObject.NULL else o.optDouble("lng"))
            put("p_happened_at", PanicLaneNet.iso(o.optLong("pressed_at")))
            put("p_no_session", o.optBoolean("no_session"))
        }
        val r = PanicLaneNet.rpc(c, "panic_lane", body) ?: return // sin respuesta: se reintenta en 10 s
        val now = System.currentTimeMillis()
        when (PanicLaneRule.answer(r.code, text(r.body, "code"))) {
            PanicLaneRule.Answer.RECEIVED ->
                PanicLaneStore.update(c, id) { it.put("sent_at", now).put("site_name", text(r.body, "site_name")) }
            PanicLaneRule.Answer.KEY_BAD ->
                PanicLaneStore.update(c, id) { it.put("key_bad", true).put("server_message", text(r.body, "message")) }
            PanicLaneRule.Answer.REFUSED ->
                PanicLaneStore.update(c, id) { it.put("refused", true).put("server_message", text(r.body, "message")) }
            PanicLaneRule.Answer.RETRY -> {} // el servidor no pudo ahora: se reintenta, y el SMS sale a su hora
        }
    }

    /** Un campo de texto de la respuesta; vacío si no vino, vino nulo o el cuerpo no es JSON (página de error). */
    private fun text(body: String, field: String): String = try {
        JSONObject(body).let { if (it.isNull(field)) "" else it.optString(field) }
    } catch (_: Exception) { "" }

    private fun ask(c: Context, o: JSONObject) {
        val id = o.optString("id")
        PanicLaneStore.update(c, id) { it.put("asked_at", System.currentTimeMillis()) }
        val ticket = PanicLaneStore.ticketFor(c, o) ?: return
        val r = PanicLaneNet.rpc(c, "panic_lane_state", JSONObject().put("p_ticket", ticket).put("p_id", id)) ?: return
        if (r.code !in 200..299) return
        val s = try { JSONObject(r.body) } catch (_: Exception) { return }
        if (!s.optBoolean("found", false)) return
        PanicLaneStore.update(c, id) {
            if (s.optBoolean("attended") || s.optBoolean("closed")) {
                it.put("attended", true).put("attended_name", text(r.body, "attended_name"))
            }
            if (s.optBoolean("cancelled")) it.put("cancelled", true)
        }
    }

    private fun sms(c: Context, o: JSONObject, text: String) {
        val id = o.optString("id")
        PanicLaneStore.update(c, id) { it.put("sms_tried_at", System.currentTimeMillis()).put("sms_sending", true) }
        val numbers = PanicLaneStore.contactsFor(c, o)
        val r = if (text.isBlank()) PanicLaneNet.SmsResult(0, PanicLaneNet.SmsFail.NO_NUMBERS) else PanicLaneNet.sms(c, numbers, text)
        val now = System.currentTimeMillis()
        PanicLaneStore.update(c, id) {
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
}
