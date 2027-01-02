import 'package:flutter/material.dart';

import '../../supabase.dart';
import '../../util/clock.dart';
import '../admin/admin_ui.dart' show toast;

/// En qué va el relevo de monitoreo de quien pregunta. Lo contesta la base (`public.monitor_relief_state`):
/// la app no lo deduce del rol, de un error ni de la hora del teléfono.
class MonitorRelief {
  const MonitorRelief(this.state, [this.until]);

  /// vigente, vencio, terminado, modulo_apagado o ninguno.
  final String state;
  final DateTime? until;

  bool get active => state == 'vigente';
  bool get expired => state == 'vencio';

  static Future<MonitorRelief> load() async {
    final r = Map<String, dynamic>.from(await supabase.rpc('monitor_relief_state') as Map);
    return MonitorRelief('${r['state']}', DateTime.tryParse('${r['until']}')?.toLocal());
  }

  String get _hour => until == null ? '' : ' a las ${timeOf(until!)}';

  String get activeText =>
      'Está cubriendo monitoreo${until == null ? '' : ' hasta las ${timeOf(until!)}'}. Le tocan las alertas de todos los sitios.';

  String get expiredText => 'Su relevo de monitoreo venció$_hour. Ya solo ve sus sitios.';

  /// Lo que lee quien tenía abierta "Cubriendo monitoreo" cuando el relevo dejó de estar vigente.
  String get overText => switch (state) {
        'vencio' => '$expiredText Para seguir cubriendo, pida otro código a monitoreo o al administrador.',
        'modulo_apagado' =>
          'Su empresa ya no tiene activo Monitoreo. Ya solo ve sus sitios. Si cree que es un error, llame al administrador.',
        _ => 'Su relevo de monitoreo ya se terminó. Ya solo ve sus sitios. Para volver a cubrir, pida otro código.',
      };
}

/// "Terminar relevo", desde Inicio y desde "Cubriendo monitoreo". Contesta si de verdad terminó.
Future<bool> endMonitorRelief(BuildContext context) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('¿Terminar el relevo?'),
      content: const Text(
          'Dejará de ver los demás sitios y sus alertas. Para volver a cubrir necesitará otro código.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Seguir cubriendo')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Terminar')),
      ],
    ),
  );
  if (ok != true) return false;
  try {
    await supabase.rpc('monitor_cover_end');
    return true;
  } catch (_) {
    if (context.mounted) {
      toast(context, 'No se pudo terminar el relevo: sigue cubriendo. Revise su conexión y tóquelo otra vez.');
    }
    return false;
  }
}
