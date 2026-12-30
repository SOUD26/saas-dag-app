package com.saasdag.saas_dag_app

import android.media.AudioManager
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import java.util.concurrent.Executor

/** Además de no hacer caso al volumen, avisa cuando empieza o termina una llamada, como Android desde la versión 12. */
@Implements(AudioManager::class)
class TelefonoConLlamadas : SordoAudioManager() {
    @Implementation(minSdk = 31)
    protected fun addOnModeChangedListener(executor: Executor, listener: AudioManager.OnModeChangedListener) { quienes += listener }

    @Implementation(minSdk = 31)
    protected fun removeOnModeChangedListener(listener: AudioManager.OnModeChangedListener) { quienes -= listener }

    companion object {
        private val quienes = mutableSetOf<AudioManager.OnModeChangedListener>()
        fun nadieEscucha() = quienes.isEmpty()
        fun olvida() = quienes.clear()

        /** Cambia el modo y Android lo avisa en el acto. */
        fun pasaA(am: AudioManager, mode: Int) {
            am.mode = mode
            quienes.toList().forEach { it.onModeChanged(mode) }
        }
    }
}
