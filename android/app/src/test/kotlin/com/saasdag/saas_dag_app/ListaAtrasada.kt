package com.saasdag.saas_dag_app

import android.app.NotificationManager
import android.content.Context
import android.service.notification.StatusBarNotification
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.shadows.ShadowNotificationManager
import org.robolectric.shadows.ShadowSystemClock
import java.time.Duration

/** Android lista un aviso un instante después de mostrarlo o quitarlo: mientras [quieta] tenga algo, contesta eso. */
@Implements(NotificationManager::class)
class ListaAtrasada : ShadowNotificationManager() {
    @Implementation
    public override fun getActiveNotifications(): Array<StatusBarNotification> =
        quieta?.let { copia(it) } ?: super.getActiveNotifications()

    companion object {
        private var quieta: Array<StatusBarNotification>? = null

        /** Android entrega copias: cambiar una no cambia la de la barra. */
        private fun copia(a: Array<StatusBarNotification>) = a.map { it.clone() }.toTypedArray()

        /** Desde aquí la lista se queda como está, aunque la app muestre o quite avisos. */
        fun parar(nm: NotificationManager) { quieta = copia(nm.activeNotifications) }
        fun alDia() { quieta = null }

        /** Pasan los segundos en que se le cree a la app: nada de una prueba llega a la siguiente. */
        fun olvidar(app: Context) {
            alDia()
            ShadowSystemClock.advanceBy(Duration.ofSeconds(6))
            AlertSound.release(app)
        }
    }
}
