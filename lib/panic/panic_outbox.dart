import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show ValueNotifier, visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../errors/error_reporter.dart';
import '../place.dart';
import '../push/native_alarm.dart' show NativeAlarm;
import '../screens/guard/readers.dart' show newId;
import '../supabase.dart';
import 'fresh_contacts.dart';
import 'panic_lane.dart' show PanicLane, PanicProgress, panicRefusedForever;
import 'panic_sms.dart';
import 'panic_track.dart';

/// Cola del SOS en ruta del supervisor y del administrador (el guarda usa el carril propio del teléfono, `PanicLane`).
/// Va por la PERSONA, no por un sitio: no se elige sitio. El pánico queda guardado en el teléfono ANTES del primer
/// intento y se reintenta cada 10 s; a los 12 s de presionado sin haber llegado (o a los 2 min sin que nadie lo
/// atienda) sale un SMS de respaldo desde la línea del teléfono a toda la cadena (`panic_sms_contacts`: los demás
/// supervisores de la empresa, monitoreo y administración). Su posición se sigue mandando con [PanicTrack].
/// Límite conocido: la cola vive en la app. Si se cierra, el pánico no se reintenta hasta volver a abrirla (la pantalla lo
/// dice). Un SMS que ya había empezado lo sigue el teléfono, sin saber si ya atienden hasta que la app se abra. Lo que pasa de verdad se cuenta en el [PanicProgress] de [send], el mismo que usa la pantalla del guarda.
/// El nombre de quien envía y los números de la cadena se guardan con señal: sin señal el botón sigue sirviendo.
class PanicOutbox {
  static const _key = 'panic_out_v1';
  static const _ctxKey = 'panic_out_ctx_v1';
  static const _contactsKey = 'panic_sms:ruta';

  /// A los cuántos segundos de presionado sale el SMS si el pánico no ha llegado (igual que el carril del guarda).
  @visibleForTesting
  static Duration smsAfter = const Duration(seconds: 12);

  /// El SMS que no pudo salir se vuelve a intentar hasta aquí (igual que el carril del guarda).
  static const _smsUntil = Duration(minutes: 10);

  /// Lo que habla con el mundo, separado para poder probar la cola sin servidor ni línea.
  @visibleForTesting
  static Future<void> Function(Map<String, dynamic> e) trigger = _trigger;
  @visibleForTesting
  static Future<bool> Function(
      {required String id,
      required DateTime pressedAt,
      required List<String> numbers,
      required String text,
      required String textReceived}) smsStart = PanicLane.startSms;
  /// Quien sigue mandando la posición mientras el pánico esté abierto.
  @visibleForTesting
  static Future<void> Function(String id, String key) track = PanicTrack.start;
  static Timer? _timer;
  static bool _busy = false;
  // Pánicos con un SMS ya en marcha o ya mandado: send, la cola y resume pueden pedirlo a la vez.
  static final Set<String> _smsFor = {};
  // "Fue un error": el pánico sale igual, el SMS no.
  static final Set<String> _cancelled = {};
  // Rechazados para siempre: no se intentan más, ni por SMS.
  static final Set<String> _refused = {};
  // El servidor ya los tiene.
  static final Set<String> _received = {};
  // La pantalla que está mirando cada pánico.
  static final Map<String, ValueNotifier<PanicProgress>> _live = {};

  static void _tell(String id, PanicProgress Function(PanicProgress p) change) {
    final n = _live[id];
    if (n != null) n.value = change(n.value);
  }

