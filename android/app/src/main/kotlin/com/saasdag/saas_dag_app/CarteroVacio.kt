package com.saasdag.saas_dag_app

import android.app.Activity
import android.app.ActivityManager
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.app.usage.UsageStatsManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Debug
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.SystemClock
import android.util.Log
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * SOLO PARA UNA PRUEBA, no se publica: un cartero vacío. Mide si Android (y Xiaomi) deja encender la app sin pantalla para subir lo
 * guardado. Cada vez que despierta anota la hora, cuánto tardó y cuánta memoria usó. No manda nada, no lee la sesión y no toca el turno.
 */
object CarteroVacio {
    private const val JOB = 7121
    private const val EVERY_MS = 15 * 60_000L
    private const val LIMIT_MS = 60_000L
    const val CHANNEL = "saasdag/cartero_vacio"

    private val main = Handler(Looper.getMainLooper())
    private var running = false
    private var dutyAt = 0L

    private fun file(c: Context) = File(c.noBackupFilesDir, "cartero-vacio.txt")
    private fun hour(ms: Long): String = SimpleDateFormat("dd/MM HH:mm:ss", Locale.US).format(Date(ms))

    @Synchronized
    fun note(c: Context, text: String) {
        Log.i("cartero-vacio", text)
        try {
            file(c).appendText("${hour(System.currentTimeMillis())} $text\n")
        } catch (e: Exception) {
            Log.e("cartero-vacio", "no se pudo anotar", e)
        }
    }

    /** Lo anotado, con lo nuevo arriba. */
    @Synchronized
    fun lines(c: Context): List<String> = if (file(c).exists()) file(c).readLines().reversed() else emptyList()

    fun schedule(c: Context, wait: Long, onlyIfMissing: Boolean = false) {
        val jobs = c.getSystemService(JobScheduler::class.java) ?: return
        if (onlyIfMissing && jobs.getPendingJob(JOB) != null) return
        val r = jobs.schedule(
            JobInfo.Builder(JOB, ComponentName(c, CarteroVacioJob::class.java)).setPersisted(true)
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY).setMinimumLatency(wait).build())
        if (r != JobScheduler.RESULT_SUCCESS) note(c, "Android no aceptó la tarea")
    }

    fun next(c: Context) = schedule(c, EVERY_MS)

    /** El servicio de turno, en cada latido. */
    fun fromDuty(c: Context) {
        val now = SystemClock.elapsedRealtime()
        if (dutyAt != 0L && now - dutyAt < EVERY_MS) return
        dutyAt = now
        main.post { wake(c, "el servicio de turno") {} }
    }

    /** En el hilo principal. */
    fun wake(c: Context, by: String, done: () -> Unit) {
        val age = (SystemClock.elapsedRealtime() - Process.getStartElapsedRealtime()) / 1000
        val head = "DESPERTÓ por $by (programa encendido hace $age s)"
        if (MainActivity.appAlive()) { note(c, "$head: la app ya estaba encendida"); done(); return }
        if (running) { note(c, "$head: ya había otro"); done(); return }
        running = true
        val started = SystemClock.elapsedRealtime()
        val before = memory()
        var engine: FlutterEngine? = null
        var ended = false
        fun end(text: String) {
            if (ended) return
            ended = true
            main.removeCallbacksAndMessages(this)
            note(c, "$head: $text en ${SystemClock.elapsedRealtime() - started} ms, memoria $before a ${memory()} MB")
            try { engine?.destroy() } catch (e: Exception) { note(c, "al apagar: ${e.javaClass.simpleName}") }
            running = false
            done()
        }
        try {
            val e = FlutterEngine(c)
            engine = e
            MethodChannel(e.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
                result.success(true)
                if (call.method == "listo") main.post { end("la app sin pantalla contestó (${call.arguments})") }
            }
            e.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint(
                FlutterInjector.instance().flutterLoader().findAppBundlePath(),
                "package:saas_dag_app/notebook/cartero_vacio.dart", "carteroVacio"))
            main.postAtTime({ end("NO contestó") }, this, SystemClock.uptimeMillis() + LIMIT_MS)
        } catch (e: Throwable) {
            end("NO encendió: ${e.javaClass.simpleName} ${e.message}")
        }
    }

    private fun memory(): Int = Debug.MemoryInfo().also { Debug.getMemoryInfo(it) }.totalPss / 1024

    fun report(c: Context): String {
        val out = StringBuilder()
        val bucket = if (Build.VERSION.SDK_INT >= 28) c.getSystemService(UsageStatsManager::class.java)?.appStandbyBucket else null
        out.append("${Build.MANUFACTURER} ${Build.MODEL}, Android ${Build.VERSION.RELEASE}, ${c.packageManager.getPackageInfo(c.packageName, 0).versionName}\n")
        out.append("batería sin límite: ${PhoneReady.batteryOk(c)}, inicio automático: ${if (PhoneReady.isMiui()) PhoneReady.miuiAutostart(c) else "no aplica"}, grupo: $bucket, ")
        out.append("tarea puesta: ${c.getSystemService(JobScheduler::class.java)?.getPendingJob(JOB) != null}\n\n")
        out.append(lines(c).joinToString("\n"))
        if (Build.VERSION.SDK_INT >= 30) {
            out.append("\n\nPor qué se cerró la app, según Android:\n")
            val am = c.getSystemService(ActivityManager::class.java)
            for (x in am.getHistoricalProcessExitReasons(null, 0, 20))
                out.append("${hour(x.timestamp)} motivo ${x.reason} ${x.description ?: ""}\n")
        }
        return out.toString()
    }
}

class CarteroVacioJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        val c = applicationContext
        CarteroVacio.wake(c, "la red") {
            jobFinished(params, false)
            CarteroVacio.next(c)
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        CarteroVacio.note(applicationContext, "Android cortó la tarea" + if (Build.VERSION.SDK_INT >= 31) " (motivo ${params.stopReason})" else "")
        return true
    }
}

/** La lista, con su propio ícono: se abre sin encender la app. */
class CarteroVacioActivity : Activity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        CarteroVacio.note(this, "— abrieron esta lista")
        val text = CarteroVacio.report(this)
        val box = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(32, 96, 32, 96) }
        box.addView(Button(this).apply {
            this.text = "Compartir esta lista"
            setOnClickListener {
                startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text), "Compartir"))
            }
        })
        box.addView(TextView(this).apply { this.text = text; textSize = 13f; setTextIsSelectable(true) })
        setContentView(ScrollView(this).apply { addView(box) })
    }
}
