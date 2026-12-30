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
import com.saasdag.saas_dag_app.PanicAnswer.Fact
import com.saasdag.saas_dag_app.PanicAnswer.Left
import com.saasdag.saas_dag_app.PanicAnswer.Step
import org.json.JSONObject

/**
 * Avisa al servidor que alguien va a un pánico, sin sesión y sin desbloquear, y reparte lo que pasa con ese pánico: a la
 * pantalla roja si está a la vista, o a una notificación. No decide nada: le pregunta a [PanicAnswer]. No depende de la
 * pantalla ni de la sirena. Lo guardado aquí se toca solo desde el hilo principal; la red corre en el suyo.
 */
object PanicAnswerRun {
    /**
     * Lo que este teléfono sabe del pánico [event], con los datos de su alarma. [step] nulo: nada contestado. [at]: cuándo quedó
     * registrado (reloj de este teléfono) o cuándo se cerró (lo dice el servidor); nulo, no se sabe. [was]: iba, y lo tomó otro.
     */
    class Answer(val event: String, val data: Map<String, String>, var step: Step?, var name: String = "", var goes: Boolean? = null,
                 var at: Long? = null, var was: Boolean = false) {
        val peer get() = data["peer"] == "1"
        val who get() = when {
            peer -> PanicAnswer.Who.PEER
            goes != null -> if (goes == true) PanicAnswer.Who.GOES else PanicAnswer.Who.REMOTE
            else -> PanicAnswer.who(false, data["answer_role"])
        }
        /** Su fila de la tabla: de qué color va y qué dice. */
        fun row(c: Context): PanicScreens.Row = PanicScreens.of(
            if (step == Step.OTHER && was) "ahora_otro" else step?.key ?: "suena",
            who, name, at?.let { DutyNotice.hour(c, it) } ?: "", !data["site_id"].isNullOrBlank(),
        )
    }

    /** Una pantalla roja abierta, se vea o no. */
    interface Screen {
        val event: String?
        fun changed()
        fun quit()
    }

    private val main = Handler(Looper.getMainLooper())
    private var answers: HashMap<String, Answer>? = null
    private val screens = java.util.concurrent.CopyOnWriteArrayList<Screen>()
    @Volatile private var screen: Screen? = null

    /** El pánico de la pantalla roja que está a la vista. */
    val front: String? get() = screen?.event

    private fun all(c: Context) = answers ?: PanicAnswerStore.read(c).also { answers = it }
    private fun save(c: Context) = PanicAnswerStore.write(c, all(c).values)

    fun of(c: Context, event: String?): Answer? = all(c)[event ?: ""]
    fun sending() = answers?.values?.firstOrNull { it.step == Step.SENDING }

    /** Los avisos de un pánico que no son la sirena: "Pánico atendido" y la respuesta. */
    private fun infoId(event: String) = PanicAlarm.idFor(event) + 1
    private fun noticeId(event: String) = PanicAlarm.idFor(event) + 3
    private fun unnotice(c: Context, event: String) {
        c.getSystemService(NotificationManager::class.java)?.cancel(infoId(event))
        AlertSound.cancel(c, noticeId(event))
    }

    /** ¿Este teléfono enseña algo de ese pánico, o suena por él? */
    private fun seen(c: Context, event: String): Boolean {
        if (screens.any { it.event == event } || PanicAlarm.ringsFor(event)) return true
        val ids = PanicAlarm.idFor(event).let { it..it + 3 }
        return c.getSystemService(NotificationManager::class.java)?.activeNotifications.orEmpty().any { it.id in ids }
    }

