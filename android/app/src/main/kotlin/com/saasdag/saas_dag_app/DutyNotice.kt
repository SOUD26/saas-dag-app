package com.saasdag.saas_dag_app

import android.app.Notification
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * UNA regla para la notificación fija del turno: qué dice y a dónde lleva al tocarla. Dice lo que pasa AHORA; un
 * "Último reporte" con la ubicación apagada hacía creer que todo iba bien (prueba 6, 2026-12-26). Prueba: DutyNoticeTest.
 */
object DutyNoticeRule {
    enum class Go { APP, APP_PERMISSIONS, LOCATION_SETTINGS }
    data class Notice(val text: String, val go: Go)

    /**
     * [lastReport]: la hora del último reporte que el servidor recibió, ya escrita; null si no hay ninguno.
     * [following]: el teléfono está siguiendo el camino del guarda. Solo se suma cuando lo demás anda bien: sin permiso o con la
     * ubicación apagada no hay recorrido que guardar.
     */
    fun of(authBad: Boolean, hasLocation: Boolean, gpsOn: Boolean, lastReport: String?, following: Boolean = false): Notice {
        val notice = plain(authBad, hasLocation, gpsOn, lastReport)
        return if (following && notice.go == Go.APP && !authBad) notice.copy(text = "${notice.text} Guardando su recorrido.") else notice
    }

    private fun plain(authBad: Boolean, hasLocation: Boolean, gpsOn: Boolean, lastReport: String?): Notice = when {
        authBad -> Notice("Abra la app: hay que volver a entrar para seguir reportando.", Go.APP)
        !hasLocation -> Notice("Falta el permiso de ubicación. Toque para darlo.", Go.APP_PERMISSIONS)
        !gpsOn -> Notice("Ubicación apagada. Toque para activarla.", Go.LOCATION_SETTINGS)
        // "9:46 a.m." ya termina en punto; "09:46" no.
        lastReport != null -> Notice("Último reporte: ${lastReport.trimEnd('.')}. Toque para abrir.", Go.APP)
        else -> Notice("SaaS-DAG está al pendiente. Toque para abrir.", Go.APP)
    }
}

object DutyNotice {
    fun build(context: Context, site: String, lastStoredAt: Long): Notification {
        val notice = DutyNoticeRule.of(
            authBad = BeatStore.authBad(context),
            hasLocation = PhoneReady.hasLocation(context),
            gpsOn = PhoneReady.gpsOn(context),
            lastReport = if (lastStoredAt > 0) hour(context, lastStoredAt) else null,
            following = TrackLane.following,
        )
        val open = when (notice.go) {
            DutyNoticeRule.Go.APP -> Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
            DutyNoticeRule.Go.APP_PERMISSIONS ->
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}"))
            DutyNoticeRule.Go.LOCATION_SETTINGS -> Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS)
        }.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, DutyService.CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context).setPriority(Notification.PRIORITY_LOW)
        }
        return b.setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("Turno activo en $site")
            .setContentText(notice.text)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_SERVICE)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setContentIntent(PendingIntent.getActivity(context, 0, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
            .build()
    }

    /** La hora como la muestra este teléfono: 24 horas o 12. */
    fun hour(context: Context, at: Long): String =
        SimpleDateFormat(if (android.text.format.DateFormat.is24HourFormat(context)) "HH:mm" else "h:mm a", Locale.getDefault())
            .format(Date(at))
}
