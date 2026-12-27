package com.saasdag.saas_dag_app

import android.app.Notification
import android.app.Service
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.shadows.ShadowService

/** Android acepta el pedido y después no deja mostrar el servicio: así falla al arrancar. */
@Implements(Service::class)
class ServicioNegado : ShadowService() {
    @Implementation
    override fun startForeground(id: Int, notification: Notification?, type: Int) {
        if (negar) throw IllegalStateException("no permitido")
        super.startForeground(id, notification, type)
    }

    companion object {
        var negar = false
    }
}
