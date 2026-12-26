import 'dart:async';

import '../util/timed_http.dart' show ReadScope;

/// Cuánto puede ocupar su lugar una carga de varias consultas antes de contar como fallida.
const kLoadCap = Duration(seconds: 90);

/// Una carga en camino.
class LoadTurn {
  LoadTurn._(this._owner, this._n, this._done, bool onlyReads) : _scope = ReadScope(onlyReads: onlyReads);
  final CoalescedLoader _owner;
  final int _n;
  final Completer<bool> _done;
  final ReadScope _scope;
  late final Timer _cap;

  /// ¿Lo que traiga todavía vale? No, si se cerró la pantalla, si se pasó del tope o si ya contestó una que salió después.
  bool get current => _owner._flying.contains(this) && _n > _owner._heard;

  /// Todo lo que esta carga lee se pide por aquí: así se cancela si deja de hacer falta.
  Future<T> read<T>(Future<T> Function() ask) => _scope.run(ask);
}

/// ¿Cuántas cargas de lo mismo van a la vez? Una, o dos si es [urgent]. Dueño único de la respuesta
/// (docs/disenos/una-consulta-lenta-no-se-amontona.md).
///
/// Lo que se pide mientras no hay lugar se junta en UNA sola carga al soltarse uno: no se pierde ningún cambio y no se hace fila.
/// Con dos en camino vale la que salió más tarde. Cuándo se pide lo decide `Ritmo`.
class CoalescedLoader {
  /// [run] trae y pinta; contesta si se pudo. [ended] se llama cuando una carga suelta su lugar, con `false` si se pasó del tope.
  CoalescedLoader(this._run, {bool urgent = false, this.onlyReads = false, this.cap = kLoadCap, this.ended}) : _atOnce = urgent ? 2 : 1;

  final Future<bool> Function(LoadTurn turn) _run;
  final int _atOnce;
  final bool onlyReads;
  final Duration cap;
  final void Function(LoadTurn turn, {required bool ok, required bool capped})? ended;

  final Set<LoadTurn> _flying = {};
  int _asked = 0;
  int _heard = 0; // la más nueva que ya contestó
  Completer<bool>? _next; // la que sale cuando se suelte un lugar
  bool _disposed = false;

  bool get running => _flying.isNotEmpty;
  bool get full => _flying.length >= _atOnce;

  /// Pide una carga y dice si contestó o no se pudo, siempre de una que salió después de pedirla. Si no hay lugar, sale al soltarse uno.
  Future<bool> load() {
    if (_disposed) return Future.value(false);
    if (full) return (_next ??= Completer<bool>()).future;
    final done = Completer<bool>();
    _start(done);
    return done.future;
  }

  void _start(Completer<bool> done) {
    final turn = LoadTurn._(this, ++_asked, done, onlyReads);
    _flying.add(turn);
    turn._cap = Timer(cap, () => _end(turn, ok: false, capped: true));
    _run(turn).then((ok) => _end(turn, ok: ok), onError: (Object _) => _end(turn, ok: false));
  }

  void _end(LoadTurn turn, {required bool ok, bool capped = false}) {
    if (!_flying.contains(turn)) return; // ya había soltado su lugar
    ended?.call(turn, ok: ok, capped: capped);
    _flying.remove(turn);
    turn._cap.cancel();
    if (capped) turn._scope.cancel();
    if (ok && turn._n > _heard) _heard = turn._n;
    final next = _next;
    if (next != null) {
      _next = null;
      _start(next);
    }
    turn._done.complete(ok);
  }

  /// Lo que venía en camino ya no vale: se cancela, no pinta, y sale otra ya. Quien esperaba se entera de esta.
  Future<bool> renew() {
    if (_disposed) return Future.value(false);
    final drop = _drop();
    final done = load();
    drop(done);
    return done;
  }

  /// Al cerrar la pantalla: lo que venía en camino se cancela y no pinta.
  void dispose() {
    _disposed = true;
    _drop()(false);
  }

  /// Cancela lo que venía y suelta sus lugares. Devuelve cómo contestarle a quien esperaba.
  void Function(FutureOr<bool> answer) _drop() {
    final waiting = [for (final turn in _flying) turn._done, if (_next != null) _next!];
    final dropped = [..._flying];
    _flying.clear();
    _next = null;
    for (final turn in dropped) {
      turn._cap.cancel();
      turn._scope.cancel();
    }
    return (answer) {
      for (final c in waiting) {
        c.complete(answer);
      }
    };
  }
}
