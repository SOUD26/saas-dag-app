import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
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

/// Lo que le puede pasar a un pánico que esta persona ya vio. [key]: como lo llama el acuerdo.
enum PanicFact {
  rings('suena'),
  hushed('callo'),
  other('otro'),
  closed('cerro');

  const PanicFact(this.key);
  final String key;
}

/// Qué queda a la vista: empieza de cero, sigue lo que había, se quita, o pasa a decir que lo tiene otro o que se cerró.
enum PanicLeft {
  fresh('de_cero'),
  keeps('sigue'),
  goes('se_quita'),
  other('otro'),
  closed('cerrado');

  const PanicLeft(this.key);
  final String key;
}

/// UNA regla para contestar un pánico dentro de la app y en la web: qué significa cada respuesta del servidor, cuándo se
/// calla la sirena, cuánto se insiste, qué se dice y qué queda a la vista cuando algo cambia ([after]). La sirena se calla solo por una respuesta del servidor (o porque la
/// persona tocó un botón que dice que calla).
///
/// En la pantalla roja del teléfono la misma regla vive en `PanicAnswer.kt`; las dos se comparan con
/// `test/fixtures/panico_respuesta_frases.txt`. Diseños: `docs/disenos/atender-avisa-antes-de-callar.md` y
/// `docs/disenos/la-pantalla-roja-dice-la-verdad.md`.
abstract final class PanicAnswer {
  /// UNA tabla de qué queda a la vista. [had]: lo que tenía esta persona; nulo, nada contestado.
  static PanicLeft after(PanicStep? had, PanicFact what) => switch (had) {
        PanicStep.sending => what == PanicFact.closed ? PanicLeft.closed : PanicLeft.keeps, // lo demás lo dirá el servidor
        PanicStep.closed => what == PanicFact.rings ? PanicLeft.fresh : PanicLeft.keeps,
        PanicStep.done || PanicStep.other => switch (what) {
            PanicFact.rings => PanicLeft.fresh,
            PanicFact.hushed => PanicLeft.keeps,
            PanicFact.other => PanicLeft.other,
            PanicFact.closed => PanicLeft.closed,
          },
        null || PanicStep.failed || PanicStep.lost || PanicStep.offline || PanicStep.refused => switch (what) {
            PanicFact.rings => PanicLeft.fresh,
            PanicFact.hushed || PanicFact.other => PanicLeft.goes,
            PanicFact.closed => PanicLeft.closed,
          },
      };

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

  static const _ask = 'llame a la central o a la administración';
  static String _thatYou(bool remote) => remote ? 'usted lo atiende' : 'usted va';

  /// El botón que solo calla. En la web no es un teléfono.
  static String hush({bool web = kIsWeb}) => 'SOLO CALLAR ESTE ${web ? 'EQUIPO' : 'TELÉFONO'}';

  /// Debajo de cada botón que calla sin atender.
  static String hushes({bool web = kIsWeb}) =>
      'Calla solo este ${web ? 'equipo' : 'teléfono'}; no atiende el pánico. A los demás les sigue sonando y, si nadie atiende, aquí vuelve a sonar.';

  /// Mientras suena, debajo de quién y dónde. En la web no hay app que abrir.
  static String ringing({required bool remote, bool web = kIsWeb}) =>
      'La sirena sigue hasta que quede registrado que ${_thatYou(remote)} o toque ${hush(web: web)}.${web ? '' : ' Abrir la app no la calla.'}';

  /// Que se cerró, con su hora si se sabe.
  static String closedAt(String at) => at.isEmpty ? 'ESTE PÁNICO YA SE CERRÓ' : 'PÁNICO CERRADO A LAS $at';

  /// Lo que se lee. [remote]: monitoreo, que atiende a distancia. [name]: quien ya lo atiende. [site]: hay sitio al cual
  /// llamar. [at]: la hora en que se cerró; vacía, no se sabe. [was]: esta persona ya iba (o ya lo atendía) cuando lo tomó
  /// otro. [arrived]: ya marcó «Llegué». [sure]: se leyó quién lo tiene; el servidor solo contesta que ya no es suyo.
  /// Que quedó registrado lo dice la pantalla "AYUDA EN CAMINO".
  static String text(PanicStep step, {required bool remote, required bool site, String name = '', String at = '', bool was = false, bool arrived = false, bool sure = true}) {
    final you = _thatYou(remote);
    final call = site ? 'llame al sitio' : 'llame a la persona';
    final other = name.trim().isEmpty ? 'otra persona' : name;
    return switch (step) {
      PanicStep.sending => 'AVISANDO QUE ${you.toUpperCase()}… La sirena se calla cuando quede registrado.',
      PanicStep.done => '',
      PanicStep.other when !sure => 'Este pánico ya lo atiende otra persona o ya se cerró. La sirena se calló aquí.',
      PanicStep.other => !was
          ? 'Ya lo atiende $other. La sirena se calló aquí.'
          : remote
              ? 'Ahora lo atiende $other. Puede ver el caso en la lista de alertas.'
              : 'Ahora lo atiende $other. ${_ask[0].toUpperCase()}${_ask.substring(1)} para saber si usted sigue yendo.',
      PanicStep.closed when arrived && !remote => '${closedAt(at)}.',
      PanicStep.closed =>
        '${closedAt(at)}. ${remote ? 'Ya no tiene que atenderlo.' : 'Ya no tiene que ir. Si tiene dudas, $_ask.'}',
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
