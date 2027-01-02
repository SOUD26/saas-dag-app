package com.saasdag.saas_dag_app

/**
 * NO SE EDITA: lo escribe tool/pantallas_del_panico.dart con la tabla de lib/panic/panic_screens.dart, que es donde se cambia.
 * Color, título, texto y botón de la pantalla roja y de su notificación. En qué estado se está lo decide PanicAnswer.
 */
object PanicScreens {
    enum class Tone(val background: Int, val ink: Int, val strong: Int, val soft: Int) {
        RED(0xFFC62828.toInt(), 0xFFFFFFFF.toInt(), 0xFFC62828.toInt(), 0xFF8E0000.toInt()),
        ORANGE(0xFFF57C00.toInt(), 0xFF14161A.toInt(), 0xFF14161A.toInt(), 0xFF5D2F00.toInt()),
        BLUE(0xFF0D47A1.toInt(), 0xFFFFFFFF.toInt(), 0xFF0D47A1.toInt(), 0xFF08306B.toInt()),
    }

    /** [leave]: el botón que quita la pantalla; nulo, hay algo que contestar. */
    class Row(val state: String, val who: String, val tone: Tone, val title: String, val text: String, private val nobody: String, val leave: String?) {
        internal fun fill(name: String, at: String, site: Boolean): Row {
            fun put(t: String) = t.replace("{nombre}", name.ifBlank { nobody }).replace("{hora}", at)
                .replace("{llame}", if (site) "llame al sitio" else "llame a la persona")
            return Row(state, who, tone, put(title), put(text), nobody, leave)
        }
    }

    const val HUSH = "SOLO CALLAR ESTE TELÉFONO"
    const val HUSHES = "Calla solo este teléfono; no atiende el pánico. A los demás les sigue sonando y, si nadie atiende, aquí vuelve a sonar."
    const val ALSO_HUSHES = "También calla solo este teléfono; no atiende el pánico."
    const val PEER_QUEUE = "También puede tocar ABRIR LA APP: su «Voy» se guarda y se manda solo cuando vuelva la señal."

    private val RINGING = mapOf(
        "va" to "La sirena sigue hasta que quede registrado que usted va o toque SOLO CALLAR ESTE TELÉFONO. Abrir la app no la calla.",
        "atiende" to "La sirena sigue hasta que quede registrado que usted lo atiende o toque SOLO CALLAR ESTE TELÉFONO. Abrir la app no la calla.",
        "companero" to "La sirena sigue hasta que quede registrado que usted va o toque SOLO CALLAR ESTE TELÉFONO. Abrir la app no la calla.",
    )

    private val SENDING = mapOf(
        "va" to "Avisando que usted va… Todavía no está registrado.",
        "atiende" to "Avisando que usted lo atiende… Todavía no está registrado.",
        "companero" to "Avisando que usted va… Todavía no está registrado.",
    )

    /** Mientras suena, debajo de quién y dónde. */
    fun ringing(who: PanicAnswer.Who): String = RINGING.getValue(who.key)

    /** En la notificación, mientras avisa, si la persona salió de la pantalla. */
    fun sending(who: PanicAnswer.Who): String = SENDING.getValue(who.key)

    /** La fila de [state] para quien mira, con sus palabras puestas. [at] vacía: no se sabe la hora. */
    fun of(state: String, who: PanicAnswer.Who, name: String = "", at: String = "", site: Boolean = true): Row {
        fun find(s: String) = ROWS.firstOrNull { it.state == s && it.who == who.key }
        return ((if (at.isEmpty()) find(state + "_sin_hora") else null) ?: find(state)!!).fill(name, at, site)
    }

