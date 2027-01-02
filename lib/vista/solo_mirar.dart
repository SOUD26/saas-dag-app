import 'dart:async';

import 'package:http/http.dart' as http;

import '../util/timed_http.dart';

/// Única base con la que habla la vista de prueba: staging. Va fija aquí y no llega de la compilación, porque los valores
/// de fábrica de la app (`lib/config.dart`) son los de la base real.
const kVistaServidor = 'https://vculwfdymwjfekrhwiwj.supabase.co';

/// La vista intentó algo que no está en su lista. Se corta aquí, sin salir a la red.
class SalidaCortada implements Exception {
  const SalidaCortada(this.que);
  final String que;
  @override
  String toString() => 'La vista de prueba no puede pedir: $que';
}

/// Lo único que la vista pide del levantamiento de un sitio (`sites.survey`): su modelo 3D. Sale así, exacto, o no sale.
const kColumnasDelModelo = 'id,updated_at,modelo:survey->modelo';

/// Dueña de qué puede salir de la vista de prueba y hacia dónde (docs/disenos/vista-de-prueba.md, punto 2).
///
/// Lista cerrada de servidor + método + ruta exactos, revisada en CADA petición. Lo que no está, no sale. Escribe en dos cosas: los
/// recorridos de un sitio con sus ajustes (docs/disenos/vista-editar-recorridos.md), sus entradas y cámaras
/// (docs/disenos/vista-entradas-y-camaras.md) y su contorno (docs/disenos/vista-contorno.md).
class SoloMirar extends http.BaseClient {
  SoloMirar({http.Client? red, this.tope = const Duration(seconds: 25)}) : _red = TimedClient(inner: red, limit: tope);

  final http.Client _red;

  /// Tope para entrar, salir y las fotos: lo demás ya lo lleva `TimedClient` (consultas, renovación y "¿sigue viva mi sesión?").
  final Duration tope;

  /// Cerrada hasta que la vista abre, y cuando termina su plazo: ni la renovación automática de la sesión sale.
  bool abierta = false;

  static const _tablas = {
    '/rest/v1/profiles',
    '/rest/v1/companies',
    '/rest/v1/sites',
    '/rest/v1/site_log',
  };
  static const _funciones = {
    '/rest/v1/rpc/supervisor_overview',
    '/rest/v1/rpc/sites_attention',
    '/rest/v1/rpc/site_guard_presence',
    '/rest/v1/rpc/relief_status',
    '/rest/v1/rpc/person_photos',
    '/rest/v1/rpc/site_rounds',
    '/rest/v1/rpc/guard_place',
    '/rest/v1/rpc/round_path',
    '/rest/v1/rpc/patrol_editor',
    '/rest/v1/rpc/save_patrol_points', // escribe
    '/rest/v1/rpc/save_patrol_settings', // escribe
    '/rest/v1/rpc/site_marks_view',
    '/rest/v1/rpc/save_site_marks', // escribe
    '/rest/v1/rpc/site_outline_view',
    '/rest/v1/rpc/site_outline_outside',
    '/rest/v1/rpc/save_site_outline', // escribe
  };

  /// La foto de perfil de una persona: solo ese archivo de solo ese bucket (`<uuid>/<archivo>`). Ni listar, ni firmar un enlace.
  static final _foto = RegExp(
      r'^/storage/v1/object/avatars/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/[a-z0-9][a-z0-9._-]*$',
      caseSensitive: false);

  static bool permite(String metodo, Uri u) {
    if (u.origin != kVistaServidor || u.userInfo.isNotEmpty) return false;
    return switch (metodo.toUpperCase()) {
      'GET' => u.path == '/auth/v1/user' || (_tablas.contains(u.path) && _columnasPorNombre(u)) || (_foto.hasMatch(u.path) && u.query.isEmpty),
      'POST' => _funciones.contains(u.path) ||
          u.path == '/auth/v1/logout' ||
          (u.path == '/auth/v1/token' && const {'password', 'refresh_token'}.contains(_unico(u, 'grant_type'))),
      _ => false,
    };
  }

  static String? _unico(Uri u, String clave) {
    final v = u.queryParametersAll[clave];
    return v != null && v.length == 1 ? v.single : null;
  }

  /// Nunca "todas las columnas", ni un código secreto, ni otra tabla colgada de la que se pide: PostgREST deja
  /// escribir `sites?select=id,alerts(title)`, y eso sería leer una tabla que no está en la lista.
  static bool _columnasPorNombre(Uri u) {
    final pide = _unico(u, 'select');
    if (u.path == '/rest/v1/sites' && pide == kColumnasDelModelo) return true;
    if (pide == null || pide.isEmpty || pide.contains('*') || RegExp(r'\b(code|survey)\b').hasMatch(pide)) return false;
    return pide.split('(').length - 1 == RegExp(r'\bcompanies\(').allMatches(pide).length && !pide.contains(RegExp('[!:.>]'));
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!permite(request.method, request.url)) {
      throw SalidaCortada('${request.method} ${request.url.origin}${request.url.path}');
    }
    if (!abierta) throw SalidaCortada('${request.url.path} con la base de pruebas cerrada');
    if (request.url.path.startsWith('/rest/v1/') || TimedClient.ownsSession(request)) return _red.send(request);
    // Entrar, salir y la foto se esperan enteras dentro del mismo tope.
    return () async {
      final r = await http.Response.fromStream(await _red.send(request));
      return http.StreamedResponse(Stream.value(r.bodyBytes), r.statusCode,
          contentLength: r.contentLength, request: request, headers: r.headers, reasonPhrase: r.reasonPhrase);
    }()
        .timeout(tope, onTimeout: () => throw TimeoutException('La base de pruebas tardó más de ${tope.inSeconds} s', tope));
  }

  @override
  void close() => _red.close();
}
