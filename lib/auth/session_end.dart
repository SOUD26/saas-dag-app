/// Dueña de una sola pregunta: ¿esta respuesta prueba que la sesión terminó?
/// (docs/disenos/una-falla-no-borra-lo-que-ya-habia.md)
///
/// La sesión terminó solo si el servidor lo dice con uno de estos códigos. Lista cerrada: un código que no está aquí, una respuesta
/// sin código o que no se entiende no prueba nada, y la persona sigue dentro.
const _ended = {
  'refresh_token_not_found',
  'refresh_token_already_used',
  'session_not_found',
  'session_expired',
  'user_not_found',
  'user_banned',
};

/// [renewing]: el servidor contestó a la renovación. Ahí `validation_failed` también lo prueba: la llave guardada no es válida y
/// nunca lo será.
bool sessionEnded(String? code, {bool renewing = false}) {
  final c = (code ?? '').toLowerCase();
  return _ended.contains(c) || renewing && c == 'validation_failed';
}
