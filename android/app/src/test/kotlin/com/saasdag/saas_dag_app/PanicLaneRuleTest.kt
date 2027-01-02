package com.saasdag.saas_dag_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import com.saasdag.saas_dag_app.PanicLaneRule.P
import com.saasdag.saas_dag_app.PanicLaneRule.Sms
import com.saasdag.saas_dag_app.PanicLaneRule.SmsState
import com.saasdag.saas_dag_app.PanicLaneRule.Step

/** El carril propio del pánico: reintento cada 10 s, SMS a los 12 s (o ya, sin internet), y a los 2 min sin atender. */
class PanicLaneRuleTest {
    private val t0 = 1_800_000_000_000L
    private val s = 1_000L

    @Test
    fun reciénPresionadoSeEnvíaYa() {
        assertEquals(Step.SEND, PanicLaneRule.next(P(t0), t0, online = true))
    }

    @Test
    fun seReintentaCadaDiezSegundosNoCada45() {
        val p = P(t0, triedAt = t0)
        assertEquals(Step.WAIT, PanicLaneRule.next(p, t0 + 9 * s, true))
        assertEquals(Step.SEND, PanicLaneRule.next(p, t0 + 10 * s, true))
    }

    @Test
    fun sinInternetElSmsSaleDeInmediato() {
        assertEquals(Step.SMS_NOT_RECEIVED, PanicLaneRule.next(P(t0), t0 + 1 * s, online = false))
    }

    @Test
    fun conInternetQueNoRespondeElSmsSaleALos12sNoALos28() {
        val p = P(t0, triedAt = t0 + 10 * s)
        assertEquals(Step.WAIT, PanicLaneRule.next(p, t0 + 11 * s, true))
        assertEquals(Step.SMS_NOT_RECEIVED, PanicLaneRule.next(p, t0 + 12 * s, true))
    }

    private fun sms(st: SmsState, at: Long) = Sms(st, at, 1)
    private val ok = sms(SmsState.OK, t0 + 12 * s)

    @Test
    fun alQueNoSalióSeLeRepiteYAlConfirmadoNo() {
        val p = P(t0, triedAt = t0 + 20 * s, sms = listOf(ok, sms(SmsState.NO_LINE, t0 + 12 * s)))
        assertEquals(Step.WAIT, PanicLaneRule.next(p, t0 + 21 * s, true))
        assertEquals(Step.SMS_NOT_RECEIVED, PanicLaneRule.next(p, t0 + 22 * s, true))
        val todos = p.copy(sms = listOf(ok, ok))
        assertEquals(Step.WAIT, PanicLaneRule.next(todos, t0 + 25 * s, true))
        assertEquals(Step.SEND, PanicLaneRule.next(todos, t0 + 30 * s, true))
    }

    @Test
    fun faltarLaConfirmaciónNoEsMotivoParaRepetir() {
        // Los SMS siempre han llegado; lo que fallaba era la cuenta (Isaac, 2026-12-22). Un solo SMS por número.
        val p = P(t0, triedAt = t0, sms = listOf(ok, sms(SmsState.FAIL, t0), sms(SmsState.WAIT, t0), sms(SmsState.REJECTED, t0)))
        for (sec in 1..700) {
            assertFalse("a los $sec s", PanicLaneRule.next(p, t0 + sec * s, false) == Step.SMS_NOT_RECEIVED)
            assertFalse("a los $sec s", PanicLaneRule.next(p.copy(sentAt = t0), t0 + sec * s, false) == Step.SMS_UNATTENDED)
        }
        val t = PanicLaneRule.tally(p, t0 + 100 * s)
        assertEquals(listOf(1, 3, 1), listOf(t.confirmed, t.sent, t.missing)) // el que Android no aceptó no salió
    }

