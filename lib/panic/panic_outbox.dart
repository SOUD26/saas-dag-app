import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../errors/error_reporter.dart';
import '../place.dart';
import '../push/native_alarm.dart' show NativeAlarm, sendPanicSms;
import '../screens/guard/readers.dart' show newId;
import '../supabase.dart';
import 'panic_sms.dart';

/// Cola del pánico para supervisor y administrador (el guarda usa el carril propio del teléfono, `PanicLane`): el
/// pánico queda guardado en el teléfono ANTES del primer intento y se reintenta cada 10 s; a los 12 s de presionado
/// sin haber llegado (o a los 2 min sin que nadie lo atienda) sale un SMS de respaldo desde la línea del teléfono a
/// toda la cadena (`panic_sms_contacts`: los demás supervisores del sitio, monitoreo y administración).
/// Los sitios y el nombre de quien envía se guardan con señal: sin señal el botón sigue sirviendo.
class PanicOutbox {
  static const _key = 'panic_out_v1';
  static const _ctxKey = 'panic_out_ctx_v1';

  /// A los cuántos segundos de presionado sale el SMS si el pánico no ha llegado (igual que el carril del guarda).
  static const smsAfter = Duration(seconds: 12);
  static Timer? _timer;
  static bool _busy = false;
  // Pánicos con un SMS ya en marcha o ya mandado: send, la cola y resume pueden pedirlo a la vez.
  static final Set<String> _smsFor = {};

  /// Envía el pánico. Devuelve 'sent' o 'queued' (sin señal o aún no aceptado). Nunca se descarta.
  static Future<String> send({
    required String siteId,
    required String siteName,
    required String senderName,
    required String? senderPhone,
    required Place pos,
    String? id,
  }) async {
    final item = <String, dynamic>{
      'id': id ?? newId(),
      'site_id': siteId,
      'site_name': siteName,
      'name': senderName,
      'phone': senderPhone,
      'at': DateTime.now().toUtc().toIso8601String(),
      'lat': pos.lat,
      'lng': pos.lng,
      'acc': pos.accuracyM,
      'mocked': pos.mocked,
      'pos_at': pos.at?.toUtc().toIso8601String(),
      'cancel': false,
    };
    unawaited(_refreshContacts(siteId)); // por si después no hay señal
    // Primero queda guardado (si la app se cierra a medio intento no se pierde) y arranca el reloj del SMS;
    // después se intenta. Antes el SMS empezaba a contar cuando ya había fallado el primer intento (23 s).
    await _save([..._load(await _prefs()), item]);
    _ensureTimer();
    unawaited(_backup(item, queued: true));
    final r = await _try(item);
    if (r != 'sent') return 'queued';
    await _save(_load(await _prefs())..removeWhere((x) => x['id'] == item['id']));
    return 'sent';
  }

  /// Sitios donde puede mandar el pánico y su nombre y teléfono. Con señal se leen del servidor (3 s como máximo)
  /// y se guardan; sin señal se usa lo guardado: el botón no depende de tener internet en ese momento.
  static Future<({List<Map<String, dynamic>> sites, String name, String? phone})> context() async {
    final p = await _prefs();
    final me = supabase.auth.currentUser?.id ?? '';
    try {
      final rows = await supabase
          .from('sites')
          .select('id, name')
          .eq('active', true)
          .order('name')
          .limit(kMaxRows)
          .timeout(const Duration(seconds: 3));
      final pr = await supabase.from('profiles').select('full_name, phone').eq('id', me).maybeSingle().timeout(const Duration(seconds: 3));
      final ctx = {'uid': me, 'sites': rows, 'name': pr?['full_name'], 'phone': pr?['phone']};
      await p.setString(_ctxKey, jsonEncode(ctx));
      return _ctx(ctx);
    } catch (e, st) {
      ErrorReporter.reportUnlessOffline(e, st, area: 'panico-sitios');
      try {
        final m = Map<String, dynamic>.from(jsonDecode(p.getString(_ctxKey) ?? '{}') as Map);
        if (m['uid'] == me) return _ctx(m);
      } catch (_) {}
      return (sites: const <Map<String, dynamic>>[], name: 'Alguien', phone: null);
    }
  }

