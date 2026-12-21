package com.saasdag.saas_dag_app

import android.content.Context
import android.content.SharedPreferences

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
        p(c).edit().putBoolean("active", true).putString("site", site).apply()
    }

    /** Se acabó el turno: no queda nada que mandar ni que reportar. */
    fun clearDuty(c: Context) {
        p(c).edit().putBoolean("active", false).remove("lastTick").remove("sleptFrom").remove("lastResult")
            .remove("lastOkAt").remove("lastStoredAt").remove("authBad").apply()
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
    fun setLastTick(c: Context, at: Long) { p(c).edit().putLong("lastTick", at).apply() }

    /** El servicio revivió: desde cuándo estuvo sin correr. Se manda con el siguiente latido y se borra al llegar. */
    fun sleptFrom(c: Context): Long = p(c).getLong("sleptFrom", 0L)
    fun setSleptFrom(c: Context, at: Long) { p(c).edit().putLong("sleptFrom", at).apply() }

    fun lastResult(c: Context): String? = p(c).getString("lastResult", null)
    fun lastOkAt(c: Context): Long = p(c).getLong("lastOkAt", 0L)
    fun lastStoredAt(c: Context): Long = p(c).getLong("lastStoredAt", 0L)
    fun authBad(c: Context): Boolean = p(c).getBoolean("authBad", false)

    /** El servidor contestó. [stored] = el latido contó para el turno. */
    fun delivered(c: Context, body: String, stored: Boolean, at: Long) {
        val e = p(c).edit().putString("lastResult", body).putLong("lastOkAt", at).putBoolean("authBad", false).remove("sleptFrom")
        if (stored) e.putLong("lastStoredAt", at)
        e.apply()
    }

    /** El servidor rechazó la llave (vencida, o cuenta desactivada): la app pide otra al abrirse. */
    fun refused(c: Context) { p(c).edit().putBoolean("authBad", true).apply() }
}