    @Test
    fun sinLíneaSeInsisteHastaDiezMinutosOHastaQueAtiendan() {
        // Revisión del PR 191 (F3): si nadie lo recibió, nunca se insiste menos que antes (cada 10 s).
        var p = P(t0, triedAt = t0)
        val veces = mutableListOf<Int>()
        for (sec in 0..700) {
            val now = t0 + sec * s
            if (PanicLaneRule.next(p, now, online = false) != Step.SMS_NOT_RECEIVED) continue
            p = p.copy(sms = p.sms.ifEmpty { List(3) { Sms() } }
                .map { PanicLaneRule.smsAnswered(PanicLaneRule.smsHanding(it, now), it.attempt + 1, SmsState.NO_LINE) })
            veces.add(sec)
        }
        assertEquals((0..600 step 10).toList(), veces)
        // Ya recibido por el servidor: antes de mandar los que faltan se pregunta si ya atienden.
        val q = p.copy(sentAt = t0 + 14 * s, sms = listOf(ok, sms(SmsState.NO_LINE, t0 + 12 * s)))
        assertEquals(Step.ASK, PanicLaneRule.next(q.copy(askedAt = t0 + 15 * s), t0 + 42 * s, true))
        assertEquals(Step.SMS_UNATTENDED, PanicLaneRule.next(q.copy(askedAt = t0 + 35 * s), t0 + 42 * s, true))
        assertEquals(Step.DONE, PanicLaneRule.next(q.copy(attended = true), t0 + 200 * s, true))
    }

    @Test
    fun conMuchosNúmerosYSinLíneaNoPasaDeVeinteSmsPorMinuto() {
        // Android frena a la app que manda 30 en un minuto, y entonces no saldría ninguno.
        for (n in listOf(1, 3, 5, 12, 40)) {
            val x = Sms(SmsState.NO_LINE, t0, 1)
            val every = (1..600).first { PanicLaneRule.smsDue(x, n, t0 + it * s) }
            assertTrue("$n números cada $every s", n * 60.0 / every <= 20.0)
        }
    }

    @Test
    fun laRespuestaTardíaDeUnIntentoViejo() {
        val dos = PanicLaneRule.smsHanded(PanicLaneRule.smsHanding(PanicLaneRule.smsHanding(Sms(), t0), t0 + 30 * s), 2)
        // El error del primero (a los 66 s) no dice nada del segundo, que sigue saliendo.
        assertEquals(SmsState.WAIT, PanicLaneRule.smsAnswered(dos, 1, SmsState.FAIL).state)
        assertEquals(SmsState.FAIL, PanicLaneRule.smsAnswered(dos, 2, SmsState.FAIL).state)
        // Un "sí" vale venga de cuál venga, y un error posterior no lo borra.
        val si = PanicLaneRule.smsAnswered(dos, 1, SmsState.OK)
        assertEquals(SmsState.OK, si.state)
        assertEquals(SmsState.OK, PanicLaneRule.smsAnswered(si, 2, SmsState.FAIL).state)
    }

    @Test
    fun aunConSmsEnviadoElPánicoSigueIntentandoLlegarAlServidor() {
        val p = P(t0, triedAt = t0, sms = listOf(ok))
        assertEquals(Step.SEND, PanicLaneRule.next(p, t0 + 10 * s, false))
    }

    @Test
    fun laCuentaSeLeDiceAlCasoAntesDeTerminar() {
        val p = P(t0, sentAt = t0 + 14 * s, attended = true, sms = listOf(ok), smsUnreported = true)
        assertEquals(Step.REPORT, PanicLaneRule.next(p, t0 + 30 * s, true))
        assertEquals(Step.WAIT, PanicLaneRule.next(p.copy(reportTriedAt = t0 + 30 * s), t0 + 35 * s, true))
        assertEquals(Step.DONE, PanicLaneRule.next(p.copy(smsUnreported = false), t0 + 35 * s, true))
        // Nadie ha confirmado y todavía puede resultar "sin línea": no se le dice al caso que salió.
        val saliendo = listOf(sms(SmsState.WAIT, t0 + 12 * s))
        assertFalse(PanicLaneRule.tally(P(t0, sms = saliendo), t0 + 30 * s).telling)
        assertTrue(PanicLaneRule.tally(P(t0, sms = saliendo), t0 + 103 * s).telling)
        assertEquals(Step.WAIT, PanicLaneRule.next(P(t0, sentAt = t0 + 14 * s, askedAt = t0 + 29 * s, sms = saliendo), t0 + 30 * s, true))
        // Señal que vuelve a las 2 horas: el caso también se entera de los SMS que ya habían salido.
        assertEquals(Step.REPORT, PanicLaneRule.next(p.copy(sentAt = t0 + 7200 * s), t0 + 7201 * s, true))
    }

