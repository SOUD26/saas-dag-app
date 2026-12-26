import 'dart:async';

/// ¿Cuántas cargas de una pantalla van a la vez? Una. Dueño único de la respuesta.
///
/// Las alertas avisan "algo cambió" cada vez que se mueve cualquier fila (y la base reescribe alertas con frecuencia);
/// si cada aviso recargaba el inicio completo, un supervisor con varios cambios por minuto disparaba decenas de
/// consultas pesadas. Con esto: nunca hay dos cargas a la vez y, entre una y otra, pasa al menos [minGap].
/// Si llegan varios avisos mientras tanto, se hace UNA sola carga al final (no se pierde ningún cambio).
class CoalescedLoader {
  CoalescedLoader(Future<void> Function() run, {this.minGap = const Duration(seconds: 8)})
      : _run = ((_) => run()),
        cap = null,
        _onCap = null;

  /// Para una pieza que no espera nada entre una carga y otra, y que no puede quedarse trabada: si a los [cap] no
  /// terminó, se avisa con [onCap] y suelta el turno. [run] recibe una pregunta, "¿sigo siendo la carga de turno?":
  /// si contesta que no, lo que traiga ya no se pinta.
  CoalescedLoader.capped(this._run, {required Duration this.cap, required void Function() onCap})
      : minGap = Duration.zero,
        _onCap = onCap;

  final Future<void> Function(bool Function() current) _run;
  final Duration minGap;
  final Duration? cap;
  final void Function()? _onCap;

  DateTime? _lastStart;
  bool _running = false;
  bool _pending = false;
  int _turn = 0;
  Timer? _timer;
  Timer? _capTimer;
  Completer<void>? _next;
  bool _disposed = false;

  /// Hay una carga en camino.
  bool get running => _running;

  /// Pide una carga: corre ya si toca, o se agenda al cumplirse [minGap].
  void request() {
    if (_disposed) return;
    if (_running) {
      _pending = true;
      return;
    }
    final last = _lastStart;
    if (last != null && minGap > Duration.zero) {
      final wait = minGap - DateTime.now().difference(last);
      if (wait > Duration.zero) {
        _timer ??= Timer(wait, () {
          _timer = null;
          request();
        });
        return;
      }
    }
    _start();
  }

  /// Lo mismo que [request], y termina cuando terminó una carga que empezó después de pedirla.
  Future<void> load() {
    if (_disposed) return Future.value();
    final done = _next ??= Completer<void>();
    request();
    return done.future;
  }

  Future<void> _start() async {
    final turn = ++_turn;
    _running = true;
    _lastStart = DateTime.now();
    final waiting = _next;
    _next = null;
    bool current() => !_disposed && turn == _turn;
    try {
      final limit = cap;
      if (limit == null) {
        await _run(current);
      } else {
        final free = Completer<void>();
        _capTimer = Timer(limit, () {
          _turn++; // desde aquí lo que conteste esa carga ya no es de nadie
          _onCap!();
          free.complete();
        });
        _run(current).whenComplete(() {
          if (free.isCompleted) return;
          _capTimer?.cancel();
          free.complete();
        });
        await free.future;
      }
    } finally {
      _running = false;
      if (_pending && !_disposed) {
        _pending = false;
        request();
      }
      waiting?.complete();
    }
  }

  /// Cancela lo agendado (al cerrar la pantalla).
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    _capTimer?.cancel();
    _next?.complete();
    _next = null;
  }
}
