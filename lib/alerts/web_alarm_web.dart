import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

import '../errors/error_reporter.dart';
import '../screens/monitor/beep.dart';
import '../supabase.dart';
import '../util/ritmo.dart';
import 'web_alarm_state.dart';

/// La página abierta de administración, supervisor o monitoreo se entera de las alarmas y las hace sonar.
///
/// - El servidor decide qué le toca sonar a cada persona (la misma cola de avisos del teléfono). Esta clase solo
///   pregunta (`web_listen`, al ritmo de `Every.alarms`), suena y confirma lo que sonó (`web_heard`).
/// - Roja: tres pitidos repetidos y una notificación del navegador. Pánico: notificación; la sirena y la pantalla
///   roja las pone `PanicHost`, al que se le avisa con [panicSignal] para que lea la base de inmediato.
/// - Un hilo aparte del navegador da el golpe al ritmo: con la pestaña en segundo plano el navegador frena los
///   relojes de la página, y la alarma llegaría tarde. Si no se puede crear, queda el reloj del ritmo.
/// - El navegador no deja sonar hasta que haya un toque o clic en la página: cualquiera lo desbloquea.
class WebAlarm {
  WebAlarm._();
  static final WebAlarm instance = WebAlarm._();

  final ValueNotifier<WebAlarmState> state = ValueNotifier(const WebAlarmState(supported: true));

  /// Sube cuando llegó algo de un pánico (nuevo, atendido o cerrado).
  final ValueNotifier<int> panicSignal = ValueNotifier(0);

  int _users = 0;
  web.Worker? _worker;
  String? _workerUrl;
  Ritmo<Map<String, dynamic>?>? _listen;
  final Set<String> _seen = {};
  final Map<String, web.Notification> _shown = {};
  JSFunction? _unlockJs;

  /// Quien muestra alarmas en la web llama a start() al abrirse y a stop() al cerrarse.
  void start() {
    _users++;
    if (_users > 1) return;
    _unlockJs = ((web.Event _) => _onGesture()).toJS;
    web.document.addEventListener('pointerdown', _unlockJs);
    web.document.addEventListener('keydown', _unlockJs);
    _refresh();
    _listen = _newListen()..start();
    _startClock();
  }

  void stop() {
    if (_users == 0) return;
    _users--;
    if (_users > 0) return;
    web.document.removeEventListener('pointerdown', _unlockJs);
    web.document.removeEventListener('keydown', _unlockJs);
    _unlockJs = null;
    _worker?.terminate();
    _worker = null;
    if (_workerUrl != null) web.URL.revokeObjectURL(_workerUrl!);
    _workerUrl = null;
    _listen?.dispose();
    _listen = null;
    _seen.clear();
    for (final n in _shown.values) {
      n.close();
    }
    _shown.clear();
  }

  void _startClock() {
    try {
      final code = 'setInterval(function(){postMessage(0)},${Every.alarms.inMilliseconds});';
      final blob = web.Blob([code.toJS].toJS, web.BlobPropertyBag(type: 'text/javascript'));
      _workerUrl = web.URL.createObjectURL(blob);
      final w = web.Worker(_workerUrl!.toJS);
      w.onmessage = ((web.MessageEvent _) => _listen?.beat()).toJS;
      _worker = w;
    } catch (e, st) {
      ErrorReporter.report(e, st, area: 'web-alarma-reloj');
    }
  }

  String get _perm {
    try {
      return web.Notification.permission;
    } catch (_) {
      return 'unsupported';
    }
  }

  void _refresh({bool? failing}) {
    final s = state.value;
    final next = s.copyWith(sound: sirenReady(), notif: _perm, failing: failing);
    if (next.sound != s.sound || next.notif != s.notif || next.failing != s.failing) state.value = next;
  }

  void _onGesture() {
    if (sirenReady()) return;
    sirenUnlock();
    // El navegador tarda un instante en confirmar que ya deja sonar.
    Future<void>.delayed(const Duration(milliseconds: 300), () {
      final before = state.value.sound;
      _refresh();
      if (!before && state.value.sound) _listen?.notice();
    });
  }

