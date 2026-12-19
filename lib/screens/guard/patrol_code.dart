import 'dart:convert';

import 'package:crypto/crypto.dart';

// Rondas con QR: formato del código impreso y su verificación sin señal.
// El QR dice "DAG1:<código>". El teléfono del guarda nunca recibe los códigos, solo su md5 (`h`):
// así valida que el QR es de un punto del sitio aunque no haya internet, y no puede inventar uno.

const patrolPrefix = 'DAG1:';

/// Lo que se imprime en el QR.
String patrolPayload(String code) => '$patrolPrefix$code';

/// Código dentro de lo leído por la cámara, o null si no es un QR de DAG.
String? patrolCodeFrom(String? raw) {
  final s = raw?.trim() ?? '';
  if (!s.toUpperCase().startsWith(patrolPrefix)) return null;
  final code = s.substring(patrolPrefix.length).trim().toUpperCase();
  return code.length >= 16 ? code : null;
}

/// Mismo md5 que calcula el servidor (md5 del código en mayúsculas).
String patrolHash(String code) => md5.convert(utf8.encode(code.toUpperCase())).toString();
