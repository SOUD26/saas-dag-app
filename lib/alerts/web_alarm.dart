// La web escucha alarmas (PR 3 del plan de arreglos). En el teléfono con la app instalada no hace nada:
// ahí suena el aviso nativo.
export 'web_alarm_stub.dart' if (dart.library.js_interop) 'web_alarm_web.dart';
export 'web_alarm_state.dart';
