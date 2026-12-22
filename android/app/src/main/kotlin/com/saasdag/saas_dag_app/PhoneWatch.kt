package com.saasdag.saas_dag_app

import android.app.AppOpsManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.location.LocationManager
import android.net.ConnectivityManager
import android.net.Network
import android.os.Build
import android.os.PowerManager

/**
 * Escucha lo que el guarda (o Android) cambia en el teléfono durante el turno y lo avisa AL MOMENTO, sin la app de
 * Flutter (2026-12-22, lo pidió Isaac). Antes, con la app cerrada, apagar el GPS se sabía recién en el latido de cada 3 min.
 *   Con internet: GPS, permiso de ubicación, ahorro de batería, batería baja → sale un latido ya ([beat]).
 *   Lo que corta el internet: modo avión, datos y Wi-Fi apagados → no hay cómo avisar. Se anota la causa y la hora en
 *   BeatStore y viaja con el primer latido cuando vuelve la señal, que también sale ya.
 * Vive lo que vive el reloj del servicio de turno: fuera del turno no escucha nada.
 */
class PhoneWatch(private val c: Context, private val beat: () -> Unit) {
    /** Lo que se vigila. Si nada de esto cambió, no sale un latido (Android repite el mismo aviso varias veces). */
    data class State(val location: Boolean, val gps: Boolean, val unrestricted: Boolean, val powerSave: Boolean, val low: Boolean)

    private var on = false
    private var last: State? = null
    private var low = false

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent?) {
            when (intent?.action) {
                Intent.ACTION_BATTERY_LOW -> low = true
                Intent.ACTION_BATTERY_OKAY -> low = false
                // Con el modo avión puesto puede seguir el Wi-Fi: solo es un corte si de verdad no quedó internet.
                Intent.ACTION_AIRPLANE_MODE_CHANGED -> if (!hasNetwork()) BeatStore.offline(c, PhoneReady.switchedOff(c))
            }
            check()
        }
    }

    private val ops = AppOpsManager.OnOpChangedListener { _, _ -> check() }

    private val network = object : ConnectivityManager.NetworkCallback() {
        override fun onLost(network: Network) = BeatStore.offline(c, PhoneReady.switchedOff(c))
        override fun onAvailable(network: Network) {
            BeatStore.online(c)
            if (BeatStore.waiting(c)) beat() // había algo sin avisar: no espera la vuelta
        }
    }

    fun start() {
        if (on) return
        on = true
        last = read()
        val f = IntentFilter().apply {
            addAction(LocationManager.PROVIDERS_CHANGED_ACTION)
            addAction(LocationManager.MODE_CHANGED_ACTION)
            addAction(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED)
            addAction(WHITELIST_CHANGED)
            addAction(Intent.ACTION_BATTERY_LOW)
            addAction(Intent.ACTION_BATTERY_OKAY)
            addAction(Intent.ACTION_AIRPLANE_MODE_CHANGED)
        }
        // Cada escucha por separado: si un teléfono no deja una, las demás siguen (y el latido de cada 3 min también).
        quiet { if (Build.VERSION.SDK_INT >= 33) c.registerReceiver(receiver, f, Context.RECEIVER_NOT_EXPORTED) else c.registerReceiver(receiver, f) }
        quiet { c.getSystemService(AppOpsManager::class.java)?.startWatchingMode(AppOpsManager.OPSTR_FINE_LOCATION, c.packageName, ops) }
        quiet { c.getSystemService(ConnectivityManager::class.java)?.registerDefaultNetworkCallback(network) }
        if (!hasNetwork()) BeatStore.offline(c, PhoneReady.switchedOff(c)) // el servicio revivió ya sin internet
    }

    fun stop() {
        if (!on) return
        on = false
        quiet { c.unregisterReceiver(receiver) }
        quiet { c.getSystemService(AppOpsManager::class.java)?.stopWatchingMode(ops) }
        quiet { c.getSystemService(ConnectivityManager::class.java)?.unregisterNetworkCallback(network) }
    }

    private fun read() = State(
        PhoneReady.hasLocation(c), PhoneReady.gpsOn(c), PhoneReady.batteryOk(c), PhoneReady.powerSave(c), low
    )

    @Synchronized
    private fun check() {
        val now = read()
        if (now == last) return
        last = now
        beat()
    }

    private fun hasNetwork(): Boolean = try {
        c.getSystemService(ConnectivityManager::class.java)?.activeNetwork != null
    } catch (_: Exception) { true }

    private fun quiet(f: () -> Unit) {
        try { f() } catch (e: Exception) { android.util.Log.w("saasdag", "PhoneWatch: $e") }
    }

    private companion object {
        /** "Batería sin límite" cambió para alguna app. Android lo avisa pero no publica el nombre en su SDK. */
        const val WHITELIST_CHANGED = "android.os.action.POWER_SAVE_WHITELIST_CHANGED"
    }
}
