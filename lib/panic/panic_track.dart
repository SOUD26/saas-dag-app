import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

import '../config.dart';
import '../errors/error_reporter.dart';
import '../place.dart';
import '../push/native_alarm.dart' show NativeAlarm;
import '../supabase.dart';
import '../util/orden.dart';
import '../util/ritmo.dart';

/// SOS en ruta (supervisor y administrador): mientras su pánico siga abierto y la ayuda no haya llegado, su posición
/// se sigue mandando para que quien va a ayudar llegue adonde la persona está AHORA, no adonde apretó.
/// En el teléfono lo hace un servicio propio con notificación fija (`PanicTrackService`), que sigue con la pantalla
/// apagada o la app cerrada y manda con la llave de ese pánico. En la web (o si Android no dejó arrancar el servicio)
/// lo hace esta clase cada 20 s mientras la página siga abierta.
/// Cuándo se deja de mandar lo decide el servidor (`open: false` de `panic_position`): no hay otra regla aquí.
class PanicTrack {
  static const every = Duration(seconds: 20);
  static const _giveUp = Duration(hours: 12);
  static const _ch = MethodChannel('saasdag/alarm');

  static Timer? _timer;
  static String? _id;
  static DateTime? _since;
  static bool _busy = false;

  /// El pánico que esta página está siguiendo (null = ninguno).
  @visibleForTesting
  static String? get following => _id;

  // Lo que habla con el mundo, separado para poder probar la regla sin teléfono ni servidor.
  @visibleForTesting
  static Future<Place> Function() readPos = () => readPlace(quiet: true);
  @visibleForTesting
  static Future<bool> Function(String id, Place pos) post = _post;
  @visibleForTesting
  static Future<bool> Function(String id, String key) nativeStart = _nativeStart;
  @visibleForTesting
  static Future<bool> Function() nativeResume = () async => await _call<bool>('panicTrackResume') ?? false;
  @visibleForTesting
  static Future<String?> Function(String uid) readOpen = _readOpen;

  /// Llave de un solo pánico: con ella el servicio del teléfono manda la posición sin sesión. 32 bytes al azar.
  static String newKey() {
    final r = Random.secure();
    return [for (var i = 0; i < 32; i++) r.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
  }

  /// Al apretar SOS. El pánico puede no haber llegado todavía al servidor: se insiste igual.
  static Future<void> start(String id, String key) async {
    stopAsking();
    if (await nativeStart(id, key)) return;
    _follow(id);
  }

  static Ritmo<String?>? _asking;
  static int _turn = 0; // cambia al dejar de preguntar: lo que conteste después ya no cuenta

  /// Al abrir la app o la página: si este usuario tiene un SOS en ruta abierto, se sigue mandando su posición.
  /// Se pregunta hasta que el servidor conteste: con mala señal, callar dejaría de mandarla sin que nadie lo sepa.
  static Future<void> resume(String uid) async {
    stopAsking();
    final turn = _turn;
    if (await nativeResume() || turn != _turn) return; // mientras tanto apretó SOS o cerró sesión
    final asking = _asking = Ritmo<String?>(
      () => readOpen(uid),
      every: Every.untilKnown,
      got: (id) {
        stopAsking();
        if (id != null) _follow(id);
        return true;
      },
      failed: (e, st) => ErrorReporter.reportUnlessOffline(e, st, area: 'sos-ruta'),
    );
    await asking.start();
  }

  /// Contestó, apretó un SOS nuevo o cerró sesión: ya no hay qué averiguar.
  static void stopAsking() {
    _turn++;
    _asking?.dispose();
    _asking = null;
  }

  /// El servidor rechazó ese pánico para siempre: no hay nada que seguir.
  static Future<void> stop(String id) async {
    if (_id == id) _end();
    await _call<bool>('panicTrackStop', {'id': id});
  }

  static void _follow(String id) {
    if (_id == id && _timer != null) return;
    _timer?.cancel();
    _id = id;
    _since = DateTime.now();
    _timer = Timer.periodic(every, (_) => tick());
    unawaited(tick());
  }

  static void _end() {
    _timer?.cancel();
    _timer = null;
    _id = null;
    _since = null;
  }

  /// Una vuelta: lee la posición y la manda. Se apaga cuando el servidor dice que ya no hace falta, o a las 12 h.
  @visibleForTesting
  static Future<void> tick() async {
    final id = _id;
    if (id == null || _busy) return;
    if (DateTime.now().difference(_since ?? DateTime.now()) >= _giveUp) return _end();
    _busy = true;
    try {
      final open = await post(id, await readPos());
      if (!open && _id == id) _end();
    } catch (e, st) {
      // Sin señal, o el pánico todavía no llegó al servidor: se intenta de nuevo en la próxima vuelta.
      ErrorReporter.reportUnlessOffline(e, st, area: 'sos-ruta');
    } finally {
      _busy = false;
    }
  }

  /// true = el pánico sigue abierto y sin ayuda en el lugar. Sin posición se pregunta igual, para saber cuándo parar.
  static Future<bool> _post(String id, Place pos) async {
    final r = await supabase.rpc('panic_position', params: {
      'p_id': id,
      'p_lat': pos.lat,
      'p_lng': pos.lng,
      'p_accuracy_m': pos.accuracyM,
      'p_at': pos.at?.toUtc().toIso8601String(),
    }).timeout(const Duration(seconds: 8));
    return r is Map && r['open'] == true;
  }

  static Future<bool> _nativeStart(String id, String key) async =>
      await _call<bool>('panicTrackStart', {'id': id, 'key': key, 'url': AppConfig.supabaseUrl, 'api_key': AppConfig.supabaseKey}) ??
      false;

  static Future<String?> _readOpen(String uid) async {
    final since = DateTime.now().toUtc().subtract(_giveUp).toIso8601String();
    final rows = await supabase
        .from('panic_events')
        .select('id')
        .eq('sender_id', uid)
        .isFilter('site_id', null)
        .isFilter('closed_at', null)
        .isFilter('help_arrived_at', null)
        .gt('created_at', since)
        .primeroLoMasNuevo('created_at')
        .limit(1);
    return rows.isEmpty ? null : rows.first['id'] as String;
  }

  static Future<T?> _call<T>(String method, [Map<String, Object?>? args]) async {
    if (!NativeAlarm.available) return null;
    try {
      return await _ch.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null; // pruebas sin Android
    } on PlatformException catch (e, st) {
      ErrorReporter.report(e, st, area: 'sos-ruta');
      return null;
    }
  }
}
