import 'dart:async';

import 'package:http/http.dart' as http;

/// Ninguna consulta a la base espera para siempre.
///
/// Sin esto, una consulta que el servidor o la red dejan colgada no termina nunca: la pantalla se queda con datos
/// viejos sin decirlo y quien la pidió no vuelve a cargar. Con esto, toda consulta (`/rest/v1/`: tablas y funciones)
/// termina en [limit] con un error normal de red, que cada pantalla ya sabe mostrar o reintentar.
/// No toca la entrada de sesión, las fotos ni las funciones de servidor: esas tienen sus propios tiempos.
class TimedClient extends http.BaseClient {
  TimedClient({http.Client? inner, this.limit = const Duration(seconds: 25)}) : _inner = inner ?? http.Client();

  final http.Client _inner;
  final Duration limit;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!request.url.path.startsWith('/rest/v1/')) return _inner.send(request);
    TimeoutException late() => TimeoutException('La consulta tardó más de ${limit.inSeconds} s', limit);
    final r = await _inner.send(request).timeout(limit, onTimeout: () => throw late());
    // También el cuerpo: una respuesta que empieza y se queda a medias cuenta igual.
    return http.StreamedResponse(
      r.stream.timeout(limit, onTimeout: (sink) {
        sink.addError(late());
        sink.close();
      }),
      r.statusCode,
      contentLength: r.contentLength,
      request: r.request,
      headers: r.headers,
      isRedirect: r.isRedirect,
      persistentConnection: r.persistentConnection,
      reasonPhrase: r.reasonPhrase,
    );
  }

  @override
  void close() => _inner.close();
}
