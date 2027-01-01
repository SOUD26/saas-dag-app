package com.saasdag.saas_dag_app

import android.provider.Settings
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** Diseño avisos-y-botones-de-las-pantallas.md, C10. */
@RunWith(RobolectricTestRunner::class)
class NotificationSettingsTest {
    @Test
    @Config(sdk = [34], manifest = Config.NONE)
    fun c10AbreLasNotificacionesDeLaApp() {
        val i = NotificationSettings.intent("una.app")
        assertEquals(Settings.ACTION_APP_NOTIFICATION_SETTINGS, i.action)
        assertEquals("una.app", i.getStringExtra(Settings.EXTRA_APP_PACKAGE))
    }

    @Test
    @Config(sdk = [24], manifest = Config.NONE)
    fun c10EnAndroid7AbreLaInformacionDeLaApp() {
        val i = NotificationSettings.intent("una.app")
        assertEquals(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, i.action)
        assertEquals("package:una.app", i.dataString)
    }
}