  static ({List<Map<String, dynamic>> sites, String name, String? phone}) _ctx(Map<String, dynamic> m) => (
        sites: [for (final r in (m['sites'] as List? ?? const [])) Map<String, dynamic>.from(r as Map)],
        name: (m['name'] as String?) ?? 'Alguien',
        phone: m['phone'] as String?,
      );

  /// "Fue un error": el pánico ya salió (o saldrá igual); solo se anota.
  static Future<void> cancel(String id) async {
    final p = await _prefs();
    final l = _load(p);
    final i = l.indexWhere((e) => e['id'] == id);
    if (i >= 0) {
      l[i]['cancel'] = true; // sigue en cola: al salir se anota el "fue un error"
      await _save(l);
      return;
    }
    await _sendCancel(id);
  }

  /// Al abrir la pantalla: lo que quedó pendiente de la vez pasada se reintenta.
  static Future<void> resume() async {
    final l = _load(await _prefs());
    if (l.isEmpty) return;
    _ensureTimer();
    for (final e in l) {
      if (e['sms'] != true) unawaited(_backup(e, queued: true));
    }
  }

  static Future<SharedPreferences> _prefs() => SharedPreferences.getInstance();

  static List<Map<String, dynamic>> _load(SharedPreferences p) {
    try {
      return [for (final x in (jsonDecode(p.getString(_key) ?? '[]') as List)) Map<String, dynamic>.from(x as Map)];
    } catch (_) {
      return [];
    }
  }

  static Future<void> _save(List<Map<String, dynamic>> l) async => (await _prefs()).setString(_key, jsonEncode(l));

  static void _ensureTimer() {
    _timer ??= Timer.periodic(const Duration(seconds: 10), (_) => _flush());
  }

  static Future<void> _flush() async {
    if (_busy) return;
    _busy = true;
    try {
      final l = _load(await _prefs());
      if (l.isEmpty) {
        _timer?.cancel();
        _timer = null;
        return;
      }
      for (final e in l) {
        final r = await _try(e);
        if (r == 'sent') {
          await _save(_load(await _prefs())..removeWhere((x) => x['id'] == e['id']));
          unawaited(_backup(e, queued: false));
        } else if (r == 'offline') {
          break; // sin señal: se intenta de nuevo en 10 s
        }
        // 'refused': se queda en la cola y no estorba a los siguientes.
      }
    } finally {
      _busy = false;
    }
  }

  /// 'sent' | 'refused' | 'offline'
  static Future<String> _try(Map<String, dynamic> e) async {
    try {
      await supabase.rpc('trigger_panic', params: {
        'p_id': e['id'],
        'p_site_id': e['site_id'],
        'p_post_id': null,
        'p_lat': e['lat'],
        'p_lng': e['lng'],
        'p_happened_at': e['at'],
      }).timeout(const Duration(seconds: 8));
    } on PostgrestException catch (ex, st) {
      ErrorReporter.report(ex, st, area: 'panico');
      return 'refused';
    } catch (_) {
      return 'offline';
    }
    try {
      await supabase.rpc('record_location_evidence', params: {
        'p_id': newId(),
        'p_kind': 'panic',
        'p_ref_id': e['id'],
        'p_site_id': e['site_id'],
        'p_lat': e['lat'],
        'p_lng': e['lng'],
        'p_accuracy_m': e['acc'],
        'p_is_mocked': e['mocked'],
        'p_happened_at': e['at'],
      }).timeout(const Duration(seconds: 8));
    } catch (e, st) {
      ErrorReporter.reportUnlessOffline(e, st, area: 'panico-evidencia'); // el pánico ya salió
    }
    if (e['cancel'] == true) await _sendCancel(e['id'] as String);
    return 'sent';
  }

