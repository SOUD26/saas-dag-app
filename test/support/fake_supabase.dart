import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saas_dag_app/util/timed_http.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Servidor de mentira para ver pantallas completas en las pruebas: cada tabla o función devuelve lo que diga
/// [answers] (`alerts`, `rpc/alert_rings`…), un valor o una función que recibe la consulta
/// (y que puede tardar, si devuelve un Future, o cortar la conexión, si lanza). Lo que no está contesta vacío. Nunca sale a internet.
class FakeSupabase {
  static final Map<String, Object?> answers = {};

  /// Lo que el servidor rechaza: función → {code, message}, o una función que recibe lo enviado y devuelve el rechazo
  /// (o null si esa vez lo acepta: p. ej. rechaza hasta que llega la confirmación).
  static final Map<String, Object> failures = {};

  /// Lo último que se envió a cada función (el cuerpo de la consulta).
  static final Map<String, Object?> sent = {};

  /// Cada consulta que llegó, en orden (`alerts`, `rpc/alert_rings`…): para contar cuántas veces se pide algo.
  static final List<String> asked = [];

  /// Se cayó todo: cualquier consulta contesta con este error.
  static Object? allDown;

  /// [timed]: con el cliente de la app, que deja de esperar a los 25 s y cancela las lecturas.
  static Future<void> start({bool timed = false}) async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://prueba.local',
      anonKey: 'prueba',
      debug: false,
      postgrestOptions: kRestOptions,
      authOptions: const FlutterAuthClientOptions(localStorage: EmptyLocalStorage(), detectSessionInUri: false, autoRefreshToken: false),
      httpClient: _client(timed, MockClient((req) async {
        if (req.url.path == '/auth/v1/token') {
          return http.Response(jsonEncode(_session), 200, headers: {'content-type': 'application/json'}, request: req);
        }
        final path = req.url.path.replaceFirst('/rest/v1/', '');
        asked.add(path);
        var fail = allDown ?? failures[path];
        if (fail is Object? Function(Object?)) fail = fail(req.body.isEmpty ? null : jsonDecode(req.body));
        if (fail == null && path.startsWith('rpc/') && req.body.isNotEmpty) sent[path] = jsonDecode(req.body);
        if (fail != null) {
          return http.Response(jsonEncode(fail), 400, headers: {'content-type': 'application/json; charset=utf-8'}, request: req);
        }
        var v = answers[path];
        if (v is Object? Function(Uri)) v = v(req.url); // la prueba mira los filtros de la consulta
        if (v is Future) v = await v;
        final single = (req.headers['Accept'] ?? req.headers['accept'] ?? '').contains('vnd.pgrst.object');
        if (single && v is List) v = v.isEmpty ? null : v.first;
        return http.Response(jsonEncode(v ?? (path.startsWith('rpc/') ? null : [])), 200,
            headers: {'content-type': 'application/json; charset=utf-8'}, request: req);
      })),
    );
  }

  static http.Client _client(bool timed, http.Client fake) => timed ? TimedClient(inner: fake) : fake;

  static const uid = '00000000-0000-0000-0000-000000000001';

  static Map<String, Object> get _session {
    final exp = DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000;
    String part(Object o) => base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
    return {
      'access_token': '${part({'alg': 'HS256', 'typ': 'JWT'})}.${part({'sub': uid, 'exp': exp, 'role': 'authenticated'})}.${part('firma')}',
      'token_type': 'bearer',
      'expires_in': 3600,
      'refresh_token': 'prueba',
      'user': {'id': uid, 'aud': 'authenticated', 'app_metadata': {}, 'user_metadata': {}, 'created_at': '2026-01-01T00:00:00Z'},
    };
  }

  /// Suelta el tiempo real (sin servidor se queda reintentando y la prueba termina con relojes vivos).
  /// No devuelve un Future a propósito: si la conexión está a medio abrir, el cierre espera hasta 6 s del reloj de la prueba,
  /// y esperarlo con `await` la cuelga 10 min (pasó en GitHub, según la red). Quien llama mueve el reloj: ver [closeScreen].
  static void _quiet() => unawaited(Supabase.instance.client.realtime.disconnect());

  /// Cierra la pantalla y deja la prueba sin relojes vivos. Única forma de terminar una prueba que abrió una pantalla.
  static Future<void> closeScreen(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    _quiet();
    await tester.pump(const Duration(minutes: 2));
  }

  /// Entra con una persona inventada (la cola del guarda no envía nada sin sesión).
  static Future<void> signIn() => Supabase.instance.client.auth.signInWithPassword(email: 'guarda@prueba.local', password: 'x');
}
