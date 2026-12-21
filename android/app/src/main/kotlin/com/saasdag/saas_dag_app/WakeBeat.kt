package com.saasdag.saas_dag_app

import android.content.Context

/**
 * "Despertar" (type = "wake"): el servidor lleva rato sin latido de un guarda de turno y pide uno ya.
 * No muestra nada. Si hay un turno guardado en este teléfono, enciende el servicio de turno (aunque Android haya
 * cerrado la app: este aviso llega con prioridad alta y Android deja encenderlo) y el servicio manda el latido.
 * Ya no depende de que la app de Flutter siga viva.
 */
object WakeBeat {
    fun request(context: Context) {
        val c = context.applicationContext
        if (PanicLaneStore.hasWork(c)) PanicLaneService.kick(c) // el teléfono está despierto: que salga también el pánico
        if (!BeatStore.active(c)) return
        // Si el reloj dio una vuelta hace menos de un minuto, ya hay un latido reciente: no se repite.
        if (DutyService.running() && System.currentTimeMillis() - BeatStore.lastTick(c) < 60_000L) return
        BeatReceiver.revive(c)
    }
}
