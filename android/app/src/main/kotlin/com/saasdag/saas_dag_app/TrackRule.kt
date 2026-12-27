package com.saasdag.saas_dag_app

import org.json.JSONObject
import kotlin.math.asin
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Qué hace el teléfono con la orden de la base (`private.track_mode`): si sigue el camino, cada cuánto lee y qué manda.
 * Reglas puras, sin Android. AQUÍ NO SE ESCRIBE NINGÚN LÍMITE: todos llegan en la orden (`private.track_limits`), y sin una
 * orden no se guarda ni se sigue nada. Las horas son del contador "desde que encendió", que no cambia si mueven el reloj.
 */
object TrackRule {
    /** La orden, ya en el contador de este teléfono. [untilUp] = hasta cuándo sigue; [boot] = en qué encendido se recibió. */
    data class Order(
        val mode: String, val why: String, val askedUp: Long, val untilUp: Long, val boot: Int,
        val readMs: Long, val sendMs: Long, val stillMs: Long, val noSensorMs: Long, val retryMs: Long, val liveMs: Long,
        val batteryMin: Int, val queueMax: Int, val batchMax: Int,
    )

    /** Una lectura con ubicación, para saber si se movió. */
    data class Fix(val lat: Double, val lng: Double, val acc: Double, val up: Long)

    /** Una lectura que espera en el teléfono. [tried] = cuándo contestó "todavía no"; null = no se ha mandado. */
    data class Waiting(val n: Long, val tried: Long?)

    /** Lo que contestó la base. Los números que no vinieron ("apagado", "aviso") se quedan como estaban en [before]. */
    fun order(o: JSONObject, up: Long, boot: Int, before: Order?): Order {
        fun ms(k: String, old: Long?): Long = if (o.isNull(k)) old ?: 0L else (o.getDouble(k) * 1000).toLong()
        fun int(k: String, old: Int?): Int = if (o.isNull(k)) old ?: 0 else o.getInt(k)
        return Order(
            mode = o.optString("modo"), why = if (o.isNull("motivo")) "" else o.optString("motivo"),
            askedUp = up, untilUp = up + ms("por_s", null), boot = boot,
            readMs = ms("leer_s", before?.readMs), sendMs = ms("mandar_s", before?.sendMs), stillMs = ms("quieto_s", before?.stillMs),
            noSensorMs = ms("sin_sensor_s", before?.noSensorMs), retryMs = ms("reintento_s", before?.retryMs),
            liveMs = ms("vive_s", before?.liveMs), batteryMin = int("bateria_min", before?.batteryMin),
            queueMax = int("cola_max", before?.queueMax), batchMax = int("envio_max", before?.batchMax),
        )
    }

    /**
     * ¿Se guarda la posición del latido? De turno, sí. También si la base todavía no sabe que recibió el puesto: su aviso puede
     * estar en otra cola. Con el módulo apagado, sin "Entendido", o si es alguien a quien no se le sigue, no.
     */
    fun keeps(o: Order?): Boolean =
        o != null && o.queueMax > 0 && (o.mode == "seguir" || o.mode == "latido" || (o.mode == "no" && o.why == "sin_turno"))

    /** ¿Sigue el camino ahora? Solo con una orden vigente, y con carga: la que queda es para el pánico. */
    fun follows(o: Order?, up: Long, boot: Int, battery: Int, plugged: Boolean?): Boolean =
        o != null && o.mode == "seguir" && same(o, up, boot) && up < o.untilUp &&
            (plugged == true || battery !in 0..o.batteryMin)

    /** ¿El teléfono sigue encendido desde que recibió la orden? Hay teléfonos que no dicen cuántas veces se encendieron (-1). */
    private fun same(o: Order, up: Long, boot: Int): Boolean = o.boot == boot && up >= o.askedUp

    /** ¿Se le pregunta a la base en este latido? Donde no hay nada que seguir, se pregunta menos. */
    fun asks(o: Order?, up: Long, boot: Int): Boolean =
        o == null || !same(o, up, boot) || !(o.mode == "apagado" || (o.mode == "no" && o.why != "sin_turno")) || up - o.askedUp >= o.retryMs

    /**
     * Desde qué lectura está quieto: la misma mientras ninguna se aleje de ella más que la suma de los dos márgenes (el GPS baila
     * aunque el teléfono esté sobre la mesa). Una lectura sin ubicación no dice que está quieto: se empieza de nuevo.
     */
    fun anchor(before: Fix?, now: Fix?): Fix? =
        if (before == null || now == null || meters(before, now) > before.acc + now.acc) now else before

    fun still(anchor: Fix?, up: Long, o: Order): Boolean = anchor != null && up - anchor.up >= o.stillMs

    /**
     * ¿Esta ubicación es de ahora? Android puede devolver una guardada: más vieja que lo que hay entre dos lecturas no dice dónde
     * está, y se anota como "el GPS no dio ubicación". [fixUp] = cuándo la tomó el GPS.
     */
    fun fresh(fixUp: Long, up: Long, o: Order): Boolean = up - fixUp <= o.readMs

    /** En cuánto se vuelve a leer. Null = no se lee: lo despierta el sensor de movimiento, o el siguiente latido. */
    fun nextRead(o: Order, follows: Boolean, still: Boolean, sensor: Boolean): Long? = when {
        !follows -> null
        !still -> o.readMs
        sensor -> null
        else -> o.noSensorMs
    }

    /** Cuántas salen de la cola por llenarse. Salen las más viejas, nunca las nuevas. */
    fun overflow(count: Int, o: Order): Int = (count - o.queueMax).coerceAtLeast(0)

    /** Cuáles van en este envío: primero las que nunca se han mandado; después, las que esperan y ya les toca. */
    fun batch(items: List<Waiting>, up: Long, o: Order): List<Long> {
        val (again, fresh) = items.sortedBy { it.n }.partition { it.tried != null }
        // Un intento "en el futuro" es de antes de reiniciar el teléfono: el contador volvió a cero.
        val due = again.filter { val t = it.tried!!; t > up || up - t >= o.retryMs }
        return (fresh + due).take(o.batchMax).map { it.n }
    }

    /** Cómo estaba el internet. "apagado" es solo lo que se cortó a mano: no cuenta contra la zona. */
    fun net(online: Boolean, byHand: Boolean, lastFailed: Boolean): String = when {
        online && lastFailed -> "no_llega"
        online -> "con"
        byHand -> "apagado"
        else -> "sin"
    }

    fun meters(a: Fix, b: Fix): Double {
        val r = Math.PI / 180
        val h = sin((b.lat - a.lat) * r / 2).let { it * it } +
            cos(a.lat * r) * cos(b.lat * r) * sin((b.lng - a.lng) * r / 2).let { it * it }
        return 2 * 6_371_000.0 * asin(sqrt(h.coerceIn(0.0, 1.0)))
    }
}
