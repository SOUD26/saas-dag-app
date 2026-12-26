package com.saasdag.saas_dag_app

import android.content.ContentValues
import android.content.Context
import android.content.SharedPreferences
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.os.SystemClock
import org.json.JSONObject
import java.util.UUID

/**
 * Lo que el recorrido recuerda aunque Android cierre la app: las lecturas por mandar, cada una con el guarda que la caminó, la
 * última orden de la base, y la llave y el aviso aceptado de cada guarda que usó este teléfono.
 * En un teléfono compartido lo de cada uno sale con SU llave; si ya no vale, espera a que él vuelva a entrar.
 * Archivos propios, que no viajan en las copias de Google (res/xml).
 */
object TrackStore {
    private const val FILE = "saasdag_track"
    private const val DB = "saasdag_track.db"

    class Read(val n: Long, val id: String, val at: Long, val up: Long, val boot: Int, val goodAt: Long, val fix: TrackRule.Fix?,
               val mocked: Boolean, val net: String, val bars: Int?, val carrier: String?)

    @Volatile private var helper: SQLiteOpenHelper? = null

    @Synchronized
    private fun db(c: Context): SQLiteDatabase =
        (helper ?: object : SQLiteOpenHelper(c.applicationContext, DB, null, 1) {
            override fun onCreate(db: SQLiteDatabase) {
                db.execSQL("create table reads (n integer primary key autoincrement, id text not null, owner text not null, at integer not null, " +
                    "up integer not null, boot integer not null, good_at integer not null, lat real, lng real, acc real, mocked integer not null, " +
                    "net text not null, bars integer, carrier text, tried integer)")
                db.execSQL("create index reads_owner on reads (owner, n)")
            }
            override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {}
        }.also { helper = it }).writableDatabase

