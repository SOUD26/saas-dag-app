import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../alerts/coalesced_loader.dart';
import 'timed_http.dart' show kReadWait;

/// Cada cuánto se pregunta cada cosa. Un solo lugar para todos los ritmos.
abstract final class Every {
  /// Los pánicos sin atender.
  static const panics = Duration(seconds: 20);

  /// Quién atiende, para quien pidió auxilio.
  static const help = Duration(seconds: 8);

  /// Las alarmas de la página. El hilo aparte de `web_alarm_web.dart` usa este mismo número.
  static const alarms = Duration(seconds: 15);

  /// "¿Cambió algo?" de un caso abierto.
  static const openCase = Duration(seconds: 10);

  /// Los mensajes sin leer.
  static const unread = Duration(seconds: 20);

  /// Lo de un pánico que se pide hasta que conteste, y ya: los teléfonos del sitio, si hay un SOS propio abierto.
  static const untilKnown = Duration(seconds: 20);

  /// Lo mínimo entre dos recargas de una lista que se recarga por avisos.
  static const notices = Duration(seconds: 8);
}

/// Lo más que se espacia una lectura que viene fallando.
const kSlowest = Duration(minutes: 1);

/// ¿Cuándo se vuelve a preguntar? Dueño único de la respuesta para toda lectura que se repite
/// (docs/disenos/una-consulta-lenta-no-se-amontona.md).
///
/// - **Normal** ([Ritmo.new]): una a la vez, y lo pedido mientras tanto se junta en una sola. Si falla, la siguiente espera el doble,
///   hasta [kSlowest]; al primer acierto vuelve a su ritmo.
/// - **Urgente** ([Ritmo.urgent]): nunca se espacia. Si a la vuelta siguiente la anterior no contestó, sale otra, y nunca van más de dos.
///   Es solo para lo que puede dejar a alguien sin ayuda, y es una sola consulta.
///
/// Se pide de tres formas: [beat] (el reloj), [notice] (un aviso en vivo) y [now] (la persona hizo algo, tocó "Reintentar" o volvió
/// a la app). Solo [now] se salta el espaciado. Si lo que hizo la persona cambia la pregunta o ya se ve en pantalla, es [renew]:
/// una respuesta que salió antes nunca le gana a la persona. [ask] solo lee (`kReads`): lo que haya que enviar va en [got].
class Ritmo<T> {
  /// [every] es su ritmo. Con [clock] pregunta sola a ese ritmo; sin él, cuando se le pide. [gap] es lo mínimo entre dos preguntas por aviso.
  Ritmo(this._ask, {required this.every, required this.got, this.failed, this.onBeat, this.clock = true, this.gap = Duration.zero})
      : _urgent = false;

  Ritmo.urgent(this._ask, {required this.every, required this.got, this.failed, this.onBeat, this.clock = true})
      : _urgent = true,
        gap = Duration.zero;

  /// La hora. Las pruebas la mueven con su reloj.
  @visibleForTesting
  static DateTime Function() time = DateTime.now;

  final Future<T> Function() _ask;
  final Duration every, gap;
  final bool clock, _urgent;

  /// Llegó y vale: se pinta. Contesta si vino completo (a medias cuenta como fallida, pero se pinta igual).
  final bool Function(T value) got;

  /// No se pudo. Lo que se ve se conserva.
  final void Function(Object error, StackTrace stack)? failed;

  /// Cada vuelta del reloj, se pregunte o no.
  final void Function()? onBeat;

  late final CoalescedLoader _loader = CoalescedLoader(_run, urgent: _urgent, onlyReads: true, ended: _ended);

  Timer? _clock;
  Timer? _rest; // mientras corre, un aviso o el reloj esperan
  bool _noted = false; // llegó un aviso y todavía no se pregunta
  int _fails = 0;
  DateTime? _startedAt, _lastBeat;
  DateTime _heardAt = time();
  bool _closed = false;

  bool get running => _loader.running;

  /// Está preguntando solo, a su ritmo.
  bool get beating => _clock != null;

  /// Hace cuánto no contesta.
  Duration get silence => _ago(_heardAt);

