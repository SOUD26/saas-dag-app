package com.saasdag.saas_dag_app

/**
 * UNA regla para "por qué este teléfono dejó de reportar". Es el dato del teléfono que el servidor pone al lado de lo
 * que responde el guarda en "¿Qué pasó?" (alerta "Sin señales"). Los motivos son los mismos nombres que guarda el
 * servidor (private.power_clean):
 *   apagado_a_mano  Android avisó el apagado (o reinicio) y había batería.
 *   sin_bateria     Android avisó el apagado con la batería en [LOW] % o menos.
 *   apagado_brusco  el teléfono se reinició y Android nunca avisó: batería agotada de golpe, trabado o forzado.
 *   sin_internet    el teléfono siguió encendido y los envíos fallaron.
 *   sin_datos       igual, con los datos móviles apagados y el Wi-Fi encendido pero sin red. No acusa (hay quien trabaja
 *                   con el Wi-Fi del sitio) ni exonera: el servidor lo deja "Sin comprobar".
 *   modo_avion      igual, y alguien puso el modo avión al menos [HAND_MS], o la mitad del corte.
 *   datos_apagados  igual, pero lo que se apagó a mano fueron los datos móviles y el Wi-Fi, los dos.
 *   app_cerrada     la app se cerró con el teléfono encendido. No se sabe quién la cerró: no exonera a nadie.
 * Manda el PRIMER motivo del corte y desde cuándo hasta cuándo vale: con eso el servidor ve si explica todo el corte
 * (private.return_check). Un reinicio al final no borra el modo avión que hubo antes.
 * Sin nada de Android: se prueba sola (PowerRuleTest).
 */
object PowerRule {
    /** Con esta batería o menos, un apagado avisado cuenta como "se quedó sin batería". */
    const val LOW = 5

    /** Un corte a mano de este largo cuenta siempre, aunque el resto fuera falta de cobertura (= private.return_slack). */
    const val HAND_MS = 360_000L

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

    /** Internet cortado A MANO: [reason] modo_avion o datos_apagados, desde [from]; [ms] = cuánto lleva puesto en total; [to] = cuándo lo quitó (0 = sigue puesto). */
    data class Cut(val reason: String, val from: Long, val ms: Long, val to: Long = 0L)

    /** Qué interruptor tiene cortado el internet. `sin_datos` no es un corte a mano ([byHand]): en un teléfono que trabaja con Wi-Fi es lo normal. */
    fun switchedOff(airplane: Boolean, mobileData: Boolean, wifi: Boolean): String? = when {
        airplane -> "modo_avion"
        !mobileData && !wifi -> "datos_apagados"
        !mobileData -> "sin_datos"
        else -> null
    }

    /** ¿Ese interruptor solo se explica porque alguien quiso quedar sin internet? */
    fun byHand(off: String?): Boolean = off == "modo_avion" || off == "datos_apagados"

    /**
     * Encendido pero sin poder enviar desde [failSince]. Menos de [minMs] no es un corte: es un envío que falló.
     * El corte a mano manda si duró [HAND_MS] o explica al menos la mitad: quien ya estaba sin cobertura y pone y quita el
     * modo avión para recuperar la señal (algo común) sigue siendo "sin internet". [dataOff] = los datos estaban apagados.
     */
    fun offline(failSince: Long, fails: Int, cut: Cut?, battery: Int, now: Long, minMs: Long, dataOff: Boolean = false): Report? = when {
        failSince <= 0L || now - failSince < minMs -> null
        cut != null && (cut.ms >= HAND_MS || cut.ms * 2 >= now - failSince) -> Report(cut.reason, cut.from, battery, fails, cut.to)
        else -> Report(if (dataOff) "sin_datos" else "sin_internet", failSince, battery, fails)
    }

    /**
     * Se reinició, pero antes ya no podía enviar: el corte empezó ahí y ese es el motivo, no el apagado del final.
     * Un corte a mano que seguía puesto al apagar cuenta siempre; sin internet, solo si duró [minMs] (un envío suelto que
     * falló no es un corte).
     */
    fun beforeBoot(failSince: Long, fails: Int, cut: Cut?, battery: Int, offAt: Long, lastTick: Long, minMs: Long, dataOff: Boolean = false): Report? {
        val end = maxOf(offAt, lastTick)
        return offline(failSince, fails, cut, battery, end, if (cut != null && cut.to == 0L) 0L else minMs, dataOff)?.copy(to = end)
    }

    /** La app se cerró con el teléfono encendido desde [from] (lo decide BeatStore.markGap). */
    fun appClosed(from: Long, battery: Int): Report = Report("app_cerrada", from, battery)
}
