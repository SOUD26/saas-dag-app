import 'package:flutter/foundation.dart';

import 'web_alarm_state.dart';

/// En el teléfono con la app instalada la alarma la da el aviso nativo: aquí no hay nada que escuchar.
class WebAlarm {
  WebAlarm._();
  static final WebAlarm instance = WebAlarm._();

  final ValueNotifier<WebAlarmState> state = ValueNotifier(const WebAlarmState());
  final ValueNotifier<int> panicSignal = ValueNotifier(0);

  void start() {}
  void stop() {}
  Future<void> enable() async {}
  bool test() => false;
}
