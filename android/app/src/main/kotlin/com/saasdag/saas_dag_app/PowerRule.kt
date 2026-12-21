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
 *   app_cerrada     el teléfono cerró la app (no se apagó).
 * Sin nada de Android: se prueba sola (PowerRuleTest).
 */
object PowerRule {
    /** Con esta batería o menos, un apagado avisado cuenta como "se quedó sin batería". */
    const val LOW = 5

    /** [from] = desde cuándo dejó de reportar; [battery] = la que tenía en ese momento (-1 = no se supo). */
    data class Report(val reason: String, val from: Long, val battery: Int, val fails: Int = 0)

    /**
     * El teléfono se reinició. [offAt] > 0 = Android avisó el apagado a esa hora, con [offBattery]. Si no avisó,
     * [lastTick] es la última vuelta del reloj del servicio antes de apagarse, con [lastBattery].
     * Un aviso de apagado anterior a la última vuelta no es de este apagado (el teléfono siguió vivo): no cuenta.
     */
    fun afterBoot(offAt: Long, offBattery: Int, lastTick: Long, lastBattery: Int): Report? = when {
        offAt > 0L && offAt >= lastTick - 60_000L ->
            Report(if (offBattery in 0..LOW) "sin_bateria" else "apagado_a_mano", offAt, offBattery)
        lastTick > 0L -> Report("apagado_brusco", lastTick, lastBattery)
        else -> null
    }

    /** Encendido pero sin poder enviar desde [failSince]. Menos de [minMs] no es un corte: es un envío que falló. */
    fun offline(failSince: Long, fails: Int, airplane: Boolean, battery: Int, now: Long, minMs: Long): Report? =
        if (failSince <= 0L || now - failSince < minMs) null
        else Report(if (airplane) "modo_avion" else "sin_internet", failSince, battery, fails)

    /** El teléfono cerró la app desde [from] (lo decide BeatStore.markGap). */
    fun appClosed(from: Long, battery: Int): Report = Report("app_cerrada", from, battery)
}
