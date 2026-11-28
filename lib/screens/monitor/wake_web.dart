import 'dart:js_interop';
import 'dart:js_interop_unsafe';

JSObject? _lock;

/// Pide al navegador que no apague la pantalla (Screen Wake Lock). El navegador lo suelta solo
/// si la pestaña se oculta, por eso se vuelve a pedir en cada refresco mientras hay turno.
void keepAwake() {
  try {
    final nav = globalContext['navigator'] as JSObject?;
    final wl = nav?['wakeLock'] as JSObject?;
    if (wl == null) return;
    if (_lock != null && (_lock!['released'] as JSBoolean?)?.toDart == false) return;
    final p = wl.callMethod<JSPromise<JSObject>>('request'.toJS, 'screen'.toJS);
    p.toDart.then<void>((s) {
      _lock = s;
    }).catchError((_) {});
  } catch (_) {}
}

void releaseAwake() {
  try {
    _lock?.callMethod<JSAny?>('release'.toJS);
  } catch (_) {}
  _lock = null;
}
