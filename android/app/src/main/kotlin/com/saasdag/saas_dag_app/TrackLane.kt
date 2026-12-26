package com.saasdag.saas_dag_app

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorManager
import android.hardware.TriggerEvent
import android.hardware.TriggerEventListener
import android.location.Location
import android.net.ConnectivityManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.telephony.TelephonyManager
import android.util.Log

/**
 * El carril del recorrido: lee por dónde camina el guarda y lo manda. Vive lo que vive el servicio de turno y va aparte de él:
 * su hilo para leer, su hilo para mandar, su conexión y su pedido de GPS. Si se cuelga o falla, el latido y el pánico no se
 * enteran. Qué hacer lo dice la orden de la base; cómo se obedece, TrackRule.
 */
class TrackLane(private val c: Context, private val onChange: () -> Unit) {
    private var reads: HandlerThread? = null
    private var sends: HandlerThread? = null
    private var reader: Handler? = null
    private var sender: Handler? = null

    // Solo los toca el hilo que lee.
    private var anchor: TrackRule.Fix? = null
    private var lastSend = 0L

    private val read = Runnable { guarded { readNow() } }
    private val send = Runnable { guarded { sendNow() } }

    private val sensors get() = c.getSystemService(SensorManager::class.java)
    /** Avisa una vez cuando el teléfono empieza a moverse. No pide permiso y casi no gasta. */
    private val motion: Sensor? get() = sensors?.getDefaultSensor(Sensor.TYPE_SIGNIFICANT_MOTION)
    private val moved = object : TriggerEventListener() {
        override fun onTrigger(event: TriggerEvent?) { reader?.post { anchor = null; read.run() } }
    }

    fun start() {
        if (reads != null) return
        val r = HandlerThread("saasdag-recorrido").also { it.start() }
        val s = HandlerThread("saasdag-recorrido-envio").also { it.start() }
        reads = r
        sends = s
        reader = Handler(r.looper)
        sender = Handler(s.looper)
        instance = this
        askNow()
    }

    /** Terminó el turno: no se lee más. Lo que falte por mandar queda para TrackJob, que no lee. */
    fun stop() {
        if (reads == null) return
        if (instance === this) instance = null
        reader?.removeCallbacksAndMessages(null)
        sender?.removeCallbacksAndMessages(null)
        reads?.quitSafely()
        sends?.quitSafely()
        reads = null
        sends = null
        reader = null
        sender = null
        anchor = null
        following = false
        guarded { sensors?.cancelTriggerSensor(moved, motion) }
        guarded { TrackJob.schedule(c) }
    }

    /** Pregunta a la base ya: qué hacer, y si hay algo por mandar, lo manda. */
    private fun askNow() {
        val h = sender ?: return
        h.removeCallbacks(send)
        h.post(send)
    }

    // ---------- Leer ----------

    private fun readNow() {
        val o = order() ?: return plan()
        if (!follows(o)) return plan()
        val loc = if (PhoneReady.hasLocation(c) && PhoneReady.gpsOn(c)) BeatSender.readLocation(c) else null
        note(loc)
    }

    /** Llegó una posición, del latido o propia. Sin ubicación también se anota: así se sabe dónde falla el GPS. */
    private fun note(loc: Location?) {
        val owner = TrackStore.owner(c)
        val o = order()
        if (instance !== this || owner == null || o == null || !TrackRule.keeps(o)) return plan()
        val up = TrackStore.nowUp()
        val fixUp = loc?.let { it.elapsedRealtimeNanos / 1_000_000 }
        val good = loc != null && loc.hasAccuracy() && TrackRule.fresh(fixUp!!, up, o)
        val fix = if (good) TrackRule.Fix(loc!!.latitude, loc.longitude, loc.accuracy.toDouble(), fixUp!!) else null
        val (bars, carrier) = signal()
        TrackStore.add(c, owner, System.currentTimeMillis() - (up - (fix?.up ?: up)), fix?.up ?: up, TrackStore.serverSeenAt(c), fix,
            good && BeatSender.isMock(loc!!), net(), bars, carrier, o)
        anchor = TrackRule.anchor(anchor, fix)
        plan()
        if (up - lastSend >= o.sendMs || !follows(o)) askNow()
    }

    /** Deja puesta la siguiente lectura, o el sensor que la despierta. Un solo pedido a la vez. */
    private fun plan() {
        val h = reader ?: return
        h.removeCallbacks(read)
        val o = order()
        val go = o != null && follows(o)
        if (go != following) {
            following = go
            onChange()
        }
        if (o == null) return
        if (!go) anchor = null
        val quiet = TrackRule.still(anchor, TrackStore.nowUp(), o)
        val next = TrackRule.nextRead(o, go, quiet, motion != null)
        if (next != null) h.postDelayed(read, next)
        else if (go) sensors?.requestTriggerSensor(moved, motion)
    }

    private fun order(): TrackRule.Order? = TrackStore.owner(c)?.let { TrackStore.order(c, it) }
    private fun follows(o: TrackRule.Order): Boolean =
        TrackRule.follows(o, TrackStore.nowUp(), BeatStore.bootCount(c), BeatStore.battery(c), PhoneReady.pluggedIn(c))

    private fun net(): String {
        val online = c.getSystemService(ConnectivityManager::class.java)?.activeNetwork != null
        val hand = !online && PowerRule.byHand(PhoneReady.switchedOff(c))
        return TrackRule.net(online, hand, TrackStore.lastFailed(c))
    }

    /** Barras (0 a 4) y compañía, sin pedir ningún permiso más. Antes de Android 9 las barras no se saben. */
    private fun signal(): Pair<Int?, String?> {
        val tm = c.getSystemService(TelephonyManager::class.java) ?: return null to null
        val bars = if (Build.VERSION.SDK_INT >= 28) tm.signalStrength?.level else null
        return bars to tm.networkOperatorName?.trim()?.ifEmpty { null }
    }

    // ---------- Mandar ----------

    private fun sendNow() {
        val owner = TrackStore.owner(c) ?: return
        reader?.post { lastSend = TrackStore.nowUp() }
        val asks = TrackRule.asks(TrackStore.order(c, owner), TrackStore.nowUp(), BeatStore.bootCount(c))
        TrackSender.all(c, if (asks) owner else null)
        reader?.post { guarded { afterOrder() } }
    }

    /** Llegó la orden: si manda seguir y no se venía siguiendo, la primera lectura es ahora. */
    private fun afterOrder() {
        val o = order()
        if (!following && o != null && follows(o)) readNow() else plan()
    }

    /** Un error de este carril se anota y se queda aquí: nunca tumba el servicio de turno. */
    private fun guarded(f: () -> Unit) {
        try { f() } catch (e: Exception) { Log.e("saasdag", "Recorrido: ${e.javaClass.simpleName}", e) }
    }

    companion object {
        @Volatile private var instance: TrackLane? = null

        /** Se está guardando el camino en este momento: lo dice la notificación del turno. */
        @Volatile var following = false
            private set

        /** El latido ya leyó dónde está. Solo se deja en la fila del carril: aquí no se espera nada. */
        fun fromBeat(loc: Location?) {
            val l = instance ?: return
            l.reader?.post { l.guarded { l.note(loc) } }
        }

        fun ask() { instance?.askNow() }

        /** Entró un guarda: lo suyo que hubiera quedado en este teléfono ya puede salir. */
        fun configure(c: Context, owner: String, ticket: String) {
            TrackStore.configure(c, owner, ticket)
            TrackStore.forgetKeys(c)
            if (instance != null) ask() else TrackJob.schedule(c)
        }
    }
}
