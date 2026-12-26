import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../errors/error_reporter.dart';
import '../supabase.dart';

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

  /// Envía un pánico de la cola con la llave. 'sent' | 'refused' | 'offline' | 'none' (no hay llave).
  /// Los parámetros son los mismos de trigger_panic.
  static Future<String> send(String uid, Map<String, dynamic> params) async {
    final token = await tokenFor(uid);
    if (token == null) return 'none';
    try {
      final r = await http
          .post(
            Uri.parse('${AppConfig.supabaseUrl}/rest/v1/rpc/trigger_panic_ticket'),
            headers: {
              // Como visitante: la sesión del teléfono puede estar cerrada o vencida y no debe estorbar.
              'apikey': AppConfig.supabaseKey,
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'p_ticket': token,
              'p_id': params['p_id'],
              'p_site_id': params['p_site_id'],
              'p_post_id': params['p_post_id'],
              'p_lat': params['p_lat'],
              'p_lng': params['p_lng'],
              'p_happened_at': params['p_happened_at'],
            }),
          )
          .timeout(const Duration(seconds: 10));
      if (r.statusCode >= 200 && r.statusCode < 300) return 'sent';
      ErrorReporter.report(StateError('pánico con llave rechazado: ${r.statusCode} ${r.body}'), StackTrace.current,
          area: 'panico-llave');
      return r.statusCode >= 500 ? 'offline' : 'refused';
    } catch (_) {
      return 'offline';
    }
  }
}
