import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

/// Qué lee la persona cuando el servidor rechaza algo. Solo se muestra tal cual lo que las funciones escriben en
/// español para la persona; lo que escribe la base por su cuenta (en inglés, con nombres de tablas) nunca.
const kNoPermission = 'Su cuenta no tiene permiso para hacer esto. Si lo necesita, pídalo a quien le creó la cuenta.';

/// Códigos con los que las funciones de `supabase/migrations` responden con un mensaje para la persona.
const _written = {'22023', '42501', 'P0001', 'CV001', 'PA001', 'PA002', 'PA003', 'RP001'};

/// [fallback] dice qué no se pudo hacer y qué le toca a la persona.
String serverText(Object e, String fallback) {
  if (e is! PostgrestException) return fallback;
  final m = e.message.trim();
  if (e.code == '42501' &&
      (m.startsWith('permission denied') || m.startsWith('no autorizado') || m.contains('row-level security'))) {
    return kNoPermission;
  }
  return _written.contains(e.code) && m.isNotEmpty ? m : fallback;
}
