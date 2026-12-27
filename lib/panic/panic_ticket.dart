import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../errors/error_reporter.dart';
import '../supabase.dart';

/// Qué pasó al mandar un pánico con la llave del teléfono. El mismo criterio que `PanicLaneRule.answer` en Android:
/// - [keyBad]: la base no acepta la llave (42501): venció, la desplazaron otros teléfonos, la cuenta está desactivada o mandó muchos
///   seguidos. No es definitivo: con su usuario sí puede salir.
/// - [refused]: un "no" para siempre (22023), con el motivo.
/// - [retry]: no llegó, o el servidor falló.
enum TicketResult { sent, keyBad, refused, retry, noKey }

typedef TicketAnswer = ({TicketResult result, String message});

/// Llave de pánico del teléfono: el pánico del guarda NO depende de tener sesión.
/// Mientras el guarda está dentro, el servidor le entrega una llave secreta (en la base solo queda su huella).
/// Si la sesión se cierra (le cambiaron la clave) o el boleto venció, el pánico sale con esa llave por
/// `trigger_panic_ticket`, que se llama como visitante (sin sesión) y llega como alarma normal.
/// Desactivar la cuenta borra la llave en el servidor.
class PanicTicket {
  PanicTicket._();

  static const _key = 'panic_ticket_v1';

  /// Pide una llave nueva (con sesión de guarda). Sin señal no pasa nada: queda la anterior.
  static Future<void> refresh(String uid, {String? phoneKey}) async {
    try {
      final t = await supabase
          .rpc('panic_ticket_issue', params: {'p_phone_key': phoneKey})
          .timeout(const Duration(seconds: 8)) as String?;
      if (t == null || t.isEmpty) return;
      final p = await SharedPreferences.getInstance();
      await p.setString(_key, jsonEncode({'uid': uid, 'token': t}));
    } catch (e, st) {
      ErrorReporter.reportUnlessOffline(e, st, area: 'llave-panico');
    }
  }

  /// La llave guardada de este usuario en este teléfono (null si no hay). También la usa el servicio de turno
  /// para mandar el latido sin sesión.
  static Future<String?> tokenFor(String uid) async {
    try {
      final m = jsonDecode((await SharedPreferences.getInstance()).getString(_key) ?? '{}') as Map;
      return m['uid'] == uid ? m['token'] as String? : null;
    } catch (_) {
      return null;
    }
  }

  /// Envía un pánico de la cola con la llave. Los parámetros son los mismos de trigger_panic.
  static Future<TicketAnswer> send(String uid, Map<String, dynamic> params) async {
    final token = await tokenFor(uid);
    if (token == null) return (result: TicketResult.noKey, message: '');
    final http.Response r;
    try {
      r = await post(
        Uri.parse('${AppConfig.supabaseUrl}/rest/v1/rpc/trigger_panic_ticket'),
        // Como visitante: la sesión del teléfono puede estar cerrada o vencida y no debe estorbar.
        {'apikey': AppConfig.supabaseKey, 'Content-Type': 'application/json'},
        jsonEncode({
          'p_ticket': token,
          'p_id': params['p_id'],
          'p_site_id': params['p_site_id'],
          'p_post_id': params['p_post_id'],
          'p_lat': params['p_lat'],
          'p_lng': params['p_lng'],
          'p_happened_at': params['p_happened_at'],
        }),
      ).timeout(const Duration(seconds: 10));
    } catch (_) {
      return (result: TicketResult.retry, message: '');
    }
    if (r.statusCode >= 200 && r.statusCode < 300) return (result: TicketResult.sent, message: '');
    final a = _read(r);
    if (a.result != TicketResult.retry) {
      ErrorReporter.report(StateError('pánico con llave rechazado: ${r.statusCode} ${r.body}'), StackTrace.current, area: 'panico-llave');
    }
    return a;
  }

  static TicketAnswer _read(http.Response r) {
    if (r.statusCode >= 500) return (result: TicketResult.retry, message: '');
    Object? body;
    try {
      body = jsonDecode(utf8.decode(r.bodyBytes));
    } on FormatException {
      body = null; // no lo contestó la base (un portal de Wi-Fi): no es un "no"
    }
    final code = body is Map ? body['code'] : null;
    if (code == '42501') return (result: TicketResult.keyBad, message: '');
    if (code == '22023') return (result: TicketResult.refused, message: (body as Map)['message'] as String? ?? '');
    return (result: TicketResult.retry, message: '');
  }

  /// La red, separada para poder probarlo sin servidor.
  @visibleForTesting
  static Future<http.Response> Function(Uri url, Map<String, String> headers, String body) post = _http;
  static Future<http.Response> _http(Uri url, Map<String, String> headers, String body) => http.post(url, headers: headers, body: body);
}
