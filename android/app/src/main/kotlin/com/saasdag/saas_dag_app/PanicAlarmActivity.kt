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

/** Pantalla roja que se enciende sobre el bloqueo. La alarma sigue hasta tocar DETENER. */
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

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(Color.rgb(198, 40, 40))
            setPadding(48, 48, 48, 48)
        }
        root.addView(TextView(this).apply {
            text = "PÁNICO"
            setTextColor(Color.WHITE)
            textSize = 52f
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
        })
        root.addView(TextView(this).apply {
            text = body
            setTextColor(Color.WHITE)
            textSize = 24f
            gravity = Gravity.CENTER
            setPadding(0, 24, 0, 64)
        })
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
        root.addView(big("DETENER", Color.rgb(120, 20, 20), Color.WHITE) {
            PanicAlarm.stopAll(this)
            finish()
        })
        root.addView(big("DETENER Y ABRIR", Color.WHITE, Color.rgb(198, 40, 40)) { stopAndOpen() })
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

    // El botón "atrás" no calla la alarma: hay que tocar DETENER.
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
