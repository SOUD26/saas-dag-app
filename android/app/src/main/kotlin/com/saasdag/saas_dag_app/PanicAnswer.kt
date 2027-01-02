package com.saasdag.saas_dag_app

import org.json.JSONException
import org.json.JSONObject

/**
 * UNA regla para contestar un pánico desde la pantalla roja: qué significa cada respuesta del servidor, cuándo se calla
 * el teléfono, cuánto se espera y qué queda a la vista cuando algo cambia ([after]). Sin Android, para poder probarla. Quien avisa es PanicAnswerService;
 * quien lo enseña, PanicAlarmActivity: ninguno decide. De qué color va y qué dice cada estado: [PanicScreens].
 *
 * El teléfono se calla solo por una respuesta del servidor (o porque la persona tocó un botón que dice que calla).
 * Dentro de la app y en la web la misma regla vive en lib/panic/panic_answer.dart; las dos se comparan con
 * test/fixtures/panico_respuesta_frases.txt. Diseños: docs/disenos/atender-avisa-antes-de-callar.md y
 * docs/disenos/la-pantalla-roja-dice-la-verdad.md.
 */
object PanicAnswer {
    /** Hasta cuándo se insiste desde el toque, cuánto espera cada intento (la base se da 8) y la pausa entre dos. */
    const val TOTAL_MS = 25_000L
    const val TRY_MS = 10_000L
    const val PAUSE_MS = 2_000L

    /** El pánico de mentira de "Probar los sonidos". */
    const val TEST_EVENT = "prueba"

    /** En qué va la respuesta. [quiet]: con esto se calla el teléfono. [again]: queda REINTENTAR. */
    enum class Step(val key: String, val quiet: Boolean = false, val again: Boolean = false) {
        SENDING("avisando"),
        DONE("quedo", quiet = true),
        OTHER("otro", quiet = true),
        CLOSED("cerrado", quiet = true),
        TEST("prueba", quiet = true),
        FAILED("fallo", again = true),
        LOST("sin_respuesta", again = true),
        OFFLINE("sin_internet", again = true),
        REFUSED("rechazo"),
        NO_KEY("sin_llave"),
    }

    /** Quién contesta, solo para lo que se lee: va en camino, atiende a distancia o es compañero del sitio. */
    enum class Who(val key: String) { GOES("va"), REMOTE("atiende"), PEER("companero") }

    /** Lo que contestó el servidor. [name]: quien pidió auxilio, o quien ya lo atiende. [goes] nulo: no lo dijo. */
    class Said(val step: Step, val name: String = "", val goes: Boolean? = null)

    /** Lo que le puede pasar a un pánico que ya llegó a este teléfono. */
    enum class Fact(val key: String) { RINGS("suena"), HUSHED("callo"), OTHER("otro"), CLOSED("cerro") }

    /** Qué queda a la vista: empieza de cero, sigue lo que había, se quita, o pasa a decir que lo tiene otro o que se cerró. */
    enum class Left(val key: String) { FRESH("de_cero"), KEEPS("sigue"), GOES("se_quita"), OTHER("otro"), CLOSED("cerrado") }

    /** UNA tabla de qué queda a la vista. [had]: lo que tenía esta persona; nulo, nada contestado. */
    fun after(had: Step?, who: Who, what: Fact): Left = when (had) {
        Step.SENDING -> if (what == Fact.CLOSED) Left.CLOSED else Left.KEEPS // lo demás lo dirá el servidor
        Step.CLOSED, Step.TEST -> if (what == Fact.RINGS) Left.FRESH else Left.KEEPS
        Step.DONE, Step.OTHER -> when (what) {
            Fact.RINGS -> Left.FRESH
            Fact.HUSHED -> Left.KEEPS
            // El "Voy" del compañero no depende de los demás.
            Fact.OTHER -> if (had == Step.DONE && who == Who.PEER) Left.KEEPS else Left.OTHER
            Fact.CLOSED -> Left.CLOSED
        }
        null, Step.FAILED, Step.LOST, Step.OFFLINE, Step.REFUSED, Step.NO_KEY -> when (what) {
            Fact.RINGS -> Left.FRESH
            Fact.HUSHED, Fact.OTHER -> Left.GOES
            Fact.CLOSED -> Left.CLOSED
        }
    }

    fun who(peer: Boolean, role: String?): Who = when {
        peer -> Who.PEER
        role == "monitoreo" -> Who.REMOTE
        else -> Who.GOES
    }

    /** Lo que se sabe sin preguntarle al servidor. Nulo: hay que preguntarle. */
    fun local(event: String?, key: String?, url: String?, apiKey: String?): Step? = when {
        event == TEST_EVENT -> Step.TEST
        event.isNullOrEmpty() || key.isNullOrEmpty() || url.isNullOrEmpty() || apiKey.isNullOrEmpty() -> Step.NO_KEY
        else -> null
    }

    /**
     * Cómo se lee una respuesta. Rechazo es solo 42501. Otro código de la base es una falla, y la base deshizo lo hecho.
     * Sin código de la base (una puerta en medio, una red Wi-Fi con página propia) no se sabe si entró.
     */
    fun read(http: Int, body: String): Said {
        val o = try { JSONObject(body) } catch (_: JSONException) { return Said(Step.LOST) }
        if (http in 200..299) return when (o.optString("result")) {
            "registrado" -> Said(Step.DONE, o.optString("sender_name"), o.optBoolean("goes", true))
            "otro" -> Said(Step.OTHER, o.optString("attended_name"))
            "cerrado" -> Said(Step.CLOSED)
            else -> Said(Step.LOST)
        }
        return Said(when (o.optString("code")) {
            "42501" -> Step.REFUSED
            "" -> Step.LOST
            else -> Step.FAILED
        })
    }

    /** ¿Alcanza para otro intento completo? [elapsed]: desde el toque, ya con la pausa. */
    fun canRetry(elapsed: Long): Boolean = TOTAL_MS - elapsed >= TRY_MS

    /** Nadie contestó. [lost]: algún envío salió y no se sabe si entró. [failed]: alguno volvió con error de la base. */
    fun giveUp(lost: Boolean, failed: Boolean, online: Boolean): Step = when {
        lost -> Step.LOST
        failed || online -> Step.FAILED
        else -> Step.OFFLINE
    }
}