    private fun p(c: Context): SharedPreferences = c.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE)

    // ---------- Quién ----------

    /** Entró un guarda en este teléfono. Su llave se guarda con su nombre: con ella saldrá lo suyo, también después de entregar. */
    fun configure(c: Context, owner: String, ticket: String) {
        p(c).edit().putString("owner", owner).putString("ticket:$owner", ticket).remove("bad:$owner").apply()
    }

    /** Quien usa este teléfono, o el último que lo usó. */
    fun owner(c: Context): String? = p(c).getString("owner", null)
    fun ticket(c: Context, owner: String): String? = if (p(c).getBoolean("bad:$owner", false)) null else p(c).getString("ticket:$owner", null)

    /** La base rechazó la llave: lo suyo espera a que él entre otra vez. */
    fun refused(c: Context, owner: String) { p(c).edit().putBoolean("bad:$owner", true).apply() }

    /** Quienes tienen lecturas por mandar. */
    fun owners(c: Context): List<String> = db(c).rawQuery("select distinct owner from reads order by owner", null).use { r ->
        generateSequence { if (r.moveToNext()) r.getString(0) else null }.toList()
    }

    /** La llave de quien ya no usa el teléfono y no tiene nada por mandar no se guarda de más. */
    fun forgetKeys(c: Context) {
        val keep = owners(c) + listOfNotNull(owner(c))
        val e = p(c).edit()
        for (k in p(c).all.keys) if ((k.startsWith("ticket:") || k.startsWith("bad:")) && k.substringAfter(':') !in keep) e.remove(k)
        e.apply()
    }

    // ---------- El aviso ----------

    fun accepted(c: Context, owner: String): Int = p(c).getInt("notice:$owner", 0)
    fun accept(c: Context, owner: String, version: Int) { p(c).edit().putInt("notice:$owner", version).apply() }
    fun asked(c: Context, version: Int) { p(c).edit().putInt("asked", version).apply() }

    /** La versión del aviso que la base pide y este guarda no ha aceptado. 0 = nada que mostrar. */
    fun noticeFor(c: Context, owner: String): Int = p(c).getInt("asked", 0).let { if (order(c, owner)?.mode == "aviso" && it > accepted(c, owner)) it else 0 }

    // ---------- La orden ----------

    /** La última orden que recibió ESE guarda. La de otro que usó este teléfono no vale para él. */
    fun order(c: Context, owner: String): TrackRule.Order? = try {
        p(c).getString("order:$owner", null)?.let { JSONObject(it) }?.let { o ->
            TrackRule.Order(o.getString("mode"), o.getString("why"), o.getLong("asked"), o.getLong("until"), o.getInt("boot"),
                o.getLong("read"), o.getLong("send"), o.getLong("still"), o.getLong("sensor"), o.getLong("retry"), o.getLong("live"),
                o.getInt("battery"), o.getInt("queue"), o.getInt("batch"))
        }
    } catch (_: org.json.JSONException) { null } // de otra versión de la app: vale como no tener orden

    fun setOrder(c: Context, owner: String, o: TrackRule.Order) {
        p(c).edit().putString("order:$owner", JSONObject().put("mode", o.mode).put("why", o.why).put("asked", o.askedUp).put("until", o.untilUp)
            .put("boot", o.boot).put("read", o.readMs).put("send", o.sendMs).put("still", o.stillMs).put("sensor", o.noSensorMs)
            .put("retry", o.retryMs).put("live", o.liveMs).put("battery", o.batteryMin).put("queue", o.queueMax).put("batch", o.batchMax)
            .toString()).apply()
    }

    // ---------- Las lecturas ----------

    fun add(c: Context, owner: String, at: Long, up: Long, goodAt: Long, fix: TrackRule.Fix?, mocked: Boolean, net: String, bars: Int?, carrier: String?,
            o: TrackRule.Order) {
        val d = db(c)
        d.insertOrThrow("reads", null, ContentValues().apply {
            put("id", UUID.randomUUID().toString()); put("owner", owner); put("at", at); put("up", up); put("boot", BeatStore.bootCount(c))
            put("good_at", goodAt); put("lat", fix?.lat); put("lng", fix?.lng); put("acc", fix?.acc); put("mocked", if (mocked) 1 else 0)
            put("net", net); put("bars", bars); put("carrier", carrier)
        })
        val extra = TrackRule.overflow(count(c), o)
        if (extra > 0) d.execSQL("delete from reads where n in (select n from reads order by n limit $extra)")
    }

    fun count(c: Context, owner: String? = null): Int =
        db(c).rawQuery("select count(*) from reads" + if (owner == null) "" else " where owner = ?", if (owner == null) null else arrayOf(owner))
            .use { it.moveToFirst(); it.getInt(0) }

    fun batch(c: Context, owner: String, up: Long, o: TrackRule.Order): List<Read> {
        val all = db(c).rawQuery("select n, tried from reads where owner = ?", arrayOf(owner)).use { r ->
            generateSequence { if (r.moveToNext()) TrackRule.Waiting(r.getLong(0), if (r.isNull(1)) null else r.getLong(1)) else null }.toList()
        }
        val which = TrackRule.batch(all, up, o)
        if (which.isEmpty()) return emptyList()
        return db(c).rawQuery("select n, id, at, up, boot, good_at, lat, lng, acc, mocked, net, bars, carrier from reads where n in (${which.joinToString()}) order by at", null).use { r ->
            generateSequence {
                if (!r.moveToNext()) null else Read(r.getLong(0), r.getString(1), r.getLong(2), r.getLong(3), r.getInt(4), r.getLong(5),
                    if (r.isNull(6)) null else TrackRule.Fix(r.getDouble(6), r.getDouble(7), r.getDouble(8), r.getLong(3)),
                    r.getInt(9) == 1, r.getString(10), if (r.isNull(11)) null else r.getInt(11), r.getString(12))
            }.toList()
        }
    }

    /** Contestadas para siempre: se van. */
    fun remove(c: Context, ns: List<Long>) { if (ns.isNotEmpty()) db(c).execSQL("delete from reads where n in (${ns.joinToString()})") }

    /** Contestó "todavía no" (o no contestó por esa): se vuelve a mandar después. */
    fun wait(c: Context, ns: List<Long>, up: Long) { if (ns.isNotEmpty()) db(c).execSQL("update reads set tried = $up where n in (${ns.joinToString()})") }

    /** Las que la base ya no aceptaría por viejas, aunque su guarda no haya vuelto a entrar. */
    fun expire(c: Context, o: TrackRule.Order) {
        if (o.liveMs > 0) db(c).execSQL("delete from reads where at < ${System.currentTimeMillis() - o.liveMs}")
    }

    fun nowUp(): Long = SystemClock.elapsedRealtime()

    // ---------- El último envío ----------

    /** La última vez que la base contestó algo a este teléfono: hasta ahí la hora se sabía bien. */
    fun serverSeenAt(c: Context): Long = maxOf(BeatStore.lastOkAt(c), p(c).getLong("okAt", 0L))
    fun lastFailed(c: Context): Boolean = p(c).getBoolean("failed", false) || BeatStore.waiting(c)
    fun sent(c: Context, ok: Boolean) {
        p(c).edit().putBoolean("failed", !ok).also { if (ok) it.putLong("okAt", System.currentTimeMillis()) }.apply()
    }
}
