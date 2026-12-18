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
