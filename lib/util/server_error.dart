import 'package:supabase_flutter/supabase_flutter.dart' show FunctionException, PostgrestException;

/// Qué lee la persona cuando el servidor rechaza algo. Solo se muestra tal cual lo que las funciones escriben en
/// español para la persona; lo que escribe la base por su cuenta (en inglés, con nombres de tablas) nunca.
const kNoPermission = 'Su cuenta no tiene permiso para hacer esto. Si lo necesita, pídalo a quien le creó la cuenta.';

/// Códigos con los que las funciones de `supabase/migrations` responden con un mensaje para la persona.
const _written = {'22023', '42501', 'P0001', 'CV001', 'PA001', 'PA002', 'PA003', 'RP001'};

/// Lo que la base escribe por su cuenta, en inglés y con nombres de tablas, o el "no autorizado" seco.
bool _isPermission(String m) =>
    m.contains('permission denied') || m.startsWith('no autorizado') || m.contains('row-level security');

/// Un motivo que ya llegó del servidor y se guardó o se va a mostrar (la cola del guarda, una función del servidor):
/// lo escrito para la persona pasa igual; lo técnico se cambia por algo que se entiende.
String readableReason(String m) {
  if (_isPermission(m)) return kNoPermission;
  if (m.contains('duplicate key') || m.contains('violates ')) return 'El sistema no aceptó este dato. Avise a quien le creó la cuenta.';
  return m;
}

/// [fallback] dice qué no se pudo hacer y qué le toca a la persona.
String serverText(Object e, String fallback) {
  if (e is! PostgrestException) return fallback;
  final m = e.message.trim();
  if (e.code == '42501' && _isPermission(m)) return kNoPermission;
  return _written.contains(e.code) && m.isNotEmpty ? m : fallback;
}

/// Lo mismo para las funciones de servidor (`supabase/functions`), que contestan `{"error": "…"}`.
String functionText(FunctionException e, String fallback) {
  final d = e.details;
  final m = d is Map && d['error'] is String ? (d['error'] as String).trim() : '';
  return m.isEmpty || m == 'Error interno' ? fallback : readableReason(m);
}
