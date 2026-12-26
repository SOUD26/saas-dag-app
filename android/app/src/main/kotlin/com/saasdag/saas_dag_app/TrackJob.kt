package com.saasdag.saas_dag_app

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.atomic.AtomicReference

/** Manda las lecturas que hay en el teléfono, cada una con la llave de quien la caminó. No lee el GPS. */
object TrackSender {
    /** Límite TOTAL de un envío, incluida la búsqueda del nombre del servidor (que no respeta los otros límites). */
    private const val POST_LIMIT_MS = 25_000L

    /** Primero lo de [asking] (aunque no tenga nada: la respuesta trae la orden) y después lo que dejaron otros guardas. */
    @Synchronized
    fun all(c: Context, asking: String?) {
        if (asking != null && !one(c, asking, asks = true)) return
        for (owner in TrackStore.owners(c)) if (owner != asking && !one(c, owner, asks = false)) return
        TrackStore.forgetKeys(c)
    }

    /** False = no hay cómo llegar a la base: con los demás pasaría lo mismo. */
    private fun one(c: Context, owner: String, asks: Boolean): Boolean {
        var first = asks
        while (true) {
            val key = TrackStore.ticket(c, owner) ?: return true // su llave ya no vale: espera a que él entre
            val o = TrackStore.order(c, owner)
            if (o != null) TrackStore.expire(c, o)
            val reads = if (o == null) emptyList() else TrackStore.batch(c, owner, TrackStore.nowUp(), o)
            if (reads.isEmpty() && !first) return true
            first = false
            val (code, text) = post(c, body(c, owner, key, reads))
            val arrived = code in 200..499 && code != 408 && code != 429
            TrackStore.sent(c, arrived)
            if (!arrived) return false
            if (code == 401 || code == 403) { TrackStore.refused(c, owner); return true }
            // No aceptó el envío entero: reintentarlo enseguida no lo arregla. Espera su turno como las demás que esperan.
            if (code !in 200..299) { TrackStore.wait(c, reads.map { it.n }, TrackStore.nowUp()); return true }
            answer(c, owner, JSONObject(text), reads)
        }
    }

    private fun body(c: Context, owner: String, key: String, reads: List<TrackStore.Read>): JSONObject {
        val up = TrackStore.nowUp()
        val boot = BeatStore.bootCount(c)
        val all = JSONArray()
        for (r in reads) all.put(JSONObject().put("id", r.id).put("at", BeatSender.iso(r.at))
            // Cuánto pasó de verdad, aunque hayan movido el reloj. Si el teléfono se reinició, no se sabe (lib/phone_clock.dart).
            .put("age_s", if (r.boot == boot && boot >= 0 && up >= r.up) (up - r.up) / 1000 else JSONObject.NULL)
            .put("good_at", if (r.goodAt > 0) BeatSender.iso(r.goodAt) else JSONObject.NULL)
            .put("lat", r.fix?.lat ?: JSONObject.NULL).put("lng", r.fix?.lng ?: JSONObject.NULL).put("acc", r.fix?.acc ?: JSONObject.NULL)
            .put("mocked", r.mocked).put("net", r.net).put("bars", r.bars ?: JSONObject.NULL).put("carrier", r.carrier ?: JSONObject.NULL))
        return JSONObject().put("p_ticket", key).put("p_notice", TrackStore.accepted(c, owner)).put("p_reads", all)
            .put("p_sent", BeatSender.iso(System.currentTimeMillis()))
    }

    private fun answer(c: Context, owner: String, o: JSONObject, reads: List<TrackStore.Read>) {
        val up = TrackStore.nowUp()
        val says = o.getJSONObject("lecturas")
        val (gone, wait) = reads.partition { says.optString(it.id) == "guardada" || says.optString(it.id) == "descartada" }
        TrackStore.remove(c, gone.map { it.n })
        TrackStore.wait(c, wait.map { it.n }, up)
        if (!o.isNull("aviso")) TrackStore.asked(c, o.getInt("aviso"))
        TrackStore.setOrder(c, owner, TrackRule.order(o.getJSONObject("orden"), up, BeatStore.bootCount(c), TrackStore.order(c, owner)))
    }

    /** El código de la respuesta y su texto. 0 = no llegó. */
    private fun post(c: Context, body: JSONObject): Pair<Int, String> {
        val url = BeatStore.url(c) ?: return 0 to ""
        val key = BeatStore.key(c) ?: return 0 to ""
        val conn = AtomicReference<HttpURLConnection?>(null)
        val out = AtomicReference(0 to "")
        val t = Thread {
            try {
                val h = URL("$url/rest/v1/rpc/guard_track_send").openConnection() as HttpURLConnection
                conn.set(h)
                h.connectTimeout = 10_000
                h.readTimeout = 10_000
                h.requestMethod = "POST"
                h.doOutput = true
                h.setRequestProperty("apikey", key)
                h.setRequestProperty("Content-Type", "application/json")
                h.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
                val code = h.responseCode
                out.set(code to if (code in 200..299) h.inputStream.bufferedReader().use { it.readText() } else "")
            } catch (e: IOException) {
                Log.i("saasdag", "Recorrido sin enviar: ${e.javaClass.simpleName}") // sin señal: se queda en la cola
            } finally {
                conn.get()?.disconnect()
            }
        }.apply { isDaemon = true; start() }
        t.join(POST_LIMIT_MS)
        if (t.isAlive) {
            conn.get()?.disconnect()
            return 0 to ""
        }
        return out.get()
    }
}

/**
 * Lo que quedó por mandar cuando se entregó el puesto. Android lo despierta cuando hay internet: manda y se apaga. No lee el GPS, y no
 * existe si no hay nada por mandar.
 */
class TrackJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        val c = applicationContext
        Thread {
            try {
                TrackSender.all(c, null)
            } catch (e: Exception) {
                Log.e("saasdag", "Recorrido pendiente: ${e.javaClass.simpleName}", e)
            }
            jobFinished(params, false)
            schedule(c, again = true)
        }.start()
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean = true

    companion object {
        private const val ID = 7120

        /** Deja puesto el siguiente envío, si hay algo por mandar. [again] = acaba de intentarlo: espera antes de otra vuelta. */
        fun schedule(c: Context, again: Boolean = false) {
            val jobs = c.getSystemService(JobScheduler::class.java) ?: return
            val owner = TrackStore.owners(c).firstOrNull()
            val o = owner?.let { TrackStore.order(c, it) }
            if (o == null) { jobs.cancel(ID); return }
            TrackStore.expire(c, o)
            val waits = TrackStore.owners(c)
            if (waits.isEmpty()) { jobs.cancel(ID); return }
            val b = JobInfo.Builder(ID, ComponentName(c, TrackJob::class.java)).setPersisted(true)
            // Con una llave que ya no vale no hay nada que mandar hasta que él entre: solo falta borrarlas cuando venzan.
            if (waits.none { TrackStore.ticket(c, it) != null }) b.setMinimumLatency(o.liveMs)
            else b.setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setMinimumLatency(if (again) o.retryMs else 0L)
            jobs.schedule(b.build())
        }
    }
}
