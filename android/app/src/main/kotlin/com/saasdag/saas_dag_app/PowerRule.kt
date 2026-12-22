package com.saasdag.saas_dag_app

/**
 * UNA regla para "por qué este teléfono dejó de reportar". Es el dato del teléfono que el servidor pone al lado de lo
 * que responde el guarda en "¿Qué pasó?" (alerta "Sin señales"). Los motivos son los mismos nombres que guarda el
 * servidor (private.power_clean):
 *   apagado_a_mano  Android avisó el apagado (o reinicio) y había batería.
 *   sin_bateria     Android avisó el apagado con la batería en [LOW] % o menos.
 *   apagado_brusco  el teléfono se reinició y Android nunca avisó: batería agotada de golpe, trabado o forzado.
 *   sin_internet    el teléfono siguió encendido y los envíos fallaron.
 *   modo_avion      igual, y en algún intento el modo avión estaba puesto.
 *   app_cerrada     la app se cerró con el teléfono encendido. No se sabe quién la cerró: no exonera a nadie.
 * Manda el PRIMER motivo del corte y desde cuándo hasta cuándo vale: con eso el servidor ve si explica todo el corte
 * (private.return_check). Un reinicio al final no borra el modo avión que hubo antes.
 * Sin nada de Android: se prueba sola (PowerRuleTest).
 */
object PowerRule {
    /** Con esta batería o menos, un apagado avisado cuenta como "se quedó sin batería". */
    const val LOW = 5

    /** [from] = desde cuándo dejó de reportar; [to] = hasta cuándo vale el motivo (0 = hasta que volvió); [battery] = la que tenía en ese momento (-1 = no se supo). */
    data class Report(val reason: String, val from: Long, val battery: Int, val fails: Int = 0, val to: Long = 0L)

    /**
     * El teléfono se reinició. [offAt] > 0 = Android avisó el apagado a esa hora, con [offBattery]. Si no avisó,
     * [lastTick] es la última vuelta del reloj del servicio antes de apagarse, con [lastBattery].
     * Un aviso de apagado anterior a la última vuelta no es de este apagado (el teléfono siguió vivo): no cuenta.
     * [bootAt] = cuándo encendió: lo que siguió sin reportar después de encender no lo explica el apagado.
     */
    fun afterBoot(offAt: Long, offBattery: Int, lastTick: Long, lastBattery: Int, bootAt: Long): Report? = when {
        offAt > 0L && offAt >= lastTick - 60_000L ->
            Report(if (offBattery in 0..LOW) "sin_bateria" else "apagado_a_mano", offAt, offBattery, to = bootAt)
        lastTick > 0L -> Report("apagado_brusco", lastTick, lastBattery, to = bootAt)
        else -> null
    }

    /** Encendido pero sin poder enviar desde [failSince]. Menos de [minMs] no es un corte: es un envío que falló. */
    fun offline(failSince: Long, fails: Int, airplane: Boolean, battery: Int, now: Long, minMs: Long): Report? =
        if (failSince <= 0L || now - failSince < minMs) null
        else Report(if (airplane) "modo_avion" else "sin_internet", failSince, battery, fails)

    /**
     * Se reinició, pero antes ya no podía enviar: el corte empezó ahí y ese es el motivo, no el apagado del final.
     * El modo avión cuenta siempre; sin internet, solo si duró [minMs] (un envío suelto que falló no es un corte).
     */
    fun beforeBoot(failSince: Long, fails: Int, airplane: Boolean, battery: Int, offAt: Long, lastTick: Long, minMs: Long): Report? {
        val end = maxOf(offAt, lastTick)
        return offline(failSince, fails, airplane, battery, end, if (airplane) 0L else minMs)?.copy(to = end)
    }

    /** La app se cerró con el teléfono encendido desde [from] (lo decide BeatStore.markGap). */
    fun appClosed(from: Long, battery: Int): Report = Report("app_cerrada", from, battery)
}