  /// Envía el pánico y va contando en [progress] lo que de verdad pasa. Solo sale de la cola si el servidor lo
  /// recibió o lo rechazó para siempre.
  static Future<void> send({
    required String senderName,
    required String? senderPhone,
    required Place pos,
    required String id,
    required ValueNotifier<PanicProgress> progress,
  }) async {
    _live[id] = progress;
    final item = <String, dynamic>{
      'id': id,
      'name': senderName,
      'phone': senderPhone,
      'at': progress.value.pressedAt.toUtc().toIso8601String(),
      'lat': pos.lat,
      'lng': pos.lng,
      'acc': pos.accuracyM,
      'mocked': pos.mocked,
      'pos_at': pos.at?.toUtc().toIso8601String(),
      'cancel': false,
      'key': PanicTrack.newKey(),
    };
    unawaited(_refreshContacts()); // por si después no hay señal
    // Primero queda guardado (si la app se cierra a medio intento no se pierde) y arranca el reloj del SMS;
    // después se intenta. Antes el SMS empezaba a contar cuando ya había fallado el primer intento (23 s).
    try {
      await _edit((l) => l.add(item));
    } catch (e, st) {
      ErrorReporter.report(e, st, area: 'panico'); // el teléfono no pudo guardarlo: se intenta enviar igual
    }
    _ensureTimer();
    unawaited(_backup(item, queued: true));
    // El seguimiento arranca ya: su notificación dice "Enviando SOS" hasta que el servidor conteste por este pánico
    // (PanicTrackRule.title), y la posición empieza a salir en cuanto llegue. Se confirma otra vez en [_try].
    unawaited(track(id, item['key'] as String));
    await _try(item);
  }

  /// Nombre y teléfono de quien envía. Con señal se leen del servidor (3 s como máximo) y se guardan; sin señal se
  /// usa lo guardado: el botón no depende de tener internet en ese momento.
  static Future<({String name, String? phone, bool fresh})> context() async {
    final p = await _prefs();
    final me = supabase.auth.currentUser?.id ?? '';
    try {
      final pr = await supabase.from('profiles').select('full_name, phone').eq('id', me).maybeSingle().timeout(const Duration(seconds: 3));
      final ctx = {'uid': me, 'name': pr?['full_name'], 'phone': pr?['phone']};
      await p.setString(_ctxKey, jsonEncode(ctx));
      return _ctx(ctx, fresh: true);
    } catch (e, st) {
      ErrorReporter.reportUnlessOffline(e, st, area: 'panico-quien');
      try {
        final m = Map<String, dynamic>.from(jsonDecode(p.getString(_ctxKey) ?? '{}') as Map);
        if (m['uid'] == me) return _ctx(m, fresh: false);
      } catch (_) {}
      return (name: 'Alguien', phone: null, fresh: false);
    }
  }

  static ({String name, String? phone, bool fresh}) _ctx(Map<String, dynamic> m, {required bool fresh}) => (
        name: (m['name'] as String?) ?? 'Alguien',
        phone: m['phone'] as String?,
        fresh: fresh,
      );

  /// "Fue un error": el pánico ya salió (o saldrá igual); solo se anota.
  static Future<void> cancel(String id) async {
    _cancelled.add(id);
    unawaited(PanicLane.cancel(id)); // si el SMS ya iba saliendo, deja de repetirse
    var queued = false;
    await _edit((l) {
      for (final e in l.where((e) => e['id'] == id)) {
        queued = e['cancel'] = true; // sigue en cola: al salir se anota el "fue un error" (_leave)
      }
    });
    if (!queued) await _sendCancel(id);
  }

