package com.saasdag.saas_dag_app

import android.app.PendingIntent
import android.app.Service
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.util.Log
import com.saasdag.saas_dag_app.PanicAnswer.Step
import org.json.JSONObject

/**
 * Avisa al servidor que alguien va a un pánico, sin sesión y sin desbloquear, y reparte el resultado: a la pantalla roja
 * si está a la vista, o a una notificación. No decide nada: le pregunta a [PanicAnswer]. No depende de la pantalla ni de
 * la sirena. Lo guardado aquí se toca solo desde el hilo principal; la red corre en el suyo.
 */
object PanicAnswerRun {
    /** Una respuesta: del pánico [event], con los datos de su alarma. */
    class Answer(val event: String, val data: Map<String, String>, var step: Step, var name: String = "", var goes: Boolean? = null) {
        val peer get() = data["peer"] == "1"
        val who get() = when {
            peer -> PanicAnswer.Who.PEER
            goes != null -> if (goes == true) PanicAnswer.Who.GOES else PanicAnswer.Who.REMOTE
            else -> PanicAnswer.who(false, data["answer_role"])
        }
        val text get() = PanicAnswer.text(step, who, name, !data["site_id"].isNullOrBlank())
    }

    /** La pantalla roja que está a la vista. */
    interface Screen {
        val event: String?
        fun changed()
    }

    private val main = Handler(Looper.getMainLooper())
    private val answers = HashMap<String, Answer>()
    private var screen: Screen? = null

    fun of(event: String?): Answer? = answers[event ?: ""]
    fun sending() = answers.values.firstOrNull { it.step == Step.SENDING }

    private fun noticeId(event: String) = PanicAlarm.idFor(event) + 3
    private fun unnotice(c: Context, event: String) = AlertSound.cancel(c, noticeId(event))

    /** Tocó ATENDER, VOY o REINTENTAR. Con un aviso ya en camino no sale otro. */
    fun start(context: Context, data: Map<String, String>) {
        val c = context.applicationContext
        val event = data["event_id"] ?: ""
        if (of(event)?.step == Step.SENDING) return
        val known = PanicAnswer.local(event, data["answer_key"], PanicLaneStore.url(c), PanicLaneStore.key(c))
        val a = Answer(event, data, known ?: Step.SENDING)
        answers[event] = a
        if (known != null) {
            finish(c, a, PanicAnswer.Said(known))
            return
        }
        screen?.changed()
        Thread {
            val said = ask(c, a)
            main.post { finish(c, a, said) }
        }.start()
        PanicAnswerService.start(c)
    }

    private fun now() = System.nanoTime() / 1_000_000L

    /** Insiste hasta tener una respuesta o quedarse sin tiempo. */
    private fun ask(c: Context, a: Answer): PanicAnswer.Said {
        val from = now()
        val body = JSONObject().put("p_event", a.event).put("p_key", a.data["answer_key"]).put("p_answer", if (a.peer) "coming" else "attend")
        var lost = false
        var failed = false
        while (true) {
            val call = PanicLaneNet.call(c, "panic_answer", body, PanicAnswer.TRY_MS)
            val said = call.reply?.let { PanicAnswer.read(it.code, it.body) }
            when (said?.step) {
                null -> if (call.left) lost = true
                Step.LOST -> lost = true
                Step.FAILED -> failed = true
                else -> return said
            }
            val online = PanicLaneNet.online(c)
            val nothingLeft = !lost && !failed
            if (nothingLeft && !online || !PanicAnswer.canRetry(now() - from + PanicAnswer.PAUSE_MS)) {
                return PanicAnswer.Said(PanicAnswer.giveUp(lost, failed, online))
            }
            Thread.sleep(PanicAnswer.PAUSE_MS)
        }
    }

    private fun finish(c: Context, a: Answer, said: PanicAnswer.Said) {
        a.step = said.step
        a.name = said.name
        a.goes = said.goes
        if (a.step.quiet) PanicAlarm.stopAll(c)
        if (screen?.event == a.event) screen?.changed() else notice(c, a)
        if (sending() == null) PanicAnswerService.finish()
    }

