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

    /** La app entrega la llave del teléfono y la dirección del servidor cuando el guarda entra. */
    fun configure(c: Context, url: String, key: String, ticket: String) {
        p(c).edit().putString("url", url).putString("key", key).putString("ticket", ticket).apply()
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

    // ---------- Los pánicos ----------

    @Synchronized
    fun all(c: Context): List<JSONObject> = try {
        val a = JSONArray(p(c).getString("items", "[]"))
        (0 until a.length()).map { a.getJSONObject(it) }
    } catch (_: Exception) { emptyList() }

    @Synchronized
    private fun save(c: Context, items: List<JSONObject>) {
        // commit (no apply): un pánico presionado tiene que quedar en el disco antes de seguir.
        p(c).edit().putString("items", JSONArray(items.takeLast(KEEP)).toString()).commit()
    }

    fun get(c: Context, id: String): JSONObject? = all(c).firstOrNull { it.optString("id") == id }

    /** Pánico nuevo. Si el mismo id ya estaba, no se duplica. */
    @Synchronized
    fun add(c: Context, o: JSONObject) {
        val items = all(c)
        if (items.any { it.optString("id") == o.optString("id") }) return
        save(c, items + o)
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

    fun rule(o: JSONObject) = PanicLaneRule.P(
        pressedAt = o.optLong("pressed_at"),
        sentAt = o.optLong("sent_at"),
        triedAt = o.optLong("tried_at"),
        smsAt = o.optLong("sms_at"),
        smsTriedAt = o.optLong("sms_tried_at"),
        smsImpossible = o.optBoolean("sms_impossible"),
        cancelled = o.optBoolean("cancelled"),
        attended = o.optBoolean("attended"),
        refused = o.optBoolean("refused"),
        keyBad = o.optBoolean("key_bad"),
        askedAt = o.optLong("asked_at"),
    )

    /** Queda algo por hacer con algún pánico. */
    fun hasWork(c: Context, now: Long = System.currentTimeMillis()): Boolean =
        all(c).any { PanicLaneRule.next(rule(it), now, online = true) != PanicLaneRule.Step.DONE }
}
