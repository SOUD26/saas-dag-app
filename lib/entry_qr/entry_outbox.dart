import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FileOptions, PostgrestException, StorageException;

import '../errors/error_reporter.dart';
import '../panic/panic_ticket.dart';
import '../phone_clock.dart';
import '../place.dart';
import '../screens/guard/files.dart';
import '../screens/guard/phone_gate.dart' show PhoneId;
import '../supabase.dart';

/// "Llegué a cubrir" en el servidor (shift_cover_arrive), con la llave de este teléfono. Si la guardada ya no vale, pide otra y lo
/// intenta una vez más. Sin red lanza el error de red.
Future<Map<String, dynamic>> sendCoverArrival(String shiftId, Place place, Map<String, dynamic> entry, {Map<String, dynamic>? clock}) async {
  final uid = supabase.auth.currentUser?.id;
  if (uid == null) throw StateError('sin sesión');
  Future<Map<String, dynamic>> send() async => Map<String, dynamic>.from(await supabase.rpc('shift_cover_arrive', params: {
        'p_shift': shiftId,
        'p_lat': place.lat,
        'p_lng': place.lng,
        'p_accuracy_m': place.accuracyM,
        'p_is_mocked': place.mocked,
        // Vacía = todavía no tiene llave: el servidor contesta need_key y se pide una.
        'p_ticket': await PanicTicket.tokenFor(uid) ?? '',
        'p_entry': entry,
        'p_clock': await PhoneClock.toSend(clock), // con esto el servidor sabe a qué hora fue aunque el reloj esté mal
      }).timeout(const Duration(seconds: 20)) as Map);
  final r = await send();
  if (r['need_key'] != true) return r;
  await PanicTicket.refresh(uid, phoneKey: await PhoneId.get());
  return send();
}

/// Cómo quedó una llegada: la recibió el servidor, espera señal, entró cuando ya no contaba (mandaron a otro, cancelaron el turno)
/// o el servidor dijo que no. En las dos últimas [message] dice por qué.
enum EntryState { sent, waiting, late, refused }

typedef EntryResult = ({EntryState state, String? message});

/// Llegadas a cubrir marcadas en la entrada. Se guardan en el teléfono ANTES de enviarse y se borran cuando el servidor las tiene
/// (con su foto), así que en un túnel sin internet no se pierden. El guarda que inicia turno usa su propia cola (GuardStore).
class EntryOutbox {
  EntryOutbox._();

  /// Turnos cuya llegada espera señal (para decirlo en vez de volver a pedir el QR).
  static final ValueNotifier<Set<String>> waiting = ValueNotifier(const {});

  /// El servidor contestó que no y volver a mandarlo no lo cambia.
  static const _final = {'22023', '42501', 'P0001', '22P02', '23503'};

  /// ¿El servidor contestó que no? Lo demás (sin red, servidor caído) se vuelve a intentar.
  static bool isFinal(Object e) => e is PostgrestException && _final.contains(e.code);

  static Future<void> _last = Future.value();

  static String? get _key => switch (supabase.auth.currentUser?.id) { final uid? => 'entry_outbox_$uid', _ => null };

  static Future<List<Map<String, dynamic>>> _read(String key) async => [
        for (final x in jsonDecode((await SharedPreferences.getInstance()).getString(key) ?? '[]') as List)
          Map<String, dynamic>.from(x as Map),
      ];

  static Future<void> _write(String key, List<Map<String, dynamic>> l) async {
    await (await SharedPreferences.getInstance()).setString(key, jsonEncode(l));
    final now = {for (final x in l) if (x['arrived'] != true) '${x['shift_id']}'};
    if (!setEquals(now, waiting.value)) waiting.value = now;
  }

  /// Una a la vez: el aviso de la franja (cada 45 s) y el toque de la persona no se pisan.
  static Future<T> _turn<T>(Future<T> Function() job) async {
    final before = _last;
    final gate = Completer<void>();
    _last = gate.future;
    await before;
    try {
      return await job();
    } finally {
      gate.complete();
    }
  }

