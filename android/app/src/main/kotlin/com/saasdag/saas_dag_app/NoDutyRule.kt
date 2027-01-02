package com.saasdag.saas_dag_app

/**
 * UNA regla para "el servidor confirmó que este teléfono ya no tiene turno" (con eso el servicio de turno se apaga
 * solo). Una sola respuesta no basta: puede ser una carrera (el relevo en curso, el inicio de turno todavía en la
 * cola). Se confirma con dos respuestas SEGUIDAS: la anterior tiene que ser reciente (a lo más [freshMs], vuelta y
 * media del reloj) y entre la primera de la racha y esta tienen que haber pasado al menos [confirmMs].
 * Un "no hay turno" viejo no cuenta: tras un rato sin señal (o sin correr) la cuenta empieza de nuevo.
 * Sin nada de Android: se prueba sola (NoDutyRuleTest).
 */
object NoDutyRule {
    /** [since] = primera respuesta "no hay turno" de la racha; [last] = la más reciente. 0 = no hay racha. */
    data class State(val since: Long, val last: Long)

    val NONE = State(0L, 0L)

    /** Llegó otro "no hay turno" a la hora [now]. Devuelve la racha nueva y si ya quedó confirmado. */
    fun next(prev: State, now: Long, confirmMs: Long, freshMs: Long): Pair<State, Boolean> {
        val streak = prev.since > 0L && prev.last >= prev.since && prev.last <= now && now - prev.last <= freshMs
        if (!streak) return State(now, now) to false
        return State(prev.since, now) to (now - prev.since >= confirmMs)
    }
}
