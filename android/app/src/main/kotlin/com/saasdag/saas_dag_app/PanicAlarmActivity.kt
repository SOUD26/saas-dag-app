package com.saasdag.saas_dag_app

import android.app.Activity
import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Color
import android.graphics.Typeface
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import com.saasdag.saas_dag_app.PanicAnswer.Step
import org.json.JSONObject

/**
 * Pantalla roja que se enciende sobre el bloqueo. Aquí se contesta sin desbloquear: avisa PanicAnswerService, y qué se
 * calla y qué se dice lo decide PanicAnswer. La alarma sigue hasta que quede registrado o la persona calle este teléfono.
 */
class PanicAlarmActivity : Activity(), PanicAnswerRun.Screen {
    override val event: String? get() = intent.getStringExtra("event_id")
    private val answer get() = PanicAnswerRun.of(event)

    private val stopReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val id = intent.getStringExtra("event_id")
            if (id != null && id != event) return
            // Lo que esta persona contestó se sigue leyendo aunque la sirena ya se haya callado.
            val step = answer?.step
            if (step == null || !(step == Step.SENDING || step.quiet)) finish()
        }
    }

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
        changed()

        val filter = IntentFilter(PanicAlarm.ACTION_STOP)
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(stopReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(stopReceiver, filter)
        }
    }

    /** Vuelve a sonar, o suena otro pánico, con la pantalla roja ya abierta. */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        PanicAnswerRun.shows(this, this)
        changed()
    }

    override fun onStart() {
        super.onStart()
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

    /** Dibuja la pantalla según en qué va la respuesta. */
    override fun changed() {
        val a = answer
        val step = a?.step
        // Con la respuesta dada ya no hace falta tener la pantalla encendida.
        if (step?.quiet == true) window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        else window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)

        val phone = intent.getStringExtra("sender_phone")
        // Compañero del mismo sitio: ve el puesto, la última ubicación y el botón "Voy".
        val peer = intent.getStringExtra("peer") == "1"
        val lat = intent.getStringExtra("lat")?.toDoubleOrNull()
        val lng = intent.getStringExtra("lng")?.toDoubleOrNull()
        val posAge = if (peer && lat != null && lng != null) ageText(intent.getStringExtra("pos_at")) else ""

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setPadding(48, 48, 48, 48)
        }
        fun say(words: String, size: Float, top: Int = 0, bottom: Int = 0, bold: Boolean = false) = root.addView(TextView(this).apply {
            text = words
            setTextColor(Color.WHITE)
            textSize = size
            if (bold) typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            setPadding(0, top, 0, bottom)
        })
        fun big(label: String, white: Boolean = false, onClick: () -> Unit) = root.addView(Button(this).apply {
            text = label
            textSize = 22f
            setTextColor(if (white) RED else Color.WHITE)
            setBackgroundColor(if (white) Color.WHITE else DARK)
            setPadding(24, 40, 24, 40)
            setOnClickListener { onClick() }
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply { topMargin = 24 }
        })

        say(if (peer) "PÁNICO\nDE UN COMPAÑERO" else "PÁNICO", if (peer) 40f else 52f, bold = true)
        say(PanicAlarm.bodyFor(data()), 24f, top = 24, bottom = 8)
        if (posAge.isNotEmpty()) say("Última ubicación: $posAge", 18f)
        if (a != null) say(a.text, 22f, top = 32, bottom = 8, bold = true)

        if (step == null || step.again) {
            val label = if (step != null) "REINTENTAR" else if (peer) "VOY" else "ATENDER: VOY EN CAMINO"
            big(label, white = true) { PanicAnswerRun.start(this, data()) }
            if (peer && step != null) say(PanicAnswer.PEER_QUEUE, 16f, top = 16)
        }
        if (peer && lat != null && lng != null) big("VER UBICACIÓN") { showPlace(lat, lng) }
        if (step != Step.TEST) big("ABRIR LA APP", white = step == Step.NO_KEY) { openApp() }
        if (step?.quiet == true) {
            big("CERRAR") { finish() }
        } else {
            say(PanicAnswer.APP_KEEPS_RINGING, 16f, top = 16)
            if (!peer) say("Callar no atiende el pánico: sigue sonando a los demás y a usted le vuelve a sonar.", 16f, top = 32)
            big(if (peer) "DETENER" else "SOLO CALLAR ESTE TELÉFONO") {
                PanicAlarm.stopAll(this)
                finish()
            }
        }
        if (!phone.isNullOrBlank()) {
            big("LLAMAR") {
                PanicAlarm.stopAll(this)
                startActivity(Intent(Intent.ACTION_DIAL, Uri.parse("tel:$phone")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                finish()
            }
        }
        // Con letra grande no cabe todo: se desplaza.
        setContentView(ScrollView(this).apply {
            setBackgroundColor(RED)
            isFillViewport = true
            addView(root, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        })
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

    // El botón "atrás" no calla la alarma: hay que atender o callar. Con la respuesta dada, cierra.
    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (answer?.step?.quiet == true) finish()
    }

    override fun onDestroy() {
        try {
            unregisterReceiver(stopReceiver)
        } catch (_: Exception) {
        }
        super.onDestroy()
    }

    private companion object {
        val RED = Color.rgb(198, 40, 40)
        val DARK = Color.rgb(120, 20, 20)
    }
}
