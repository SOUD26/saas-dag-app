import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../push/native_alarm.dart';
import 'guard_session.dart';
import 'readers.dart' show newId;

/// Latido del teléfono: mientras el guarda está de turno, cada 5 minutos avisa al servidor que el teléfono
/// sigue vivo, con batería, permisos y ubicación aproximada. Fuera del turno NO se manda nada (la ubicación
/// tampoco): el servidor lo vuelve a comprobar. Solo se muestra en el tablero; todavía no genera alertas.
class GuardBeat {
  GuardBeat(this.session);

  final GuardSession session;
  static const every = Duration(minutes: 5);
  DateTime? _lastAt;
  bool _busy = false;

  /// Solo se manda después de que el guarda vio el aviso de qué se envía (ver `_askBeatNotice` en guard_home).
  bool enabled = false;

  /// Qué falta en el teléfono (se actualiza con cada latido). Vacío = todo bien.
  List<String> missing = const [];

  /// Se llama en cada vuelta del reloj de la pantalla (45 s). Manda un latido si ya pasaron 5 min.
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

  Future<Map<String, dynamic>> _collect() async {
    // Permiso y GPS
    var location = 'ok';
    var gpsOn = true;
    double? lat;
    double? lng;
    double? acc;
    try {
      gpsOn = await Geolocator.isLocationServiceEnabled();
      final perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.deniedForever) {
        location = 'denied_forever';
      } else if (perm == LocationPermission.denied || perm == LocationPermission.unableToDetermine) {
        location = 'denied';
      }
      if (location == 'ok' && gpsOn) {
        final p = await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(accuracy: LocationAccuracy.medium, timeLimit: Duration(seconds: 15)));
        lat = p.latitude;
        lng = p.longitude;
        acc = p.accuracy;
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
      'p_battery': level?.pct,
      'p_charging': level?.charging,
      'p_perms': {'location': location, 'gps_on': gpsOn, 'notifications': notifications, 'battery_ok': batteryOk},
    };
  }
}
