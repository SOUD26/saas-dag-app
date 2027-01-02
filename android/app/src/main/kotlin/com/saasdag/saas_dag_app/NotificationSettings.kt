package com.saasdag.saas_dag_app

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings

/** A dónde lleva "ARREGLAR" con las notificaciones apagadas. */
object NotificationSettings {
    /** La pantalla de notificaciones de la app. Android 7 no la tiene por app: se abre la información de la app. */
    fun intent(pkg: String, sdk: Int = Build.VERSION.SDK_INT): Intent =
        if (sdk >= Build.VERSION_CODES.O) {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, pkg)
        } else {
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$pkg"))
        }
}
