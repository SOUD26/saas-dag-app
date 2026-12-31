import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';

/// Reglas de turnos de la empresa de quien llama (tabla `company_shift_rules`, solo lectura). null si no hay señal.
/// Sin fila = todo apagado.
Future<Map<String, dynamic>?> loadShiftRules() async {
  try {
    final r = await supabase
        .from('company_shift_rules')
        .select('strict_start, strict_end')
        .maybeSingle()
        .timeout(const Duration(seconds: 6));
    return r == null ? {'strict_start': false, 'strict_end': false} : Map<String, dynamic>.from(r);
  } catch (_) {
    return null;
  }
}

/// ¿Por qué ya no tiene el puesto? {reason, post_id, post, site_id, at, by, say}; vacío = no lo ha perdido.
/// null = no se pudo preguntar: quien llama no debe concluir nada ("todavía no sé").
Future<Map<String, dynamic>?> loadDutyEnded() async {
  try {
    final r = await supabase.rpc('guard_duty_ended').timeout(const Duration(seconds: 6));
    return r is Map ? Map<String, dynamic>.from(r) : const {};
  } on PostgrestException catch (e) {
    return e.code == 'PGRST202' ? const {} : null; // base sin esta función todavía: se decide como antes
  } catch (_) {
    return null;
  }
}
