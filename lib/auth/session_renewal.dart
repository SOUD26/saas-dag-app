import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import 'session_end.dart';

/// Dueño de cada cuánto se vuelve a pedir la renovación del permiso de entrada, y de qué se le entrega a la librería de sesiones
/// (docs/disenos/una-falla-no-borra-lo-que-ya-habia.md).
///
/// La librería borra la sesión con cualquier respuesta que no sea 5xx o corte de red, y con la base ahogada el servidor contesta
/// 409 o 429. Aquí se decide antes que ella:
/// - una sesión nueva, o un código de [sessionEnded], pasa igual;
/// - todo lo demás no prueba nada: se le entrega como 503, y ella conserva la sesión y vuelve a pedir.
///
/// Con un 503 la librería insiste unas 20 veces por minuto. Después de una respuesta que no sirvió, el siguiente pedido sale entre 5
/// y 6 s más tarde. Si la librería lo pide antes, espera y sale: no se le contesta con un error inventado. Es un solo ritmo para
/// todo, más corto que lo que aguanta cualquier llamada de pánico: por eso no hay excepciones, y [longest] no se puede alargar sin
/// mirar cada una (C39 de `test/la_sesion_no_se_pierde_test.dart`).
class SessionRenewal {
  static const shortest = Duration(seconds: 5);
  static const longest = Duration(seconds: 6);

  static final _random = Random();

  /// La espera que está corriendo y de qué sesión es (su llave de renovación): quien entra con su clave no hereda la de antes.
  Future<void>? _wait;
  String? _of;

  static bool handles(http.BaseRequest r) =>
      r.url.path == '/auth/v1/token' && r.url.queryParameters['grant_type'] == 'refresh_token';

  /// [ask] pide la renovación y trae la respuesta entera. [limit] se cuenta desde que el pedido sale, sin la espera.
  Future<http.StreamedResponse> send(http.BaseRequest request, Future<http.StreamedResponse> Function() ask, Duration limit) async {
    final session = request is http.Request ? request.body : null;
    final wait = _wait;
    if (wait != null && _of == session) await wait;
    final http.Response r;
    try {
      r = await http.Response.fromStream(await ask().timeout(limit));
    } on TimeoutException {
      _pause(session);
      return _again(request);
    } // sin señal, el corte llega tal cual y no hay espera: el pedido no llegó al servidor
    if (_proves(r)) {
      if (_of == session) _wait = null;
      return http.StreamedResponse(Stream.value(r.bodyBytes), r.statusCode,
          contentLength: r.contentLength, request: r.request, headers: r.headers, reasonPhrase: r.reasonPhrase);
    }
    _pause(session);
    return _again(request);
  }

  void _pause(String? session) {
    _of = session;
    _wait = Future<void>.delayed(shortest + (longest - shortest) * _random.nextDouble());
  }

  static bool _proves(http.Response r) {
    Object? body;
    try {
      body = jsonDecode(utf8.decode(r.bodyBytes));
    } on FormatException {
      return false; // una página de un portal de Wi-Fi, o nada
    }
    if (body is! Map) return false;
    if (r.statusCode >= 200 && r.statusCode < 300) return _isSession(body);
    // Según la versión del servidor, el código viene en uno o en otro.
    return r.statusCode >= 400 &&
        r.statusCode < 500 &&
        [body['error_code'], body['code']].any((c) => c is String && sessionEnded(c, renewing: true));
  }

  /// Lo que la librería necesita para armar la sesión nueva: si falta algo, ella borraría la que hay.
  static bool _isSession(Map<dynamic, dynamic> b) {
    bool text(Object? v) => v is String && v.isNotEmpty;
    final user = b['user'];
    return text(b['access_token']) && text(b['refresh_token']) && text(b['token_type']) && user is Map && text(user['id']);
  }

  static http.StreamedResponse _again(http.BaseRequest request) =>
      http.StreamedResponse(Stream.value(utf8.encode('{}')), 503, contentLength: 2, request: request);
}
