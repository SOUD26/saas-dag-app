/// ¿Esta alerta es de una persona (se conversa con ella y la cierra alguien) o es una condición del sitio (se cierra
/// sola cuando se corrige)?
///
/// Única regla de la app para eso. Es de una persona si tiene guarda, o si es un pánico: el SOS del supervisor y el del
/// administrador nacen sin guarda y sin sitio (contrato, S1), y un pánico nunca se cierra solo.
/// Prohibido volver a decidirlo mirando solo `guard_id`: así el SOS del supervisor se abría como una falla del sitio.
bool alertAboutPerson({required Object? guardId, required Object? source}) => guardId != null || source == 'panic';
