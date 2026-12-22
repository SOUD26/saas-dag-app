package com.saasdag.saas_dag_app

import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.telephony.SmsManager

/**
 * La respuesta de la red a cada SMS del pánico, llegue cuando llegue. Está en el manifiesto (no en la memoria de quien
 * lo mandó): una confirmación que tarda un minuto, o que llega con la app ya cerrada, también se cuenta.
 */
class PanicSmsReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val u = intent?.data ?: return
        val index = u.getQueryParameter("i")?.toIntOrNull() ?: return
        val attempt = u.getQueryParameter("k")?.toIntOrNull() ?: return
        val state = when (resultCode) {
            Activity.RESULT_OK -> PanicLaneRule.SmsState.OK
            SmsManager.RESULT_ERROR_RADIO_OFF, SmsManager.RESULT_ERROR_NO_SERVICE,
            SmsManager.RESULT_RADIO_NOT_AVAILABLE, SmsManager.RESULT_RIL_RADIO_NOT_AVAILABLE -> PanicLaneRule.SmsState.NO_LINE
            else -> PanicLaneRule.SmsState.FAIL
        }
        val c = context.applicationContext
        PanicLaneStore.smsAnswered(c, u.getQueryParameter("id") ?: return, index, attempt, state) ?: return
        if (!PanicLaneStore.hasWork(c)) {
            PanicLaneService.showNotice(c, ongoing = false)
            return
        }
        // Falta algo (repetir a quien no salió, o decirle la cuenta al caso) y el carril pudo haberse apagado.
        val result = goAsync()
        PanicLaneService.kick(c) { result?.finish() }
    }

    companion object {
        /** Cada intento de cada número lleva su propia dirección: Android no confunde la respuesta de uno con la de otro. */
        fun intent(c: Context, id: String, index: Int, attempt: Int): Intent =
            Intent(c, PanicSmsReceiver::class.java).setData(
                Uri.Builder().scheme("panico-sms").authority("respuesta")
                    .appendQueryParameter("id", id).appendQueryParameter("i", "$index").appendQueryParameter("k", "$attempt").build()
            )
    }
}
