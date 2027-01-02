import 'package:flutter/material.dart';

import '../../panic/panic.dart' show PanicCurtain;
import '../../push/native_alarm.dart';
import 'guard_ui.dart';

/// Versión de este texto. Sube junto con `notice_version` de `private.track_limits`: quien aceptó la anterior lo ve otra vez.
const kTrackNotice = 1;

const kTrackNoticeText = 'Desde que recibe el puesto hasta que lo entrega se guarda su ubicación cada 3 minutos. '
    'En las rondas, o si sale del sitio, cada 20 segundos. También se guarda si tenía internet o lo apagó, cuánta señal había y su '
    'compañía telefónica. Lo ven su supervisor, monitoreo y la administración. A los 90 días se borra, o cuando cierre el caso si hay '
    'uno abierto. Queda un resumen de las zonas, sin su nombre. Si su horario ya terminó, fuera del sitio no se guarda nada, aunque no '
    'haya entregado. Fuera del turno, tampoco.';

/// El aviso de ubicación: lo pide la base cuando la empresa tiene encendido el recorrido. Sale encima de lo que el guarda esté
/// haciendo, menos del pánico. Sin "Entendido" no se guarda ninguna lectura; el turno, el latido y el pánico siguen.
class TrackNotice {
  bool _open = false;

  /// True si tocó "Entendido". [asked] = la versión que pide la base, o 0. Si pide una que esta app no trae, no se muestra el texto
  /// viejo: no aceptaría lo mismo. Hasta que actualice, su supervisor lee que falta el "Entendido".
  Future<bool> ask(BuildContext context, {required String guard, required int asked}) async {
    if (_open || asked < 1 || asked > kTrackNotice || PanicCurtain.state.value != null) return false;
    _open = true;
    try {
      final yes = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => guardFrame(
          ctx,
          AlertDialog(
            scrollable: true,
            title: const Text('Su teléfono guarda por dónde camina.'),
            content: const Text(kTrackNoticeText),
            actions: [FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Entendido'))],
          ),
        ),
      );
      return yes == true && await NativeAlarm.trackAccept(guard, kTrackNotice);
    } finally {
      _open = false;
    }
  }
}