  /// Botón "Activar": desbloquea el sonido y pide el permiso de notificaciones. Debe llamarse dentro de un clic.
  Future<void> enable() async {
    sirenUnlock();
    try {
      if (_perm == 'default') await web.Notification.requestPermission().toDart;
    } catch (e, st) {
      ErrorReporter.report(e, st, area: 'web-alarma-permiso');
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
    _refresh();
    _listen?.notice();
  }

  /// "Probar sonido": la misma alarma de una roja y, si hay permiso, una notificación. Falso si no pudo sonar.
  bool test() {
    sirenUnlock();
    final ok = alarmTone(rounds: 2);
    _notify('prueba', 'Prueba de alarma', 'Así suena y se ve una alarma en este navegador.', sticky: false);
    _refresh();
    return ok;
  }

  bool _notify(String tag, String title, String body, {bool sticky = true}) {
    if (_perm != 'granted') return false;
    try {
      _shown.remove(tag)?.close();
      final n = web.Notification(title, web.NotificationOptions(body: body, tag: tag, requireInteraction: sticky));
      n.onclick = ((web.Event _) {
        web.window.focus();
        n.close();
      }).toJS;
      _shown[tag] = n;
      return true;
    } catch (e, st) {
      ErrorReporter.report(e, st, area: 'web-alarma-notificacion');
      return false;
    }
  }

  Ritmo<Map<String, dynamic>?> _newListen() => Ritmo.urgent(
        () async {
          if (supabase.auth.currentSession == null) return null;
          final s = state.value;
          final r = await supabase.rpc('web_listen', params: {'p_sound': s.sound, 'p_notif': s.notifOn});
          return Map<String, dynamic>.from(r as Map);
        },
        every: Every.alarms,
        got: (r) {
          _refresh(failing: false);
          if (r != null) _ringAll(r['rings'] as List? ?? const []);
          return true;
        },
        failed: (e, st) => ErrorReporter.reportUnlessOffline(e, st, area: 'web-alarma'),
        onBeat: () => _refresh(failing: WebAlarmState.lost(_listen?.silence ?? Duration.zero) ? true : null),
      );

  void _ringAll(List<dynamic> rings) {
    final heard = <String>[];
    for (final x in rings) {
      final ring = Map<String, dynamic>.from(x as Map);
      final id = ring['id'] as String;
      if (_seen.contains(id)) continue;
      // Lo que no pudo sonar ni mostrarse (falta el toque en la página) se intenta otra vez en la próxima pregunta.
      final quiet = ring['kind'] == 'panic_attended' || ring['kind'] == 'panic_closed';
      final ok = _ring(ring);
      if (ok || quiet) _seen.add(id);
      if (ok) heard.add(id);
    }
    if (heard.isNotEmpty) unawaited(_confirm(heard));
  }

  Future<void> _confirm(List<String> heard) async {
    try {
      await supabase.rpc('web_heard', params: {'p_ids': heard});
    } catch (e, st) {
      ErrorReporter.reportUnlessOffline(e, st, area: 'web-alarma');
    }
  }

  /// Hace sonar o muestra un aviso. Devuelve si la persona pudo enterarse (sonó o se mostró).
  bool _ring(Map<String, dynamic> ring) {
    final kind = ring['kind'] as String? ?? '';
    final data = Map<String, dynamic>.from(ring['data'] as Map? ?? const {});
    final title = ring['title'] as String? ?? 'Aviso';
    final body = ring['body'] as String? ?? '';
    switch (kind) {
      case 'panic':
        panicSignal.value++;
        final shown = _notify('panic:${data['event_id']}', title, body);
        return shown || sirenReady(); // la sirena la enciende PanicHost al leer la base
      case 'panic_attended':
      case 'panic_closed':
        panicSignal.value++;
        _shown.remove('panic:${data['event_id']}')?.close();
        return false;
      case 'alert':
        final red = data['sev'] == 'red';
        final sounded = red && alarmTone();
        final shown = _notify('${data['notice_key'] ?? ring['id']}', title, body, sticky: red);
        return sounded || shown;
    }
    return false;
  }
}