    val ROWS = listOf(
        Row("suena", "va", Tone.RED, "PÁNICO",
            "",
            "otra persona", null),
        Row("suena", "atiende", Tone.RED, "PÁNICO",
            "",
            "otra persona", null),
        Row("suena", "companero", Tone.RED, "PÁNICO DE UN COMPAÑERO",
            "",
            "otra persona", null),
        Row("avisando", "va", Tone.RED, "PÁNICO",
            "AVISANDO QUE USTED VA… La sirena se calla cuando quede registrado.",
            "otra persona", null),
        Row("avisando", "atiende", Tone.RED, "PÁNICO",
            "AVISANDO QUE USTED LO ATIENDE… La sirena se calla cuando quede registrado.",
            "otra persona", null),
        Row("avisando", "companero", Tone.RED, "PÁNICO DE UN COMPAÑERO",
            "AVISANDO QUE USTED VA… La sirena se calla cuando quede registrado.",
            "otra persona", null),
        Row("fallo", "va", Tone.RED, "PÁNICO",
            "No se pudo registrar que usted va: el sistema no responde. Toque REINTENTAR o {llame}.",
            "otra persona", null),
        Row("fallo", "atiende", Tone.RED, "PÁNICO",
            "No se pudo registrar que usted lo atiende: el sistema no responde. Toque REINTENTAR o {llame}.",
            "otra persona", null),
        Row("fallo", "companero", Tone.RED, "PÁNICO DE UN COMPAÑERO",
            "No se pudo registrar que usted va: el sistema no responde. Toque REINTENTAR o {llame}.",
            "otra persona", null),
        Row("sin_respuesta", "va", Tone.RED, "PÁNICO",
            "No hubo respuesta: puede que haya quedado registrado que usted va, o que no. Toque REINTENTAR para confirmarlo, o {llame}.",
            "otra persona", null),
        Row("sin_respuesta", "atiende", Tone.RED, "PÁNICO",
            "No hubo respuesta: puede que haya quedado registrado que usted lo atiende, o que no. Toque REINTENTAR para confirmarlo, o {llame}.",
            "otra persona", null),
        Row("sin_respuesta", "companero", Tone.RED, "PÁNICO DE UN COMPAÑERO",
            "No hubo respuesta: puede que haya quedado registrado que usted va, o que no. Toque REINTENTAR para confirmarlo, o {llame}.",
            "otra persona", null),
        Row("sin_internet", "va", Tone.RED, "PÁNICO",
            "No se pudo registrar que usted va: este teléfono no tiene internet. Active los datos o el Wi-Fi y toque REINTENTAR, o {llame}.",
            "otra persona", null),
        Row("sin_internet", "atiende", Tone.RED, "PÁNICO",
            "No se pudo registrar que usted lo atiende: este teléfono no tiene internet. Active los datos o el Wi-Fi y toque REINTENTAR, o {llame}.",
            "otra persona", null),
        Row("sin_internet", "companero", Tone.RED, "PÁNICO DE UN COMPAÑERO",
            "No se pudo registrar que usted va: este teléfono no tiene internet. Active los datos o el Wi-Fi y toque REINTENTAR, o {llame}.",
            "otra persona", null),
        Row("rechazo", "va", Tone.RED, "PÁNICO",
            "Usted no puede atender este pánico: lo envió usted, o cambió su sitio o su cuenta. Llame a la central o a la administración.",
            "otra persona", null),
        Row("rechazo", "atiende", Tone.RED, "PÁNICO",
            "Usted no puede atender este pánico: lo envió usted, o cambió su sitio o su cuenta. Llame a la central o a la administración.",
            "otra persona", null),
        Row("rechazo", "companero", Tone.RED, "PÁNICO DE UN COMPAÑERO",
            "Usted no puede atender este pánico: lo envió usted, o cambió su sitio o su cuenta. Llame a la central o a la administración.",
            "otra persona", null),
        Row("sin_llave", "va", Tone.RED, "PÁNICO",
            "No se pudo registrar que usted va desde esta pantalla. Toque ABRIR LA APP y atiéndalo ahí.",
            "otra persona", null),
        Row("sin_llave", "atiende", Tone.RED, "PÁNICO",
            "No se pudo registrar que usted lo atiende desde esta pantalla. Toque ABRIR LA APP y atiéndalo ahí.",
            "otra persona", null),
        Row("sin_llave", "companero", Tone.RED, "PÁNICO DE UN COMPAÑERO",
            "No se pudo registrar que usted va desde esta pantalla. Toque ABRIR LA APP y atiéndalo ahí.",
            "otra persona", null),
        Row("quedo", "va", Tone.ORANGE, "USTED VA EN CAMINO",
            "QUEDÓ REGISTRADO A LAS {hora}: USTED VA. A {nombre} se le avisa. Al llegar, abra la app y marque «Llegué».",
            "quien pidió ayuda", "ENTENDIDO"),
        Row("quedo", "atiende", Tone.ORANGE, "LO ATIENDE USTED",
            "QUEDÓ REGISTRADO A LAS {hora}: USTED LO ATIENDE A DISTANCIA. A {nombre} se le avisa. Abra la app para seguir el caso.",
            "quien pidió ayuda", "ENTENDIDO"),
        Row("quedo", "companero", Tone.ORANGE, "USTED VA EN CAMINO",
            "QUEDÓ REGISTRADO A LAS {hora}: USTED VA. Su supervisor y la central ya lo saben. El aviso a ellos no se detiene.",
            "otra persona", "ENTENDIDO"),
        Row("quedo_sin_hora", "va", Tone.ORANGE, "USTED VA EN CAMINO",
            "QUEDÓ REGISTRADO: USTED VA. A {nombre} se le avisa. Al llegar, abra la app y marque «Llegué».",
            "quien pidió ayuda", "ENTENDIDO"),
        Row("quedo_sin_hora", "atiende", Tone.ORANGE, "LO ATIENDE USTED",
            "QUEDÓ REGISTRADO: USTED LO ATIENDE A DISTANCIA. A {nombre} se le avisa. Abra la app para seguir el caso.",
            "quien pidió ayuda", "ENTENDIDO"),
        Row("quedo_sin_hora", "companero", Tone.ORANGE, "USTED VA EN CAMINO",
            "QUEDÓ REGISTRADO: USTED VA. Su supervisor y la central ya lo saben. El aviso a ellos no se detiene.",
            "otra persona", "ENTENDIDO"),
        Row("otro", "va", Tone.BLUE, "LO ATIENDE OTRA PERSONA",
            "Ya lo atiende {nombre}. La sirena se calló aquí.",
            "otra persona", "ENTENDIDO"),
        Row("otro", "atiende", Tone.BLUE, "LO ATIENDE OTRA PERSONA",
            "Ya lo atiende {nombre}. La sirena se calló aquí.",
            "otra persona", "ENTENDIDO"),
        Row("otro", "companero", Tone.BLUE, "LO ATIENDE OTRA PERSONA",
            "Ya lo atiende {nombre}. La sirena se calló aquí.",
            "otra persona", "ENTENDIDO"),
        Row("ahora_otro", "va", Tone.BLUE, "LO ATIENDE OTRA PERSONA",
            "Ahora lo atiende {nombre}. Llame a la central o a la administración para saber si usted sigue yendo.",
            "otra persona", "ENTENDIDO"),
        Row("ahora_otro", "companero", Tone.BLUE, "LO ATIENDE OTRA PERSONA",
            "Ahora lo atiende {nombre}. Llame a la central o a la administración para saber si usted sigue yendo.",
            "otra persona", "ENTENDIDO"),
        Row("ahora_otro", "atiende", Tone.BLUE, "LO ATIENDE OTRA PERSONA",
            "Ahora lo atiende {nombre}. Puede ver el caso en la lista de alertas.",
            "otra persona", "ENTENDIDO"),
        Row("cerrado", "va", Tone.BLUE, "PÁNICO CERRADO A LAS {hora}",
            "Ya no tiene que ir. Si tiene dudas, llame a la central o a la administración.",
            "otra persona", "ENTENDIDO"),
        Row("cerrado", "companero", Tone.BLUE, "PÁNICO CERRADO A LAS {hora}",
            "Ya no tiene que ir. Si tiene dudas, llame a la central o a la administración.",
            "otra persona", "ENTENDIDO"),
        Row("cerrado", "atiende", Tone.BLUE, "PÁNICO CERRADO A LAS {hora}",
            "Ya no tiene que atenderlo.",
            "otra persona", "ENTENDIDO"),
        Row("cerrado_sin_hora", "va", Tone.BLUE, "ESTE PÁNICO YA SE CERRÓ",
            "Ya no tiene que ir. Si tiene dudas, llame a la central o a la administración.",
            "otra persona", "ENTENDIDO"),
        Row("cerrado_sin_hora", "companero", Tone.BLUE, "ESTE PÁNICO YA SE CERRÓ",
            "Ya no tiene que ir. Si tiene dudas, llame a la central o a la administración.",
            "otra persona", "ENTENDIDO"),
        Row("cerrado_sin_hora", "atiende", Tone.BLUE, "ESTE PÁNICO YA SE CERRÓ",
            "Ya no tiene que atenderlo.",
            "otra persona", "ENTENDIDO"),
        Row("prueba", "va", Tone.BLUE, "ERA UNA PRUEBA",
            "La alarma de pánico funciona en este teléfono.",
            "otra persona", "ENTENDIDO"),
        Row("prueba", "atiende", Tone.BLUE, "ERA UNA PRUEBA",
            "La alarma de pánico funciona en este teléfono.",
            "otra persona", "ENTENDIDO"),
        Row("prueba", "companero", Tone.BLUE, "ERA UNA PRUEBA",
            "La alarma de pánico funciona en este teléfono.",
            "otra persona", "ENTENDIDO"),
    )
}
