import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../app_version.dart' show appRun;
import '../../config.dart';
import '../../panic/panic_ticket.dart';
import '../../push/native_alarm.dart';
import '../../gps_status.dart';
import '../../place.dart';
import 'duty_phone.dart';
import 'guard_session.dart';
import 'phone_gate.dart';
import 'readers.dart' show newId;

/// Latido del teléfono: mientras el guarda está de turno, cada 3 minutos avisa al servidor que el teléfono
/// sigue vivo, con batería, permisos y ubicación aproximada. Fuera del turno NO se manda nada (la ubicación
/// tampoco): el servidor lo vuelve a comprobar.
///
/// En el APK lo manda EL SERVICIO DE TURNO del teléfono (`DutyService` + `BeatSender`, 2026-12-21), con reloj
/// propio y con la llave del teléfono en vez de la sesión: sigue saliendo con la pantalla apagada, con la app
/// fuera de recientes y aunque Android la cierre y el servicio reviva solo. Esta clase solo le entrega la llave,
/// le pide un latido ya cuando cambia el GPS y lee su respuesta para la pantalla.
/// En la web (o si el teléfono todavía no tiene llave) lo manda esta clase, como antes.
class GuardBeat {
  GuardBeat(this.session);

  final GuardSession session;

  /// Cada 3 min: "Sin señales" (6 min como mínimo) significa dos latidos perdidos seguidos (contrato v2).
  /// En el APK el mismo valor vive en `DutyService.EVERY_MS`.
  static const every = Duration(minutes: 3);
  DateTime? _lastAt;
  bool _busy = false;

  /// Solo se manda después de que el guarda vio el aviso de qué se envía (ver `_askBeatNotice` en guard_home).
  bool enabled = false;

  /// Qué falta en el teléfono, sin contar la ubicación (tiene su propio aviso). Vacío = todo bien.
  List<String> missing = const [];

  /// Versión del aviso de ubicación que este guarda tiene que ver antes de que se guarde su recorrido. 0 = ninguna.
  int trackNotice = 0;

  /// Espera antes del latido de confirmación con el GPS apagado (el servidor tolera 30 s contra un GPS que parpadea).
  static const confirmAfter = Duration(seconds: 35);
  Timer? _confirm;

  /// La llave con la que quedó configurado el servicio (null = el latido lo manda esta clase).
  String? _serviceTicket;

  Future<bool>? _starting;

  /// La única puerta que enciende el servicio de turno del guarda. Responde si este teléfono puede reportar.
  /// Si el servidor lo apagó porque ya no hay turno (`endedAt`), la copia de la sesión no alcanza: relee el turno antes.
  /// Sin señal para releer responde que no, y se vuelve a preguntar en la vuelta siguiente (45 s).
  /// Releer avisa a la pantalla y ella vuelve a llamar aquí: mientras haya una en curso, todas esperan la misma.
  Future<bool> start() => _starting ??= _start().whenComplete(() => _starting = null);

  Future<bool> _start() async {
    if (!session.reports) return false;
    if (!NativeAlarm.available) return true; // en la web no hay servicio: manda esta clase
    final st = await NativeAlarm.beatStatus();
    if (st?['running'] == true) return true;
    final ended = st?['endedAt'];
    if (ended is int && ended > 0) {
      final since = session.store.dutySince;
      final another = session.onDuty && since != null && since.millisecondsSinceEpoch > ended;
      if (!another && !await session.refresh()) return false;
      if (!session.reports) return false;
    }
    await NativeAlarm.dutyStart(session.reportsAt);
    return true;
  }

  /// El estado de la ubicación del teléfono cambió (se apagó, se reactivó, se quitó el permiso): avisa YA.
  /// Si quedó sin ubicación, vuelve a avisar a los 35 s para que el servidor confirme que no fue un parpadeo.
  Future<void> locationChanged({required bool ok}) async {
    _confirm?.cancel();
    if (!enabled || !session.reports) return;
    await sendNow();
    if (!ok) {
      _confirm = Timer(confirmAfter, () async {
        if (!session.reports) return;
        final now = await readGpsState();
        if (!now.isOk) await sendNow();
      });
    }
  }

