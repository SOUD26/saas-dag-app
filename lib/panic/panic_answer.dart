import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

/// En qué va la respuesta de quien atiende un pánico. [key] es el nombre con que lo llama el acuerdo de frases.
/// [quiet]: con esto se calla la sirena. [again]: queda REINTENTAR.
enum PanicStep {
  sending('avisando'),
  done('quedo', quiet: true),
  other('otro', quiet: true),
  closed('cerrado', quiet: true),
  failed('fallo', again: true),
  lost('sin_respuesta', again: true),
  offline('sin_internet', again: true),
  refused('rechazo');

  const PanicStep(this.key, {this.quiet = false, this.again = false});
  final String key;
  final bool quiet, again;
}

/// UNA regla para contestar un pánico dentro de la app y en la web: qué significa cada respuesta del servidor, cuándo se
/// calla la sirena, cuánto se insiste y qué se dice. La sirena se calla solo por una respuesta del servidor (o porque la
/// persona tocó un botón que dice que calla).
///
/// En la pantalla roja del teléfono la misma regla vive en `PanicAnswer.kt`; las dos se comparan con
/// `test/fixtures/panico_respuesta_frases.txt`. Diseño: `docs/disenos/atender-avisa-antes-de-callar.md`.
abstract final class PanicAnswer {
  /// Hasta cuándo se insiste desde el toque, cuánto espera cada intento (la base se da 8) y la pausa entre dos.
  static const total = Duration(seconds: 25), each = Duration(seconds: 10), pause = Duration(seconds: 2);

  static final _sqlState = RegExp(r'^[0-9A-Z]{5}$');

  /// Cómo se lee un intento que no trajo respuesta. Rechazo es solo 42501. Otro código de la base es una falla, y la
  /// base deshizo lo hecho. Lo demás (una puerta en medio, se acabó el tiempo) no dice si entró.
  static PanicStep read(Object error) {
    if (error is PostgrestException) {
      final code = error.code ?? '';
      if (code == '42501') return PanicStep.refused;
      return _sqlState.hasMatch(code) || code.startsWith('PGRST') ? PanicStep.failed : PanicStep.lost;
    }
    final t = '$error';
    if (t.contains('Failed host lookup') || t.contains('Network is unreachable') || t.contains('No route to host')) return PanicStep.offline;
    return t.contains('Connection refused') ? PanicStep.failed : PanicStep.lost;
  }

  /// Insiste con [call] hasta tener respuesta o quedarse sin tiempo. [answer] es nulo si no la hubo, y [step] dice por
  /// qué. Repetir es seguro: a quien ya quedó atendiendo, el servidor le contesta que sí.
  static Future<({PanicStep step, T? answer})> insist<T>(Future<T> Function() call) async {
    var time = true; // alcanza para otro intento completo
    final clock = Timer(total - each, () => time = false);
    var lost = false, failed = false;
    try {
      while (true) {
        try {
          return (step: PanicStep.done, answer: await call().timeout(each));
        } catch (e) {
          final s = read(e);
          if (s == PanicStep.refused || (s == PanicStep.offline && !lost && !failed)) return (step: s, answer: null);
          lost = lost || s == PanicStep.lost;
          failed = failed || s == PanicStep.failed;
        }
        await Future<void>.delayed(pause);
        if (!time) return (step: lost ? PanicStep.lost : PanicStep.failed, answer: null);
      }
    } finally {
      clock.cancel();
    }
  }

  /// Debajo de los botones que callan sin atender.
  static const hushes = 'Calla la sirena en este teléfono, no atiende. Si nadie atiende, vuelve a sonar.';

  /// Lo que se lee. [remote]: monitoreo, que atiende a distancia. [name]: quien ya lo atiende. [site]: hay sitio al cual
  /// llamar. Que quedó registrado lo dice la pantalla "AYUDA EN CAMINO".
  static String text(PanicStep step, {required bool remote, required bool site, String name = ''}) {
    final you = remote ? 'usted lo atiende' : 'usted va';
    final call = site ? 'llame al sitio' : 'llame a la persona';
    return switch (step) {
      PanicStep.sending => 'AVISANDO QUE ${you.toUpperCase()}… La sirena se calla cuando quede registrado.',
      PanicStep.done => '',
      PanicStep.other => 'Ya lo atiende ${name.trim().isEmpty ? 'otra persona' : name}. La sirena se calló aquí.',
      PanicStep.closed => 'Este pánico ya se cerró. La sirena se calló aquí.',
      PanicStep.failed => 'No se pudo registrar que $you: el sistema no responde. Toque REINTENTAR o $call.',
      PanicStep.lost =>
        'No hubo respuesta: puede que haya quedado registrado que $you, o que no. Toque REINTENTAR para confirmarlo, o $call.',
      PanicStep.offline =>
        'No se pudo registrar que $you: este teléfono no tiene internet. Active los datos o el Wi-Fi y toque REINTENTAR, o $call.',
      PanicStep.refused =>
        'Usted no puede atender este pánico: lo envió usted, o cambió su sitio o su cuenta. Llame a la central o a la administración.',
    };
  }
}
