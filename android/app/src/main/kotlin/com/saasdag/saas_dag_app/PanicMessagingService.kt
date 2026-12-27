package com.saasdag.saas_dag_app

import com.google.firebase.messaging.RemoteMessage
import io.flutter.plugins.firebase.messaging.FlutterFirebaseMessagingService

/**
 * Recibe los avisos de Firebase aunque la app esté cerrada (no "forzada a detener").
 * Pánico y "pánico atendido" se manejan aquí, en nativo, sin esperar a Flutter.
 * Todo lo demás (y el token) sigue al plugin de Flutter.
 */
class PanicMessagingService : FlutterFirebaseMessagingService() {
    override fun onMessageReceived(remoteMessage: RemoteMessage) {
        val data = remoteMessage.data
        when (data["type"]) {
            "panic" -> PanicAlarm.show(applicationContext, data)
            "panic_attended" -> PanicAlarm.attended(applicationContext, data)
            "panic_closed" -> PanicAlarm.closed(applicationContext, data)
            "notice" -> GuardNotice.show(applicationContext, data)
            "wake" -> WakeBeat.request(applicationContext)
            else -> super.onMessageReceived(remoteMessage)
        }
    }
}