    /** Tocó ATENDER, VOY o REINTENTAR. Con un aviso ya en camino no sale otro. */
    fun start(context: Context, data: Map<String, String>) {
        val c = context.applicationContext
        val event = data["event_id"] ?: ""
        if (of(c, event)?.step == Step.SENDING) return
        val known = PanicAnswer.local(event, data["answer_key"], PanicLaneStore.url(c), PanicLaneStore.key(c))
        val a = Answer(event, data, known ?: Step.SENDING)
        all(c)[event] = a
        save(c)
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

    /** Un toque se atiende en el acto: si se dejara para después, la respuesta del servidor podría colarse antes. */
    private fun inOrder(what: () -> Unit) { if (Looper.myLooper() == Looper.getMainLooper()) what() else main.post(what) }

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
        // Se cerró mientras avisaba (y quizá volvió a sonar): esta respuesta ya es de antes.
        if (all(c)[a.event] !== a || a.step == Step.CLOSED) return
        a.step = said.step
        a.name = said.name
        a.goes = said.goes
        a.at = if (said.step == Step.DONE) System.currentTimeMillis() else null
        save(c)
        if (said.step.quiet) PanicAlarm.stopAll(c)
        tell(c, a)
        if (sending() == null) PanicAnswerService.finish()
    }

    /** Se dice donde estaba: en la pantalla roja de ese pánico si está a la vista; si no, en una notificación, una sola. */
    private fun tell(c: Context, a: Answer) {
        unnotice(c, a.event)
        if (front != a.event) notice(c, a)
        screen?.changed()
    }

    /** Si quedó, se lee sin sonido; si no quedó, suena como aviso normal. */
    private fun notice(c: Context, a: Answer) {
        val row = a.row(c)
        if (a.step?.quiet == true) {
            val app = Intent(c, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            c.getSystemService(NotificationManager::class.java)?.notify(noticeId(a.event), PanicAlarm.answerNotice(c, row.title, row.text, pending(c, a, app)))
            return
        }
        AlertSound.post(c, noticeId(a.event), AlertSoundRule.Tone.SHORT, null) {
            it.setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle(row.title)
                .setContentText(row.text)
                .setStyle(android.app.Notification.BigTextStyle().bigText(row.text))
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
        return PanicAlarm.answerNotice(c, a.row(c).title, PanicScreens.sending(a.who), pending(c, a, PanicAlarm.alarmIntent(c, a.data)))
    }

    fun opens(s: Screen) { screens.addIfAbsent(s) }
    fun dies(s: Screen) { screens.remove(s); hides(s) }

    /** La pantalla roja está a la vista: lo que haya que leer se lee ahí y su notificación sobra. */
    fun shows(c: Context, s: Screen, before: String? = null) {
        screen = s
        val event = s.event ?: return
        unnotice(c, event)
        PanicNotice.came(event)
        AlertSound.release(c) // con la pantalla roja a la vista Android sí deja mover el volumen
        if (before != null && before != event) PanicNotice.left(before)
    }

    fun hides(s: Screen) {
        if (screen !== s) return
        screen = null
        s.event?.let { PanicNotice.left(it) }
    }

    /**
     * LA puerta: algo pasó con un pánico que ya llegó a este teléfono. Apaga la sirena si toca y deja a la vista lo que diga
     * [PanicAnswer.after]. Se puede llamar desde cualquier hilo.
     */
    fun happened(context: Context, data: Map<String, String>, what: Fact) {
        val c = context.applicationContext
        val event = data["event_id"] ?: ""
        val seen = seen(c, event) // antes de callar, que quita el aviso de la sirena
        if (what != Fact.RINGS) PanicAlarm.stopAll(c)
        inOrder {
            change(c, event, data, what, seen)
            save(c)
            screen?.changed()
        }
    }

    /** La persona calló este teléfono, o la app supo que ya no hay por qué sonar: vale para todos los que tenga. */
    fun hushed(context: Context) {
        val c = context.applicationContext
        PanicAlarm.stopAll(c)
        inOrder {
            for (event in all(c).keys + screens.mapNotNull { it.event }) change(c, event, mapOf("event_id" to event), Fact.HUSHED, false)
            save(c)
            screen?.changed()
        }
    }

    private fun change(c: Context, event: String, data: Map<String, String>, what: Fact, seen: Boolean) {
        // Lo que trajo la alarma dice de quién y para quién es; el aviso de cierre solo trae el número.
        val a = of(c, event) ?: Answer(event, data, null)
        when (PanicAnswer.after(a.step, a.who, what)) {
            // Ya lo había dicho el servidor al contestar, sin la hora.
            Left.KEEPS -> if (what == Fact.CLOSED && a.step == Step.CLOSED && a.at == null) a.at = closedAt(data)
            Left.FRESH -> {
                all(c)[event] = Answer(event, data, null)
                unnotice(c, event)
            }
            Left.GOES -> {
                all(c)[event] = Answer(event, a.data, null)
                unnotice(c, event)
                if (what == Fact.OTHER) {
                    c.getSystemService(NotificationManager::class.java)?.notify(infoId(event), PanicAlarm.attendedNotice(c, data["attended_name"] ?: ""))
                }
                screens.filter { it.event == event }.forEach { it.quit() }
            }
            Left.OTHER -> {
                a.was = a.was || a.step == Step.DONE
                a.step = Step.OTHER
                a.name = data["attended_name"] ?: ""
                a.at = null
                all(c)[event] = a
                if (seen) tell(c, a)
            }
            Left.CLOSED -> {
                a.step = Step.CLOSED
                a.at = closedAt(data)
                all(c)[event] = a
                // La pantalla grande de la app lo dice ahí mismo.
                if (seen && !(front != event && PanicNotice.inFront(event))) tell(c, a) else unnotice(c, event)
                if (sending() == null) PanicAnswerService.finish()
            }
        }
    }

    /** Cuándo se cerró, según el servidor. Nulo si no vino (un envío anterior) o este Android no sabe leerla. */
    private fun closedAt(data: Map<String, String>): Long? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return null
        return try {
            java.time.OffsetDateTime.parse(data["queued_at"] ?: return null).toInstant().toEpochMilli()
        } catch (_: java.time.format.DateTimeParseException) { null }
    }

    /** Android cerró la app: solo queda lo guardado. */
    internal fun forgetMemory() { answers = null; screens.clear(); screen = null }
}

/** Lo contestado y lo cerrado, 24 horas, por si Android cierra la app. Nunca la llave con la que se contesta. */
private object PanicAnswerStore {
    private const val FILE = "saasdag_panic_answers"
    private const val KEEP_MS = 24 * 3_600_000L
    private val KEYS = listOf("event_id", "sender_name", "site_name", "site_id", "post_name", "peer", "answer_role")

