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
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import org.json.JSONObject

/** Pantalla roja que se enciende sobre el bloqueo. La alarma sigue hasta atender o callar este teléfono. */
class PanicAlarmActivity : Activity() {
    private var eventId: String? = null

    private val stopReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val id = intent.getStringExtra("event_id")
            if (id == null || id == eventId) finish()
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
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)

        eventId = intent.getStringExtra("event_id")
        val body = intent.getStringExtra("body") ?: "Emergencia"
        val phone = intent.getStringExtra("phone")
        // Compañero del mismo sitio: ve el puesto, la última ubicación y el botón "Voy".
        val peer = intent.getStringExtra("peer") == "1"
        val lat = intent.getStringExtra("lat")?.toDoubleOrNull()
        val lng = intent.getStringExtra("lng")?.toDoubleOrNull()
        val senderName = intent.getStringExtra("sender_name") ?: ""
        val postName = intent.getStringExtra("post_name") ?: ""
        val posAge = if (peer && lat != null && lng != null) ageText(intent.getStringExtra("pos_at")) else ""

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(Color.rgb(198, 40, 40))
            setPadding(48, 48, 48, 48)
        }
        root.addView(TextView(this).apply {
            text = if (peer) "PÁNICO\nDE UN COMPAÑERO" else "PÁNICO"
            setTextColor(Color.WHITE)
            textSize = if (peer) 40f else 52f
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
        })
        root.addView(TextView(this).apply {
            text = body
            setTextColor(Color.WHITE)
            textSize = 24f
            gravity = Gravity.CENTER
            setPadding(0, 24, 0, if (peer && posAge.isNotEmpty()) 8 else 64)
        })
        if (peer && posAge.isNotEmpty()) {
            root.addView(TextView(this).apply {
                text = "Última ubicación: $posAge"
                setTextColor(Color.WHITE)
                textSize = 18f
                gravity = Gravity.CENTER
                setPadding(0, 0, 0, 48)
            })
        }
        fun big(label: String, bg: Int, fg: Int, onClick: () -> Unit) = Button(this).apply {
            text = label
            textSize = 22f
            setTextColor(fg)
            setBackgroundColor(bg)
            setPadding(24, 40, 24, 40)
            setOnClickListener { onClick() }
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply { topMargin = 24 }
        }
        if (peer) {
            // "Voy": calla la sirena aquí y abre la app, que se lo avisa al servidor (con cola si no hay señal).
            // NO detiene nada para los demás: supervisor, monitoreo y administración siguen avisados.
            root.addView(big("VOY", Color.WHITE, Color.rgb(198, 40, 40)) {
                val info = JSONObject().apply {
                    put("sender_name", senderName); put("post_name", postName)
                    put("lat", lat?.toString() ?: ""); put("lng", lng?.toString() ?: ""); put("phone", phone ?: "")
                }
                voy(eventId, info.toString())
            })
            if (lat != null && lng != null) {
                root.addView(big("VER UBICACIÓN", Color.rgb(120, 20, 20), Color.WHITE) {
                    val label = Uri.encode(if (senderName.isNotEmpty()) senderName else "Compañero")
                    val geo = Intent(Intent.ACTION_VIEW, Uri.parse("geo:$lat,$lng?q=$lat,$lng($label)")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    try { startActivity(geo) } catch (_: Exception) {}
                })
            }
            root.addView(big("DETENER", Color.rgb(120, 20, 20), Color.WHITE) {
                PanicAlarm.stopAll(this)
                finish()
            })
        } else {
            // Supervisor, monitoreo o administración: atender desde aquí mismo (la app lo avisa al servidor y abre
            // "Ayuda en camino"). Callar solo apaga ESTE teléfono: se dice claro para que nadie crea que lo atendió.
            root.addView(big("ATENDER: VOY EN CAMINO", Color.WHITE, Color.rgb(198, 40, 40)) { attend(eventId) })
            root.addView(big("ABRIR LA APP", Color.rgb(120, 20, 20), Color.WHITE) { stopAndOpen() })
            root.addView(TextView(this).apply {
                text = "Callar no atiende el pánico: sigue sonando a los demás y a usted le vuelve a sonar."
                setTextColor(Color.WHITE)
                textSize = 16f
                gravity = Gravity.CENTER
                setPadding(0, 32, 0, 0)
            })
            root.addView(big("SOLO CALLAR ESTE TELÉFONO", Color.rgb(120, 20, 20), Color.WHITE) {
                PanicAlarm.stopAll(this)
                finish()
            })
        }
        if (!phone.isNullOrBlank()) {
            root.addView(big("LLAMAR", Color.rgb(120, 20, 20), Color.WHITE) {
                PanicAlarm.stopAll(this)
                startActivity(Intent(Intent.ACTION_DIAL, Uri.parse("tel:$phone")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                finish()
            })
        }
        setContentView(root)

        val filter = IntentFilter(PanicAlarm.ACTION_STOP)
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(stopReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(stopReceiver, filter)
        }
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

    private fun voy(eventId: String?, info: String) {
        PanicAlarm.stopAll(this)
        val km = getSystemService(KeyguardManager::class.java)
        val open = Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            .putExtra(GuardNotice.EXTRA_KIND, "panic_voy")
            .putExtra(GuardNotice.EXTRA_EVENT, eventId ?: "")
            .putExtra(GuardNotice.EXTRA_INFO, info)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && km != null && km.isKeyguardLocked) {
            km.requestDismissKeyguard(this, null)
        }
        startActivity(open)
        finish()
    }

    /** "Atender": calla aquí y abre la app con el pánico elegido; la app llama a attend_panic (con su señal). */
    private fun attend(eventId: String?) {
        PanicAlarm.stopAll(this)
        val km = getSystemService(KeyguardManager::class.java)
        val open = Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            .putExtra(GuardNotice.EXTRA_KIND, "panic_attend")
            .putExtra(GuardNotice.EXTRA_EVENT, eventId ?: "")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && km != null && km.isKeyguardLocked) {
            km.requestDismissKeyguard(this, null)
        }
        startActivity(open)
        finish()
    }

    private fun stopAndOpen() {
        PanicAlarm.stopAll(this)
        val km = getSystemService(KeyguardManager::class.java)
        val open = Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && km != null && km.isKeyguardLocked) {
            km.requestDismissKeyguard(this, null)
        }
        startActivity(open)
        finish()
    }

    // El botón "atrás" no calla la alarma: hay que atender o callar.
    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {}

    override fun onDestroy() {
        try {
            unregisterReceiver(stopReceiver)
        } catch (_: Exception) {
        }
        super.onDestroy()
    }
}
