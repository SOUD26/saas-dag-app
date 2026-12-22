package com.saasdag.saas_dag_app

import android.Manifest
import android.app.AppOpsManager
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.location.LocationManager
import android.os.BatteryManager
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.telephony.TelephonyManager

/**
 * "¿Este teléfono está preparado?": la ÚNICA lectura de los permisos y ajustes que la app necesita para que el
 * latido y la alarma no se mueran. La usan el latido (cada 3 min), la pantalla "Preparar este teléfono" y el
 * pedido de registro del teléfono. Qué cuenta como "falta" lo decide el servidor (private.guard_perms_missing).
 */
object PhoneReady {
    private val miuiMakers = listOf("xiaomi", "redmi", "poco")
    private val strictMakers = miuiMakers + listOf(
        "huawei", "honor", "oppo", "realme", "vivo", "iqoo", "oneplus", "asus", "tecno", "infinix", "itel", "meizu", "zte", "nubia"
    )

    private fun maker(): String = Build.MANUFACTURER.lowercase()
    fun isMiui(): Boolean = miuiMakers.any { maker().contains(it) }
    private fun isStrict(): Boolean = strictMakers.any { maker().contains(it) }

    private fun granted(c: Context, perm: String): Boolean =
        c.checkSelfPermission(perm) == PackageManager.PERMISSION_GRANTED

    fun hasLocation(c: Context): Boolean =
        granted(c, Manifest.permission.ACCESS_FINE_LOCATION) || granted(c, Manifest.permission.ACCESS_COARSE_LOCATION)

    /** "Permitir todo el tiempo": sin él, un servicio que Android revive solo no recibe el GPS (Android 10+). */
    fun hasBackgroundLocation(c: Context): Boolean =
        Build.VERSION.SDK_INT < 29 || granted(c, Manifest.permission.ACCESS_BACKGROUND_LOCATION)

    fun gpsOn(c: Context): Boolean {
        val lm = c.getSystemService(LocationManager::class.java) ?: return true
        return try {
            if (Build.VERSION.SDK_INT >= 28) lm.isLocationEnabled
            else lm.isProviderEnabled(LocationManager.GPS_PROVIDER) || lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
        } catch (_: Exception) { true }
    }

    fun batteryOk(c: Context): Boolean {
        val pm = c.getSystemService(PowerManager::class.java)
        return Build.VERSION.SDK_INT < 23 || (pm?.isIgnoringBatteryOptimizations(c.packageName) ?: true)
    }

    /** "Ahorro de batería" encendido: Android frena la app y la ubicación con la pantalla apagada. */
    fun powerSave(c: Context): Boolean = c.getSystemService(PowerManager::class.java)?.isPowerSaveMode ?: false

    /**
     * ¿Está enchufado? Es lo que se muestra como "cargando". BatteryManager.isCharging dice que no con un cargador lento
     * aunque la batería suba (visto en el Redmi el 21/12): por eso se mira el cable, no la velocidad. Nulo = no lo dice.
     */
    fun pluggedIn(c: Context): Boolean? = try {
        val v = c.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))?.getIntExtra(BatteryManager.EXTRA_PLUGGED, -1) ?: -1
        if (v < 0) null else v != 0
    } catch (_: Exception) { null }

    private fun global(c: Context, key: String, missing: Int): Int =
        try { Settings.Global.getInt(c.contentResolver, key, missing) } catch (_: Exception) { missing }

    /** Datos móviles encendidos. Si el teléfono no lo dice, se toma como encendidos (no se acusa sin saber). */
    private fun mobileData(c: Context): Boolean = try {
        if (Build.VERSION.SDK_INT >= 26) c.getSystemService(TelephonyManager::class.java)?.isDataEnabled ?: true
        else global(c, "mobile_data", 1) != 0
    } catch (_: Exception) { global(c, "mobile_data", 1) != 0 }

    /** El interruptor que tiene cortado el internet ahora mismo (modo avión, o datos y Wi-Fi apagados), o nulo. */
    fun handCut(c: Context): String? = PowerRule.handCut(
        airplane = global(c, Settings.Global.AIRPLANE_MODE_ON, 0) == 1,
        mobileData = mobileData(c),
        wifi = global(c, Settings.Global.WIFI_ON, 1) != 0,
    )

    fun notificationsOn(c: Context): Boolean =
        c.getSystemService(NotificationManager::class.java)?.areNotificationsEnabled() ?: true

    fun canFullScreen(c: Context): Boolean {
        val nm = c.getSystemService(NotificationManager::class.java)
        return if (Build.VERSION.SDK_INT >= 34) nm?.canUseFullScreenIntent() ?: false else true
    }

    fun canOverlay(c: Context): Boolean = Build.VERSION.SDK_INT < 23 || Settings.canDrawOverlays(c)

    /**
     * Permisos propios de MIUI/HyperOS (no son de Android): 10020 = mostrar en pantalla de bloqueo,
     * 10021 = abrir ventanas en segundo plano. 1 = permitido, 0 = negado, -1 = el teléfono no lo dice.
     */
    fun miuiOp(c: Context, op: Int): Int = try {
        val ops = c.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        val m = AppOpsManager::class.java.getMethod(
            "checkOpNoThrow", Int::class.javaPrimitiveType, Int::class.javaPrimitiveType, String::class.java
        )
        val r = m.invoke(ops, op, android.os.Process.myUid(), c.packageName) as Int
        if (r == AppOpsManager.MODE_ALLOWED) 1 else 0
    } catch (_: Exception) { -1 }

    /** "Inicio automático" de Xiaomi: 1 = encendido, 0 = apagado, -1 = el teléfono no lo dice. */
    fun miuiAutostart(c: Context): Int = try {
        val cls = Class.forName("android.miui.AppOpsUtils")
        val m = cls.getMethod("getApplicationAutoStart", Context::class.java, String::class.java)
        if ((m.invoke(null, c, c.packageName) as Int) == 0) 1 else 0
    } catch (_: Throwable) { -1 }

    /** Lo que el guarda o el supervisor confirmó a mano en la app, cuando el teléfono no deja leerlo. */
    private fun confirmed(c: Context, key: String): Boolean =
        c.applicationContext.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            .getBoolean("flutter.$key", false)

    /** true / false, o null si este teléfono no tiene ese ajuste. */
    fun autostart(c: Context): Boolean? {
        if (!isStrict()) return null
        return when (if (isMiui()) miuiAutostart(c) else -1) {
            1 -> true
            0 -> false
            else -> confirmed(c, "autostart_ok")
        }
    }

    fun miuiPerms(c: Context): Boolean? {
        if (!isMiui()) return null
        val lock = miuiOp(c, 10020)
        val bg = miuiOp(c, 10021)
        return when {
            lock == 0 || bg == 0 -> false
            lock == 1 && bg == 1 -> true
            else -> confirmed(c, "miui_perms_ok")
        }
    }

    /** La lista completa, con las mismas llaves que guarda el servidor en cada latido. */
    fun read(c: Context): Map<String, Any> {
        val m = linkedMapOf<String, Any>(
            "location" to if (hasLocation(c)) "ok" else "denied",
            "gps_on" to gpsOn(c),
            "notifications" to notificationsOn(c),
            "battery_ok" to batteryOk(c),
            "bg_location" to hasBackgroundLocation(c),
            "full_screen" to canFullScreen(c),
            "overlay" to canOverlay(c),
            "power_save" to powerSave(c),
        )
        autostart(c)?.let { m["autostart"] = it }
        miuiPerms(c)?.let { m["miui"] = it }
        return m
    }
}