    @Test
    fun laCuentaNoCallaANadieYNoCuentaLosQueTodavíaPuedenResultarSinLínea() {
        fun t(vararg l: Sms, at: Long = 20 * s) = PanicLaneRule.tally(P(t0, sms = l.toList()), t0 + at)
        val saliendo = sms(SmsState.WAIT, t0 + 12 * s)
        val sinLínea = sms(SmsState.NO_LINE, t0 + 12 * s)
        // Antes esto decía "enviado a 3" y después eran menos (nota M2 del PR 191).
        val a = t(ok, saliendo, saliendo)
        assertEquals(listOf(1, 1, 2, 0), listOf(a.confirmed, a.sent, a.sending, a.missing)) // saliendo no es "no salió"
        val b = t(ok, sinLínea, sinLínea)
        assertEquals(listOf(1, 1, 2, 2), listOf(b.confirmed, b.sent, b.noLine, b.missing))
        // Al que se le repite por falta de línea sigue faltándole: la cuenta no parpadea en cada intento.
        val c = t(ok, Sms(SmsState.WAIT, t0 + 22 * s, 2), sinLínea, at = 23 * s)
        assertEquals(b.copy(rev = 0), c.copy(rev = 0))
        // La red no contestó en 90 s: pudo haber salido, cuenta como enviado sin confirmar.
        assertEquals(3, t(ok, saliendo, saliendo, at = 102 * s).sent)
        // La app murió al entregarlo a Android y nadie contestó: no se afirma que salió (nota M3).
        val m = t(ok, sms(SmsState.HANDING, t0 + 12 * s), at = 102 * s)
        assertEquals(listOf(1, 1, 0), listOf(m.sent, m.unknown, m.missing))
        // Ya lo atienden y a uno no le había llegado el turno: no se queda "saliendo" para siempre.
        val n = PanicLaneRule.tally(P(t0, sentAt = t0, attended = true, sms = listOf(ok, Sms())), t0 + 20 * s)
        assertEquals(listOf(0, 1), listOf(n.sending, n.missing))
    }

    @Test
    fun mientrasElSegundoIntentoSaleQuedaAlgoPorEsperar() {
        // Revisión del PR 201 (F1): si dice que no, la app deja de seguir el SMS: ni corrige la cuenta ni lo frena.
        val dos = Sms(SmsState.WAIT, t0 + 30 * s, 2)
        val p = P(t0, smsOnly = true, sentAt = t0 + s, sms = listOf(dos))
        assertTrue(PanicLaneRule.smsPending(p, t0 + 31 * s))
        assertTrue(PanicLaneRule.smsRetrying(p, t0 + 31 * s))
        assertTrue("también si ya atienden: falta su respuesta", PanicLaneRule.smsPending(p.copy(attended = true), t0 + 31 * s))
        // Sin respuesta se espera mientras dure el plazo del SMS (10 min), no solo los 90 s de "está saliendo".
        assertTrue(PanicLaneRule.smsPending(p, t0 + 120 * s))
        assertFalse(PanicLaneRule.smsPending(p, t0 + 601 * s))
    }

