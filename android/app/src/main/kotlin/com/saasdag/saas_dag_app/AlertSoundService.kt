package com.saasdag.saas_dag_app

import android.app.Notification
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.util.Log

/**
 * Lo que cuida una alerta mientras espera para sonar (a que se calle una roja o a que cuelguen), el volumen que se subió
 * para una roja y la sirena de respaldo cuando Android no dejó arrancar la suya. No decide nada: le pregunta a AlertSound.release y vuelve a mirar cuando esta le diga. Es un servicio
 * porque con la pantalla apagada Android congela la app, y porque desde Android 17 solo un servicio a la vista puede mover
 * el volumen. No es de los cortos (shortService): Android los corta a los 3 minutos y una llamada dura más.
 */
class AlertSoundService : Service() {
    private val clock = Handler(Looper.getMainLooper())
    private var awake: PowerManager.WakeLock? = null
    private var said: String? = null
    /** El último arranque atendido: se apaga con él, y Android no hace caso si ya se pidió otro más nuevo. */
    @Volatile private var last = 0
    private val look = Runnable { look() }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        last = startId
        val n = AlertSound.waitNotice(this)
        try {
            if (Build.VERSION.SDK_INT >= 34) startForeground(NOTICE_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            else startForeground(NOTICE_ID, n)
        } catch (e: Exception) {
            Log.w("AlertSoundService", "Android no dejó cuidar la alerta que espera", e)
            AlertSound.cannotWait(this)
            stopSelf(startId)
            return START_NOT_STICKY
        }
        said = title(n)
        running = this
        lookIn(0L)
        return START_NOT_STICKY
    }

    private fun title(n: Notification) = n.extras.getString(Notification.EXTRA_TITLE)

    private fun look() {
        val next = AlertSound.release(this) ?: return
        val n = AlertSound.waitNotice(this)
        if (title(n) != said) {
            said = title(n)
            getSystemService(NotificationManager::class.java)?.notify(NOTICE_ID, n)
        }
        lookIn(next)
    }

    private fun lookIn(ms: Long) {
        clock.removeCallbacks(look)
        val lock = awake ?: getSystemService(PowerManager::class.java)
            ?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "saasdag:alerta_en_espera")
            ?.apply { setReferenceCounted(false) }
        awake = lock
        lock?.acquire(ms + 5_000L)
        clock.postDelayed(look, ms)
    }

    override fun onDestroy() {
        running = null
        clock.removeCallbacks(look)
        awake?.takeIf { it.isHeld }?.release()
        super.onDestroy()
    }

    companion object {
        const val NOTICE_ID = 7304

        @Volatile private var running: AlertSoundService? = null

        val alive: Boolean get() = running != null

        /** Que empiece a cuidar ya. false: Android no lo dejó arrancar. */
        fun start(c: Context): Boolean {
            val i = Intent(c, AlertSoundService::class.java)
            return try {
                if (Build.VERSION.SDK_INT >= 26) c.startForegroundService(i) else c.startService(i)
                true
            } catch (e: Exception) {
                Log.w("AlertSoundService", "Android no dejó cuidar la alerta que espera", e)
                false
            }
        }

        /** Ya nadie espera. Apagar sin número con otro arranque pedido y sin atender cierra la app con error. */
        fun finish() {
            running?.let { it.stopSelf(it.last) }
        }
    }
}
