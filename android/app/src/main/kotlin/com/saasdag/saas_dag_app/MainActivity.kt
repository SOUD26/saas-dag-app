package com.saasdag.saas_dag_app

import android.Manifest
import android.app.AppOpsManager
import android.app.NotificationManager
import android.content.Context
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import android.telephony.SmsManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        const val ENGINE_ID = "saasdag_main"
        /** La pantalla abierta ahora (null si el guarda la deslizó de recientes pero el turno sigue). */
        @Volatile var current: MainActivity? = null
        /** Motor al que ya se le registraron los plugins (no se repiten al volver a abrir la pantalla). */
        private var registered: FlutterEngine? = null
    }

    // Con turno activo, deslizar la app de recientes cierra la pantalla pero NO el motor de Flutter: así el reloj
    // del latido sigue corriendo (el servicio de turno mantiene vivo el proceso). Al terminar el turno se libera.
    override fun getCachedEngineId(): String? =
        if (FlutterEngineCache.getInstance().contains(ENGINE_ID)) ENGINE_ID else null

    override fun shouldDestroyEngineWithHost(): Boolean = !DutyService.wanted

    override fun onDestroy() {
        if (current === this) current = null
        super.onDestroy()
    }

    /** Se acabó el turno: si la pantalla ya no existe, el motor que quedaba vivo se libera. */
    private fun releaseEngineIfHeadless(engine: FlutterEngine) {
        FlutterEngineCache.getInstance().remove(ENGINE_ID)
        if (current == null) {
            android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                if (current == null && !DutyService.wanted) {
                    try { engine.destroy() } catch (_: Exception) {}
                    if (registered === engine) registered = null
                }
            }, 1500)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        current = this
        PanicAlarm.ensureChannels(this)
        GuardNotice.ensureChannel(this)
        RoundAlarm.ensureChannel(this)
        GuardNotice.capture(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        GuardNotice.capture(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        if (registered !== flutterEngine) {
            super.configureFlutterEngine(flutterEngine)
            registered = flutterEngine
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "saasdag/alarm").setMethodCallHandler { call, result ->
            when (call.method) {
                "stopAll" -> { PanicAlarm.stopAll(this); result.success(true) }
                "takeNotice" -> result.success(GuardNotice.take())
                "clearNotices" -> { GuardNotice.clearAll(this); result.success(true) }
                "stopRoundAlarm" -> { RoundAlarm.stop(this); result.success(true) }
                "manufacturer" -> result.success(Build.MANUFACTURER.lowercase())
                // Nombre legible del teléfono ("Xiaomi Redmi Note 12"): la administración ve en cuál recibe avisos cada quien.
                "deviceLabel" -> result.success(
                    if (Build.MODEL.startsWith(Build.MANUFACTURER, ignoreCase = true)) Build.MODEL
                    else "${Build.MANUFACTURER.replaceFirstChar { it.uppercase() }} ${Build.MODEL}")
                // Identidad estable del teléfono (sobrevive a borrar datos y reinstalar; la app doble tiene otra).
                "androidId" -> result.success(Settings.Secure.getString(contentResolver, Settings.Secure.ANDROID_ID))
                "canFullScreen" -> {
                    val nm = getSystemService(NotificationManager::class.java)
                    result.success(if (Build.VERSION.SDK_INT >= 34) nm?.canUseFullScreenIntent() ?: false else true)
                }
                "openFullScreenSettings" -> {
                    val ok = if (Build.VERSION.SDK_INT >= 34) {
                        tryStart(Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT, Uri.parse("package:$packageName")))
                    } else false
                    if (!ok) openAppDetails()
                    result.success(true)
                }
                "openAutostart" -> { result.success(openAutostart()) }
                "canOverlay" -> result.success(Build.VERSION.SDK_INT < 23 || Settings.canDrawOverlays(this))
                "openOverlaySettings" -> {
                    if (!tryStart(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName")))) openAppDetails()
                    result.success(true)
                }
                "sendSms" -> {
                    val nums = call.argument<List<String>>("numbers") ?: emptyList()
                    val text = call.argument<String>("text") ?: ""
                    result.success(sendSms(nums, text))
                }
                "startDuty" -> {
                    DutyService.start(this, call.argument<String>("site") ?: "su sitio")
                    FlutterEngineCache.getInstance().put(ENGINE_ID, flutterEngine)
                    result.success(true)
                }
                "stopDuty" -> {
                    DutyService.stop(this)
                    releaseEngineIfHeadless(flutterEngine)
                    result.success(true)
                }
                "batteryOk" -> {
                    val pm = getSystemService(PowerManager::class.java)
                    result.success(Build.VERSION.SDK_INT < 23 || (pm?.isIgnoringBatteryOptimizations(packageName) ?: true))
                }
                "batteryLevel" -> {
                    val bm = getSystemService(android.os.BatteryManager::class.java)
                    val pct = bm?.getIntProperty(android.os.BatteryManager.BATTERY_PROPERTY_CAPACITY) ?: -1
                    val charging = bm?.isCharging ?: false
                    result.success(mapOf("pct" to pct, "charging" to charging))
                }
                "requestBattery" -> {
                    val ok = tryStart(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")))
                    if (!ok) tryStart(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                    result.success(true)
                }
                "shareText" -> {
                    // Menú de compartir de Android (WhatsApp, correo, SMS...): sin complementos nuevos.
                    val send = Intent(Intent.ACTION_SEND).setType("text/plain")
                        .putExtra(Intent.EXTRA_TEXT, call.argument<String>("text") ?: "")
                    result.success(tryStart(Intent.createChooser(send, call.argument<String>("title") ?: "Compartir")))
                }
                // Xiaomi / Redmi / Poco esconden en "Otros permisos" lo que la pantalla roja necesita.
                "miuiPerms" -> result.success(mapOf("lock" to miuiOp(10020), "bg" to miuiOp(10021)))
                "openMiuiPerms" -> result.success(openMiuiPerms())
                "testAlarm" -> {
                    PanicAlarm.show(this, mapOf("event_id" to "prueba", "sender_name" to "PRUEBA", "site_name" to "Este teléfono"))
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun tryStart(intent: Intent): Boolean = try {
        startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)); true
    } catch (_: Exception) { false }

    private fun openAppDetails() {
        tryStart(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
    }

    /**
     * Permisos propios de MIUI/HyperOS (no son de Android): 10020 = mostrar en pantalla de bloqueo,
     * 10021 = abrir ventanas en segundo plano. 1 = permitido, 0 = negado, -1 = no se pudo saber (otro teléfono
     * o versión que no lo dice): entonces la app pide confirmarlo a mano y probar la alarma.
     */
    private fun miuiOp(op: Int): Int = try {
        val ops = getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        val m = AppOpsManager::class.java.getMethod(
            "checkOpNoThrow", Int::class.javaPrimitiveType, Int::class.javaPrimitiveType, String::class.java
        )
        val r = m.invoke(ops, op, android.os.Process.myUid(), packageName) as Int
        if (r == AppOpsManager.MODE_ALLOWED) 1 else 0
    } catch (_: Exception) { -1 }

    /** Abre "Otros permisos" de la app en Xiaomi; si no existe, la ficha de la app. */
    private fun openMiuiPerms(): Boolean {
        val editor = Intent("miui.intent.action.APP_PERM_EDITOR").putExtra("extra_pkgname", packageName)
        val candidates = listOf(
            Intent(editor).setClassName("com.miui.securitycenter", "com.miui.permcenter.permissions.PermissionsEditorActivity"),
            Intent(editor).setClassName("com.miui.securitycenter", "com.miui.permcenter.permissions.AppPermissionsEditorActivity"),
            editor,
        )
        for (c in candidates) {
            if (tryStart(c)) return true
        }
        openAppDetails()
        return false
    }

    // Cada fabricante esconde el "inicio automático" en un lugar distinto: se prueban los conocidos.
    private fun openAutostart(): Boolean {
        val candidates = listOf(
            ComponentName("com.miui.securitycenter", "com.miui.permcenter.autostart.AutoStartManagementActivity"),
            ComponentName("com.huawei.systemmanager", "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity"),
            ComponentName("com.huawei.systemmanager", "com.huawei.systemmanager.optimize.process.ProtectActivity"),
            ComponentName("com.hihonor.systemmanager", "com.hihonor.systemmanager.startupmgr.ui.StartupNormalAppListActivity"),
            ComponentName("com.coloros.safecenter", "com.coloros.safecenter.permission.startup.StartupAppListActivity"),
            ComponentName("com.coloros.safecenter", "com.coloros.safecenter.startupapp.StartupAppListActivity"),
            ComponentName("com.oppo.safe", "com.oppo.safe.permission.startup.StartupAppListActivity"),
            ComponentName("com.vivo.permissionmanager", "com.vivo.permissionmanager.activity.BgStartUpManagerActivity"),
            ComponentName("com.iqoo.secure", "com.iqoo.secure.ui.phoneoptimize.AddWhiteListActivity"),
            ComponentName("com.oneplus.security", "com.oneplus.security.chainlaunch.view.ChainLaunchAppListActivity"),
            ComponentName("com.asus.mobilemanager", "com.asus.mobilemanager.autostart.AutoStartActivity"),
        )
        for (c in candidates) {
            if (tryStart(Intent().setComponent(c))) return true
        }
        openAppDetails()
        return false
    }

    /** SMS de respaldo del pánico (sin internet o sin atender). Devuelve cuántos se enviaron; -1 sin permiso. */
    private fun sendSms(nums: List<String>, text: String): Int {
        if (Build.VERSION.SDK_INT >= 23 && checkSelfPermission(Manifest.permission.SEND_SMS) != PackageManager.PERMISSION_GRANTED) return -1
        val sm: SmsManager = if (Build.VERSION.SDK_INT >= 31) {
            getSystemService(SmsManager::class.java)
        } else {
            @Suppress("DEPRECATION")
            SmsManager.getDefault()
        }
        var n = 0
        for (num in nums) {
            try {
                sm.sendMultipartTextMessage(num, null, sm.divideMessage(text), null, null)
                n++
            } catch (e: Exception) {
                // número inválido o sin servicio: sigue con el siguiente
            }
        }
        return n
    }
}