  /// Guarda la llegada y la intenta enviar ya.
  static Future<EntryResult> add(
          {required String id, required String shiftId, required Place place, required Map<String, dynamic> entry, String? photo}) =>
      _turn(() async {
        final key = _key;
        if (key == null) throw StateError('sin sesión');
        final item = <String, dynamic>{
          'id': id, 'shift_id': shiftId, 'entry': entry, 'photo': photo,
          'lat': place.lat, 'lng': place.lng, 'acc': place.accuracyM, 'mocked': place.mocked,
          'clock': await PhoneClock.stamp(),
        };
        await _write(key, [...await _read(key), item]);
        return _send(key, item);
      });

  /// Manda lo que espera. Devuelve lo que no quedó como llegada, para decírselo a la persona.
  static Future<List<EntryResult>> flush() => _turn(() async {
        final key = _key;
        if (key == null) return const [];
        final l = await _read(key);
        await _write(key, l); // al abrir la app, [waiting] se llena desde lo guardado
        final tell = <EntryResult>[];
        for (final item in l) {
          final r = await _send(key, item);
          if (r.state == EntryState.refused || r.state == EntryState.late) tell.add(r);
        }
        return tell;
      });

  static Future<EntryResult> _send(String key, Map<String, dynamic> item) async {
    try {
      if (item['arrived'] != true) {
        final r = await sendCoverArrival(
            '${item['shift_id']}',
            Place(
                lat: (item['lat'] as num?)?.toDouble(),
                lng: (item['lng'] as num?)?.toDouble(),
                accuracyM: (item['acc'] as num?)?.toDouble(),
                mocked: item['mocked'] as bool?),
            Map<String, dynamic>.from(item['entry'] as Map),
            clock: (item['clock'] as Map?)?.cast<String, dynamic>());
        if (r['need_key'] == true) return (state: EntryState.waiting, message: '${r['message']}');
        if (r['ok'] != true) {
          await _drop(key, item);
          return (state: EntryState.refused, message: r['message'] as String?);
        }
        item['arrived'] = true;
        item['path'] = r['photo_path'];
        if (r['late'] == true) item['late'] = '${r['message']}';
        await _write(key, [for (final x in await _read(key)) x['id'] == item['id'] ? item : x]);
      }
      await _upload(item);
      await _drop(key, item);
      final late = item['late'] as String?;
      return (state: late == null ? EntryState.sent : EntryState.late, message: late);
    } catch (e) {
      if (!isFinal(e)) return _wait(item, e);
      await _drop(key, item);
      return (state: EntryState.refused, message: (e as PostgrestException).message);
    }
  }

  /// La llegada ya está en el servidor y solo falta la foto: para la persona, quedó marcada.
  static EntryResult _wait(Map<String, dynamic> item, Object e) {
    ErrorReporter.reportUnlessOffline(e, StackTrace.current, area: 'qr-entrada');
    return (state: item['arrived'] == true ? EntryState.sent : EntryState.waiting, message: null);
  }

  static Future<void> _upload(Map<String, dynamic> item) async {
    final path = item['path'] as String?;
    final local = item['photo'] as String?;
    if (path == null || local == null) return;
    final bytes = await readPhoto(local);
    if (bytes == null) return; // el teléfono borró el archivo: la llegada ya está y la alerta queda sin foto
    try {
      await supabase.storage
          .from('incident_photos')
          .uploadBinary(path, bytes, fileOptions: const FileOptions(contentType: 'image/jpeg'));
    } on StorageException catch (e) {
      // Ya estaba arriba (se cortó la señal justo después de subirla).
      if (e.statusCode != '409' && !e.message.toLowerCase().contains('exists')) rethrow;
    }
  }

  static Future<void> _drop(String key, Map<String, dynamic> item) async {
    await _write(key, [for (final x in await _read(key)) if (x['id'] != item['id']) x]);
    final local = item['photo'];
    if (local is String) await deletePhoto(local);
  }
}