  /// Al abrir la pantalla: lo que quedó pendiente de la vez pasada se reintenta.
  static Future<void> resume() async {
    // Los SMS que ya son del teléfono, aunque su pánico ya haya salido de la cola.
    unawaited(PanicLane.resumeSms());
    final l = _load(await _prefs());
    if (l.isEmpty) return;
    _ensureTimer();
    for (final e in l) {
      unawaited(_backup(e, queued: true)); // no hace nada si su SMS ya lo lleva el teléfono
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

  /// Única puerta para cambiar la cola: se lee, se cambia y se guarda sin pausa en medio, así dos cambios a la vez
  /// (el envío que termina y "fue un error") no se pisan.
  static Future<void> _edit(void Function(List<Map<String, dynamic>> l) change) async {
    final p = await _prefs();
    final l = _load(p);
    change(l);
    await p.setString(_key, jsonEncode(l));
  }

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
        if (r == 'refused') continue;
        if (r == 'sent') {
          unawaited(_backup(e, queued: false));
          continue;
        }
        // Sigue sin llegar: si el SMS tampoco ha salido (sin línea, sin números todavía), se intenta otra vez.
        final at = DateTime.tryParse(e['at'] as String? ?? '');
        if (at != null && DateTime.now().difference(at) < _smsUntil) unawaited(_backup(e, queued: true));
        if (r == 'offline') break; // sin señal: se intenta de nuevo en 10 s
      }
    } finally {
      _busy = false;
    }
  }

  static Future<void> _trigger(Map<String, dynamic> e) async {
    // Un pánico que quedó en la cola de una versión anterior traía sitio: sale igual, en ruta.
    await supabase.rpc('panic_route', params: {
      'p_id': e['id'],
      'p_lat': e['lat'],
      'p_lng': e['lng'],
      'p_accuracy_m': e['acc'],
      'p_pos_at': e['pos_at'],
      'p_happened_at': e['at'],
      'p_track_key': e['key'],
    }).timeout(const Duration(seconds: 8));
  }

  /// 'sent' | 'refused' (para siempre: sale de la cola) | 'retry' (el servidor no pudo ahora) | 'offline'
  static Future<String> _try(Map<String, dynamic> e) async {
    final id = e['id'] as String;
    try {
      await trigger(e);
    } on PostgrestException catch (ex, st) {
      ErrorReporter.report(ex, st, area: 'panico');
      if (!panicRefusedForever(ex.code)) return 'retry';
      _refused.add(id);
      unawaited(PanicLane.markRefused(id, ex.message)); // si el SMS ya iba saliendo, deja de repetirse
      unawaited(PanicTrack.stop(id)); // no hay pánico: tampoco se manda su posición
      await _leave(id);
      _tell(id, (p) => p.copyWith(refused: true, serverMessage: ex.message));
      return 'refused';
    } catch (_) {
      return 'offline';
    }
    _received.add(id);
    _tell(id, (p) => p.copyWith(receivedAt: DateTime.now()));
    // Recién ahora el servidor lo tiene: si salió tarde (sin señal, app cerrada y vuelta a abrir) el seguimiento
    // pudo haberse rendido o no haber arrancado; aquí queda encendido seguro.
    final key = e['key'];
    if (key is String) unawaited(track(id, key));
    if (await _leave(id)) await _sendCancel(id);
    unawaited(_evidence(e));
    return 'sent';
  }

  /// Sale de la cola. true = estaba marcado "fue un error".
  static Future<bool> _leave(String id) async {
    var cancel = false;
    await _edit((l) => l.removeWhere((x) {
          if (x['id'] != id) return false;
          cancel = x['cancel'] == true;
          return true;
        }));
    return cancel;
  }

  static Future<void> _evidence(Map<String, dynamic> e) async {
    try {
      await supabase.rpc('record_location_evidence', params: {
        'p_id': newId(),
        'p_kind': 'panic',
        'p_ref_id': e['id'],
        'p_site_id': null,
        'p_lat': e['lat'],
        'p_lng': e['lng'],
        'p_accuracy_m': e['acc'],
        'p_is_mocked': e['mocked'],
        'p_happened_at': e['at'],
      }).timeout(const Duration(seconds: 8));
    } catch (e, st) {
      ErrorReporter.reportUnlessOffline(e, st, area: 'panico-evidencia'); // el pánico ya salió
    }
  }

  static Future<void> _sendCancel(String id) async {
    try {
      await supabase.rpc('panic_guard_cancel', params: {'p_id': id}).timeout(const Duration(seconds: 8));
    } catch (e, st) {
      ErrorReporter.reportUnlessOffline(e, st, area: 'panico-cancelar'); // solo es una anotación: no se reintenta
    }
  }

  // ───── SMS de respaldo ─────
  /// false = no se pudo: queda la lista guardada antes.
  static Future<bool> _refreshContacts() async {
    try {
      final r = await readContacts();
      return await (await _prefs()).setString(_contactsKey, jsonEncode(r));
    } catch (e, st) {
      ErrorReporter.reportUnlessOffline(e, st, area: 'panico-contactos');
      return false;
    }
  }

  @visibleForTesting
  static Future<Object?> Function() readContacts = _readContacts;
  static Future<Object?> _readContacts() => supabase.rpc('panic_sms_contacts').timeout(const Duration(seconds: 4));

  /// ¿El servidor acaba de decir quién envía? (false = se usó lo guardado).
  @visibleForTesting
  static Future<bool> Function() readWho = () async => (await context()).fresh;

  /// Con señal: guarda el nombre de quien envía y los números de la cadena para cuando no la haya.
  /// false = algo no se pudo renovar.
  static Future<bool> warm() async {
    final who = await readWho();
    return await _refreshContacts() && who;
  }

  /// Quien presiona SOS no puede tener la lista de cuando abrió la app: se renueva con la misma regla que la del guarda
  /// (`FreshContacts`). Se llama en cada vuelta de la pantalla; solo va al servidor si está vieja, o con [force].
  static Future<void> keepFresh(String uid, {bool force = false}) => fresh.keep(uid, warm, force: force);
  @visibleForTesting
  static FreshContacts fresh = FreshContacts();

  static Future<void> _follow(String id, DateTime start) => PanicLane.followSms(id, start,
      onSms: (p) => _tell(id, (q) => q.withSmsOf(p)), received: () => _received.contains(id));

  /// Un solo encargo de SMS por pánico. Si no se llegó a pedir (atendido o sin números) se puede volver a pedir.
  static Future<void> _backup(Map<String, dynamic> e, {required bool queued}) async {
    final id = e['id'] as String;
    if (!NativeAlarm.available || e['sms'] == true || _noSms(e)) return;
    if (!_smsFor.add(id)) return;
    var sms = false;
    try {
      sms = await _sendBackup(e, queued: queued);
    } finally {
      if (!sms) _smsFor.remove(id);
    }
  }

  static bool _noSms(Map<String, dynamic> e) =>
      e['cancel'] == true || _cancelled.contains(e['id']) || _refused.contains(e['id']);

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
        for (final c in (jsonDecode(p.getString(_contactsKey) ?? '[]') as List))
          if (c is Map && (c['phone'] as String?)?.isNotEmpty == true) c['phone'] as String,
      }.toList();
    } catch (_) {}
    if (_noSms(e)) return false; // mientras se esperaba: "fue un error", o el servidor lo rechazó
    if (numbers.isEmpty) {
      _tell(id, (p) => p.copyWith(smsFail: 'numeros'));
      return false;
    }
    final lat = (e['lat'] as num?)?.toDouble();
    final lng = (e['lng'] as num?)?.toDouble();
    final pos = lat != null && lng != null ? Place(lat: lat, lng: lng, at: DateTime.tryParse('${e['pos_at']}')) : await rememberedPlace();
    String text(bool queued) => panicSmsText(
          name: (e['name'] as String?) ?? 'Alguien',
          start: start,
          queued: queued,
          pos: pos,
          now: DateTime.now(),
          phone: e['phone'] as String?,
        );
    // Desde aquí el SMS es del teléfono: él sabe a quién se le mandó y a quién le falta por no haber línea.
    if (!await smsStart(id: id, pressedAt: start, numbers: numbers, text: text(queued), textReceived: text(false))) {
      _tell(id, (p) => p.copyWith(smsFail: 'otro'));
      return false;
    }
    if (!queued) await PanicLane.markSent(id);
    unawaited(_follow(id, start));
    // Si sigue en cola, se anota para no repetir el SMS cada vez que se abre la app.
    await _edit((l) {
      for (final x in l.where((x) => x['id'] == id)) {
        x['sms'] = true;
      }
    });
    return true;
  }
}
