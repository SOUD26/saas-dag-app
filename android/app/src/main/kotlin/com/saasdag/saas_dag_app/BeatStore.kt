package com.saasdag.saas_dag_app

import android.content.Context
import android.content.SharedPreferences
import android.os.BatteryManager
import android.os.SystemClock
import android.provider.Settings
import org.json.JSONObject

/**
 * Lo que el servicio de turno necesita recordar aunque Android cierre la app: si hay turno, con qué llave manda
 * el latido y cuándo fue la última vuelta de su reloj. Vive en un archivo propio del teléfono (no en la sesión).
 */
object BeatStore {
    private const val FILE = "saasdag_beat"

    /** Menos de esto sin poder enviar no es un corte: es un envío que falló. */
    const val MIN_OFFLINE_MS = 240_000L

    private fun p(c: Context): SharedPreferences =
        c.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE)

    /** Hay un turno activo en este teléfono (lo dice la app al recibir el puesto y lo quita al entregarlo). */
    fun active(c: Context): Boolean = p(c).getBoolean("active", false)
    fun site(c: Context): String = p(c).getString("site", null) ?: "su sitio"

    fun setActive(c: Context, site: String) {
        val e = p(c).edit().putBoolean("active", true).putString("site", site)
        // Desde cuándo hay turno en este teléfono: se guarda aquí (no en la memoria del servicio, que se pierde cada
        // vez que el teléfono lo cierra) para saber cuándo un turno quedó abandonado.
        if (!active(c)) e.putLong("dutySince", System.currentTimeMillis())
        e.remove("endedAt") // encender es lo único que borra la marca
        e.apply()
    }

    fun dutySince(c: Context): Long = p(c).getLong("dutySince", 0L)

    /**
     * La marca: a qué hora el servidor apagó este servicio porque ya no hay turno. 0 = no hay marca. Con ella puesta la app
     * relee el turno antes de encender otra vez (`GuardBeat.start`). [clearDuty] no la borra: apagar no prueba nada.
     */
    fun endedAt(c: Context): Long = p(c).getLong("endedAt", 0L)

    fun markEnded(c: Context) { p(c).edit().putLong("endedAt", System.currentTimeMillis()).apply() }

    /**
     * ¿Lo último que contestó el servidor es que ya no hay turno? Una llave rechazada no lo dice. De turno en otro teléfono
     * tampoco: ese teléfono tiene que seguir preguntando para poder recibir el turno si el otro se rompe.
     */
    fun saidNoDuty(c: Context): Boolean {
        if (authBad(c)) return false
        val r = try { JSONObject(lastResult(c) ?: return false) } catch (_: Exception) { return false }
        return !r.optBoolean("other_phone", false) && (r.optBoolean("off_turn", false) || !r.optBoolean("on_post", true))
    }

    /** Se acabó el turno: no queda nada que mandar ni que reportar. */
    fun clearDuty(c: Context) {
        p(c).edit().putBoolean("active", false).remove("lastTick").remove("lastTickUp").remove("lastTickBoot")
            .remove("sleptFrom").remove("lastResult").remove("lastOkAt").remove("lastStoredAt").remove("authBad")
            .remove("dutySince").remove("noDutySince").remove("noDutyLast")
            .remove("lastTickBattery").remove("offAt").remove("offBattery").remove("power")
            .also { forgetOffline(it) }.apply()
    }

    /** Olvida el corte de internet que se venía contando. */
    private fun forgetOffline(e: SharedPreferences.Editor) {
        e.remove("failSince").remove("failCount").remove("failBattery")
            .remove("cutReason").remove("cutFrom").remove("cutMs").remove("cutOn").remove("cutTo").remove("dataOff")
    }

    /** Datos para mandar el latido sin sesión. La llave es la del teléfono (la misma del pánico sin sesión). */
    fun configure(c: Context, url: String, key: String, ticket: String, phone: String?, build: String?) {
        p(c).edit().putString("url", url).putString("key", key).putString("ticket", ticket)
            .putString("phone", phone).putString("build", build).putBoolean("authBad", false).apply()
    }

    fun unconfigure(c: Context) {
        p(c).edit().remove("ticket").apply()
    }

    fun url(c: Context): String? = p(c).getString("url", null)
    fun key(c: Context): String? = p(c).getString("key", null)
    fun ticket(c: Context): String? = p(c).getString("ticket", null)
    fun phone(c: Context): String? = p(c).getString("phone", null)
    fun build(c: Context): String? = p(c).getString("build", null)

    /** El servicio puede mandar el latido él solo. */
    fun configured(c: Context): Boolean =
        !url(c).isNullOrEmpty() && !key(c).isNullOrEmpty() && !ticket(c).isNullOrEmpty()

    /** Hora (reloj del teléfono) de la última vuelta del reloj del servicio. 0 = no ha dado ninguna en este turno. */
    fun lastTick(c: Context): Long = p(c).getLong("lastTick", 0L)

    /**
     * El reloj dio una vuelta ahora. Junto a la hora se guardan el reloj "desde que encendió" y el número de
     * encendidos del teléfono: así se distingue "la app estuvo cerrada" de "el teléfono estuvo apagado".
     */
    fun tickNow(c: Context) {
        p(c).edit().putLong("lastTick", System.currentTimeMillis()).putLong("lastTickUp", SystemClock.elapsedRealtime())
            .putInt("lastTickBoot", bootCount(c)).putInt("lastTickBattery", battery(c)).apply()
    }

    /** Se olvida la última vuelta (el teléfono se encendió): lo que pasó antes no cuenta como "app cerrada". */
    fun forgetTick(c: Context) {
        p(c).edit().remove("lastTick").remove("lastTickUp").remove("lastTickBoot").remove("lastTickBattery").apply()
    }

    /** Cuántas veces se ha encendido el teléfono. -1 = Android no lo dio. */
    fun bootCount(c: Context): Int =
        try { Settings.Global.getInt(c.contentResolver, Settings.Global.BOOT_COUNT, -1) } catch (_: Exception) { -1 }

    /**
     * UNA regla para "la app estuvo cerrada": se llama al revivir, antes de la siguiente vuelta. Si la última vuelta
     * fue hace más de [gapMs] y el teléfono NO se apagó ni reinició desde entonces, anota desde cuándo estuvo cerrada
     * (viaja con el siguiente latido). Un apagado o reinicio no se reporta: no se sabe qué pasó en ese rato y lo
     * cubre "Sin señales". Se mide con el reloj "desde que encendió", que no cambia si alguien mueve la hora.
     */
    fun markGap(c: Context, gapMs: Long) {
        val sp = p(c)
        val last = sp.getLong("lastTick", 0L)
        if (last <= 0L) return
        val up = sp.getLong("lastTickUp", -1L)
        val nowUp = SystemClock.elapsedRealtime()
        val rebooted = up < 0L || nowUp < up || sp.getInt("lastTickBoot", -1) != bootCount(c)
        if (rebooted) {
            bootReport(c)
            return
        }
        val gap = nowUp - up
        if (gap > gapMs && sleptFrom(c) == 0L) {
            val from = System.currentTimeMillis() - gap
            setSleptFrom(c, from)
            keepReport(c, PowerRule.appClosed(from, sp.getInt("lastTickBattery", -1)))
        }
    }

    // ---------- El dato del teléfono para "¿Qué pasó?" (una regla: PowerRule) ----------

    /** Batería de ahora, en %. -1 = no se pudo leer. */
    fun battery(c: Context): Int = try {
        val v = c.getSystemService(BatteryManager::class.java)?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY) ?: -1
        if (v in 0..100) v else -1
    } catch (_: Exception) { -1 }

    /** Android avisó que el teléfono se va a apagar (o reiniciar): se anota la hora y la batería de ese momento. */
    fun noteShutdown(c: Context) {
        p(c).edit().putLong("offAt", System.currentTimeMillis()).putInt("offBattery", battery(c)).commit()
    }

    /**
     * El teléfono se encendió de nuevo: deja listo por qué se apagó (viaja con el siguiente latido) y olvida la
     * última vuelta. Se puede llamar dos veces (aviso de encendido y markGap): la segunda ya no encuentra nada.
     */
    fun bootReport(c: Context) {
        val sp = p(c)
        val r = PowerRule.afterBoot(
            sp.getLong("offAt", 0L), sp.getInt("offBattery", -1), sp.getLong("lastTick", 0L), sp.getInt("lastTickBattery", -1),
            System.currentTimeMillis() - SystemClock.elapsedRealtime()
        )
        val offAt = sp.getLong("offAt", 0L)
        val lastTick = sp.getLong("lastTick", 0L)
        val before = PowerRule.beforeBoot(
            sp.getLong("failSince", 0L), sp.getInt("failCount", 0), cut(sp, maxOf(offAt, lastTick)),
            sp.getInt("failBattery", -1), offAt, lastTick, MIN_OFFLINE_MS, sp.getBoolean("dataOff", false)
        )
        sp.edit().remove("offAt").remove("offBattery").also { forgetOffline(it) }.apply()
        forgetTick(c)
        (before ?: r)?.let { keepReport(c, it) }
    }

    /** Guarda el reporte hasta que el servidor lo reciba. Si ya hay uno sin entregar, se queda el primero. */
    private fun keepReport(c: Context, r: PowerRule.Report) {
        val sp = p(c)
        if (sp.getString("power", null) != null) return
        sp.edit().putString("power", toJson(r).toString()).apply()
    }

    private fun toJson(r: PowerRule.Report): JSONObject {
        val o = JSONObject().put("v", 1).put("reason", r.reason).put("from", BeatSender.iso(r.from))
        if (r.battery in 0..100) o.put("battery", r.battery)
        if (r.to > 0L) o.put("to", BeatSender.iso(r.to))
        if (r.fails > 0) o.put("fails", r.fails)
        return o
    }

    /** Un envío no salió (sin señal). [off] = el interruptor que lo tiene cortado en este momento (PowerRule.switchedOff). */
    fun sendFailed(c: Context, off: String?) {
        val sp = p(c)
        sp.edit().putInt("failCount", sp.getInt("failCount", 0) + 1).apply()
        offline(c, off)
    }

    /**
     * El teléfono está sin internet. Lo llama PhoneWatch en el momento en que se corta y cada envío que falla: anota desde
     * cuándo (solo la primera vez) y qué interruptor lo cortó. commit(): si apagan el teléfono enseguida, queda anotado.
     */
    fun offline(c: Context, off: String?) = synchronized(this) {
        val hand = off?.takeIf { PowerRule.byHand(it) }
        val sp = p(c)
        val now = System.currentTimeMillis()
        val e = sp.edit()
        if (sp.getLong("failSince", 0L) == 0L) e.putLong("failSince", now).putInt("failBattery", battery(c))
        if (off == "sin_datos") e.putBoolean("dataOff", true)
        val on = sp.getLong("cutOn", 0L)
        if (hand != null && on == 0L) {
            e.putLong("cutOn", now).remove("cutTo")
            if (sp.getString("cutReason", null) == null) e.putString("cutReason", hand).putLong("cutFrom", now)
        } else if (hand == null && on > 0L) {
            endCut(e, sp, now)
        }
        e.commit()
        Unit
    }

    /** Volvió el internet: el corte a mano terminó aquí. El reporte se queda hasta que el servidor lo reciba. */
    fun online(c: Context) = synchronized(this) {
        val sp = p(c)
        if (sp.getLong("cutOn", 0L) > 0L) sp.edit().also { endCut(it, sp, System.currentTimeMillis()) }.commit()
        Unit
    }

    /** Hay un corte de internet contado que el servidor todavía no sabe. */
    fun waiting(c: Context): Boolean = p(c).getLong("failSince", 0L) > 0L

    private fun endCut(e: SharedPreferences.Editor, sp: SharedPreferences, now: Long) {
        val on = sp.getLong("cutOn", 0L)
        e.putLong("cutMs", sp.getLong("cutMs", 0L) + (now - on).coerceAtLeast(0L)).putLong("cutTo", now).remove("cutOn")
    }

    /** El corte a mano contado hasta [now]. Quitarlo y ponerlo otra vez sin que salga ningún latido suma: es el mismo corte. */
    private fun cut(sp: SharedPreferences, now: Long): PowerRule.Cut? {
        val reason = sp.getString("cutReason", null) ?: return null
        val on = sp.getLong("cutOn", 0L)
        val ms = sp.getLong("cutMs", 0L) + if (on > 0L) (now - on).coerceAtLeast(0L) else 0L
        return PowerRule.Cut(reason, sp.getLong("cutFrom", 0L), ms, if (on > 0L) 0L else sp.getLong("cutTo", 0L))
    }

    /**
     * Lo que viaja en cada latido como `p_power`: el reporte guardado (apagado, app cerrada), o "estuve sin poder
     * enviar" si venían fallando los envíos, o solo la marca de versión cuando no hay nada que contar. El servidor
     * sabe por esa marca que a este teléfono se le puede preguntar "¿Qué pasó?".
     */
    fun power(c: Context): JSONObject {
        val sp = p(c)
        val kept = sp.getString("power", null)
        if (kept != null) {
            try { return JSONObject(kept) } catch (_: Exception) {}
        }
        val now = System.currentTimeMillis()
        val r = PowerRule.offline(
            sp.getLong("failSince", 0L), sp.getInt("failCount", 0), cut(sp, now),
            sp.getInt("failBattery", -1), now, MIN_OFFLINE_MS, sp.getBoolean("dataOff", false)
        )
        return if (r != null) toJson(r) else JSONObject().put("v", 1)
    }

    /** El servicio revivió: desde cuándo estuvo sin correr. Se manda con el siguiente latido y se borra al llegar. */
    fun sleptFrom(c: Context): Long = p(c).getLong("sleptFrom", 0L)
    fun setSleptFrom(c: Context, at: Long) { p(c).edit().putLong("sleptFrom", at).apply() }

    fun lastResult(c: Context): String? = p(c).getString("lastResult", null)
    fun lastOkAt(c: Context): Long = p(c).getLong("lastOkAt", 0L)
    fun lastStoredAt(c: Context): Long = p(c).getLong("lastStoredAt", 0L)
    fun authBad(c: Context): Boolean = p(c).getBoolean("authBad", false)

    /** El servidor contestó. [stored] = el latido contó para el turno. [onDuty] = este teléfono sigue de turno. */
    fun delivered(c: Context, body: String, stored: Boolean, onDuty: Boolean, at: Long) {
        val e = p(c).edit().putString("lastResult", body).putLong("lastOkAt", at).putBoolean("authBad", false).remove("sleptFrom")
            // El servidor ya recibió el dato del teléfono que viajaba en este latido.
            .remove("power").also { forgetOffline(it) }
        if (stored) e.putLong("lastStoredAt", at)
        if (stored && onDuty) e.remove("noDutySince").remove("noDutyLast")
        e.apply()
    }

    /** El servidor rechazó la llave (vencida, o cuenta desactivada): la app pide otra al abrirse. */
    fun refused(c: Context) { p(c).edit().putBoolean("authBad", true).apply() }

    /**
     * El servidor dijo que este teléfono ya no tiene turno (sin turno, de turno en otro teléfono, el puesto ya no es
     * suyo, o llave rechazada). Devuelve true cuando queda confirmado: dos respuestas seguidas (NoDutyRule). Un
     * latido que sí cuenta borra la racha, y una respuesta vieja (rato sin señal) no cuenta.
     */
    fun serverSaysNoDuty(c: Context, confirmMs: Long, freshMs: Long): Boolean {
        val sp = p(c)
        val (st, ended) = NoDutyRule.next(
            NoDutyRule.State(sp.getLong("noDutySince", 0L), sp.getLong("noDutyLast", 0L)),
            System.currentTimeMillis(), confirmMs, freshMs
        )
        sp.edit().putLong("noDutySince", st.since).putLong("noDutyLast", st.last).apply()
        return ended
    }
}
