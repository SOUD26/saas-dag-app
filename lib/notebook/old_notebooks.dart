import 'dart:convert';

import 'package:crypto/crypto.dart' show md5;
import 'package:shared_preferences/shared_preferences.dart';

import '../errors/error_reporter.dart';
import '../screens/guard/files.dart' show deletePhoto;
import 'notebook.dart';

/// Pasa al cuaderno lo que esperaba en los cuatro cuadernos de la app anterior, de todas las personas de este teléfono. Primero escribe,
/// después relee y cuenta, y solo si están todas las quita de lo viejo: si la app muere en medio, empieza otra vez.
class OldNotebooks {
  OldNotebooks._();

  static const panicKinds = {'panic', 'panic_cancel'};
  static final _guard = RegExp(r'^guard1:(gate:)?([0-9a-f-]{36}):(outbox|rejected)$');
  static final _cover = RegExp(r'^(entry_outbox|cant_arrive_outbox)_([0-9a-f-]{36})$');

  /// Cuántas no caben todavía. [savedNotice] sube por última vez un "Se guardó" de la app anterior; lanza si no pudo. Solo los de [me],
  /// que es quien entró: la base cierra los avisos de quien llama, y los de otra persona esperan a que ella entre.
  static Future<int> bring(Notebook book, String me, {required Future<void> Function(Map<String, dynamic> params) savedNotice}) async {
    final p = await SharedPreferences.getInstance();
    final keys = p.getKeys().where((k) => _guard.hasMatch(k) || _cover.hasMatch(k)).toList()..sort();
    final people = {for (final k in keys) (_guard.firstMatch(k) ?? _cover.firstMatch(k))!.group(2)!};
    var left = 0;
    for (final person in people) {
      final queues = [
        for (final k in keys)
          if (k.contains(person)) (key: k, rows: [for (final x in _list(p, k) ?? const []) _understood(k, x)].nonNulls),
      ];
      final moving = _inOrder([for (final q in queues) [for (final r in q.rows) ...r]]);
      try {
        for (final o in moving) {
          await o.into(book, person);
        }
      } on NotSaved {
        left += moving.length;
        continue;
      }
      final ids = {for (final o in moving) o.id};
      if (await book.countSaved(ids) < ids.length) {
        left += moving.length;
        continue;
      }
      for (final q in queues) {
        await _clear(p, q.key, person == me ? savedNotice : null);
      }
      for (final o in moving) {
        if (o.photo != null) await deletePhoto(o.photo!);
      }
    }
    return left;
  }

  /// Los renglones, como estén. Vacío: ni siquiera es una lista.
  static List<dynamic>? _list(SharedPreferences p, String key) {
    try {
      return jsonDecode(p.getString(key) ?? '[]') as List;
    } catch (_) {
      return null; // se aparta entero, y ahí se reporta
    }
  }

  /// Un renglón, leído. Vacío: no se entiende. Cada uno se lee aparte: uno malo no detiene a los demás.
  static List<_Old>? _understood(String key, Object? x) {
    try {
      return _read(key, Map<String, dynamic>.from(x as Map));
    } catch (_) {
      return null; // se aparta sin borrarlo, y ahí se reporta
    }
  }

  /// Cada cuaderno guarda su orden. Entre dos cuadernos de la misma persona, primero lo que se tocó antes.
  static List<_Old> _inOrder(List<List<_Old>> queues) {
    final out = <_Old>[];
    final rest = [for (final q in queues) if (q.isNotEmpty) [...q]];
    while (rest.isNotEmpty) {
      rest.sort((a, b) => a.first.at.compareTo(b.first.at));
      out.add(rest.first.removeAt(0));
      if (rest.first.isEmpty) rest.removeAt(0);
    }
    return out;
  }

  /// El pánico y su "fue un error" se quedan: los lleva su propia cola. Entre leer y escribir no se espera nada: un pánico que se
  /// apriete mientras tanto no se puede perder.
  static Future<void> _clear(SharedPreferences p, String key, Future<void> Function(Map<String, dynamic>)? savedNotice) async {
    bool notice(Object? r) => r is Map && r['kind'] == 'op_saved' && r['params'] is Map && _guard.hasMatch(key);
    bool panic(Object? r) => r is Map && panicKinds.contains(r['kind']);
    final later = <Object?>{};
    for (final r in (_list(p, key) ?? const []).where(notice)) {
      try {
        savedNotice == null ? later.add(r['id']) : await savedNotice(Map<String, dynamic>.from(r['params'] as Map));
      } catch (_) {
        later.add(r['id']); // sin señal: se intenta la próxima vez
      }
    }
    final read = _list(p, key);
    final odd = read == null ? [p.getString(key)] : [for (final r in read) if (!panic(r) && _understood(key, r) == null) r];
    if (odd.isNotEmpty) {
      // Si no cabe lo apartado, todo se queda como está.
      if (!await p.setString('apartado:$key', jsonEncode([...?_list(p, 'apartado:$key'), ...odd]))) return;
      ErrorReporter.report(StateError('${odd.length} de un cuaderno de la app anterior no se entienden'), StackTrace.current, area: 'cuaderno');
    }
    // Se lee otra vez: de aquí a escribir no se espera nada.
    final rows = _list(p, key) ?? const [];
    final stay = [for (final r in rows) if (panic(r) || notice(r) && later.contains(r['id'])) r];
    if (stay.isEmpty) {
      await p.remove(key);
    } else if (stay.length < rows.length) {
      await p.setString(key, jsonEncode(stay));
    }
  }

