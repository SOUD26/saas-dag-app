package com.saasdag.saas_dag_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Los mismos tiempos que usa el servicio: latido cada 3 min, confirmar a los 2,5 min, racha viva 4,5 min. */
class NoDutyRuleTest {
    private val confirm = 150_000L
    private val fresh = 270_000L
    private val min = 60_000L
    private val t0 = 1_800_000_000_000L

    @Test
    fun unaSolaRespuestaNoApaga() {
        val (s, ended) = NoDutyRule.next(NoDutyRule.NONE, t0, confirm, fresh)
        assertFalse(ended)
        assertEquals(NoDutyRule.State(t0, t0), s)
    }

    @Test
    fun dosSeguidasAUnaVueltaApagan() {
        val (s1, _) = NoDutyRule.next(NoDutyRule.NONE, t0, confirm, fresh)
        val (_, ended) = NoDutyRule.next(s1, t0 + 3 * min, confirm, fresh)
        assertTrue(ended)
    }

    @Test
    fun dosMuyJuntasNoApaganPeroLaTerceraSi() {
        val (s1, _) = NoDutyRule.next(NoDutyRule.NONE, t0, confirm, fresh)
        val (s2, e2) = NoDutyRule.next(s1, t0 + 20_000L, confirm, fresh) // "latido ya" pedido por la app
        assertFalse(e2)
        val (_, e3) = NoDutyRule.next(s2, t0 + 3 * min, confirm, fresh)
        assertTrue(e3)
    }

    /** La falla F3 del revisor: carrera al iniciar turno + 1 h sin señal + UNA respuesta = no se apaga. */
    @Test
    fun unaViejaYUnaSolaDespuesDeUnaHoraSinSenalNoApaga() {
        val (s1, _) = NoDutyRule.next(NoDutyRule.NONE, t0, confirm, fresh)
        val (s2, ended) = NoDutyRule.next(s1, t0 + 60 * min, confirm, fresh)
        assertFalse(ended)
        assertEquals(NoDutyRule.State(t0 + 60 * min, t0 + 60 * min), s2) // la cuenta empezó de nuevo
        val (_, e3) = NoDutyRule.next(s2, t0 + 63 * min, confirm, fresh)
        assertTrue(e3) // y si se repite enseguida, sí
    }

    @Test
    fun relojMovidoHaciaAtrasEmpiezaDeNuevo() {
        val (s1, _) = NoDutyRule.next(NoDutyRule.NONE, t0, confirm, fresh)
        val (s2, ended) = NoDutyRule.next(s1, t0 - 10 * min, confirm, fresh)
        assertFalse(ended)
        assertEquals(NoDutyRule.State(t0 - 10 * min, t0 - 10 * min), s2)
    }
}