    @Test
    fun unSinLíneaQueLlegaDespuésDe90sTodavíaTieneQuienLoSiga() {
        // Menor m2 de la revisión del PR 201: a los 90 s el carril daba el SMS por terminado (borraba el número) y la app
        // del supervisor se iba. Si después la red decía "sin línea", ni se repetía de verdad ni había quien lo frenara.
        val sinRespuesta = sms(SmsState.WAIT, t0 + 12 * s)
        val tarde = t0 + 150 * s
        for (p in listOf(
            P(t0, smsOnly = true, sentAt = t0 + s, sms = listOf(ok, sinRespuesta)), // supervisor: el carril solo lleva el SMS
            P(t0, sentAt = t0 + 14 * s, askedAt = tarde, sms = listOf(ok, sinRespuesta)), // guarda con llave
        )) {
            assertEquals("ya no dice que está saliendo", listOf(2, 0), PanicLaneRule.tally(p, tarde).let { listOf(it.sent, it.sending) })
            assertTrue("pero todavía puede resultar sin línea", PanicLaneRule.smsPending(p, tarde))
            assertEquals("el carril no lo da por terminado", Step.WAIT, PanicLaneRule.next(p, tarde, true))
            // Llega el "sin línea": se repite, y quien lo sigue todavía está ahí.
            val sinLínea = p.copy(sms = listOf(ok, PanicLaneRule.smsAnswered(sinRespuesta, 1, SmsState.NO_LINE)))
            assertTrue(PanicLaneRule.smsPending(sinLínea, tarde))
            assertTrue(PanicLaneRule.next(sinLínea.copy(askedAt = 0L), tarde, false) == Step.SMS_UNATTENDED)
            assertEquals(1, PanicLaneRule.tally(sinLínea, tarde).noLine)
            // Ya lo atienden: ese "sin línea" tardío no se repite.
            assertEquals(Step.DONE, PanicLaneRule.next(sinLínea.copy(attended = true), tarde, true))
            // Atendido y todavía sin respuesta: se sigue esperando para corregir la cuenta, sin mandar nada.
            assertEquals(Step.WAIT, PanicLaneRule.next(p.copy(attended = true), tarde, true))
            // Pasado el plazo del SMS ya no se espera a nadie.
            assertFalse(PanicLaneRule.smsPending(p, t0 + 721 * s))
            assertEquals(Step.DONE, PanicLaneRule.next(p, t0 + 721 * s, true))
        }
    }

    @Test
    fun elOrdenDeLaCuentaSubeConCadaCambio() {
        val now = t0 + 200 * s
        fun rev(x: Sms, at: Long = now) = PanicLaneRule.tally(P(t0, sms = listOf(x)), at).rev
        val uno = PanicLaneRule.smsHanding(Sms(), now)
        val fallo = PanicLaneRule.smsAnswered(uno, 1, SmsState.NO_LINE)
        val dos = PanicLaneRule.smsHanding(fallo, now)
        for (camino in listOf(
            listOf(rev(Sms()), rev(uno), rev(fallo), rev(dos), rev(PanicLaneRule.smsAnswered(dos, 1, SmsState.OK))),
            listOf(rev(uno), rev(uno, now + 90 * s), rev(PanicLaneRule.smsAnswered(uno, 1, SmsState.FAIL)), rev(PanicLaneRule.smsAnswered(uno, 1, SmsState.OK))),
        )) assertEquals(camino, camino.distinct().sorted())
    }

    @Test
    fun fueUnErrorNoFrenaElPánicoPeroSíElSms() {
        val p = P(t0, cancelled = true, triedAt = t0)
        assertEquals(Step.WAIT, PanicLaneRule.next(p, t0 + 5 * s, false))
        assertEquals(Step.SEND, PanicLaneRule.next(p, t0 + 13 * s, false))
        assertEquals(Step.DONE, PanicLaneRule.next(p.copy(sentAt = t0 + 14 * s), t0 + 15 * s, true))
    }

