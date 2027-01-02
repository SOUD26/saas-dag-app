import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestClientOptions;

import '../auth/session_renewal.dart';
import '../phone_clock.dart';
import 'saves.dart';

/// La librería repetiría sola, hasta 3 veces más, cada lectura de una tabla que falla o se pasa de tiempo: con la base lenta, cuatro
/// consultas por una y 107 s hasta saberlo. Cuándo se vuelve a preguntar lo decide `ritmo.dart`, o la persona con "Reintentar".
const kRestOptions = PostgrestClientOptions(retryEnabled: false);

/// Cuánto se espera una consulta a la base antes de darla por fallida.
const kReadWait = Duration(seconds: 25);

/// Las funciones de la base que solo leen: las únicas que se pueden cancelar. Lista cerrada.
///
/// Entra una función que la base declara `stable` (lo comprueba `test/ritmo_test.dart` en las migraciones). La excepción es
/// `web_listen`: anota que la página escucha, y si la página no recibió la respuesta es cierto que no escuchó.
/// Lo que no está aquí se trata como un envío: esperar de más no hace daño, cortar un pánico sí.
const kReads = {
  // Pánicos y alarmas
  'panic_off_duty_mine', 'web_listen',
  // Alertas y casos
  'alert_case_stamp', 'case_files', 'alert_unread', 'alert_rings', 'alert_return_info', 'alert_guard_location', 'alert_guard_name', 'alert_engine_on',
  'guard_alert_threads',
  // Tableros
  'supervisor_overview', 'post_states', 'sites_attention', 'site_guard_presence', 'relief_status', 'person_photos', 'supervisors_status', 'phones_list',
  'monitor_status', 'monitor_relief_state', 'site_inside', 'site_alerts_off', 'note_doubts',
  // Cubrir y relevo
  'my_cover_active', 'my_cover_pending', 'my_cover_off', 'guard_relief_status', 'guard_return_pending',
};

/// ¿Esta consulta solo lee? Una tabla que se mira, o una función de [kReads]. Todo lo demás es un envío.
bool isRead(String method, Uri url) {
  final name = url.path.split('/rest/v1/').last;
  if (name.startsWith('rpc/')) return kReads.contains(name.substring(4));
  return method == 'GET' || method == 'HEAD';
}

/// Los nombres de lo que guarda este envío, para `saves.dart`: la función, la tabla y, al cambiar una fila, cada columna. Vacío si solo lee.
Set<String> savedNames(http.BaseRequest r) {
  final path = r.url.path;
  if (path.startsWith('/functions/v1/')) return {path.substring('/functions/v1/'.length)};
  if (!path.startsWith('/rest/v1/') || isRead(r.method, r.url)) return const {};
  final name = path.substring('/rest/v1/'.length);
  if (name.startsWith('rpc/')) return {name.substring(4)};
  final row = r.method == 'PATCH' && r is http.Request && r.body.isNotEmpty ? jsonDecode(r.body) : null;
  return {name, if (row is Map) for (final column in row.keys) '$name.$column'};
}

/// ¿Pudo quedar guardado? Sí, si contestó bien; y también si no contestó la base sino un intermediario (502 en adelante): nadie sabe
/// si llegó a hacerse. No, si la base contestó que no.
bool maybeSaved(int status) => status < 300 || status >= 502;

/// Las lecturas de una carga: se cancelan juntas cuando esa carga ya no le sirve a nadie (se cerró la pantalla, o se pasó de su tope).
/// Un envío hecho desde la misma carga no se cancela.
class ReadScope {
  ReadScope({this.onlyReads = false});

  /// La carga se repite sola: no puede enviar nada, porque se repetiría también el envío.
  final bool onlyReads;
  final Completer<void> _cancelled = Completer<void>();

  static const _key = #readScope;
  static ReadScope? get _current => Zone.current[_key] as ReadScope?;

  T run<T>(T Function() body) => runZoned(body, zoneValues: {_key: this});

  /// Para una lectura que comparten varias pantallas: que se cierre una no se la quita a las demás.
  static T shared<T>(T Function() body) => runZoned(body, zoneValues: {_key: null});