  /// Manda un latido ya, sin esperar los 3 min.
  Future<void> sendNow() async {
    if (_busy || !enabled || !await start()) return;
    if (await _useService()) {
      await NativeAlarm.beatNow(); // también lo enciende si Android lo había cerrado
      if (await _serviceRunning()) return;
    }
    await _sendFromApp();
  }

  /// Se llama en cada vuelta del reloj de la pantalla (45 s).
  Future<void> tick() async {
    if (_busy || !enabled) return;
    if (!session.reports) {
      _lastAt = null; // al volver a entrar de turno, el primer latido sale enseguida
      missing = const [];
      return;
    }
    if (!await start()) return;
    // Si tiene la llave pero todavía no corre (Android no lo dejó arrancar), mientras tanto el latido lo manda la app.
    if (await _useService() && await _serviceRunning()) {
      await _readService();
      return;
    }
    final due = _lastAt == null || DateTime.now().difference(_lastAt!) >= every;
    if (!due) {
      await session.store.flushBeat(); // sin señal en el intento anterior: se reintenta con cada vuelta
      return;
    }
    await _sendFromApp();
  }

  /// ¿El servicio de turno puede mandar el latido? Le entrega la llave del teléfono la primera vez (y cuando
  /// cambia). Sin llave todavía (nunca hubo señal desde que entró) devuelve false: manda la app y se reintenta.
  Future<bool> _useService() async {
    if (!NativeAlarm.available) return false;
    final uid = session.profile.id;
    var ticket = await PanicTicket.tokenFor(uid);
    if (ticket == null) {
      await PanicTicket.refresh(uid, phoneKey: await PhoneId.get());
      ticket = await PanicTicket.tokenFor(uid);
    }
    if (ticket == null) {
      if (_serviceTicket != null) await NativeAlarm.beatConfig();
      _serviceTicket = null;
      return false;
    }
    if (ticket == _serviceTicket) return true;
    final ok = await NativeAlarm.beatConfig(
      ticket: ticket,
      url: AppConfig.supabaseUrl,
      key: AppConfig.supabaseKey,
      phone: await PhoneId.get(),
      build: appRun.isEmpty ? null : appRun,
      guard: uid,
    );
    _serviceTicket = ok ? ticket : null;
    if (ok) await NativeAlarm.beatNow(); // el primero sale enseguida, no a los 3 min
    return ok;
  }

  /// ¿El reloj del servicio está corriendo de verdad? Tener la llave no basta.
  Future<bool> _serviceRunning() async => (await NativeAlarm.beatStatus())?['running'] == true;

  /// Lee lo último que el servidor le contestó al servicio: "de turno en otro teléfono" y qué permisos faltan.
  /// Si el servidor rechazó la llave (vencida), pide otra y se la entrega.
  Future<void> _readService() async {
    final st = await NativeAlarm.beatStatus();
    if (st == null) return;
    trackNotice = st['trackNotice'] as int? ?? 0;
    if (st['authBad'] == true) {
      await PanicTicket.refresh(session.profile.id, phoneKey: await PhoneId.get());
      _serviceTicket = null;
      await _useService();
      return;
    }
    final raw = st['lastResult'];
    if (raw is! String || raw.isEmpty) return;
    try {
      final r = jsonDecode(raw);
      DutyPhone.apply(r);
      if (r is Map && r['missing'] is List) {
        missing = [for (final m in r['missing'] as List) if (m != 'ubicación' && m != 'ubicación todo el tiempo') '$m'];
      }
    } on FormatException catch (e) {
      debugPrint('GuardBeat: respuesta del latido ilegible ($e)');
    }
  }

  Future<void> _sendFromApp() async {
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

    missing = [
      if (!notifications) 'los avisos',
      if (!batteryOk) 'la batería sin límite',
    ];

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