    @Test
    fun recibidoPeroSinAtenderALosDosMinutosSaleElSms() {
        val p = P(t0, sentAt = t0 + 1 * s)
        assertEquals(Step.ASK, PanicLaneRule.next(p, t0 + 20 * s, true))
        val preguntado = p.copy(askedAt = t0 + 100 * s)
        assertEquals(Step.WAIT, PanicLaneRule.next(preguntado, t0 + 110 * s, true))
        assertEquals(Step.ASK, PanicLaneRule.next(preguntado, t0 + 120 * s, true))
        assertEquals(Step.SMS_UNATTENDED, PanicLaneRule.next(preguntado.copy(askedAt = t0 + 120 * s), t0 + 121 * s, true))
        // sin internet para preguntar: no se queda esperando, manda el SMS
        assertEquals(Step.SMS_UNATTENDED, PanicLaneRule.next(preguntado, t0 + 121 * s, false))
    }

    @Test
    fun atendidoNoMandaSms() {
        val p = P(t0, sentAt = t0 + 1 * s, attended = true)
        assertEquals(Step.DONE, PanicLaneRule.next(p, t0 + 130 * s, true))
    }

    @Test
    fun rechazadoParaSiempreNoSeReintentaNiMandaSms() {
        assertEquals(Step.DONE, PanicLaneRule.next(P(t0, refused = true), t0 + 13 * s, false))
    }

    // ---------- Un error pasajero no es un "no" (revisión del PR 188, falla 1) ----------

    /** Lo que queda guardado después de que el servidor contesta [http] con el código [code]. */
    private fun afterAnswer(p: P, http: Int, code: String): P = when (PanicLaneRule.answer(http, code)) {
        PanicLaneRule.Answer.RECEIVED -> p.copy(sentAt = p.triedAt)
        PanicLaneRule.Answer.REFUSED -> p.copy(refused = true)
        PanicLaneRule.Answer.KEY_BAD -> p.copy(keyBad = true)
        PanicLaneRule.Answer.RETRY -> p
    }

    @Test
    fun unErrorPasajeroNoFrenaElReintentoNiElSms() {
        // sin cuota, función sin publicar, bloqueo del servicio (con y sin código), tardanza, límite, base caída
        for ((http, code) in listOf(402 to "", 404 to "PGRST202", 401 to "", 403 to "", 400 to "", 408 to "", 409 to "40001",
            429 to "", 500 to "57014", 503 to "PGRST002", 504 to "")) {
            val p = afterAnswer(P(t0, triedAt = t0), http, code)
            assertEquals("$http $code reintenta", Step.SEND, PanicLaneRule.next(p, t0 + 10 * s, true))
            assertEquals("$http $code SMS a los 12 s", Step.SMS_NOT_RECEIVED,
                PanicLaneRule.next(p.copy(triedAt = t0 + 10 * s), t0 + 12 * s, true))
        }
    }

    @Test
    fun soloElRechazoDeLaBaseEsDefinitivo() {
        assertEquals(PanicLaneRule.Answer.REFUSED, PanicLaneRule.answer(400, "22023"))
        assertEquals(PanicLaneRule.Answer.KEY_BAD, PanicLaneRule.answer(401, "42501"))
        assertEquals(PanicLaneRule.Answer.RECEIVED, PanicLaneRule.answer(200, ""))
    }

    // ---------- Llave rechazada con la app cerrada (falla 3) ----------

    @Test
    fun llaveRechazadaElSmsSaleIgualYSeReintentaCadaMinuto() {
        val p = P(t0, keyBad = true, triedAt = t0)
        assertEquals(Step.WAIT, PanicLaneRule.next(p, t0 + 10 * s, true))
        assertEquals(Step.SMS_NOT_RECEIVED, PanicLaneRule.next(p, t0 + 12 * s, true))
        val conSms = p.copy(sms = listOf(ok))
        assertEquals(Step.WAIT, PanicLaneRule.next(conSms, t0 + 59 * s, true))
        assertEquals(Step.SEND, PanicLaneRule.next(conSms, t0 + 60 * s, true))
        // el tope de pánicos seguidos se libera a los 10 min: a los 11 todavía se intenta
        assertEquals(Step.SEND, PanicLaneRule.next(conSms.copy(triedAt = t0 + 600 * s), t0 + 660 * s, true))
    }

