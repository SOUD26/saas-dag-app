package com.saasdag.saas_dag_app

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel

/**
 * "Despertar" (type = "wake"): el servidor lleva 8 min sin latido de un guarda de turno y pide uno ya.
 * No muestra nada. Solo si hay turno activo y el motor de la app sigue vivo (aunque la pantalla se haya deslizado de
 * recientes) le avisa a Flutter, que manda el latido. Si Android ya mató la app, no hay nada que despertar:
 * a los 10 min el servidor abre la alerta "Sin señales".
 */
object WakeBeat {
    fun request(context: Context) {
        if (!DutyService.wanted) return
        val engine = FlutterEngineCache.getInstance().get(MainActivity.ENGINE_ID) ?: return
        // Mantiene el procesador despierto lo justo para leer el GPS y mandar el latido.
        try {
            context.getSystemService(PowerManager::class.java)
                ?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "saasdag:wake")
                ?.acquire(45_000L)
        } catch (_: Exception) {
        }
        Handler(Looper.getMainLooper()).post {
            try {
                MethodChannel(engine.dartExecutor.binaryMessenger, "saasdag/alarm").invokeMethod("wakeBeat", null)
            } catch (_: Exception) {
            }
        }
    }
}
