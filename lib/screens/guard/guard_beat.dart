import 'dart:async';

import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../push/native_alarm.dart';
import '../../gps_status.dart';
import '../../place.dart';
import 'guard_session.dart';
import 'phone_gate.dart';
import 'readers.dart' show newId;

/// Latido del teléfono: mientras el guarda está de turno, cada 3 minutos avisa al servidor que el teléfono
/// sigue vivo, con batería, permisos y ubicación aproximada. Fuera del turno NO se manda nada (la ubicación
/// tampoco): el servidor lo vuelve a comprobar. Si el GPS o el permiso cambian, sale un latido de inmediato (y otro
/// de confirmación ~35 s después si sigue sin ubicación): así la alerta salta, o se quita, en segundos.
class GuardBeat {
  GuardBeat(this.session);

  final GuardSession session;
  /// Cada 3 min (antes 5). El reloj de la pantalla revisa cada 45 s y la ubicación puede tardar hasta 45 s, así que
  /// un latido "de 5 min" llegaba entre 5:00 y 6:30 y la alerta "Sin señales" del sitio salta a los 6:00: bastaba un
  /// atraso para una alerta falsa (2026-12-18). Con 3 min el peor caso es ~4:30 y "Sin señales" (6 min) significa
  /// dos latidos perdidos seguidos, como pide el contrato v2 (Sin señales >= 2 x latido).
  static const every = Duration(minutes: 3);
  DateTime? _lastAt;
  bool _busy = false;

  /// Solo se manda después de que el guarda vio el aviso de qué se envía (ver `_askBeatNotice` en guard_home).
  bool enabled = false;

  /// Qué falta en el teléfono (se actualiza con cada latido). Vacío = todo bien.
  List<String> missing = const [];

  /// Espera antes del latido de confirmación con el GPS apagado (el servidor tolera 30 s contra un GPS que parpadea).
  static const confirmAfter = Duration(seconds: 35);
  Timer? _confirm;

  /// El estado de la ubicación del teléfono cambió (se apagó, se reactivó, se quitó el permiso): avisa YA.
  /// Si quedó sin ubicación, vuelve a avisar a los 35 s para que el servidor confirme que no fue un parpadeo.
  Future<void> locationChanged({required bool ok}) async {
    _confirm?.cancel();
    if (!enabled || !session.onDuty) return;
    await sendNow();
    if (!ok) {
      _confirm = Timer(confirmAfter, () async {
        if (!session.onDuty) return;
        final now = await readGpsState();
        if (!now.isOk) await sendNow();
      });
    }
  }

  /// El servidor pidió un latido ("despertar"). Si ya salió uno hace menos de un minuto, no se repite.
  Future<void> wake() async {
    final last = _lastAt;
    if (last != null && DateTime.now().difference(last) < const Duration(minutes: 1)) return;
    await sendNow();
  }

  /// Manda un latido ya, sin esperar los 3 min.
  Future<void> sendNow() async {
    if (_busy || !enabled || !session.onDuty) return;
    _busy = true;
    try {
      _lastAt = DateTime.now();
      final b = await _collect();
      await session.store.setPendingBeat(b);
      await session.store.flushBeat();
    } finally {
      _busy = false;
    }
  }

  /// Se llama en cada vuelta del reloj de la pantalla (45 s). Manda un latido si ya pasaron 3 min.
  Future<void> tick() async {
    if (_busy || !enabled) return;
    if (!session.onDuty) {
      _lastAt = null; // al volver a entrar de turno, el primer latido sale enseguida
      missing = const [];
      return;
    }
    final due = _lastAt == null || DateTime.now().difference(_lastAt!) >= every;
    if (!due) {
      await session.store.flushBeat(); // sin señal en el intento anterior: se reintenta con cada vuelta
      return;
    }
    _busy = true;
    try {
      _lastAt = DateTime.now();
      final b = await _collect();
      await session.store.setPendingBeat(b);
      await session.store.flushBeat();
    } finally {
      _busy = false;
    }
  }

  /// Pide alta precisión (GPS) y, si la lectura llega con más de 100 m, espera hasta 30 s por una mejor.
  /// Si no llega, manda la primera.
  Future<Position> _bestPosition() async {
    var p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 15)));
    if (p.accuracy > 100) {
      // Se escucha el GPS como mucho 30 s en total y la suscripción SIEMPRE se cancela (también al vencer el plazo).
      final done = Completer<Position?>();
      final sub = Geolocator.getPositionStream(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high))
          .listen((x) {
        if (x.accuracy <= 100 && !done.isCompleted) done.complete(x);
      }, onError: (_) {
        if (!done.isCompleted) done.complete(null);
      });
      try {
        final better = await done.future.timeout(const Duration(seconds: 30), onTimeout: () => null);
        if (better != null) p = better;
      } finally {
        await sub.cancel();
      }
    }
    return p;
  }

  Future<Map<String, dynamic>> _collect() async {
    // Permiso y GPS
    var location = 'ok';
    var gpsOn = true;
    double? lat;
    double? lng;
    double? acc;
    bool? mocked;
    try {
      gpsOn = await Geolocator.isLocationServiceEnabled();
      final perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.deniedForever) {
        location = 'denied_forever';
      } else if (perm == LocationPermission.denied || perm == LocationPermission.unableToDetermine) {
        location = 'denied';
      }
      if (location == 'ok' && gpsOn) {
        final p = await _bestPosition();
        lat = p.latitude;
        lng = p.longitude;
        acc = p.accuracy;
        mocked = p.isMocked;
        unawaited(rememberPlace(Place.fromPosition(p))); // para el SMS de pánico
      }
    } catch (_) {
      // Sin ubicación esta vez: el latido sale igual (el servidor sabrá que no hubo posición).
    }
    var notifications = true;
    try {
      notifications = await Permission.notification.isGranted;
    } catch (_) {}
    final batteryOk = await NativeAlarm.batteryOk();
    final level = await NativeAlarm.batteryLevel();

    final miss = <String>[
      if (location != 'ok' || !gpsOn) 'la ubicación',
      if (!notifications) 'los avisos',
      if (!batteryOk) 'la batería sin límite',
    ];
    missing = miss;

    return {
      'p_id': newId(),
      'p_at': DateTime.now().toUtc().toIso8601String(),
      'p_lat': lat,
      'p_lng': lng,
      'p_accuracy_m': acc,
      'p_is_mocked': mocked,
      'p_battery': level?.pct,
      'p_charging': level?.charging,
      'p_perms': {'location': location, 'gps_on': gpsOn, 'notifications': notifications, 'battery_ok': batteryOk},
      'p_phone_key': await PhoneId.get(), // el puesto manda: el servidor sabe desde qué teléfono reporta
    };
  }
}