  /// Sin signo: si al teléfono le corrigen la hora hacia atrás, nada se queda esperando a que el reloj la alcance.
  static Duration _ago(DateTime at) => time().difference(at).abs();

  /// Empieza: pregunta ya y echa a andar el reloj. También al volver de una pausa.
  Future<bool> start() {
    if (_closed) return Future.value(false);
    if (clock && _clock == null) {
      _heardAt = time();
      _wind();
    }
    return now();
  }

  /// Detiene el reloj (la página quedó oculta). Lo que venía en camino llega igual.
  void pause() {
    _clock?.cancel();
    _clock = null;
  }

  /// Echa a andar el reloj propio desde ahora.
  void _wind() {
    _clock?.cancel();
    _clock = Timer.periodic(every, (_) => _count());
  }

  /// Un golpe de afuera: "ya tocaba". Lo da un reloj que el navegador no frena. Si acaba de contar otro, suyo o propio, es el mismo;
  /// si cuenta, el reloj propio empieza de nuevo desde aquí. Así dos golpes casi juntos son uno en cualquier orden.
  void beat() {
    final last = _lastBeat;
    if (_closed || (last != null && _ago(last) < every ~/ 2)) return;
    if (beating) _wind();
    _count();
  }

  void _count() {
    _lastBeat = time();
    onBeat?.call();
    if (!_loader.full && _rest == null) unawaited(_loader.load());
  }

  /// Un aviso en vivo: algo cambió. Si no se puede preguntar todavía queda anotado, y varios se juntan en una sola pregunta.
  void notice() {
    if (_closed) return;
    if (_loader.full || _rest != null) {
      _noted = true;
    } else {
      unawaited(_loader.load());
    }
  }

  /// Pregunta ya. Si hay una en camino salió antes, así que no alcanza: al terminar sale otra.
  /// Contesta si se pudo. Una urgente contesta a los [kReadWait] de pedirla aunque las que iban adelante sigan sin responder.
  Future<bool> now() {
    if (_closed) return Future.value(false);
    final done = _loader.load();
    return _urgent ? done.timeout(kReadWait, onTimeout: () => false) : done;
  }

  /// La persona cambió lo que se pregunta, o hizo algo que ya se ve en pantalla: lo que venía en camino salió antes, así que se
  /// cancela y no pinta. Pregunta ya, y contesta como esa.
  Future<bool> renew() => _loader.renew();

  Future<bool> _run(LoadTurn turn) async {
    _startedAt = time();
    _noted = false;
    _rest?.cancel();
    _rest = null;
    try {
      final value = await turn.read(_ask);
      _heardAt = time();
      if (!turn.current) return true;
      return got(value);
    } catch (e, st) {
      if (turn.current) failed?.call(e, st);
      return false;
    }
  }

  void _ended(LoadTurn turn, {required bool ok, required bool capped}) {
    if (capped && turn.current) failed?.call(TimeoutException('La carga no terminó', kLoadCap), StackTrace.current);
    if (_urgent) {
      scheduleMicrotask(_catchUp); // ya hay lugar
      return;
    }
    _fails = ok ? 0 : _fails + 1;
    final wait = _wait - _ago(_startedAt!);
    if (wait > Duration.zero) {
      _rest = Timer(wait, _rested);
    } else {
      scheduleMicrotask(_catchUp);
    }
  }

  /// Lo mínimo desde que salió la última: su pausa normal o, si falló, el doble cada vez.
  Duration get _wait {
    if (_fails == 0) return gap;
    final doubled = every * (1 << _fails.clamp(0, 10));
    final wait = doubled < kSlowest ? doubled : kSlowest;
    return clock ? wait - const Duration(seconds: 1) : wait; // con reloj propio, que la vuelta que toca no se pierda por un instante
  }

  void _rested() {
    _rest = null;
    _catchUp();
  }

  /// Lo que quedó anotado, si no lo contestó ya una pregunta que salió después.
  void _catchUp() {
    if (_noted) notice();
  }

  void dispose() {
    _closed = true;
    pause();
    _rest?.cancel();
    _loader.dispose();
  }
}
