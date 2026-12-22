package com.saasdag.saas_dag_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Las palabras de la cuenta de los SMS del pánico están escritas dos veces: aquí ([PanicLaneRule.Tally.words], para la
 * notificación, que sale con la app cerrada) y en la app (`panicSmsCount`, para la pantalla y el caso). La lista
 * `test/fixtures/panico_sms_palabras.txt` es el acuerdo entre las dos: esta prueba la compara con el teléfono y
 * `test/panico_sms_palabras_test.dart` con la app. Si alguien cambia las palabras en un solo lado, una de las dos falla
 * (menor m1 de la revisión del PR 201).
 */
class PanicSmsWordsTest {
    /** La lista está en la raíz del proyecto (donde está `pubspec.yaml`), sea cual sea la carpeta desde donde se corre. */
    private fun list(): File {
        var d: File? = File(System.getProperty("user.dir") ?: ".").absoluteFile
        while (d != null && !File(d, "pubspec.yaml").exists()) d = d.parentFile
        return File(d ?: error("no se encontró la raíz del proyecto"), "test/fixtures/panico_sms_palabras.txt")
    }

    @Test
    fun lasPalabrasDeLaNotificaciónSonLasMismasQueLasDeLaApp() {
        val lines = list().readLines().filter { it.isNotEmpty() }
        assertTrue("la lista está incompleta: ${lines.size} filas", lines.size > 150)
        for (line in lines) {
            val (ok, sent, sending, missing, unknown) = line.substringBefore('|').split(' ').map { it.toInt() }
            // "Faltan" junta a los que no tuvieron línea y a los que ya no van a salir: para las palabras da igual cuál.
            for (t in listOf(
                PanicLaneRule.Tally(confirmed = ok, sent = sent, sending = sending, noLine = missing, unknown = unknown),
                PanicLaneRule.Tally(confirmed = ok, sent = sent, sending = sending, dropped = missing, unknown = unknown),
            )) assertEquals("cuenta $line", line.substringAfter('|'), t.words)
        }
    }
}
