import 'dart:async';

/// Evita que una pantalla pida el mismo dato muchas veces seguidas.
///
/// Las alertas avisan "algo cambió" cada vez que se mueve cualquier fila (y la base reescribe alertas con frecuencia);
/// si cada aviso recargaba el inicio completo, un supervisor con varios cambios por minuto disparaba decenas de
/// consultas pesadas. Con esto: nunca hay dos cargas a la vez y, entre una y otra, pasa al menos [minGap].
/// Si llegan varios avisos mientras tanto, se hace UNA sola carga al final (no se pierde ningún cambio).
class CoalescedLoader {
  CoalescedLoader(this._run, {this.minGap = const Duration(seconds: 8)});

  final Future<void> Function() _run;
  final Duration minGap;

  DateTime? _lastStart;
  bool _running = false;
  bool _pending = false;
  Timer? _timer;
  bool _disposed = false;

  /// Pide una carga: corre ya si toca, o se agenda al cumplirse [minGap].
  void request() {
    if (_disposed) return;
    if (_running) {
      _pending = true;
      return;
    }
    final last = _lastStart;
    if (last != null) {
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

  Future<void> _start() async {
    _running = true;
    _lastStart = DateTime.now();
    try {
      await _run();
    } finally {
      _running = false;
      if (_pending && !_disposed) {
        _pending = false;
        request();
      }
    }
  }

  /// Cancela lo agendado (al cerrar la pantalla).
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
  }
}
