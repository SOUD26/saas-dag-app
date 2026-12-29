import 'package:flutter/widgets.dart';

import 'native_alarm.dart';

/// Lleva al lugar correcto cuando se abre la app tocando un aviso de trabajo:
/// foto de punto o solicitud → cámara de ese aviso (pantalla del guarda);
/// relevo → ficha del sitio (supervisor o administrador).
class NoticeRouter with WidgetsBindingObserver {
  NoticeRouter._();
  static final NoticeRouter instance = NoticeRouter._();

  /// Aviso tocado que aún no se atiende: {kind, task_id, site_id, post_id}.
  final ValueNotifier<Map<String, String>?> pending = ValueNotifier(null);
  bool _started = false;

  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    poll();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) poll();
  }

  Future<void> poll() async {
    final m = await NativeAlarm.takeNotice();
    if (m != null) open(m);
  }

  /// Se tocó un aviso. Las pantallas lo abren al terminar de pintar: con la app abierta y quieta no hay nada por pintar,
  /// así que se pide; si no, el aviso esperaría hasta que algo se moviera.
  void open(Map<String, String> m) {
    pending.value = m;
    WidgetsBinding.instance.scheduleFrame();
  }

  /// Toma el aviso si cumple la condición (y lo borra para que nadie más lo use).
  Map<String, String>? take(bool Function(Map<String, String> m) test) {
    final m = pending.value;
    if (m == null || !test(m)) return null;
    pending.value = null;
    return m;
  }

  static bool isPhoto(Map<String, String> m) =>
      (m['kind'] == 'photo' || m['kind'] == 'photo_request') && (m['task_id'] ?? '').isNotEmpty;

  /// Aviso de un caso (cierre, respuesta, alerta): se abre ese caso en su expediente.
  static bool isCase(Map<String, String> m) =>
      ((m['kind'] ?? '') == 'alert_response' || m['kind'] == 'alert') && (m['alert_id'] ?? '').isNotEmpty;

  /// Aviso de una falta suya: registrada, anulada o con una consecuencia por firmar. Se abre esa falta en "Mis faltas", no el
  /// caso: el caso puede ser de una conversación de otra persona. Un APK de antes no conoce este tipo y abre la app en Inicio.
  static bool isFault(Map<String, String> m) => m['kind'] == 'falta' && (m['alert_id'] ?? '').isNotEmpty;

  /// "¿Qué pasó?" tras un corte del teléfono (kind = que_paso): basta con abrir Inicio, la pregunta sale sola.
  static bool isReturnQuestion(Map<String, String> m) => m['kind'] == 'que_paso';

  /// "Voy" de un compañero desde la alarma de pánico (kind = panic_voy): se avisa al servidor y se muestra a quién va.
  static bool isPanicVoy(Map<String, String> m) => m['kind'] == 'panic_voy' && (m['event_id'] ?? '').isNotEmpty;

  /// Relevo o alerta del sitio: se abre la ficha del sitio (supervisor o administrador).
  static bool isRelief(Map<String, String> m) =>
      ((m['kind'] ?? '').startsWith('relief') || m['kind'] == 'alert') && (m['site_id'] ?? '').isNotEmpty;

  /// Un guarda pidió registrar su teléfono: el administrador abre la pantalla para aprobarlo o rechazarlo.
  static bool isPhoneRequest(Map<String, String> m) => m['kind'] == 'phone_request';
}