  static Future<void> _sendCancel(String id) async {
    try {
      await supabase.rpc('panic_guard_cancel', params: {'p_id': id}).timeout(const Duration(seconds: 8));
    } catch (e, st) {
      ErrorReporter.reportUnlessOffline(e, st, area: 'panico-cancelar'); // solo es una anotación: no se reintenta
    }
  }

  // ───── SMS de respaldo ─────
  static Future<void> _refreshContacts(String siteId) async {
    try {
      final r = await supabase.rpc('panic_sms_contacts', params: {'p_site': siteId}).timeout(const Duration(seconds: 4));
      (await _prefs()).setString('panic_sms:$siteId', jsonEncode(r));
    } catch (_) {}
  }

  /// Con señal: guarda los sitios, el nombre de quien envía y los contactos de cada sitio para cuando no la haya.
  static Future<void> warm() async {
    final c = await context();
    for (final s in c.sites) {
      await _refreshContacts(s['id'] as String);
    }
  }

  /// Un solo SMS por pánico. Si no llegó a salir (atendido, sin números o falló) se puede volver a pedir.
  static Future<void> _backup(Map<String, dynamic> e, {required bool queued}) async {
    if (!NativeAlarm.available || e['sms'] == true) return;
    final id = e['id'] as String;
    if (!_smsFor.add(id)) return;
    var sms = false;
    try {
      sms = await _sendBackup(e, queued: queued);
    } finally {
      if (!sms) _smsFor.remove(id);
    }
  }

  static Future<bool> _sendBackup(Map<String, dynamic> e, {required bool queued}) async {
    final id = e['id'] as String;
    final start = DateTime.tryParse(e['at'] as String? ?? '') ?? DateTime.now();
    if (queued) {
      // Contado desde que se presionó, no desde que falló el primer intento.
      final wait = smsAfter - DateTime.now().difference(start);
      if (!wait.isNegative) await Future<void>.delayed(wait);
      if (!_load(await _prefs()).any((x) => x['id'] == id)) queued = false; // ya salió: se espera la atención
    }
    if (!queued) {
      while (DateTime.now().difference(start) < const Duration(minutes: 2)) {
        await Future<void>.delayed(const Duration(seconds: 20));
        try {
          final r = await supabase.from('panic_events').select('attended_at, guard_cancel_at').eq('id', id).maybeSingle();
          if (r != null && (r['attended_at'] != null || r['guard_cancel_at'] != null)) return false;
        } catch (_) {}
      }
    }
    final p = await _prefs();
    List<String> numbers = [];
    try {
      numbers = <String>{
        for (final c in (jsonDecode(p.getString('panic_sms:${e['site_id']}') ?? '[]') as List))
          if (c is Map && (c['phone'] as String?)?.isNotEmpty == true) c['phone'] as String,
      }.toList();
    } catch (_) {}
    if (numbers.isEmpty) return false;
    final lat = (e['lat'] as num?)?.toDouble();
    final lng = (e['lng'] as num?)?.toDouble();
    final text = panicSmsText(
      name: (e['name'] as String?) ?? 'Alguien',
      site: (e['site_name'] as String?) ?? 'un sitio',
      start: start,
      queued: queued,
      pos: lat != null && lng != null
          ? Place(lat: lat, lng: lng, at: DateTime.tryParse('${e['pos_at']}'))
          : await rememberedPlace(),
      now: DateTime.now(),
      phone: e['phone'] as String?,
    );
    final sent = await sendPanicSms(numbers, text);
    if (sent <= 0) return false;
    // Si sigue en cola, se anota para no repetir el SMS cada vez que se abre la app.
    final l2 = _load(await _prefs());
    final i = l2.indexWhere((x) => x['id'] == id);
    if (i >= 0) {
      l2[i]['sms'] = true;
      await _save(l2);
    }
    return true;
  }
}
