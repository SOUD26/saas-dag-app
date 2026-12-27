package com.saasdag.saas_dag_app

import android.content.Context
import android.content.SharedPreferences
import org.json.JSONArray
import org.json.JSONObject

/**
 * Lo que el carril del pánico recuerda aunque Android cierre la app: la llave del teléfono, a quién va el SMS de
 * respaldo y los pánicos presionados con su estado real (recibido por el servidor, SMS confirmado, atendido).
 * Archivo propio (no la cola del guarda ni la sesión): un registro trabado en la cola no puede frenar el pánico.
 * No viaja en las copias de Google (res/xml/backup_rules.xml).
 */
object PanicLaneStore {
    private const val FILE = "saasdag_panic"
    private const val KEEP = 12

    private fun p(c: Context): SharedPreferences =
        c.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE)

    // ---------- Con qué se manda ----------

    /** La dirección del servidor, con cualquier rol y aunque nadie haya entrado: con ella contesta la pantalla roja. */
    fun setServer(c: Context, url: String, key: String) { p(c).edit().putString("url", url).putString("key", key).apply() }

    /** La app entrega la llave del teléfono y la dirección del servidor cuando el guarda entra. */
    fun configure(c: Context, url: String, key: String, ticket: String, owner: String) {
        p(c).edit().putString("url", url).putString("key", key).putString("ticket", ticket).putString("owner", owner).apply()
    }

    /** El guarda salió de la app en este teléfono: el carril deja de estar disponible aquí. */
    fun unconfigure(c: Context) { p(c).edit().remove("ticket").remove("contacts").apply() }

    fun url(c: Context): String? = p(c).getString("url", null)
    fun key(c: Context): String? = p(c).getString("key", null)
    fun ticket(c: Context): String? = p(c).getString("ticket", null)
    fun configured(c: Context): Boolean =
        !url(c).isNullOrEmpty() && !key(c).isNullOrEmpty() && !ticket(c).isNullOrEmpty()

    /** Teléfonos de la cadena (supervisor, monitoreo, compañeros, administración), guardados con señal. */
    fun setContacts(c: Context, numbers: List<String>) {
        p(c).edit().putString("contacts", JSONArray(numbers).toString()).apply()
    }

    fun contacts(c: Context): List<String> = try {
        val a = JSONArray(p(c).getString("contacts", "[]"))
        (0 until a.length()).map { a.getString(it) }.filter { it.isNotBlank() }.distinct()
    } catch (_: Exception) { emptyList() }

    /**
     * La llave con la que sale ESTE pánico: siempre de quien lo presionó. En un teléfono compartido, el pendiente
     * de un guarda no puede salir con la llave (y a nombre) del que entró después. null = no hay con qué mandarlo.
     */
    fun ticketFor(c: Context, o: JSONObject): String? {
        if (url(c).isNullOrEmpty() || key(c).isNullOrEmpty()) return null
        val own = o.optString("ticket").ifEmpty { null }
        val current = ticket(c)
        return if (!current.isNullOrEmpty() && isOwn(c, o)) current else own
    }

    /** Lo presionó el guarda que usa (o usó por último) este teléfono. */
    fun isOwn(c: Context, o: JSONObject): Boolean = p(c).getString("owner", "") == o.optString("owner")

    /** A quién va el SMS de ESTE pánico: los números que había al presionarlo; si no había, los de ahora. */
    fun contactsFor(c: Context, o: JSONObject): List<String> {
        val a = o.optJSONArray("numbers")
        val own = if (a == null) emptyList() else (0 until a.length()).map { a.getString(it) }
        return own.ifEmpty { contacts(c) }
    }

    // ---------- Los pánicos ----------

    @Synchronized
    fun all(c: Context): List<JSONObject> = try {
        val a = JSONArray(p(c).getString("items", "[]"))
        (0 until a.length()).map { a.getJSONObject(it) }
    } catch (_: Exception) { emptyList() }

    @Synchronized
    private fun save(c: Context, items: List<JSONObject>): Boolean =
        // commit (no apply): un pánico presionado tiene que quedar en el disco antes de seguir.
        p(c).edit().putString("items", JSONArray(items.takeLast(KEEP)).toString()).commit()

    fun get(c: Context, id: String): JSONObject? = all(c).firstOrNull { it.optString("id") == id }

    /** Pánico nuevo, con su dueño, su llave y sus números. false = el teléfono no pudo guardarlo. */
    @Synchronized
    fun add(c: Context, o: JSONObject): Boolean {
        val items = all(c)
        if (items.any { it.optString("id") == o.optString("id") }) return true
        o.put("owner", p(c).getString("owner", ""))
        // Solo SMS (lo pide la app con sus números): el pánico no sale por aquí, así que no lleva llave.
        if (!o.optBoolean("sms_only")) o.put("ticket", ticket(c) ?: "").put("numbers", JSONArray(contacts(c)))
        return save(c, items + o)
    }

    /** Cambia un pánico (una sola puerta de escritura: se lee, se cambia y se guarda bajo el mismo candado). */
    @Synchronized
    fun update(c: Context, id: String, change: (JSONObject) -> Unit): JSONObject? {
        val items = all(c)
        val o = items.firstOrNull { it.optString("id") == id } ?: return null
        change(o)
        save(c, items)
        return o
    }

    fun forgetKey(c: Context, o: JSONObject) {
        if (o.has("ticket") || o.has("numbers")) update(c, o.optString("id")) {
            it.remove("ticket")
            it.remove("numbers")
            val a = it.optJSONArray("sms") ?: return@update
            for (i in 0 until a.length()) a.getJSONObject(i).remove("n") // queda la cuenta, no los teléfonos
        }
    }

    // ---------- El SMS, número por número ----------

    /** Un SMS por entregar a Android. */
    class Hand(val index: Int, val attempt: Int, val number: String)

    /** Cuáles tocan ahora. La primera vez arma la lista, un lugar por número. Vacío = ninguno (o ya lo atienden, o "fue un error"). */
    fun smsDue(c: Context, id: String, now: Long): List<Int> {
        val o = update(c, id) { o ->
            if (o.has("sms") || !PanicLaneRule.smsOpen(rule(o, now), now)) return@update
            o.put("sms", JSONArray().also { n -> for (x in contactsFor(c, o)) n.put(JSONObject().put("n", x)) })
        } ?: return emptyList()
        if (!PanicLaneRule.smsOpen(rule(o, now), now)) return emptyList()
        val l = smsList(o)
        return l.indices.filter { PanicLaneRule.smsDue(l[it], l.size, now) }
    }

    /**
     * Anota que se va a entregar ESE SMS, justo antes de dárselo a Android. De uno en uno: si la app muere en medio solo
     * queda la duda de ese (no se repite, pudo haber salido) y los demás salen al revivir. null = ya no toca.
     */
    fun smsToHand(c: Context, id: String, index: Int, now: Long): Hand? {
        var out: Hand? = null
        update(c, id) { o ->
            if (!PanicLaneRule.smsOpen(rule(o, now), now)) return@update
            val a = o.optJSONArray("sms") ?: return@update
            val e = a.optJSONObject(index) ?: return@update
            val s = sms(e)
            val number = e.optString("n")
            if (number.isEmpty() || !PanicLaneRule.smsDue(s, a.length(), now)) return@update
            val next = PanicLaneRule.smsHanding(s, now)
            put(e, next)
            out = Hand(index, next.attempt, number)
        }
        return out
    }

    /** Android aceptó ese SMS. */
    fun smsHanded(c: Context, id: String, index: Int, attempt: Int) {
        update(c, id) { o ->
            val e = o.optJSONArray("sms")?.optJSONObject(index) ?: return@update
            put(e, PanicLaneRule.smsHanded(sms(e), attempt))
        }
    }

    /** La red contestó por un número. null = ese pánico ya no está guardado. */
    fun smsAnswered(c: Context, id: String, index: Int, attempt: Int, r: PanicLaneRule.SmsState): JSONObject? = update(c, id) { o ->
        val e = o.optJSONArray("sms")?.optJSONObject(index) ?: return@update
        val s = PanicLaneRule.smsAnswered(sms(e), attempt, r)
        put(e, s)
        if (s.state == PanicLaneRule.SmsState.OK && o.optLong("sms_at") == 0L) o.put("sms_at", System.currentTimeMillis())
    }

    private fun sms(e: JSONObject) = PanicLaneRule.Sms(
        state = try { PanicLaneRule.SmsState.valueOf(e.optString("st", "NEW")) } catch (_: Exception) { PanicLaneRule.SmsState.NEW },
        triedAt = e.optLong("at"),
        attempt = e.optInt("k"),
    )

    private fun put(e: JSONObject, s: PanicLaneRule.Sms) {
        e.put("st", s.state.name).put("at", s.triedAt).put("k", s.attempt)
    }

    private fun smsList(o: JSONObject): List<PanicLaneRule.Sms> {
        // Pánico a medias de la versión anterior de la app: solo guardaba que ya había salido.
        val a = o.optJSONArray("sms") ?: return if (o.optLong("sms_at") > 0L) listOf(PanicLaneRule.Sms(PanicLaneRule.SmsState.OK)) else emptyList()
        return (0 until a.length()).map { sms(a.getJSONObject(it)) }
    }

    fun smsTally(o: JSONObject, now: Long): PanicLaneRule.Tally = PanicLaneRule.tally(rule(o, now), now)

    /** Lo que se le dice al caso, para saber si cambió. */
    fun smsCount(t: PanicLaneRule.Tally): String = "${t.confirmed}/${t.sent}/${t.sending}/${t.missing}/${t.unknown}"

    /** Lo que la pantalla puede decir del SMS (lo lee PanicProgress). */
    fun smsStatus(o: JSONObject, now: Long): Map<String, Any> {
        val r = rule(o, now)
        val t = PanicLaneRule.tally(r, now)
        return mapOf(
            "sms_at" to r.smsAt,
            "sms_ok" to t.confirmed,
            "sms_sent" to t.sent,
            "sms_sending" to t.sending,
            "sms_missing" to t.missing,
            "sms_no_line" to t.noLine,
            "sms_unknown" to t.unknown,
            "sms_rev" to t.rev,
            "sms_telling" to t.telling,
            "sms_pending" to PanicLaneRule.smsPending(r, now),
            "sms_retrying" to PanicLaneRule.smsRetrying(r, now),
            "sms_fail" to when {
                r.smsImpossible -> o.optString("sms_fail")
                t.sent == 0 && t.noLine > 0 -> "linea"
                t.confirmed == 0 && t.telling -> "otro"
                else -> ""
            },
        )
    }

    fun rule(o: JSONObject, now: Long = System.currentTimeMillis()) = PanicLaneRule.P(
        pressedAt = o.optLong("pressed_at"),
        sentAt = o.optLong("sent_at"),
        triedAt = o.optLong("tried_at"),
        sms = smsList(o),
        smsAt = o.optLong("sms_at"),
        smsImpossible = o.optBoolean("sms_impossible"),
        cancelled = o.optBoolean("cancelled"),
        attended = o.optBoolean("attended"),
        refused = o.optBoolean("refused"),
        keyBad = o.optBoolean("key_bad"),
        askedAt = o.optLong("asked_at"),
        reportTriedAt = o.optLong("report_tried_at"),
        smsOnly = o.optBoolean("sms_only"),
        smsFrom = o.optLong("sms_from", o.optLong("pressed_at")),
        noSession = o.optBoolean("no_session"),
    ).let { p ->
        val t = PanicLaneRule.tally(p, now)
        p.copy(smsUnreported = o.has("sms") && t.telling && o.optString("sms_reported") != smsCount(t))
    }

    /** Pánicos de [owner] que el carril no pudo mandar con la llave y la app debe mandar con la sesión. */
    fun needingApp(c: Context, owner: String, now: Long = System.currentTimeMillis()): List<JSONObject> =
        all(c).filter { it.optString("owner") == owner && PanicLaneRule.needsApp(rule(it, now), now) }

    /**
     * SMS que pidió la app y que pueden seguir saliendo o les falta decir su cuenta. El teléfono los lleva aunque la app se
     * cierre, pero no puede preguntar si ya atienden el pánico: al abrirse, la app los retoma (PanicLane.resumeSms).
     */
    fun smsForApp(c: Context, now: Long = System.currentTimeMillis()): List<JSONObject> = all(c).filter {
        it.optBoolean("sms_only") && !it.optBoolean("refused") &&
            now - it.optLong("sms_from") <= PanicLaneRule.FAST_MS + PanicLaneRule.UNATTENDED_MS
    }

    /** Queda algo por hacer con algún pánico. */
    fun hasWork(c: Context, now: Long = System.currentTimeMillis()): Boolean =
        all(c).any { PanicLaneRule.next(rule(it, now), now, online = true) != PanicLaneRule.Step.DONE }
}