    /** Salió de la pantalla antes de saberlo. Si quedó, se lee sin sonido; si no, suena como aviso normal. */
    private fun notice(c: Context, a: Answer) {
        if (a.step.quiet) {
            val app = Intent(c, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            c.getSystemService(NotificationManager::class.java)?.notify(noticeId(a.event), PanicAlarm.answerNotice(c, a.text, pending(c, a, app)))
            return
        }
        AlertSound.post(c, noticeId(a.event), AlertSoundRule.Tone.SHORT, null) {
            it.setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle(PanicAlarm.ANSWER_TITLE)
                .setContentText(a.text)
                .setStyle(android.app.Notification.BigTextStyle().bigText(a.text))
                .setVisibility(android.app.Notification.VISIBILITY_PUBLIC)
                .setAutoCancel(true)
                .setContentIntent(pending(c, a, PanicAlarm.alarmIntent(c, a.data)))
        }
    }

    private fun pending(c: Context, a: Answer, i: Intent): PendingIntent = PendingIntent.getActivity(
        c, noticeId(a.event), i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
    )

    /** Lo que Android obliga a mostrar mientras el servicio avisa. */
    fun sendingNotice(c: Context): android.app.Notification {
        val a = sending() ?: Answer("", emptyMap(), Step.SENDING)
        return PanicAlarm.answerNotice(c, PanicAnswer.sendingNotice(a.who), pending(c, a, PanicAlarm.alarmIntent(c, a.data)))
    }

    /** La pantalla roja está a la vista: el resultado se lee ahí y su notificación sobra. */
    fun shows(c: Context, s: Screen) {
        screen = s
        s.event?.let { unnotice(c, it) }
    }

    fun hides(s: Screen) { if (screen === s) screen = null }

    /** Vuelve a sonar: la pantalla empieza de cero, salvo que un aviso siga en camino (su respuesta vale para esta vez). */
    fun rings(c: Context, event: String?) = forget(c, event) { it != Step.SENDING }

    /** Otra persona lo atendió o se cerró: un "no quedó, toque REINTENTAR" ya no aplica. */
    fun over(c: Context, event: String?) = forget(c, event) { it != Step.SENDING && !it.quiet }

    private fun forget(c: Context, event: String?, which: (Step) -> Boolean) {
        main.post {
            val a = of(event) ?: return@post
            if (!which(a.step)) return@post
            answers.remove(a.event)
            unnotice(c, a.event)
            if (screen?.event == a.event) screen?.changed()
        }
    }
}

/**
 * Mantiene vivo el aviso de [PanicAnswerRun] aunque la persona apague la pantalla o salga: sin un servicio, Android congela
 * la app. Si Android no lo deja arrancar, el aviso sale igual mientras la app siga viva.
 */
class PanicAnswerService : Service() {
    private var awake: PowerManager.WakeLock? = null
    /** El último arranque atendido: se apaga con él, y Android no hace caso si ya se pidió otro más nuevo. */
    @Volatile private var last = 0

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        last = startId
        running = this
        val n = PanicAnswerRun.sendingNotice(this)
        try {
            if (Build.VERSION.SDK_INT >= 34) startForeground(NOTICE_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SHORT_SERVICE)
            else startForeground(NOTICE_ID, n)
        } catch (e: Exception) {
            Log.w("PanicAnswerService", "Android no dejó mostrar el aviso en camino", e)
        }
        // La respuesta llegó antes que este arranque.
        if (PanicAnswerRun.sending() == null) stopSelf(startId) else stayAwake()
        return START_NOT_STICKY
    }

    private fun stayAwake() {
        if (awake?.isHeld == true) awake?.release()
        awake = getSystemService(PowerManager::class.java)
            ?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "saasdag:contestar_panico")
            ?.apply { acquire(PanicAnswer.TOTAL_MS + 5_000L) }
    }

    /** Android da menos de 3 minutos; si no se apaga aquí, cierra la app con error. */
    override fun onTimeout(startId: Int) = stopSelf(last)

    override fun onDestroy() {
        running = null
        if (awake?.isHeld == true) awake?.release()
        super.onDestroy()
    }

    companion object {
        const val NOTICE_ID = 7305
        @Volatile private var running: PanicAnswerService? = null

        fun start(c: Context) {
            val i = Intent(c, PanicAnswerService::class.java)
            try {
                if (Build.VERSION.SDK_INT >= 26) c.startForegroundService(i) else c.startService(i)
            } catch (e: Exception) {
                Log.w("PanicAnswerService", "Android no dejó arrancar el servicio: el aviso sale sin él", e)
            }
        }

        /** Ya no hay avisos en camino. Apagar sin número con otro arranque pedido y sin atender cierra la app con error. */
        fun finish() {
            running?.let { it.stopSelf(it.last) }
        }
    }
}
