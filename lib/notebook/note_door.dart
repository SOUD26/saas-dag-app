import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart' show FunctionException, PostgrestException;

import '../auth/session_guard.dart';
import '../models/profile.dart' show AppRole;
import '../panic/panic_lane.dart' show PanicLane;
import '../panic/panic_ticket.dart';
import '../phone_clock.dart';
import '../screens/guard/guard_store.dart' show GuardStore;
import '../screens/guard/phone_gate.dart' show PhoneId;
import '../supabase.dart';
import 'note.dart';

/// Lo que contestó la puerta. [wait]: cuántos segundos dijo que se espere, si no había lugar.
typedef DoorAnswer = ({NoteAnswer answer, String? reason, int? wait, bool told, Object? result});

/// El servidor no reconoció a quien llama. [expired]: el permiso venció y renovándolo puede salir.
class DoorClosed implements Exception {
  const DoorClosed({required this.expired});
  final bool expired;
}

/// Se le habló al servidor y no hubo respuesta que valga. [why]: lo que pasó.
class NoAnswer implements Exception {
  const NoAnswer(this.why, this.at);
  final Object why;
  final StackTrace at;
}

/// Con qué habla el cartero, separado para poder probarlo sin servidor. [DoorClosed] y [NoAnswer] son del servidor; cualquier otra cosa que
/// lance aquí le pasó al teléfono armando o buscando algo.
abstract class NoteDoor {
  const NoteDoor();

  /// ¿Hay con qué mandar lo de [person]? Renueva el permiso si ya venció; lanza si no pudo.
  Future<bool> ready(String person);
  Future<void> renew();

  /// La cuenta puede estar desactivada, o la clave cambiada: se averigua donde siempre.
  Future<void> ask(AppRole? role);

  /// Sube la foto. Vacío: ya está, o no se acepta; en los dos casos la que contesta es [send].
  Future<DoorAnswer?> photo(Note n, Uint8List bytes);
  Future<DoorAnswer> send(Note n);

  /// La llave del pánico que pide un "Llegué".
  Future<void> renewKey(String person);

  /// El último "Se guardó" de la app anterior: desde ahora ese aviso lo cierra la base.
  Future<void> savedNotice(Map<String, dynamic> params);

  /// ¿Ese pánico sigue sin llegar? Lo dice quien lo lleva.
  Future<bool> panicWaiting(String person, String panicId);
}

class SupabaseDoor extends NoteDoor {
  const SupabaseDoor();

  @override
  Future<bool> ready(String person) async {
    final s = supabase.auth.currentSession;
    if (s == null || s.user.id != person) return false;
    if (s.isExpired) await renew();
    return true;
  }

  @override
  Future<void> renew() => _server(supabase.auth.refreshSession);

  /// Todo lo que se le manda al servidor pasa por aquí.
  static Future<T> _server<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on DoorClosed {
      rethrow;
    } catch (e, st) {
      throw NoAnswer(e, st);
    }
  }

  @override
  Future<void> ask(AppRole? role) => SessionGuard.verify(role: role);

  @override
  Future<DoorAnswer?> photo(Note n, Uint8List bytes) async {
    final body = {'note': jsonEncode(await _note(n))}, files = [http.MultipartFile.fromBytes('photo', bytes, filename: '${n.id}.jpg')];
    return _server(() async {
      final Object? r;
      try {
        r = (await supabase.functions.invoke('note-photo', body: body, files: files).timeout(const Duration(seconds: 60))).data;
      } on FunctionException catch (e) {
        final code = e.details is Map ? (e.details as Map)['code'] as String? : null;
        if (e.status == 401 || _closed(code)) throw DoorClosed(expired: code != '42501');
        if (code == '22023') return null;
        rethrow;
      }
      final a = r is Map ? NoteAnswer.of(r['answer']) : null;
      return a == NoteAnswer.again || a == NoteAnswer.wait ? _read(r as Map) : null;
    });
  }

  @override
  Future<DoorAnswer> send(Note n) async {
    final j = await _note(n);
    return _server(() async {
      try {
        return _read(await supabase.rpc('note_send', params: {
          'p_id': j['id'], 'p_kind': j['kind'], 'p_data': j['data'], 'p_said': j['said'], 'p_clock': j['clock'], 'p_owner': j['owner'],
        }).timeout(const Duration(seconds: 20)) as Map);
      } on PostgrestException catch (e) {
        if (_closed(e.code)) throw DoorClosed(expired: e.code != '42501');
        rethrow;
      }
    });
  }

  static bool _closed(String? code) => code == '42501' || code == '401' || (code?.startsWith('PGRST3') ?? false);

  static Future<Map<String, dynamic>> _note(Note n) async => {
        'id': n.id,
        'kind': n.kind,
        'owner': n.person, // si otra persona entró mientras salía, la base no se lo pone a ella
        // Vacía = todavía no tiene llave: la base contesta que espera, y se pide una.
        'data': n.kind == 'cover_arrive' ? {...n.toSend, 'p_ticket': await PanicTicket.tokenFor(n.person) ?? ''} : n.toSend,
        'said': n.at.toUtc().toIso8601String(),
        'clock': await _server(() => PhoneClock.toSend(n.clock)), // con esto la base sabe a qué hora fue aunque el reloj esté mal o el envío tarde
      };

  static DoorAnswer _read(Map<dynamic, dynamic> r) => (
        answer: NoteAnswer.of(r['answer']) ?? (throw StateError('la puerta contestó ${r['answer']}')),
        reason: r['reason'] as String?,
        wait: (r['wait_s'] as num?)?.toInt(),
        told: r['told'] == true,
        result: r['result'],
      );

  @override
  Future<void> renewKey(String person) async {
    final key = await PhoneId.get();
    // La llave sale a nombre de la sesión que haya: con la de otra persona no se pide.
    if (supabase.auth.currentUser?.id == person) await PanicTicket.refresh(person, phoneKey: key);
  }

  @override
  Future<void> savedNotice(Map<String, dynamic> params) => supabase.rpc('report_op_saved', params: params).timeout(const Duration(seconds: 20));

  @override
  Future<bool> panicWaiting(String person, String panicId) async {
    if ((await GuardStore.open(person)).panicWaiting(panicId)) return true;
    final p = await PanicLane.status(panicId, pressedAt: DateTime.now());
    return p != null && !p.received && !p.refused;
  }
}
