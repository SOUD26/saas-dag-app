package com.saasdag.saas_dag_app

import android.content.Context
import org.json.JSONObject
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

/**
 * Una vuelta del carril del pánico: por cada pánico guardado hace el paso que dice PanicLaneRule y anota lo que de
 * verdad pasó. No sabe quién la llama (el servicio o la alarma, cuando Android no deja arrancar el servicio); el
 * candado evita que dos vueltas a la vez manden el mismo SMS dos veces.
 *
 * Una vuelta NUNCA espera: lo que va por internet corre aparte ([online]) y el SMS se entrega a Android y ya. Antes todo
 * iba en fila en un solo hilo: esperando las respuestas de los SMS (20 s) el pánico no salía por internet aunque ya
 * hubiera señal, y con una red trabada (8 s) se atrasaba el SMS.
 */
object PanicLaneWork {
    class Result(val pending: Boolean, val oldestAge: Long)

    private val net = Executors.newCachedThreadPool { r -> Thread(r, "saasdag-panico-red").apply { isDaemon = true } }
    private val flying: MutableSet<String> = ConcurrentHashMap.newKeySet()

    /** Hay algo saliendo por internet en este momento. */
    fun busy(): Boolean = flying.isNotEmpty()

    /** Hace [job] por internet sin frenar la vuelta; si el mismo trabajo sigue en marcha, no lo repite. */
    private fun online(what: String, id: String, job: () -> Unit) {
        val key = "$what:$id"
        if (!flying.add(key)) return
        try {
            net.execute { try { job() } finally { flying.remove(key) } }
        } catch (_: Exception) { flying.remove(key) } // el teléfono no dio otro hilo: la siguiente vuelta lo intenta
    }

    @Synchronized
    fun pass(c: Context): Result {
        PanicLaneService.armAlarm(c) // antes de trabajar: si el proceso muere a media vuelta, la alarma ya está puesta
        var pending = false
        var oldest = 0L
        for (o in PanicLaneStore.all(c)) {
            val now = System.currentTimeMillis()
            val online = PanicLaneNet.online(c)
            var step = PanicLaneRule.next(PanicLaneStore.rule(o, now), now, online)
            if (step == PanicLaneRule.Step.SMS_NOT_RECEIVED || step == PanicLaneRule.Step.SMS_UNATTENDED) {
                sms(c, o, o.optString(if (step == PanicLaneRule.Step.SMS_NOT_RECEIVED) "sms_not_received" else "sms_unattended"), now)
                // En la misma vuelta sigue con internet: el SMS no le quita el turno.
                step = PanicLaneStore.get(c, o.optString("id"))?.let { PanicLaneRule.next(PanicLaneStore.rule(it, now), now, online) } ?: step
            }
            when (step) {
                PanicLaneRule.Step.SEND -> send(c, o)
                PanicLaneRule.Step.ASK -> ask(c, o)
                PanicLaneRule.Step.REPORT -> report(c, o)
                PanicLaneRule.Step.SMS_NOT_RECEIVED, PanicLaneRule.Step.SMS_UNATTENDED -> {}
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

    private fun send(c: Context, o: JSONObject) = online("enviar", o.optString("id")) {
        val id = o.optString("id")
        PanicLaneStore.update(c, id) { it.put("tried_at", System.currentTimeMillis()) }
        val ticket = PanicLaneStore.ticketFor(c, o)
        if (ticket.isNullOrEmpty()) {
            // Sin llave en este teléfono: el carril no puede mandarlo; lo manda la app con la sesión.
            PanicLaneStore.update(c, id) { it.put("key_bad", true) }
            return@online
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
        val r = PanicLaneNet.rpc(c, "panic_lane", body) ?: return@online // sin respuesta: se reintenta en 10 s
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

    private fun ask(c: Context, o: JSONObject) = online("preguntar", o.optString("id")) {
        val id = o.optString("id")
        val r = PanicLaneStore.ticketFor(c, o)?.let {
            PanicLaneNet.rpc(c, "panic_lane_state", JSONObject().put("p_ticket", it).put("p_id", id))
        }
        val s = if (r != null && r.code in 200..299) try { JSONObject(r.body) } catch (_: Exception) { null } else null
        PanicLaneStore.update(c, id) {
            // Se anota al terminar, haya contestado o no: el SMS "sin atender" espera esta respuesta, pero no para siempre.
            it.put("asked_at", System.currentTimeMillis())
            if (s == null || !s.optBoolean("found", false)) return@update
            if (s.optBoolean("attended") || s.optBoolean("closed")) {
                it.put("attended", true).put("attended_name", text(r!!.body, "attended_name"))
            }
            if (s.optBoolean("closed")) it.put("closed", true)
            if (s.optBoolean("cancelled")) it.put("cancelled", true)
        }
    }

    /** Le dice al caso a cuántos se les mandó el SMS, a cuántos se les confirmó y cuántos faltan (lo ven supervisor, monitoreo y administración). */
    private fun report(c: Context, o: JSONObject) = online("contar", o.optString("id")) {
        val id = o.optString("id")
        val now = System.currentTimeMillis()
        val fresh = PanicLaneStore.update(c, id) { it.put("report_tried_at", now) } ?: return@online
        val t = PanicLaneStore.smsTally(fresh, now)
        if (!t.telling) return@online
        val count = PanicLaneStore.smsCount(t)
        val ticket = PanicLaneStore.ticketFor(c, o)
        val answer = if (ticket.isNullOrEmpty()) PanicLaneRule.Answer.KEY_BAD else {
            val at = fresh.optLong("sms_at")
            val r = PanicLaneNet.rpc(c, "panic_lane_sms", JSONObject().put("p_ticket", ticket).put("p_id", id).put("p_confirmed", t.confirmed)
                .put("p_total", t.sent).put("p_sending", t.sending).put("p_missing", t.missing)
                .put("p_unknown", t.unknown).put("p_rev", t.rev).put("p_at", if (at > 0L) PanicLaneNet.iso(at) else JSONObject.NULL)) ?: return@online
            PanicLaneRule.answer(r.code, text(r.body, "code"))
        }
        // Un "no" de la base no cambia por insistir: esa cuenta se da por dicha. Lo demás se reintenta en 10 s.
        if (answer != PanicLaneRule.Answer.RETRY) PanicLaneStore.update(c, id) { it.put("sms_reported", count) }
    }

    private fun sms(c: Context, o: JSONObject, text: String, now: Long) {
        val id = o.optString("id")
        val problem = when {
            text.isBlank() || (!o.has("sms") && PanicLaneStore.contactsFor(c, o).isEmpty()) -> "numeros"
            !PanicLaneNet.canSms(c) -> "permiso"
            else -> null
        }
        if (problem != null) {
            PanicLaneStore.update(c, id) { it.put("sms_impossible", true).put("sms_fail", problem) }
            return
        }
        for (i in PanicLaneStore.smsDue(c, id, now)) {
            val h = PanicLaneStore.smsToHand(c, id, i, now) ?: continue
            val notHanded = PanicLaneNet.handSms(c, id, h.index, h.attempt, h.number, text)
            if (notHanded == null) {
                PanicLaneStore.smsHanded(c, id, h.index, h.attempt)
            } else {
                PanicLaneStore.smsAnswered(c, id, h.index, h.attempt, notHanded)
            }
        }
    }
}
