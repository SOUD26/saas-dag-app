package com.saasdag.saas_dag_app

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.provider.Settings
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

        /** ¿La app (su motor, donde vive la cola del SOS) sigue viva, con pantalla o sin ella? */
        fun appAlive(): Boolean = current != null || FlutterEngineCache.getInstance().contains(ENGINE_ID)

        /**
         * El motor se guardó para que un SOS sin confirmar siguiera saliendo con la pantalla cerrada. Si ya no hay
         * pantalla, ni turno, ni SOS por salir, se libera. Se puede llamar desde cualquier hilo.
         */
        fun releaseEngineIfIdle(context: Context) {
            val c = context.applicationContext
            android.os.Handler(android.os.Looper.getMainLooper()).post {
                if (current != null || DutyService.wanted || PanicTrackStore.pending(c)) return@post
                val engine = FlutterEngineCache.getInstance().get(ENGINE_ID) ?: return@post
                FlutterEngineCache.getInstance().remove(ENGINE_ID)
                try { engine.destroy() } catch (_: Exception) {}
                if (registered === engine) registered = null
            }
        }
    }

    // Con turno activo, deslizar la app de recientes cierra la pantalla pero NO el motor de Flutter: así el reloj
    // del latido sigue corriendo (el servicio de turno mantiene vivo el proceso). Al terminar el turno se libera.
    override fun getCachedEngineId(): String? =
        if (FlutterEngineCache.getInstance().contains(ENGINE_ID)) ENGINE_ID else null

    // Lo mismo con un SOS en ruta que el servidor todavía no confirmó: la cola que lo envía vive en el motor.
    override fun shouldDestroyEngineWithHost(): Boolean = !DutyService.wanted && !PanicTrackStore.pending(this)

    /**
     * UNA regla para conservar la app viva por un SOS: mientras haya uno que el servidor no confirmó, el motor (donde
     * vive la cola que lo envía) queda guardado, así sobrevive a cerrar la pantalla, se reutiliza al reabrir y
     * [appAlive] dice la verdad. La llaman apretar SOS, reabrir la app y cerrar la pantalla.
     */
    private fun keepEngineWhileSosPending() {
        if (!PanicTrackStore.pending(this)) return
        val engine = flutterEngine ?: return
        if (!FlutterEngineCache.getInstance().contains(ENGINE_ID)) FlutterEngineCache.getInstance().put(ENGINE_ID, engine)
    }

    override fun onDestroy() {
        CarteroVacio.note(this, "— se cerró la pantalla de la app (turno activo: ${DutyService.wanted})")
        keepEngineWhileSosPending()
        if (current === this) current = null
        super.onDestroy()
    }

    /** Se acabó el turno: si la pantalla ya no existe, el motor que quedaba vivo se libera. */
    private fun releaseEngineIfHeadless(engine: FlutterEngine) {
        if (PanicTrackStore.pending(this)) return // un SOS sin confirmar todavía lo necesita: lo suelta releaseEngineIfIdle
        FlutterEngineCache.getInstance().remove(ENGINE_ID)
        if (current == null) {
            android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                if (current == null && !DutyService.wanted && !PanicTrackStore.pending(this)) {
                    try { engine.destroy() } catch (_: Exception) {}
                    if (registered === engine) registered = null
                }
            }, 1500)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        current = this
        CarteroVacio.note(this, "— abrieron la app")
        CarteroVacio.schedule(this, 60_000L, onlyIfMissing = true)
        PanicAlarm.ensureChannels(this)
        AlertSound.ensureChannels(this)
        // Si Android cerró la app mientras timbraba una roja, aquí vuelve el volumen de la persona.
        AlertSound.release(this)
        RoundAlarm.ensureChannel(this)
        GuardNotice.capture(intent)
    }

    /** Ya tiene la app a la vista: la roja o la naranja que suena se calla y su aviso se queda en la barra. */
    override fun onResume() {
        super.onResume()
        AlertSound.silence(this)
    }

    override fun onStart() {
        super.onStart()
        PanicNotice.appOpen(true)
    }

    /** Salió de la app: su pantalla grande ya no se ve, aunque Flutter la siga dibujando. */
    override fun onStop() {
        PanicNotice.appOpen(false)
        super.onStop()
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
            PanicNotice.appShows(null) // la app empieza de nuevo y todavía no dibuja nada
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CarteroVacio.CHANNEL).setMethodCallHandler { call, result ->
            CarteroVacio.note(this, "GUARDÓ ${call.arguments}")
            result.success(true)
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "saasdag/alarm").setMethodCallHandler { call, result ->
            when (call.method) {
                // La persona calló este teléfono desde la app, o la app supo que ya no hay por qué sonar.
                "stopAll" -> { PanicAnswerRun.hushed(this); result.success(true) }
                // La pantalla grande de la app enseña ese pánico. Sin número: ninguno.
                "panicShown" -> { PanicNotice.appShows(call.argument<String>("id")?.ifEmpty { null }); result.success(true) }
                "takeNotice" -> result.success(GuardNotice.take())
                "clearNotices" -> { GuardNotice.clearAll(this); result.success(true) }
                // Se abrió esa alerta en la app: su aviso sale de la barra y deja de sonar.
                "alertSeen" -> { AlertSound.seen(this, call.argument<String>("id") ?: ""); result.success(true) }
                "stopRoundAlarm" -> { RoundAlarm.stop(this); result.success(true) }
                "manufacturer" -> result.success(Build.MANUFACTURER.lowercase())
                // Nombre legible del teléfono ("Xiaomi Redmi Note 12"): la administración ve en cuál recibe avisos cada quien.
                "deviceLabel" -> result.success(
                    if (Build.MODEL.startsWith(Build.MANUFACTURER, ignoreCase = true)) Build.MODEL
                    else "${Build.MANUFACTURER.replaceFirstChar { it.uppercase() }} ${Build.MODEL}")
                // El contador desde que encendió (no cambia si alguien mueve la hora) y en qué encendido va: ver PhoneClock.
                "upClock" -> result.success(mapOf("up_ms" to SystemClock.elapsedRealtime(), "boot" to BeatStore.bootCount(this)))
                // Identidad estable del teléfono (sobrevive a borrar datos y reinstalar; la app doble tiene otra).
                "androidId" -> result.success(Settings.Secure.getString(contentResolver, Settings.Secure.ANDROID_ID))
                "canFullScreen" -> result.success(PhoneReady.canFullScreen(this))
                "openFullScreenSettings" -> {
                    val ok = if (Build.VERSION.SDK_INT >= 34) {
                        tryStart(Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT, Uri.parse("package:$packageName")))
                    } else false
                    if (!ok) openAppDetails()
                    result.success(true)
                }
                "openAutostart" -> { result.success(openAutostart()) }
                "canOverlay" -> result.success(PhoneReady.canOverlay(this))
                "openNotificationSettings" -> {
                    if (!tryStart(NotificationSettings.intent(packageName))) openAppDetails()
                    result.success(true)
                }
                "openOverlaySettings" -> {
                    if (!tryStart(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName")))) openAppDetails()
                    result.success(true)
                }
                // SMS de un pánico que manda la app (supervisor, o guarda sin llave): el carril lleva SOLO el SMS, con la
                // misma cuenta por número y la misma repetición. Cómo va: `panicLaneStatus`.
                "panicSmsStart" -> {
                    val id = call.argument<String>("id")
                    val text = call.argument<String>("text") ?: ""
                    val saved = !id.isNullOrEmpty() && PanicLaneStore.add(this, org.json.JSONObject()
                        .put("id", id)
                        .put("sms_only", true)
                        .put("pressed_at", call.argument<Long>("pressed_at") ?: System.currentTimeMillis())
                        .put("sms_from", System.currentTimeMillis())
                        .put("numbers", org.json.JSONArray((call.argument<List<String>>("numbers") ?: emptyList()).distinct()))
                        .put("sms_not_received", text)
                        .put("sms_unattended", call.argument<String>("text_received") ?: text))
                    if (saved) PanicLaneService.kick(this)
                    result.success(saved)
                }
                // ---------- Carril propio del pánico (PanicLaneService) ----------
                // La llave del teléfono y la dirección del servidor: con eso el carril manda sin sesión.
                "panicServer" -> {
                    PanicLaneStore.setServer(this, call.argument<String>("url") ?: "", call.argument<String>("key") ?: "")
                    result.success(true)
                }
                "panicLaneConfig" -> {
                    val ticket = call.argument<String>("ticket")
                    val url = call.argument<String>("url")
                    val key = call.argument<String>("key")
                    if (ticket.isNullOrEmpty() || url.isNullOrEmpty() || key.isNullOrEmpty()) {
                        PanicLaneStore.unconfigure(this)
                    } else {
                        PanicLaneStore.configure(this, url, key, ticket, call.argument<String>("uid") ?: "")
                    }
                    result.success(PanicLaneStore.configured(this))
                }
                // Teléfonos de la cadena para el SMS de respaldo (se guardan con señal).
                "panicLaneContacts" -> {
                    PanicLaneStore.setContacts(this, call.argument<List<String>>("numbers") ?: emptyList())
                    result.success(true)
                }
                // Pánico presionado: queda guardado y el servicio lo saca. La pantalla no espera a nadie.
                "panicLaneFire" -> {
                    val id = call.argument<String>("id")
                    if (id.isNullOrEmpty()) {
                        result.success(false)
                    } else {
                        val o = org.json.JSONObject()
                        o.put("id", id)
                        o.put("pressed_at", System.currentTimeMillis())
                        o.put("site_id", call.argument<String>("site_id") ?: org.json.JSONObject.NULL)
                        o.put("post_id", call.argument<String>("post_id") ?: org.json.JSONObject.NULL)
                        o.put("lat", call.argument<Double>("lat") ?: org.json.JSONObject.NULL)
                        o.put("lng", call.argument<Double>("lng") ?: org.json.JSONObject.NULL)
                        o.put("no_session", call.argument<Boolean>("no_session") ?: false)
                        o.put("sms_not_received", call.argument<String>("sms_not_received") ?: "")
                        o.put("sms_unattended", call.argument<String>("sms_unattended") ?: "")
                        // true = quedó guardado y con quien lo saque (servicio, trabajo directo o alarma: `kick`).
                        // Si el teléfono no pudo guardarlo, false: la app lo manda con la sesión.
                        val saved = PanicLaneStore.add(this, o)
                        if (saved) PanicLaneService.kick(this)
                        result.success(saved)
                    }
                }
                // El estado REAL de un pánico: lo que el servidor contestó y lo que Android confirmó.
                "panicLaneStatus" -> {
                    val o = PanicLaneStore.get(this, call.argument<String>("id") ?: "")
                    if (o == null) result.success(null) else result.success(mapOf(
                        "pressed_at" to o.optLong("pressed_at"),
                        "sent_at" to o.optLong("sent_at"),
                        "site_name" to o.optString("site_name"),
                        "refused" to o.optBoolean("refused"),
                        "key_bad" to o.optBoolean("key_bad"),
                        "server_message" to o.optString("server_message"),
                        "attended" to o.optBoolean("attended"),
                        "attended_name" to o.optString("attended_name"),
                        "closed" to o.optBoolean("closed"),
                        "online" to PanicLaneNet.online(this),
                    ) + PanicLaneStore.smsStatus(o, System.currentTimeMillis()))
                }
                // "Fue un error": el pánico sigue saliendo; solo se evita el SMS.
                "panicLaneCancel" -> {
                    PanicLaneStore.update(this, call.argument<String>("id") ?: "") { it.put("cancelled", true) }
                    result.success(true)
                }
                // La app lo mandó con la sesión (el carril no tenía llave válida): el carril deja de insistir.
                "panicLaneMarkSent" -> {
                    PanicLaneStore.update(this, call.argument<String>("id") ?: "") {
                        if (it.optLong("sent_at") == 0L) it.put("sent_at", System.currentTimeMillis())
                    }?.let { PanicLaneService.showNotice(this, ongoing = PanicLaneStore.hasWork(this)) }
                    result.success(true)
                }
                // La app vio con la sesión que ya lo atienden (con la llave rechazada el carril no puede preguntarlo).
                "panicLaneMarkAttended" -> {
                    PanicLaneStore.update(this, call.argument<String>("id") ?: "") { it.put("attended", true) }
                    result.success(true)
                }
                // La app lo mandó con la sesión y el servidor dijo que no para siempre.
                "panicLaneMarkRefused" -> {
                    PanicLaneStore.update(this, call.argument<String>("id") ?: "") {
                        if (it.optLong("sent_at") == 0L) it.put("refused", true).put("server_message", call.argument<String>("message") ?: "")
                    }?.let { PanicLaneService.showNotice(this, ongoing = PanicLaneStore.hasWork(this)) }
                    result.success(true)
                }
                // Los que el carril no pudo mandar con la llave (aunque la app estuviera cerrada): los manda la app.
                "panicLaneNeedingApp" -> result.success(PanicLaneStore.needingApp(this, call.argument<String>("uid") ?: "").map { o ->
                    mapOf(
                        "id" to o.optString("id"),
                        "pressed_at" to o.optLong("pressed_at"),
                        "site_id" to if (o.isNull("site_id")) null else o.optString("site_id"),
                        "post_id" to if (o.isNull("post_id")) null else o.optString("post_id"),
                        "lat" to if (o.isNull("lat")) null else o.optDouble("lat"),
                        "lng" to if (o.isNull("lng")) null else o.optDouble("lng"),
                    )
                })
                // SMS pedidos por la app que quedaron a medias al cerrarse: ella vuelve a preguntar si ya atienden.
                "panicSmsPending" -> result.success(PanicLaneStore.smsForApp(this).map { o ->
                    mapOf("id" to o.optString("id"), "pressed_at" to o.optLong("pressed_at"))
                })
                // Al abrir la app: si quedó un pánico a medias, el servicio sigue con él.
                "panicLaneResume" -> {
                    val work = PanicLaneStore.hasWork(this)
                    if (work) PanicLaneService.kick(this)
                    result.success(work)
                }
                // ---------- SOS en ruta: la posición sigue saliendo con la app cerrada (PanicTrackService) ----------
                "panicTrackStart" -> {
                    val ok = PanicTrackService.start(
                        this, call.argument<String>("id"), call.argument<String>("key"),
                        call.argument<String>("url"), call.argument<String>("api_key"))
                    keepEngineWhileSosPending()
                    result.success(ok)
                }
                "panicTrackResume" -> {
                    val ok = PanicTrackService.resume(this)
                    keepEngineWhileSosPending()
                    result.success(ok)
                }
                "panicTrackStop" -> { PanicTrackService.stop(this, call.argument<String>("id")); result.success(true) }
                "startDuty" -> {
                    val site = call.argument<String>("site") ?: "su sitio"
                    BeatStore.setActive(this, site)
                    DutyService.start(this, site)
                    FlutterEngineCache.getInstance().put(ENGINE_ID, flutterEngine)
                    result.success(true)
                }
                // El servicio de turno manda el latido él solo, con la llave del teléfono (sin sesión).
                "beatConfig" -> {
                    val ticket = call.argument<String>("ticket")
                    val url = call.argument<String>("url")
                    val key = call.argument<String>("key")
                    if (ticket.isNullOrEmpty() || url.isNullOrEmpty() || key.isNullOrEmpty()) {
                        BeatStore.unconfigure(this)
                    } else {
                        BeatStore.configure(this, url, key, ticket, call.argument<String>("phone"), call.argument<String>("build"))
                        call.argument<String>("guard")?.let { TrackLane.configure(this, it, ticket) }
                    }
                    result.success(BeatStore.configured(this))
                }
                "beatNow" -> result.success(BeatStore.active(this) && DutyService.start(this, beatNow = true))
                "beatStatus" -> result.success(mapOf(
                    "configured" to BeatStore.configured(this),
                    "running" to DutyService.running(),
                    "authBad" to BeatStore.authBad(this),
                    "endedAt" to BeatStore.endedAt(this),
                    "lastOkAt" to BeatStore.lastOkAt(this),
                    "lastResult" to BeatStore.lastResult(this),
                    // La versión del aviso de ubicación que este guarda tiene que ver. 0 = ninguna.
                    "trackNotice" to (TrackStore.owner(this)?.let { TrackStore.noticeFor(this, it) } ?: 0),
                ))
                // Tocó "Entendido" en el aviso de ubicación.
                "trackAccept" -> {
                    val guard = call.argument<String>("guard")
                    val version = call.argument<Int>("version")
                    if (guard != null && version != null) { TrackStore.accept(this, guard, version); TrackLane.ask() }
                    result.success(guard != null && version != null)
                }
                // Leyó un punto o abrió su ronda: la orden no espera al siguiente latido.
                "trackNow" -> { TrackLane.ask(); result.success(true) }
                // La lista "¿este teléfono está preparado?" (la misma que viaja en cada latido).
                // "autostart_auto": este teléfono deja leer "Inicio automático" (el ✅ sale solo, sin preguntar).
                "phoneReady" -> result.success(
                    PhoneReady.read(this) + mapOf("autostart_auto" to (PhoneReady.isMiui() && PhoneReady.miuiAutostart(this) != -1)))
                "stopDuty" -> {
                    DutyService.stop(this)
                    releaseEngineIfHeadless(flutterEngine)
                    result.success(true)
                }
                "batteryOk" -> result.success(PhoneReady.batteryOk(this))
                "batteryLevel" -> {
                    val bm = getSystemService(android.os.BatteryManager::class.java)
                    val pct = bm?.getIntProperty(android.os.BatteryManager.BATTERY_PROPERTY_CAPACITY) ?: -1
                    val charging = PhoneReady.pluggedIn(this) ?: false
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
                "miuiPerms" -> result.success(mapOf("lock" to PhoneReady.miuiOp(this, 10020), "bg" to PhoneReady.miuiOp(this, 10021)))
                "openMiuiPerms" -> result.success(openMiuiPerms())
                "testAlarm" -> {
                    PanicAlarm.show(this, mapOf("event_id" to "prueba", "sender_name" to "PRUEBA", "site_name" to "Este teléfono"))
                    result.success(true)
                }
                // Oír el sonido de un color en este teléfono: el mismo camino de una alerta real, sin tocar la base.
                "testSound" -> {
                    GuardNotice.show(this, mapOf(
                        "key" to "prueba_sonido", "title" to "PRUEBA: ${call.argument<String>("title") ?: ""}",
                        "body" to "Es solo una prueba de sonido. No hay ninguna alerta.", "sev" to (call.argument<String>("sev") ?: "")))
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
}
