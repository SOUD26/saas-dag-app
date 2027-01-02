package com.saasdag.saas_dag_app

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.ColorDrawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import com.saasdag.saas_dag_app.PanicAnswer.Fact
import com.saasdag.saas_dag_app.PanicAnswer.Step
import org.json.JSONObject

/**
 * Pantalla del pánico que se enciende sobre el bloqueo. Aquí se contesta sin desbloquear: avisa PanicAnswerService, qué se
 * calla lo decide PanicAnswer, y de qué color va y qué dice lo trae PanicScreens. La alarma sigue hasta que quede registrado o la persona calle este teléfono.
 */
class PanicAlarmActivity : Activity(), PanicAnswerRun.Screen {
    override val event: String? get() = intent.getStringExtra("event_id")
    private val answer get() = PanicAnswerRun.of(this, event)

    /** Ya no hay sirena que callar ni nada por contestar: se puede quitar. */
    private val done get() = answer?.step?.quiet == true

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
            )
        }
        PanicAnswerRun.opens(this)
        changed()
    }

    /** Vuelve a sonar, o suena otro pánico, con la pantalla roja ya abierta. */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val before = event
        setIntent(intent)
        PanicAnswerRun.shows(this, this, before)
        changed()
    }

    override fun onStart() {
        super.onStart()
        if (isFinishing) return // se quitó mientras no se veía
        PanicAnswerRun.shows(this, this)
        changed()
    }

    override fun onStop() {
        PanicAnswerRun.hides(this)
        super.onStop()
    }

    /** Se cierra: desde ya, lo que falte por saber va a la notificación. */
    override fun finish() {
        PanicAnswerRun.hides(this)
        super.finish()
    }

    override fun quit() = finish()

    /** Giraron el teléfono o cambió el tamaño de la letra: se acomoda sin volver a empezar. */
    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        changed()
    }

    /** Dibuja la pantalla según en qué va la respuesta. */
    override fun changed() {
        val a = answer
        val step = a?.step
        // Con la respuesta dada ya no hace falta tener la pantalla encendida.
        if (done) window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        else window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)

        val phone = intent.getStringExtra("sender_phone")
        // Compañero del mismo sitio: ve el puesto, la última ubicación y el botón "Voy".
        val peer = intent.getStringExtra("peer") == "1"
        val lat = intent.getStringExtra("lat")?.toDoubleOrNull()
        val lng = intent.getStringExtra("lng")?.toDoubleOrNull()
        val posAge = if (peer && lat != null && lng != null) ageText(intent.getStringExtra("pos_at")) else ""

        val who = a?.who ?: PanicAnswer.who(peer, intent.getStringExtra("answer_role"))
        val row = a?.row(this) ?: PanicScreens.of("suena", who)

        // Acostado no cabe una columna: a la izquierda quién, dónde y qué pasa; a la derecha los botones.
        val wide = resources.configuration.run { screenHeightDp < 480 && screenWidthDp > screenHeightDp }
        val told = column(if (wide) 12 else 16)
        val buttons = if (wide) column(12) else told
        fun say(where: LinearLayout, words: String, size: Float, top: Int = 0, bold: Boolean = false) = where.addView(TextView(this).apply {
            text = words
            setTextColor(row.tone.ink)
            textSize = size
            if (bold) typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            setPadding(0, dp(top), 0, 0)
        })
        fun big(label: String, white: Boolean = false, onClick: () -> Unit) = buttons.addView(Button(this).apply {
            text = label
            textSize = if (wide) 18f else 22f
            setTextColor(if (white) row.tone.strong else Color.WHITE)
            setBackgroundColor(if (white) Color.WHITE else row.tone.soft)
            (if (wide) 10 else 15).let { setPadding(dp(9), dp(it), dp(9), dp(it)) }
            setOnClickListener { onClick() }
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply { topMargin = dp(9) }
        })
        // Un botón que calla lleva debajo qué hace y qué no hace.
        fun hush(label: String, and: () -> Unit = {}) {
            big(label) {
                PanicAnswerRun.happened(this, data(), Fact.HUSHED)
                and()
                finish()
            }
            // El texto completo va una sola vez: debajo de "SOLO CALLAR".
            say(buttons, if (label == PanicScreens.HUSH) PanicScreens.HUSHES else PanicScreens.ALSO_HUSHES, if (wide) 13f else 15f, top = 4)
        }

        val short = row.title.length < 10
        say(told, row.title, if (wide) (if (short) 32f else 24f) else if (short) 52f else 36f, bold = true)
        say(told, PanicAlarm.bodyFor(data()), if (wide) 20f else 24f, top = if (wide) 4 else 9)
        if (posAge.isNotEmpty()) say(told, "Última ubicación: $posAge", if (wide) 15f else 18f, top = 3)
        if (row.text.isNotEmpty()) say(told, row.text, if (wide) 17f else 22f, top = if (wide) 8 else 12, bold = true)
        if (step != Step.SENDING && PanicAlarm.sounding(this)) say(told, PanicScreens.ringing(who), if (wide) 14f else 16f, top = if (wide) 6 else 9)

        if (step == null || step.again) {
            val label = if (step != null) "REINTENTAR" else if (peer) "VOY" else "ATENDER: VOY EN CAMINO"
            big(label, white = true) { PanicAnswerRun.start(this, data()) }
        }
        if (step == Step.NO_KEY) big("ABRIR LA APP", white = true) { openApp() }
        row.leave.let { if (it != null) big(it, white = true) { finish() } else hush(PanicScreens.HUSH) }
        if (!phone.isNullOrBlank()) {
            val dial = { startActivity(Intent(Intent.ACTION_DIAL, Uri.parse("tel:$phone")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
            if (done) big("LLAMAR") { dial(); finish() } else hush("LLAMAR", dial)
        }
        if (peer && step != Step.CLOSED && lat != null && lng != null) big("VER UBICACIÓN") { showPlace(lat, lng) }
        if (step != Step.TEST && step != Step.NO_KEY) big("ABRIR LA APP") { openApp() }
        if (peer && step?.again == true) say(buttons, PanicScreens.PEER_QUEUE, if (wide) 13f else 16f, top = 6)

        val page = LinearLayout(this).apply {
            setBackgroundColor(row.tone.background)
            for (part in setOf(told, buttons)) addView(scroll(part, row.tone.ink), LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 1f))
            // La cámara y las barras del teléfono no tapan nada.
            setOnApplyWindowInsetsListener { v, i -> v.keepOff(i); i }
        }
        setContentView(page)
        page.requestApplyInsets()
    }

    private fun dp(n: Int) = (n * resources.displayMetrics.density).toInt()

    private fun column(pad: Int) = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        gravity = Gravity.CENTER
        setPadding(dp(pad), dp(pad), dp(pad), dp(pad))
    }

    /** Con letra grande no cabe todo: se desplaza, y la barra que lo dice se ve siempre. */
    private fun scroll(part: LinearLayout, ink: Int) = ScrollView(this).apply {
        isFillViewport = true
        isScrollbarFadingEnabled = false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) verticalScrollbarThumbDrawable = ColorDrawable(ink)
        addView(part, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
    }

    private fun View.keepOff(i: WindowInsets) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val x = i.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout())
            setPadding(x.left, x.top, x.right, x.bottom)
            return
        }
        @Suppress("DEPRECATION")
        setPadding(i.systemWindowInsetLeft, i.systemWindowInsetTop, i.systemWindowInsetRight, i.systemWindowInsetBottom)
    }

    /** Los datos de la alarma, como llegaron a esta pantalla. */
    private fun data(): Map<String, String> {
        val out = HashMap<String, String>()
        intent.extras?.keySet()?.forEach { k -> intent.getStringExtra(k)?.let { out[k] = it } }
        return out
    }

    private fun showPlace(lat: Double, lng: Double) {
        val label = Uri.encode(intent.getStringExtra("sender_name")?.ifEmpty { null } ?: "Compañero")
        val geo = Intent(Intent.ACTION_VIEW, Uri.parse("geo:$lat,$lng?q=$lat,$lng($label)")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try { startActivity(geo) } catch (_: Exception) {}
    }

    /** "hace 3 min" a partir de la hora del dato; vacío si no se puede calcular. */
    private fun ageText(iso: String?): String {
        if (iso.isNullOrBlank() || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return ""
        return try {
            val mins = java.time.Duration.between(java.time.OffsetDateTime.parse(iso).toInstant(), java.time.Instant.now()).toMinutes()
            when {
                mins < 1 -> "hace menos de 1 min"
                mins < 60 -> "hace $mins min"
                else -> "hace ${mins / 60} h"
            }
        } catch (_: Exception) { "" }
    }

    /**
     * No contesta ni calla: abre la app, y esta pantalla se cierra cuando el teléfono de verdad se desbloqueó. Si la
     * persona cancela la huella, sigue aquí con la sirena.
     */
    private fun openApp() {
        val open = Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        val step = answer?.step
        // El "Voy" que no quedó pasa a la cola de la app (PanicVoy), que lo manda al volver la señal.
        if (intent.getStringExtra("peer") == "1" && step != null && (step.again || step == Step.NO_KEY)) {
            val info = JSONObject()
            for (k in listOf("sender_name", "post_name", "lat", "lng")) info.put(k, intent.getStringExtra(k) ?: "")
            info.put("phone", intent.getStringExtra("sender_phone") ?: "")
            open.putExtra(GuardNotice.EXTRA_KIND, "panic_voy")
                .putExtra(GuardNotice.EXTRA_EVENT, event ?: "")
                .putExtra(GuardNotice.EXTRA_INFO, info.toString())
        }
        val km = getSystemService(KeyguardManager::class.java)
        if (km == null || !km.isKeyguardLocked) {
            startActivity(open)
            finish()
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            km.requestDismissKeyguard(this, object : KeyguardManager.KeyguardDismissCallback() {
                override fun onDismissSucceeded() {
                    startActivity(open)
                    finish()
                }
            })
        } else {
            startActivity(open) // Android 7 no avisa si desbloqueó: esta pantalla se queda
        }
    }

    // El botón "atrás" no calla la alarma: hay que atender o callar. Con la respuesta dada, la quita.
    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (done) finish()
    }

    override fun onDestroy() {
        PanicAnswerRun.dies(this)
        super.onDestroy()
    }
}
