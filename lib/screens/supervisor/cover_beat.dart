import 'package:flutter/foundation.dart' show debugPrint;

import '../../app_version.dart' show appRun;
import '../../config.dart';
import '../../panic/panic_ticket.dart';
import '../../push/native_alarm.dart';
import '../../supabase.dart';
import '../guard/phone_gate.dart' show PhoneId;
import '../guard/readers.dart' show newId;
import 'cover_arrive.dart' show placeNow;

/// Mientras el supervisor (o administrador) cubre un puesto, su teléfono reporta igual que el del guarda: en camino, para
/// que el servidor marque la llegada en cuanto entre al sitio; ya en el sitio, que sigue ahí. En el APK lo hace el servicio
/// de turno (también con la pantalla apagada); en la web, esta clase mientras la página esté abierta. Al dejar de cubrir se
/// apaga: fuera de eso no se manda ninguna ubicación.
class CoverBeat {
  static const every = Duration(minutes: 3);

  String? _uid;
  String? _ticket;
  String? _label; // lo que dice la notificación fija
  DateTime? _lastAt;
  bool _busy = false;

  /// Se llama en cada vuelta de la franja (45 s). [site] = dónde cubre o a dónde va, null = ninguno. Con [onWay] reporta en
  /// cada vuelta y no cada 3 min, para que la llegada se marque pronto. Devuelve true si con este reporte llegó.
  Future<bool> tick(String? site, {bool onWay = false}) async {
    if (_busy) return false;
    _busy = true;
    try {
      if (site == null) {
        await _stop();
      } else if (!await _service(site)) {
        return await _sendFromApp(onWay ? Duration.zero : every);
      } else if (onWay) {
        await NativeAlarm.beatNow();
      }
      return false;
    } finally {
      _busy = false;
    }
  }

  Future<void> _stop() async {
    if (_uid == null) return;
    _uid = null;
    _ticket = null;
    _label = null;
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
    if (_ticket != null && st?['running'] == true && st?['authBad'] != true) {
      if (_label != site) await NativeAlarm.dutyStart(site); // llegó: la notificación deja de decir "en camino"
      _label = site;
      return true;
    }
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
    _label = site;
    await NativeAlarm.dutyStart(site);
    await NativeAlarm.beatNow();
    return (await NativeAlarm.beatStatus())?['running'] == true;
  }

  Future<bool> _sendFromApp(Duration gap) async {
    final now = DateTime.now();
    if (_lastAt != null && now.difference(_lastAt!) < gap) return false;
    // Sin GPS también se reporta: en un sitio marcado sin GPS es lo que dice que sigue ahí.
    final p = await placeNow();
    try {
      final r = await supabase.rpc('guard_beat', params: {
        'p_id': newId(),
        'p_at': now.toUtc().toIso8601String(),
        'p_lat': p.lat,
        'p_lng': p.lng,
        'p_accuracy_m': p.accuracyM,
        'p_is_mocked': p.mocked,
      }).timeout(const Duration(seconds: 15));
      _lastAt = now;
      return r is Map && r['arrived'] == true;
    } catch (e) {
      // Sin señal: se reintenta en la siguiente vuelta (45 s).
      debugPrint('CoverBeat: no se pudo reportar ($e)');
      return false;
    }
  }
}
