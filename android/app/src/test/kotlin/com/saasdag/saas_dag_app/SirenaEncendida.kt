package com.saasdag.saas_dag_app

import android.app.Application
import android.content.Intent
import org.robolectric.Robolectric
import org.robolectric.android.controller.ServiceController

/** Un pánico suena en este teléfono: la sirena es el servicio, no su aviso. Se calla con [PanicAlarm.stopAll]. */
fun enciendeLaSirena(app: Application, event: String? = "p"): ServiceController<PanicAlarmService> =
    Robolectric.buildService(PanicAlarmService::class.java, Intent(app, PanicAlarmService::class.java).apply {
        if (event != null) putExtra("event_id", event)
    }).create().startCommand(0, 1)