    @Test
    fun llaveRechazadaDelTodoQuedaParaLaAppNoHuérfano() {
        val p = P(t0, keyBad = true, triedAt = t0 + 900 * s, sms = listOf(ok))
        assertEquals(Step.DONE, PanicLaneRule.next(p, t0 + 961 * s, true))
        assertTrue(PanicLaneRule.needsApp(p, t0 + 961 * s))
        assertFalse(PanicLaneRule.needsApp(p.copy(sentAt = t0 + 970 * s), t0 + 971 * s))
        assertFalse(PanicLaneRule.needsApp(p.copy(refused = true), t0 + 971 * s))
        assertFalse(PanicLaneRule.needsApp(p, t0 + 13 * 3600 * s))
    }

    @Test
    fun elPánicoDeOtroGuardaNoPideAbrirLaAppAQuienNoPuedeMandarlo() {
        val t = PanicLaneRule.notice(P(t0, keyBad = true), t0 + 961 * s, "", own = false) { "14:00" }
        assertFalse(t, t.contains("abra la app"))
        assertTrue(t, t.contains("otro guarda") && t.contains("llame a su supervisor"))
    }

    /** C31 de docs/disenos/una-falla-no-borra-lo-que-ya-habia.md: sin sesión, abrir la app no basta. */
    @Test
    fun c31_llaveNoAceptadaSinSesiónPideEntrarConSuUsuario() {
        val p = P(t0, triedAt = t0, keyBad = true)
        assertEquals(
            "El pánico no ha llegado al sistema. Llame a su supervisor, o abra la app y entre con su usuario para mandarlo.",
            notice(p.copy(noSession = true), t0 + 20 * s),
        )
        assertEquals("El pánico no ha llegado al sistema: abra la app para mandarlo, o llame a su supervisor.", notice(p, t0 + 20 * s))
        // El SMS confirmado se sigue diciendo primero, y el de otro guarda sigue siendo de otro.
        assertTrue(notice(p.copy(noSession = true, sms = listOf(ok)), t0 + 20 * s).startsWith("Mensaje de texto: enviado a 1"))
        assertTrue(PanicLaneRule.notice(p.copy(noSession = true), t0 + 20 * s, "", own = false) { "14:00" }.contains("otro guarda"))
        // Lo que ya llegó, ya llegó.
        assertTrue(notice(p.copy(noSession = true, sentAt = t0 + s), t0 + 20 * s).startsWith("Pánico recibido"))
    }

    private fun notice(p: P, now: Long) = PanicLaneRule.notice(p, now, "", own = true) { "14:00" }

    @Test
    fun laNotificaciónNoDiceQueSeEnvíaSiYaNadieLoIntenta() {
        val base = P(t0, triedAt = t0)
        val muertos = listOf(
            base.copy(keyBad = true) to t0 + 961 * s,
            base.copy(keyBad = true, sms = listOf(ok)) to t0 + 961 * s,
            base.copy(refused = true) to t0 + 5 * s,
            base to t0 + 13 * 3600 * s,
            base.copy(sms = listOf(ok)) to t0 + 13 * 3600 * s,
        )
        for ((p, now) in muertos) {
            assertEquals(Step.DONE, PanicLaneRule.next(p, now, true))
            for (sinLínea in listOf(false, true)) {
                val t = notice(if (sinLínea) p.copy(sms = listOf(sms(SmsState.NO_LINE, t0))) else p, now)
                assertFalse("$p: $t", t.contains("Enviando") || t.contains("sigue intentando"))
                assertTrue("$p: $t", t.contains("lame a su supervisor"))
            }
        }
        assertTrue(notice(base.copy(keyBad = true), t0 + 961 * s).contains("abra la app"))
        assertTrue(notice(base, t0 + 13 * 3600 * s).contains("se dejó de intentar"))
        assertEquals("Enviando pánico…", notice(base, t0 + 5 * s))
        val tres = base.copy(sms = listOf(ok, sms(SmsState.WAIT, t0), sms(SmsState.FAIL, t0)))
        assertTrue(notice(tres, t0 + 20 * s).startsWith("Mensaje de texto: enviado a 2, confirmado a 1, 1 saliendo."))
        assertTrue(notice(tres, t0 + 100 * s).startsWith("Mensaje de texto: enviado a 3, confirmado a 1."))
        val nadie = base.copy(sentAt = t0 + s, sms = List(3) { sms(SmsState.NO_LINE, t0) })
        assertTrue(notice(nadie, t0 + 20 * s).contains("Mensaje de texto: no ha salido, faltan 3."))
        // Todos sin respuesta y recién entregados: pueden resultar "sin línea", no se dice que salieron.
        assertEquals("Enviando pánico…", notice(base.copy(sms = listOf(sms(SmsState.WAIT, t0))), t0 + 5 * s))
    }

