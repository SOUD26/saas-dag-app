import 'package:flutter/foundation.dart' show debugPrint;
import 'package:geolocator/geolocator.dart';

import '../../app_version.dart' show appRun;
import '../../config.dart';
import '../../panic/panic_ticket.dart';
import '../../push/native_alarm.dart';
import '../../supabase.dart';
import '../guard/phone_gate.dart' show PhoneId;
import '../guard/readers.dart' show newId;

/// Mientras el supervisor (o administrador) cubre un puesto, su teléfono reporta que sigue en el sitio, igual que el del
/// guarda. En el APK lo hace el servicio de turno (también con la pantalla apagada); en la web, esta clase mientras la
/// página esté abierta. Al dejar de cubrir se apaga: fuera de eso no se manda ninguna ubicación.
class CoverBeat {
  static const every = Duration(minutes: 3);

  String? _uid;
  String? _ticket;
  DateTime? _lastAt;
  bool _busy = false;

  /// Se llama en cada vuelta de la franja. [site] = dónde cubre, null = no está cubriendo.
  Future<void> tick(String? site) async {
    if (_busy) return;
    _busy = true;
    try {
      if (site == null) {
        await _stop();
      } else if (!await _service(site)) {
        await _sendFromApp();
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> _stop() async {
    if (_uid == null) return;
    _uid = null;
    _ticket = null;
    _lastAt = null;
    await NativeAlarm.dutyStop();
    await NativeAlarm.beatConfig();
  }

  /// Enciende el servicio del teléfono con la llave de esta persona. false = no hay servicio (web) o todavía no corre.
  Future<bool> _service(String site) async {
    final uid = supabase.auth.currentUser?.id;
    if (uid == null) return false;
    _uid = uid;
    if (!NativeAlarm.available) return false;
    final st = await NativeAlarm.beatStatus();
    if (_ticket != null && st?['running'] == true && st?['authBad'] != true) return true;
    final phone = await PhoneId.get();
    var ticket = st?['authBad'] == true ? null : await PanicTicket.tokenFor(uid);
    if (ticket == null) {
      await PanicTicket.refresh(uid, phoneKey: phone);
      ticket = await PanicTicket.tokenFor(uid);
    }
    if (ticket == null) return false;
    final ok = await NativeAlarm.beatConfig(
        ticket: ticket, url: AppConfig.supabaseUrl, key: AppConfig.supabaseKey, phone: phone, build: appRun.isEmpty ? null : appRun);
    if (!ok) return false;
    _ticket = ticket;
    await NativeAlarm.dutyStart(site);
    await NativeAlarm.beatNow();
    return (await NativeAlarm.beatStatus())?['running'] == true;
  }

  Future<void> _sendFromApp() async {
    final now = DateTime.now();
    if (_lastAt != null && now.difference(_lastAt!) < every) return;
    try {
      final p = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 20)));
      await supabase.rpc('guard_beat', params: {
        'p_id': newId(),
        'p_at': now.toUtc().toIso8601String(),
        'p_lat': p.latitude,
        'p_lng': p.longitude,
        'p_accuracy_m': p.accuracy,
        'p_is_mocked': p.isMocked,
      }).timeout(const Duration(seconds: 15));
      _lastAt = now;
    } catch (e) {
      // Sin GPS o sin señal: se reintenta en la siguiente vuelta (45 s).
      debugPrint('CoverBeat: no se pudo reportar ($e)');
    }
  }
}
