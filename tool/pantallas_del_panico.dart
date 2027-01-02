import 'dart:io';

import 'package:saas_dag_app/panic/panic_screens.dart';

/// Escribe `PanicScreens.kt` con la tabla de `lib/panic/panic_screens.dart`: Kotlin no puede leer Dart, y la pantalla roja del
/// teléfono sale con la app cerrada. Uso, desde la raíz: dart run tool/pantallas_del_panico.dart
/// Si alguien cambia uno solo de los dos archivos, falla `test/pantallas_del_panico_test.dart` (C5).
const kPanicScreensKt = 'android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicScreens.kt';

void main() => File(kPanicScreensKt).writeAsStringSync(panicScreensKt());

String _s(String t) => '"${t.replaceAll(r'\', r'\\').replaceAll('"', r'\"').replaceAll(r'$', r'\$')}"';
String _c(int color) => '0x${color.toRadixString(16).toUpperCase()}.toInt()';

String panicScreensKt() {
  const eyes = [PanicEye.goes, PanicEye.remote, PanicEye.peer];
  String each(String Function(PanicEye) text) => [for (final e in eyes) '        ${_s(e.key)} to ${_s(text(e))},\n'].join();
  final tones = [
    for (final t in PanicTone.values)
      '        ${t.name.toUpperCase()}(${_c(t.background)}, ${_c(t.ink)}, ${_c(t.strong)}, ${_c(t.soft)}),\n'
  ].join();
  final rows = [
    for (final r in PanicScreens.rows)
      if (r.phone != PanicLeave.absent)
        for (final e in eyes)
          if (r.eyes.contains(e))
            '        Row(${_s(r.state)}, ${_s(e.key)}, Tone.${r.tone.name.toUpperCase()}, ${_s(r.title)},\n'
                '            ${_s(r.text.replaceAll('{USTED}', e.you.toUpperCase()).replaceAll('{usted}', e.you))},\n'
                '            ${_s(r.nobody)}, ${r.phone == PanicLeave.none ? 'null' : _s(r.phone.label)}),\n'
  ].join();
  return '''
package com.saasdag.saas_dag_app

/**
 * NO SE EDITA: lo escribe tool/pantallas_del_panico.dart con la tabla de lib/panic/panic_screens.dart, que es donde se cambia.
 * Color, título, texto y botón de la pantalla roja y de su notificación. En qué estado se está lo decide PanicAnswer.
 */
object PanicScreens {
    enum class Tone(val background: Int, val ink: Int, val strong: Int, val soft: Int) {
$tones    }

    /** [leave]: el botón que quita la pantalla; nulo, hay algo que contestar. */
    class Row(val state: String, val who: String, val tone: Tone, val title: String, val text: String, private val nobody: String, val leave: String?) {
        internal fun fill(name: String, at: String, site: Boolean): Row {
            fun put(t: String) = t.replace("{nombre}", name.ifBlank { nobody }).replace("{hora}", at)
                .replace("{llame}", if (site) ${_s(PanicScreens.callSite)} else ${_s(PanicScreens.callPerson)})
            return Row(state, who, tone, put(title), put(text), nobody, leave)
        }
    }

    const val HUSH = ${_s(PanicScreens.hush(web: false))}
    const val HUSHES = ${_s(PanicScreens.hushes(web: false))}
    const val ALSO_HUSHES = ${_s(PanicScreens.alsoHushes(web: false))}
    const val PEER_QUEUE = ${_s(PanicScreens.peerQueue)}

    private val RINGING = mapOf(
${each((e) => PanicScreens.ringing(e, web: false))}    )

    private val SENDING = mapOf(
${each(PanicScreens.sending)}    )

    /** Mientras suena, debajo de quién y dónde. */
    fun ringing(who: PanicAnswer.Who): String = RINGING.getValue(who.key)

    /** En la notificación, mientras avisa, si la persona salió de la pantalla. */
    fun sending(who: PanicAnswer.Who): String = SENDING.getValue(who.key)

    /** La fila de [state] para quien mira, con sus palabras puestas. [at] vacía: no se sabe la hora. */
    fun of(state: String, who: PanicAnswer.Who, name: String = "", at: String = "", site: Boolean = true): Row {
        fun find(s: String) = ROWS.firstOrNull { it.state == s && it.who == who.key }
        return ((if (at.isEmpty()) find(state + "_sin_hora") else null) ?: find(state)!!).fill(name, at, site)
    }

    val ROWS = listOf(
$rows    )
}
''';
}
