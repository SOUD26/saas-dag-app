package com.saasdag.saas_dag_app

import android.content.Context
import android.content.SharedPreferences
import android.os.SystemClock
import android.provider.Settings

/**
 * Lo que el servicio de turno necesita recordar aunque Android cierre la app: si hay turno, con qué llave manda
 * el latido y cuándo fue la última vuelta de su reloj. Vive en un archivo propio del teléfono (no en la sesión).
 */
object BeatStore {
    private const val FILE = "saasdag_beat"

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
        e.apply()
    }

    fun dutySince(c: Context): Long = p(c).getLong("dutySince", 0L)

    /** Se acabó el turno: no queda nada que mandar ni que reportar. */
    fun clearDuty(c: Context) {
        p(c).edit().putBoolean("active", false).remove("lastTick").remove("lastTickUp").remove("lastTickBoot")
            .remove("sleptFrom").remove("lastResult").remove("lastOkAt").remove("lastStoredAt").remove("authBad")
            .remove("dutySince").remove("noDutySince").apply()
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
            .putInt("lastTickBoot", bootCount(c)).apply()
    }

    /** Se olvida la última vuelta (el teléfono se encendió): lo que pasó antes no cuenta como "app cerrada". */
    fun forgetTick(c: Context) {
        p(c).edit().remove("lastTick").remove("lastTickUp").remove("lastTickBoot").apply()
    }

    private fun bootCount(c: Context): Int =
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
            forgetTick(c)
            return
        }
        val gap = nowUp - up
        if (gap > gapMs && sleptFrom(c) == 0L) setSleptFrom(c, System.currentTimeMillis() - gap)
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
        if (stored) e.putLong("lastStoredAt", at)
        if (stored && onDuty) e.remove("noDutySince")
        e.apply()
    }

    /** El servidor rechazó la llave (vencida, o cuenta desactivada): la app pide otra al abrirse. */
    fun refused(c: Context) { p(c).edit().putBoolean("authBad", true).apply() }

    /**
     * El servidor dijo que este teléfono ya no tiene turno (sin turno, de turno en otro teléfono, o llave rechazada).
     * Devuelve true cuando lo repite al menos [confirmMs] después de la primera vez: una sola respuesta puede ser una
     * carrera (el relevo en curso, el inicio de turno todavía en la cola). Un latido que sí cuenta borra la cuenta.
     */
    fun serverSaysNoDuty(c: Context, confirmMs: Long): Boolean {
        val now = System.currentTimeMillis()
        val since = p(c).getLong("noDutySince", 0L)
        if (since <= 0L || since > now) {
            p(c).edit().putLong("noDutySince", now).apply()
            return false
        }
        return now - since >= confirmMs
    }
}
