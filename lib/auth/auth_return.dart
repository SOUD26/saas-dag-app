import 'package:supabase_flutter/supabase_flutter.dart';

/// Regreso del ingreso con Google que ya no sirve: la página de vuelta se abrió tarde, dos veces o desde el
/// historial del navegador. No es un fallo de la app: se le dice a la persona que lo intente otra vez.
/// Devuelve el texto para la pantalla de entrar, o null si el error es otra cosa.
String? authReturnNotice(Object error) {
  if (error is! AuthException) return null;
  const expired = {'bad_oauth_state', 'bad_oauth_callback', 'flow_state_expired', 'flow_state_not_found'};
  if (expired.contains(error.statusCode) || expired.contains(error.code)) {
    return 'El ingreso con Google caducó. Toque «Entrar con Google» otra vez.';
  }
  return null;
}