  void cancel() {
    if (!_cancelled.isCompleted) _cancelled.complete();
  }
}

/// Ninguna consulta a la base espera para siempre. Dueño único de cuánto se espera y de qué se cancela
/// (docs/disenos/una-consulta-lenta-no-se-amontona.md).
///
/// Toda consulta (`/rest/v1/`: tablas y funciones) termina en [limit], contando la respuesta entera, con un error normal de red
/// que cada pantalla ya sabe mostrar o reintentar. Si es una lectura, además se cancela: una consulta que ya nadie espera le sigue
/// quitando fuerza a una base lenta. Un envío nunca se cancela: solo se deja de esperar, y puede haber quedado hecho.
/// La renovación del permiso de entrada y "¿sigue viva mi sesión?" tienen el mismo límite: colgadas, colgaban todo lo que espera
/// el permiso. Cada cuánto se renueva y qué respuesta vale lo decide `SessionRenewal`.
/// No toca la entrada con clave, las fotos ni las funciones de servidor.
///
/// Por aquí pasan todos los envíos, así que también es quien le dice a `saves.dart` qué se guardó, cuando ya hay respuesta o se sabe
/// que no la habrá, y a `PhoneClock` qué hora es en el servidor.
class TimedClient extends http.BaseClient {
  TimedClient({http.Client? inner, this.limit = kReadWait}) : _inner = inner ?? http.Client();

  final http.Client _inner;
  final Duration limit;
  final SessionRenewal _renewal = SessionRenewal();

  /// Lo de la sesión que este cliente lleva entero, con su límite.
  static bool ownsSession(http.BaseRequest r) => SessionRenewal.handles(r) || r.method == 'GET' && r.url.path == '/auth/v1/user';

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    var saved = true; // sin respuesta: pudo quedar hecho
    final left = PhoneClock.mark(); // no se espera: aquí también salen los envíos del pánico
    try {
      final r = await _send(request);
      unawaited(PhoneClock.heard(r.headers['date'], left));
      saved = maybeSaved(r.statusCode);
      return r;
    } finally {
      if (saved) Saves.sent(() => savedNames(request));
    }
  }

  Future<http.StreamedResponse> _send(http.BaseRequest request) async {
    if (SessionRenewal.handles(request)) return _renewal.send(request, () => _whole(request), limit);
    if (ownsSession(request)) {
      return _whole(request).timeout(limit,
          onTimeout: () => throw TimeoutException('La sesión no contestó en ${limit.inSeconds} s', limit));
    }
    if (!request.url.path.startsWith('/rest/v1/')) return _inner.send(request);
    final read = isRead(request.method, request.url);
    final scope = ReadScope._current;
    assert(read || scope == null || !scope.onlyReads, '${request.url.path} no está en la lista de lecturas y se está repitiendo sola');
    final late = Completer<void>();
    final sent = read && request is http.Request
        ? _abortable(request, scope == null ? late.future : Future.any([late.future, scope._cancelled.future]))
        : request;
    return _whole(sent).timeout(limit, onTimeout: () {
      late.complete();
      throw TimeoutException('La consulta tardó más de ${limit.inSeconds} s', limit);
    });
  }

  /// La respuesta entera: una que empieza y se queda a medias cuenta igual.
  Future<http.StreamedResponse> _whole(http.BaseRequest request) async {
    final r = await _inner.send(request);
    final body = await r.stream.toBytes();
    return http.StreamedResponse(
      Stream.value(body),
      r.statusCode,
      contentLength: r.contentLength,
      request: r.request,
      headers: r.headers,
      isRedirect: r.isRedirect,
      persistentConnection: r.persistentConnection,
      reasonPhrase: r.reasonPhrase,
    );
  }

  static http.Request _abortable(http.Request r, Future<void> trigger) => http.AbortableRequest(r.method, r.url, abortTrigger: trigger)
    ..headers.addAll(r.headers)
    ..bodyBytes = r.bodyBytes
    ..followRedirects = r.followRedirects
    ..maxRedirects = r.maxRedirects
    ..persistentConnection = r.persistentConnection;

  @override
  void close() => _inner.close();
}