    private fun p(c: Context) = c.getSharedPreferences(FILE, Context.MODE_PRIVATE)

    fun write(c: Context, all: Collection<PanicAnswerRun.Answer>) {
        val now = System.currentTimeMillis()
        val old = p(c)
        val e = old.edit().clear()
        for (a in all) {
            val o = JSONObject().put("step", a.step?.name).put("name", a.name).put("goes", a.goes).put("at", a.at).put("was", a.was)
                .put("saved", now)
            for (k in KEYS) a.data[k]?.let { o.put("d_$k", it) }
            // El plazo corre desde que cambió, no desde que se volvió a escribir.
            val before = old.getString(a.event, null)?.let { JSONObject(it) }
            if (before != null) {
                val at = before.optLong("saved")
                if (before.put("saved", now).toString() == o.toString()) o.put("saved", at)
            }
            if (now - o.optLong("saved") < KEEP_MS) e.putString(a.event, o.toString())
        }
        e.apply()
    }

    fun read(c: Context): HashMap<String, PanicAnswerRun.Answer> {
        val out = HashMap<String, PanicAnswerRun.Answer>()
        for ((event, v) in p(c).all) {
            val o = JSONObject(v as String)
            if (System.currentTimeMillis() - o.optLong("saved") >= KEEP_MS) continue
            val data = KEYS.filter { o.has("d_$it") }.associateWith { o.getString("d_$it") }
            // La app murió mientras avisaba: nadie sabe si quedó.
            val step = o.optString("step").ifEmpty { null }?.let { Step.valueOf(it) }.let { if (it == Step.SENDING) Step.LOST else it }
            out[event] = PanicAnswerRun.Answer(event, data, step, o.optString("name"), if (o.has("goes")) o.getBoolean("goes") else null,
                if (o.has("at")) o.getLong("at") else null, o.optBoolean("was"))
        }
        return out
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
