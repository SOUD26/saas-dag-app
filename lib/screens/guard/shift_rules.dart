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

/// ¿La administración cerró su turno desde la web? {post_id, post, site_id, at}; vacío = no. null si no se pudo consultar.
Future<Map<String, dynamic>?> loadDutyClosed() async {
  try {
    final r = await supabase.rpc('guard_duty_closed').timeout(const Duration(seconds: 6));
    return r is Map ? Map<String, dynamic>.from(r) : const {};
  } catch (_) {
    return null;
  }
}