  static List<_Old> _read(String key, Map<String, dynamic> j) {
    if (_guard.hasMatch(key)) return _ofGuard(j, rejected: key.endsWith(':rejected'));
    return key.startsWith('entry_outbox_') ? _ofArrival(j) : [_ofNotice(j)];
  }

  static List<_Old> _ofGuard(Map<String, dynamic> j, {required bool rejected}) {
    final kind = j['kind'] as String;
    if (panicKinds.contains(kind)) return const [];
    final params = Map<String, dynamic>.from(j['params'] as Map);
    if (kind == 'op_saved') return const [];
    final told = j['reported'] == true;
    return [
      _Old(
        id: j['id'] as String,
        kind: kind == 'photo' && params['rpc'] != null ? 'gate_photo' : kind,
        label: (j['label'] as String?) ?? '',
        at: DateTime.parse(j['at'] as String),
        data: {
          for (final e in params.entries)
            if (!const {'p_happened_at', '_clock', '_site', 'local_path', 'rpc'}.contains(e.key)) e.key: e.value,
        },
        site: params['_site'],
        photo: params['local_path'] as String?,
        clock: (params['_clock'] as Map?)?.cast<String, dynamic>(),
        told: told && !rejected,
        // Ya avisado: solo queda el renglón que ve el guarda. Sin avisar, se intenta otra vez: así queda completo en el sistema.
        end: rejected && told ? (answer: NoteAnswer.refused, reason: j['error'] as String?, told: true, result: null) : null,
      ),
    ];
  }

  static List<_Old> _ofArrival(Map<String, dynamic> j) {
    final id = j['id'] as String, entry = Map<String, dynamic>.from(j['entry'] as Map), photo = j['photo'] as String?;
    final at = DateTime.tryParse('${entry['at']}')?.toLocal() ?? DateTime.now();
    final clock = (j['clock'] as Map?)?.cast<String, dynamic>();
    return [
      if (j['arrived'] != true)
        _Old(id: id, kind: 'cover_arrive', label: noteKindName('cover_arrive'), at: at, clock: clock, data: {
          'p_shift': j['shift_id'], 'p_lat': j['lat'], 'p_lng': j['lng'], 'p_accuracy_m': j['acc'], 'p_is_mocked': j['mocked'], 'p_entry': entry,
        }),
      if (photo != null && (j['arrived'] != true || j['path'] != null))
        _Old(id: _idFrom('foto:$id'), kind: 'cover_photo', label: noteKindName('cover_photo'), at: at, clock: clock, photo: photo, data: {
          '_arrival': id,
          if (j['path'] != null) 'path': j['path'],
        }),
    ];
  }

  static _Old _ofNotice(Map<String, dynamic> j) {
    final kind = switch (j['kind']) { 'delay' => 'cover_delay', 'off' => 'cover_off_close', _ => 'cover_cant' };
    final id = (j['id'] as String?) ?? _idFrom('$kind:${j['event_id'] ?? j['shift_id']}:${j['at']}');
    return _Old(
      id: id,
      kind: kind,
      label: noteKindName(kind),
      at: DateTime.parse(j['at'] as String).toLocal(),
      clock: (j['clock'] as Map?)?.cast<String, dynamic>(),
      data: switch (kind) {
        'cover_delay' => {'p_id': id, 'p_shift': j['shift_id'], 'p_eta': j['eta'], 'p_note': j['note']},
        'cover_off_close' => {'p_event': j['event_id']},
        _ => {'p_shift': j['shift_id'], 'p_reason': j['reason'], 'p_note': j['note']},
      },
    );
  }

  /// El mismo identificador cada vez que se lee lo mismo: empezar otra vez no repite nada.
  static String _idFrom(String what) {
    final h = md5.convert(utf8.encode(what)).toString();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }
}

class _Old {
  _Old({required this.id, required this.kind, required this.label, required this.at, required this.data, this.site, this.photo, this.clock, this.told = false, this.end});
  final String id, kind, label;
  final DateTime at;
  final Map<String, dynamic> data;
  final Object? site;
  final String? photo;
  final Map<String, dynamic>? clock;
  final bool told;
  final NoteEnd? end;

  Future<void> into(Notebook book, String person) => book.bring(
      id: id, person: person, kind: kind, label: label, data: data, at: at, site: site, photo: photo, clock: clock, told: told, end: end);
}