    @Test
    fun sinPermisoDeSmsNoSeQuedaIntentandoElSms() {
        val p = P(t0, smsImpossible = true, triedAt = t0)
        assertEquals(Step.SEND, PanicLaneRule.next(p, t0 + 12 * s, false))
    }

    @Test
    fun despuésDeDiezMinutosInsisteCadaMinutoYYaNoIntentaElSms() {
        val min = 60 * s
        val p = P(t0, triedAt = t0 + 11 * min, sms = listOf(sms(SmsState.NO_LINE, t0 + 9 * min)))
        assertEquals(Step.WAIT, PanicLaneRule.next(p, t0 + 11 * min + 30 * s, false))
        assertEquals(Step.SEND, PanicLaneRule.next(p, t0 + 12 * min, false))
    }

    @Test
    fun pasadasDoceHorasSeSuelta() {
        assertEquals(Step.DONE, PanicLaneRule.next(P(t0), t0 + 13 * 3600 * s, true))
    }

    @Test
    fun unFalloAlEntregarElSmsSoloEsRechazoSiElMensajeEstáMal() {
        // Android 14 sin línea lanza ESTE error de permiso al revisar la línea, antes de mandar: no salió y puede salir después.
        val sinLínea = SecurityException("getSubscriptionUserHandle: Neither user 10190 nor current process has android.permission.MANAGE_SUBSCRIPTION_USER_ASSOCIATION")
        assertEquals(SmsState.NO_LINE, PanicLaneRule.smsNotHanded(sinLínea))
        assertEquals(SmsState.REJECTED, PanicLaneRule.smsNotHanded(IllegalArgumentException("Invalid destinationAddress")))
        assertEquals(SmsState.REJECTED, PanicLaneRule.smsNotHanded(UnsupportedOperationException()))
        // Cualquier otro error es ambiguo: Android pudo haberlo pasado ya a la radio (en Android 14 hay código que puede
        // fallar después de enviarlo). Un SMS por número (Isaac): no se repite; queda "sin saber si salió".
        for (e in listOf(IllegalStateException("isEmergencyNumber"), NullPointerException(), RuntimeException("teléfono ocupado"),
                         SecurityException("otro permiso"))) {
            val dudoso = PanicLaneRule.smsNotHanded(e)
            assertEquals(e.toString(), SmsState.HANDING, dudoso)
            val quedó = PanicLaneRule.smsAnswered(PanicLaneRule.smsHanding(Sms(), t0), 1, dudoso)
            assertFalse(quedó.missing)
            assertFalse(PanicLaneRule.smsDue(quedó, 3, t0 + 600 * s))
        }
        // Lo que queda "sin línea" se repite a los 10 s; lo rechazado, nunca.
        val falló = PanicLaneRule.smsAnswered(PanicLaneRule.smsHanding(Sms(), t0), 1, SmsState.NO_LINE)
        assertFalse(PanicLaneRule.smsDue(falló, 3, t0 + 9 * s))
        assertTrue(PanicLaneRule.smsDue(falló, 3, t0 + 10 * s))
        val rechazado = PanicLaneRule.smsAnswered(PanicLaneRule.smsHanding(Sms(), t0), 1, SmsState.REJECTED)
        assertFalse(PanicLaneRule.smsDue(rechazado, 3, t0 + 600 * s))
    }
}
