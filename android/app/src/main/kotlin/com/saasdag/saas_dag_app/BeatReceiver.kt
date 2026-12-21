package com.saasdag.saas_dag_app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.PowerManager

/**
 * Revive el servicio de turno cuando el teléfono lo cerró: suena la alarma de guardia (el reloj del servicio dejó
 * de dar vueltas), el teléfono se encendió o la app se actualizó. Sin turno guardado no hace nada.
 * Si Android no deja encender el servicio en ese momento, manda el latido desde aquí mismo y deja la alarma
 * puesta para volver a intentarlo: el latido no depende de que el servicio arranque.
 */
class BeatReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val c = context.applicationContext
        if (!BeatStore.active(c)) return
        when (intent?.action) {
            // El teléfono estuvo apagado: eso no es "la app se durmió" (lo cubre "Sin señales").
            Intent.ACTION_BOOT_COMPLETED -> BeatStore.setLastTick(c, 0L)
            ACTION_WATCHDOG, Intent.ACTION_MY_PACKAGE_REPLACED -> {}
            else -> return
        }
        revive(c, goAsync())
    }

    companion object {
        const val ACTION_WATCHDOG = "com.saasdag.saas_dag_app.BEAT_WATCHDOG"

        /** Enciende el servicio (o le pide un latido ya, si está corriendo); si Android no deja, manda un latido directo. */
        fun revive(c: Context, pending: BroadcastReceiver.PendingResult?) {
            DutyService.armWatchdog(c)
            if (DutyService.start(c, beatNow = true)) {
                pending?.finish()
                return
            }
            val wake = try {
                c.getSystemService(PowerManager::class.java)
                    ?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "saasdag:latido-directo")
                    ?.also { it.acquire(40_000L) }
            } catch (_: Exception) { null }
            Thread {
                try {
                    val last = BeatStore.lastTick(c)
                    val now = System.currentTimeMillis()
                    if (last in 1 until now && now - last > DutyService.EVERY_MS * 3 / 2 && BeatStore.sleptFrom(c) == 0L) {
                        BeatStore.setSleptFrom(c, last)
                    }
                    BeatStore.setLastTick(c, now)
                    BeatSender.beat(c)
                } finally {
                    try { if (wake?.isHeld == true) wake.release() } catch (_: Exception) {}
                    pending?.finish()
                }
            }.start()
        }
    }
}
