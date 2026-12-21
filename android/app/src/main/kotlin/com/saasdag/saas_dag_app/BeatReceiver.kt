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
        // Un pánico a medias (el teléfono se reinició o la app se actualizó) sigue saliendo, haya turno o no.
        if (intent?.action != ACTION_WATCHDOG && PanicLaneStore.hasWork(c)) PanicLaneService.start(c)
        if (!BeatStore.active(c)) return
        when (intent?.action) {
            // El teléfono estuvo apagado: eso no es "la app estuvo cerrada" (lo cubre "Sin señales"). Si este aviso
            // de encendido no llega (Xiaomi sin "Inicio automático"), BeatStore.markGap lo nota igual por el reloj.
            Intent.ACTION_BOOT_COMPLETED -> BeatStore.forgetTick(c)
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
                    BeatStore.markGap(c, DutyService.GAP_MS)
                    BeatStore.tickNow(c)
                    if (BeatSender.beat(c) == BeatSender.Result.ENDED) DutyService.endedByServer(c)
                } finally {
                    try { if (wake?.isHeld == true) wake.release() } catch (_: Exception) {}
                    pending?.finish()
                }
            }.start()
        }
    }
}
