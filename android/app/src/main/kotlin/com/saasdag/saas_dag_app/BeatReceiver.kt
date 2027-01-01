package com.saasdag.saas_dag_app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.PowerManager
import java.util.concurrent.atomic.AtomicInteger

/**
 * Revive lo que el teléfono cerró: el servicio de turno (si hay turno guardado), el carril del pánico (si quedó un
 * pánico sin salir, haya turno o no) y el seguimiento del SOS en ruta (si quedó uno guardado). Lo despiertan la alarma de guardia del turno, la alarma propia del pánico, el
 * encendido del teléfono y la actualización de la app.
 * Si Android no deja encender un servicio en ese momento, el trabajo se hace desde aquí mismo y la alarma queda
 * puesta para volver a intentarlo: ni el latido ni el pánico dependen de que el servicio arranque.
 */
class BeatReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val c = context.applicationContext
        val action = intent?.action
        if (action == Intent.ACTION_BOOT_COMPLETED) CarteroVacio.note(c, "— se encendió el teléfono")
        if (action == Intent.ACTION_MY_PACKAGE_REPLACED) {
            CarteroVacio.note(c, "— se actualizó la app")
            CarteroVacio.schedule(c, 60_000L, onlyIfMissing = true)
        }
        // El teléfono se apagó, o la app se actualizó, con «Alarma» subida por una sirena o una roja: se devuelve aquí.
        if (action == Intent.ACTION_BOOT_COMPLETED || action == Intent.ACTION_MY_PACKAGE_REPLACED) AlertSound.release(c)
        val panic = PanicLaneStore.hasWork(c)
        val duty = BeatStore.active(c) &&
            action in setOf(Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED, ACTION_WATCHDOG)
        // La alarma del pánico sonó y ya no queda nada que intentar (pasaron 12 h): se dice, no se calla.
        if (action == ACTION_PANIC && !panic) PanicLaneService.showNotice(c, ongoing = false)
        // El teléfono estuvo apagado: eso no es "la app estuvo cerrada" (lo cubre "Sin señales"), pero sí se deja
        // anotado por qué se apagó. Si este aviso de encendido no llega (Xiaomi sin "Inicio automático"),
        // BeatStore.markGap lo nota igual por el reloj.
        if (duty && action == Intent.ACTION_BOOT_COMPLETED) BeatStore.bootReport(c)
        // SOS en ruta (supervisor y administrador): hay un seguimiento guardado y el servicio pudo haber muerto.
        val track = PanicTrackStore.id(c) != null &&
            action in setOf(Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED, ACTION_SOS_TRACK)
        if (!panic && !duty && !track) return
        // Los dos trabajos pueden coincidir: el receptor se suelta cuando termina el último.
        val result = goAsync()
        val left = AtomicInteger((if (panic) 1 else 0) + (if (duty) 1 else 0) + (if (track) 1 else 0))
        val done = { if (left.decrementAndGet() == 0) result.finish() }
        if (panic) PanicLaneService.kick(c, done)
        if (duty) revive(c, done)
        if (track) PanicTrackService.revive(c, done)
    }

    companion object {
        const val ACTION_WATCHDOG = "com.saasdag.saas_dag_app.BEAT_WATCHDOG"
        const val ACTION_PANIC = "com.saasdag.saas_dag_app.PANIC_WATCHDOG"
        const val ACTION_SOS_TRACK = "com.saasdag.saas_dag_app.SOS_TRACK_WATCHDOG"

        /** Enciende el servicio (o le pide un latido ya, si está corriendo); si Android no deja, manda un latido directo. */
        fun revive(c: Context, done: () -> Unit = {}) {
            DutyService.armWatchdog(c)
            if (DutyService.start(c, beatNow = true)) {
                done()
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
                    done()
                }
            }.start()
        }
    }
}
