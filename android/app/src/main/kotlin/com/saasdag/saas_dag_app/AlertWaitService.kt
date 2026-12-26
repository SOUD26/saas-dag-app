package com.saasdag.saas_dag_app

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
 * El reloj de la naranja que espera a que termine una roja. No decide nada: cuando se cumple la espera le pregunta a
 * AlertSound.release. Es un servicio porque con la pantalla apagada Android congela la app y un reloj suelto no se cumple.
 */
class AlertWaitService : Service() {
    private val clock = Handler(Looper.getMainLooper())
    private var awake: PowerManager.WakeLock? = null
    /** El último arranque atendido: se apaga con él, y Android no hace caso si ya se pidió otro más nuevo. */
    @Volatile private var last = 0
    private val look = Runnable { AlertSound.release(this)?.let { lookIn(it) } }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        last = startId
        val n = AlertSound.waitNotice(this)
        try {
            if (Build.VERSION.SDK_INT >= 34) startForeground(NOTICE_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SHORT_SERVICE)
            else startForeground(NOTICE_ID, n)
        } catch (e: Exception) {
            Log.w("AlertWaitService", "Android no dejó esperar: la naranja queda a la vista sin sonar", e)
            stopSelf(startId)
            return START_NOT_STICKY
        }
        running = this
        lookIn(intent?.getLongExtra(EXTRA_IN, 1L) ?: 1L)
        return START_NOT_STICKY
    }

    private fun lookIn(ms: Long) {
        clock.removeCallbacks(look)
        sleep()
        awake = getSystemService(PowerManager::class.java)
            ?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "saasdag:alerta_en_espera")
            ?.apply { acquire(ms + 5_000L) }
        clock.postDelayed(look, ms)
    }

    private fun sleep() {
        awake?.takeIf { it.isHeld }?.release()
        awake = null
    }

    /** Android da menos de 3 minutos; si no se apaga aquí, cierra la app con error. */
    override fun onTimeout(startId: Int) = stopSelf(last)

    override fun onDestroy() {
        running = null
        clock.removeCallbacks(look)
        sleep()
        super.onDestroy()
    }

    companion object {
        const val NOTICE_ID = 7304
        private const val EXTRA_IN = "in"

        @Volatile private var running: AlertWaitService? = null

        /** Vuelve a mirar en [ms]. Si Android no lo deja arrancar, la naranja ya está a la vista y suena si abren la app a tiempo. */
        fun start(c: Context, ms: Long) {
            val i = Intent(c, AlertWaitService::class.java).putExtra(EXTRA_IN, ms)
            try {
                if (Build.VERSION.SDK_INT >= 26) c.startForegroundService(i) else c.startService(i)
            } catch (e: Exception) {
                Log.w("AlertWaitService", "Android no dejó esperar: la naranja queda a la vista sin sonar", e)
            }
        }

        /** Ya nadie espera. Apagar sin número con otro arranque pedido y sin atender cierra la app con error. */
        fun finish() {
            running?.let { it.stopSelf(it.last) }
        }
    }
}
