import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FileOptions, PostgrestException, StorageException;

import '../../auth/session_guard.dart';
import '../../errors/error_reporter.dart';
import '../../models/profile.dart' show AppRole;
import '../../panic/panic_lane.dart' show PanicLane, panicRefusedForever;
import '../../panic/panic_ticket.dart';
import '../../phone_clock.dart';
import '../../place.dart';
import '../../push/native_alarm.dart';
import '../../supabase.dart';
import 'duty_phone.dart';
import 'files.dart';
import 'readers.dart' show newId;

/// Registro que el guarda hizo y que aún no llega al servidor (o que el servidor rechazó).
/// En la cola, [error] lleno significa "retenido": el servidor no lo acepta por ahora y se vuelve a intentar.
class GuardOp {
  GuardOp({
    required this.id,
    required this.kind,
    required this.params,
    required this.label,
    required this.at,
    this.error,
    this.reported = false,
    this.failingSince,
  });

  final String id; // mismo id que viaja al servidor: si llega dos veces, no se duplica
  final String kind; // verification | verif_photo | handover | entry | exit | log | photo | log_photo | panic | report | report_cannot | gate_entry | gate_exit | patrol_scan | patrol_photo | op_saved
  final Map<String, dynamic> params; // parámetros de la función del servidor
  final String label; // para mostrar: "Ingreso P-123ABC"
  final DateTime at;
  String? error;

  /// Un registro que el servidor rechazó ya se le avisó al supervisor/administrador (queda como alerta allá).
  /// Hasta que eso pase, el guarda no puede quitarlo de su pantalla.
  bool reported;

  /// Desde cuándo falla en el servidor (con señal). Sigue en la cola y se reintenta; pasado [GuardStore.kFailingTooLong] se avisa.
  DateTime? failingSince;

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'params': params,
        'label': label,
        'at': at.toIso8601String(),
        'error': error,
        'reported': reported,
        'failing_since': failingSince?.toIso8601String(),
      };

  static GuardOp fromJson(Map<String, dynamic> j) => GuardOp(
        id: j['id'] as String,
        kind: j['kind'] as String,
        params: Map<String, dynamic>.from(j['params'] as Map),
        label: (j['label'] as String?) ?? '',
        at: DateTime.parse(j['at'] as String),
        error: j['error'] as String?,
        reported: j['reported'] == true,
        failingSince: DateTime.tryParse('${j['failing_since']}'),
      );
}

/// Alguien que está dentro del sitio (copia del servidor más lo que aún no subió).
class InsideEntry {
  InsideEntry({
    required this.id,
    required this.kind,
    required this.enteredAt,
    this.plate,
    this.personName,
    this.docKind,
    this.docLast4,
    this.companyName,
    this.destination,
    this.synced = true,
  });

  final String id;
  final String kind; // vehicle | motorcycle | pedestrian
  final DateTime enteredAt;
  final String? plate;
  final String? personName;
  final String? docKind;
  final String? docLast4;
  final String? companyName;
  final String? destination;
  final bool synced;

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'entered_at': enteredAt.toIso8601String(),
        'plate': plate,
        'person_name': personName,
        'doc_kind': docKind,
        'doc_last4': docLast4,
        'company_name': companyName,
        'destination': destination,
        'synced': synced,
      };

  static InsideEntry fromJson(Map<String, dynamic> j) => InsideEntry(
        id: j['id'] as String,
        kind: (j['kind'] as String?) ?? 'vehicle',
        enteredAt: DateTime.parse(j['entered_at'] as String).toLocal(),
        plate: j['plate'] as String?,
        personName: j['person_name'] as String?,
        docKind: j['doc_kind'] as String?,
        docLast4: j['doc_last4'] as String?,
        companyName: j['company_name'] as String?,
        destination: j['destination'] as String?,
        synced: (j['synced'] as bool?) ?? true,
      );
}

class SyncResult {
  const SyncResult({required this.sent, required this.pending, this.online, this.rejected = 0});
  final int sent;
  final int pending;
  final bool? online; // null: no se habló con el servidor (nada que enviar)
  final int rejected;
}

/// Lo que el teléfono guarda para que el guarda trabaje sin señal. Todo va por usuario: si en el
/// teléfono del sitio entra otro guarda, no ve ni envía lo del anterior.
class GuardStore {
  GuardStore._(this._p, this.uid);

  final SharedPreferences _p;
  final String uid;
  bool _syncing = false;
  final Map<String, dynamic> results = {}; // respuesta del servidor por id de registro
  /// Tipos de registro que el servidor aceptó en la última pasada (para saber si hay que releer el turno).
  final Set<String> sentKinds = {};

  static Future<GuardStore> open(String uid) async => GuardStore._(await SharedPreferences.getInstance(), uid);

  String _k(String name) => 'guard1:$uid:$name';

  /// Reloj del teléfono contra el del servidor: la última diferencia medida (segundos) y cuándo (hora del teléfono).
  /// Si la diferencia salta de golpe, alguien cambió la hora del teléfono.
  double? get clockOffsetS => _p.getDouble(_k('clock_offset'));
  DateTime? get clockGoodAt {
    final v = _p.getString(_k('clock_good_at'));
    return v == null ? null : DateTime.tryParse(v);
  }

  /// La misma última vez, pero con la hora del servidor. Una hora anterior a esta no puede ser de un toque de ahora.
  DateTime? get serverSeenAt => switch ((clockGoodAt, clockOffsetS)) {
        (final at?, final off?) => at.add(Duration(milliseconds: (off * 1000).round())),
        _ => null,
      };

  Future<void> setClockOffset(double offsetS, DateTime at) async {
    await _p.setDouble(_k('clock_offset'), offsetS);
    await _p.setString(_k('clock_good_at'), at.toUtc().toIso8601String());
  }

  Map<String, dynamic>? _map(String key) {
    final s = _p.getString(_k(key));
    if (s == null) return null;
    try {
      return Map<String, dynamic>.from(jsonDecode(s) as Map);
    } catch (_) {
      return null;
    }
  }

  List<Map<String, dynamic>> _list(String key) {
    final s = _p.getString(_k(key));
    if (s == null) return [];
    try {
      return [for (final x in (jsonDecode(s) as List)) Map<String, dynamic>.from(x as Map)];
    } catch (_) {
      return [];
    }
  }

  Future<void> _put(String key, Object value) => _p.setString(_k(key), jsonEncode(value));

  // ───── Contexto (sitios, puestos, supervisores, turnos) ─────
  Map<String, dynamic>? get context => _map('ctx');
  Future<void> setContext(Map<String, dynamic> c) => _put('ctx', c);

  /// Cuándo respondió el servidor por última vez con el estado del guarda (`guard_context`). Con esto el teléfono
  /// sabe si su "En turno" está confirmado ahora o es una copia vieja de cuando hubo señal.
  DateTime? get contextAt => DateTime.tryParse(_p.getString(_k('ctx_at')) ?? '')?.toLocal();
  Future<void> markContextFresh(DateTime at) => _p.setString(_k('ctx_at'), at.toUtc().toIso8601String());

  /// El teléfono no tenía el turno y lo recuperó del servidor (datos borrados, app reinstalada, otro teléfono):
  /// lo que el guarda anotó sin señal antes de eso pudo perderse. Queda hasta que el guarda lo lee.
  DateTime? get recoveredAt => DateTime.tryParse(_p.getString(_k('recovered_at')) ?? '')?.toLocal();
  Future<void> setRecovered(DateTime? at) async {
    if (at == null) {
      await _p.remove(_k('recovered_at'));
    } else {
      await _p.setString(_k('recovered_at'), at.toUtc().toIso8601String());
    }
  }

  // ───── Lista del relevo por puesto (a ciegas) ─────
  List<Map<String, dynamic>> checklist(String postId) => _list('chk:$postId');
  Future<void> setChecklist(String postId, List<Map<String, dynamic>> items) => _put('chk:$postId', items);

  // ───── Empresas que visitan ─────
  List<Map<String, dynamic>> get visitorCompanies => _list('vc');
  Future<void> setVisitorCompanies(List<Map<String, dynamic>> l) => _put('vc', l);

  // ───── Sitio y turno ─────
  String? get siteId => _p.getString(_k('site'));
  Future<void> setSiteId(String? id) async {
    if (id == null) {
      await _p.remove(_k('site'));
    } else {
      await _p.setString(_k('site'), id);
    }
  }

  /// Puesto que este guarda recibió y aún no entrega.
  String? get dutyPostId => _map('duty')?['post_id'] as String?;
  DateTime? get dutySince {
    final s = _map('duty')?['since'] as String?;
    return s == null ? null : DateTime.tryParse(s)?.toLocal();
  }

  /// [keepSince]: al cambiar de puesto el turno sigue, así que "En turno desde" no cambia.
  /// [since]: la hora en que de verdad recibió el puesto (la del servidor, al recuperar el turno). Sin ella, ahora.
  Future<void> setDuty(String? postId, {bool keepSince = false, DateTime? since}) async {
    if (postId == null) {
      await _p.remove(_k('duty'));
      await _p.remove(_k('recovered_at'));
    } else {
      final kept = keepSince ? (_map('duty')?['since'] as String?) : null;
      await _put('duty', {'post_id': postId, 'since': kept ?? (since ?? DateTime.now()).toLocal().toIso8601String()});
    }
  }

  /// El puesto tal como está guardado (para devolverlo si una entrega no se aceptó).
  Map<String, dynamic>? get dutyRaw => _map('duty');
  Future<void> restoreDuty(Map<String, dynamic> raw) => _put('duty', raw);

  /// Si ya inició turno (verificación con GPS) en este sitio en las últimas 2 horas, no se repite.
  bool recentlyVerified(String siteId) {
    final v = _map('ver');
    if (v == null || v['site_id'] != siteId) return false;
    final at = DateTime.tryParse(v['at'] as String? ?? '');
    return at != null && DateTime.now().difference(at).inMinutes < 120;
  }

  Future<void> markVerified(String siteId) =>
      _put('ver', {'site_id': siteId, 'at': DateTime.now().toIso8601String()});

  // ───── Quién está dentro ─────
  List<InsideEntry> inside(String siteId) => [for (final j in _list('inside:$siteId')) InsideEntry.fromJson(j)];
  Future<void> setInside(String siteId, List<InsideEntry> l) => _put('inside:$siteId', [for (final e in l) e.toJson()]);

  Future<void> addInside(String siteId, InsideEntry e) async {
    final l = inside(siteId)..removeWhere((x) => x.id == e.id);
    l.insert(0, e);
    await setInside(siteId, l);
  }

  Future<void> removeInside(String siteId, String entryId) async {
    final l = inside(siteId)..removeWhere((x) => x.id == entryId);
    await setInside(siteId, l);
  }

  /// Mezcla lo que dice el servidor con lo que aún no sube.
  Future<List<InsideEntry>> mergeInside(String siteId, List<InsideEntry> server) async {
    final pendingExits = {
      for (final op in outbox)
        if (op.kind == 'exit') op.params['p_id'] as String,
    };
    final serverIds = {for (final e in server) e.id};
    final localOnly = inside(siteId).where((e) => !e.synced && !serverIds.contains(e.id)).toList();
    final merged = [...localOnly, ...server].where((e) => !pendingExits.contains(e.id)).toList()
      ..sort((a, b) => b.enteredAt.compareTo(a.enteredAt));
    await setInside(siteId, merged);
    return merged;
  }

  // ───── Partes del incidente ya enviados (para no volver a pedirlos antes de refrescar) ─────
  List<String> get doneReports => _p.getStringList(_k('done_reports')) ?? const [];
  Future<void> addDoneReport(String panicId) =>
      _p.setStringList(_k('done_reports'), [...doneReports.where((x) => x != panicId).take(20), panicId]);

  // ───── Rondas con QR (lo último que bajó el teléfono y lo que ya escaneó sin señal) ─────
  Map<String, dynamic>? patrolState(String siteId) => _map('patrol:$siteId');
  Future<void> setPatrolState(String siteId, Map<String, dynamic> m) => _put('patrol:$siteId', m);
  Set<String> patrolLocalDone(String roundId) =>
      {for (final x in (_map('pdone:$roundId')?['ids'] as List<dynamic>? ?? const [])) x as String};
  Future<void> addPatrolLocalDone(String roundId, String pointId) =>
      _put('pdone:$roundId', {'ids': {...patrolLocalDone(roundId), pointId}.toList()});
  /// El servidor no contó el punto (estaba fuera del lugar con "Validar GPS"): vuelve a aparecer pendiente.
  Future<void> removePatrolLocalDone(String roundId, String pointId) =>
      _put('pdone:$roundId', {'ids': patrolLocalDone(roundId).where((x) => x != pointId).toList()});

  // ───── Cola de envío ─────
  /// Retenidos que se le muestran al guarda (la evidencia y el "fue un error" son anexos internos).
  List<GuardOp> get held => outbox.where((o) => o.error != null && !_internalKinds.contains(o.kind)).toList();
  static const _internalKinds = {'evidence', 'panic_cancel', 'op_saved', 'no_entry'};

  /// Por enviar que no salen por una falla del servidor con ellos, no por falta de señal.
  List<GuardOp> get failing =>
      outbox.where((o) => o.failingSince != null && o.error == null && !_internalKinds.contains(o.kind)).toList();
  static const kFailingTooLong = Duration(minutes: 10);

  List<GuardOp> get outbox => [for (final j in _list('outbox')) GuardOp.fromJson(j)];
  Future<void> _saveOutbox(List<GuardOp> l) => _put('outbox', [for (final o in l) o.toJson()]);
  List<GuardOp> get rejected => [for (final j in _list('rejected')) GuardOp.fromJson(j)];

  /// Quita de la pantalla del guarda SOLO los rechazados que ya quedaron avisados en el servidor (alerta para
  /// supervisor/administrador). Los que aún no se pudieron avisar se quedan. Devuelve cuántos quedaron.
  Future<int> clearReported() async {
    final keep = rejected.where((o) => !o.reported).toList();
    if (keep.isEmpty) {
      await _p.remove(_k('rejected'));
    } else {
      await _put('rejected', [for (final o in keep) o.toJson()]);
    }
    return keep.length;
  }

  /// Un inicio de turno / recepción aceptado reemplaza a los rechazados anteriores del mismo tipo que ya quedaron
  /// avisados al servidor: si no, la franja roja "no se aceptó" se queda aunque el administrador ya resolvió todo.
  /// Nunca quita uno que no se haya avisado.
  Future<void> _dropSuperseded(GuardOp op) async {
    final keep = rejected.where((o) => !(o.reported && o.kind == op.kind && o.at.isBefore(op.at))).toList();
    if (keep.length == rejected.length) return;
    if (keep.isEmpty) {
      await _p.remove(_k('rejected'));
    } else {
      await _put('rejected', [for (final o in keep) o.toJson()]);
    }
  }

  /// Avisa al servidor de cada registro rechazado (queda como alerta "No se guardó: …"). Sin señal se
  /// reintenta en la próxima pasada; un registro rechazado NUNCA desaparece sin haber quedado avisado.
  ///
  /// También avisa de lo que sigue en la cola porque el servidor falla con ello desde hace [kFailingTooLong]: no es la señal,
  /// y esperando no se arregla solo. Ese aviso es aparte (`p_retrying`): se cierra solo si el registro entra ([_savedNotice]), y pasa a ser
  /// un rechazo si al final no se acepta.
  Future<void> reportRejected() async {
    final list = [
      ...rejected.where((o) => !o.reported),
      ...failing.where((o) => !o.reported && _failedTooLong(o)),
    ];
    if (list.isEmpty) return;
    final done = <String>{};
    for (final o in list) {
      final site = o.params['p_site_id'] ?? o.params['_site'];
      try {
        await supabase.rpc('report_rejected_op', params: {
          'p_id': o.id,
          'p_site_id': site is String ? site : null,
          'p_kind': o.kind,
          'p_label': o.label,
          'p_error': o.error ?? 'el servidor no lo ha podido guardar; el teléfono lo sigue intentando',
          'p_happened_at': o.at.toUtc().toIso8601String(),
          'p_retrying': o.error == null,
        });
        done.add(o.id);
      } on PostgrestException catch (e) {
        // El servidor ya no quiere recibirlo (p. ej. el guarda dejó de estar asignado): no se reintenta para siempre.
        if (_isHeld(e) || _isInvalid(e)) done.add(o.id);
      } catch (_) {
        break; // sin señal
      }
    }
    if (done.isEmpty) return;
    // Se vuelve a leer: pudo entrar otro mientras se avisaba.
    await _put('rejected', [
      for (final o in rejected) (o..reported = o.reported || done.contains(o.id)).toJson(),
    ]);
    final q = [for (final o in outbox) o..reported = o.reported || done.contains(o.id)];
    // Entró justo mientras se avisaba: el aviso ya sobra.
    final there = {for (final o in [...q, ...rejected]) o.id};
    await _saveOutbox([...q, for (final o in list) if (done.contains(o.id) && !there.contains(o.id)) _savedNotice(o)]);
  }

  bool _failedTooLong(GuardOp o) =>
      o.failingSince != null && (o.reported || DateTime.now().difference(o.failingSince!).abs() >= kFailingTooLong);

  /// [op] entró después de avisar que no se podía guardar: el servidor cierra ese aviso con la hora. Va por la cola: si se corta la
  /// señal justo ahí, no se pierde.
  GuardOp _savedNotice(GuardOp op) {
    final at = DateTime.now();
    return GuardOp(id: newId(), kind: 'op_saved', label: 'Se guardó: ${op.label}', at: at,
        params: {'p_id': op.id, 'p_saved_at': at.toUtc().toIso8601String()});
  }

  // ── Latido del teléfono (cada 3 min en turno). No va en la cola de registros: no se muestra como "pendiente"
  // ni impide cerrar sesión. Solo se guarda el último (los viejos ya no sirven); el id evita duplicados.
  Map<String, dynamic>? get pendingBeat {
    final raw = _p.getString(_k('beat'));
    if (raw == null) return null;
    try {
      return Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } catch (_) {
      return null;
    }
  }

  Future<void> setPendingBeat(Map<String, dynamic> b) => _put('beat', b);

  /// Envía el último latido guardado. Sin señal queda para el próximo intento.
  Future<void> flushBeat() async {
    final b = pendingBeat;
    if (b == null) return;
    try {
      // Con límite: si la red se cuelga (cambio de wifi a datos), el envío no deja "ocupado" el latido para siempre.
      final r = await supabase.rpc('guard_beat', params: b).timeout(const Duration(seconds: 15));
      await _p.remove(_k('beat'));
      DutyPhone.apply(r); // de turno en otro teléfono: el servidor no lo cuenta y la pantalla lo dice
    } on PostgrestException catch (e) {
      // El servidor lo rechazó (no es un problema de señal): no tiene caso reintentarlo.
      if (_isHeld(e) || _isInvalid(e)) await _p.remove(_k('beat'));
    } catch (_) {
      // Sin señal: se reintenta.
    }
  }

  Future<void> enqueue(GuardOp op) async {
    final l = outbox..add(op);
    await _saveOutbox(l);
    // Cada registro del guarda lleva su evidencia de ubicación (precisión y GPS falso), por la misma cola.
    final kind = _evidenceKinds[op.kind];
    if (kind != null) unawaited(_attachPlace(op, kind));
  }

  /// Registro del guarda -> tipo de evidencia que entiende el servidor.
  static const _evidenceKinds = {
    'entry': 'entry',
    'exit': 'exit',
    'verification': 'verification',
    'handover': 'handover',
    'rotate': 'handover',
    'log': 'log',
    'incident': 'incident',
    'report': 'report',
  };

  /// Lee la ubicación en segundo plano y la pone en la cola como evidencia del registro. Nunca estorba al guarda.
  Future<void> _attachPlace(GuardOp op, String kind) async {
    try {
      final pos = await readPlace(limit: const Duration(seconds: 6), quiet: true);
      await enqueueEvidence(kind, op.id, op.params['p_site_id'] ?? op.params['_site'], pos, op.at);
    } catch (e, st) {
      // La evidencia es un extra: si falla, el registro ya está en la cola y sale igual.
      ErrorReporter.report(e, st, area: 'evidencia');
    }
  }

  Future<void> enqueueEvidence(String kind, String refId, Object? siteId, Place pos, DateTime at) async {
    final id = newId();
    final l = outbox
      ..add(GuardOp(
        id: id,
        kind: 'evidence',
        label: 'Ubicación de $kind',
        at: at,
        params: {
          'p_id': id,
          'p_kind': kind,
          'p_ref_id': refId,
          'p_site_id': siteId is String ? siteId : null,
          'p_lat': pos.lat,
          'p_lng': pos.lng,
          'p_accuracy_m': pos.accuracyM,
          'p_is_mocked': pos.mocked,
          'p_happened_at': at.toUtc().toIso8601String(),
        },
      ));
    await _saveOutbox(l);
  }

  /// Qué sale primero de la cola: un PÁNICO pendiente va antes que cualquier otro registro, aunque se haya
  /// guardado después. Antes salía en orden de llegada: un registro trabado (o lento) dejaba el pánico atrás.
  /// El pánico del guarda normalmente ni pasa por aquí (carril propio del teléfono, `PanicLane`); esta cola es su
  /// respaldo cuando el teléfono no tiene carril.
  @visibleForTesting
  static GuardOp nextToSend(Iterable<GuardOp> pending) =>
      pending.firstWhere((o) => o.kind == 'panic', orElse: () => pending.first);

  /// Envía en orden lo pendiente. Si no hay señal, se detiene y lo intenta después.
  /// Un registro sin permiso o fuera de regla (por ejemplo, el guarda ya no está asignado) NO se descarta:
  /// queda retenido en la cola, junto con lo que depende de él, y los demás siguen saliendo.
  /// Solo se aparta lo que nunca podrá entrar (datos inválidos o repetidos). Un pánico nunca se aparta.
  Future<SyncResult> sync() async {
    if (_syncing) return SyncResult(sent: 0, pending: outbox.length);
    if (outbox.isEmpty) return const SyncResult(sent: 0, pending: 0);
    _syncing = true;
    var sent = 0;
    var bad = 0;
    final waiting = <String>{}; // ids que en esta pasada no salieron
    var dutyStuck = false; // el servidor falló con un inicio o un relevo: los que siguen esperan su turno
    try {
      // Después de horas sin señal la sesión vence: se renueva antes de enviar, para que el servidor
      // no rechace (ni se pierda) nada por eso.
      final session = supabase.auth.currentSession;
      // Sin sesión (o sin poder renovarla: clave cambiada) lo demás espera, pero el PÁNICO sale con la llave de pánico.
      if (session == null) {
        final n = _went(await sendPanicsByTicket());
        return SyncResult(sent: n, pending: outbox.length, online: n > 0 ? true : null);
      }
      if (session.isExpired) {
        try {
          await supabase.auth.refreshSession();
        } catch (_) {
          final n = _went(await sendPanicsByTicket());
          return SyncResult(sent: n, pending: outbox.length, online: n > 0 ? true : false);
        }
      }
      while (true) {
        final q = outbox;
        final next = q.where((o) => !waiting.contains(o.id));
        if (next.isEmpty) {
          return SyncResult(sent: sent, pending: q.length, online: sent > 0 || bad > 0 || waiting.isNotEmpty ? true : null, rejected: bad);
        }
        final op = nextToSend(next);
        if (_dependsOn(op, waiting) || dutyStuck && _dutyKinds.contains(op.kind) || _waitsForPost(op, q, waiting)) {
          waiting.add(op.id);
          continue;
        }
        try {
          results[op.id] = await _send(op);
          sentKinds.add(op.kind);
          if (_patrolKinds.contains(op.kind)) unawaited(NativeAlarm.trackNow());
          if (op.kind == 'verification' || op.kind == 'handover') await _dropSuperseded(op);
          if (op.kind == 'handover' || op.kind == 'rotate') await _dropOldMoves(op);
          if (op.kind == 'panic') unawaited(PanicLane.markSent(op.id)); // su notificación deja de decir que falta
          if (op.kind == 'rotate') await _followMove(op, accepted: true);
          // Se vuelve a leer: pudo entrar algo mientras se enviaba.
          final left = outbox.where((o) => o.id != op.id).toList();
          await _saveOutbox([...left, if (_failedTooLong(op)) _savedNotice(op)]);
          sent++;
          if (op.kind == 'entry' || op.kind == 'gate_entry') await _markSynced(op);
        } on PostgrestException catch (e) {
          // Boleto vencido o rechazado (sesión cerrada): el pánico no espera a que el guarda vuelva a entrar.
          if (op.kind == 'panic' && _isAuthFailure(e)) {
            final byTicket = (await sendPanicByTicket(op)).result;
            if (byTicket == TicketResult.sent) sent++;
            if (byTicket == TicketResult.refused) bad++;
            if (byTicket == TicketResult.sent || byTicket == TicketResult.refused) continue; // ya no está en la cola
          }
          // Rechazo definitivo (p. ej. se presionó con la cuenta desactivada): no se reintenta nunca, se le muestra
          // al guarda como no enviado. Sin esto quedaba retenido y sonaba al reactivar la cuenta días después.
          if (op.kind == 'panic' && panicRefusedForever(e.code)) {
            await _refusePanic(op, e.message);
            bad++;
            continue;
          }
          final panic = op.kind == 'panic' || op.kind == 'panic_cancel';
          if (panic || _isHeld(e)) {
            // "No autorizado" puede ser que la empresa desactivó la cuenta o cambió la clave: se pregunta al servidor
            // si la sesión sigue viva (si no, SessionGuard la cierra en este teléfono; la cola queda guardada).
            if (e.code == '42501') unawaited(SessionGuard.verify(role: AppRole.guard));
            await _hold(op, e.message);
            waiting.add(op.id);
            continue;
          }
          if (_isInvalid(e)) {
            await _reject(op, e.message);
            bad++;
            continue;
          }
          // El servidor contestó, y lo que falló es este registro: no es falta de señal. Sigue por enviar y se reintenta en la
          // próxima pasada; los demás salen. Antes cualquier error desconocido se tomaba por "sin señal" y paraba toda la cola.
          // No es un "no se acepta": una falla del servidor no le quita al guarda el turno ni el puesto que acaba de registrar.
          if (failedOnlyThis(e.code)) {
            await _markFailing(op, e);
            waiting.add(op.id);
            // La entrega que quedó de un cambio que no entró no detiene a nadie: es de un puesto que ya dejó.
            dutyStuck |= op.kind == 'verification' || op.kind == 'handover' && op.params['_left'] != true;
            continue;
          }
          return SyncResult(sent: sent, pending: q.length, online: false, rejected: bad);
        } on StorageException catch (e) {
          final m = e.message.toLowerCase();
          final authProblem = m.contains('jwt') || m.contains('token') || m.contains('expired') || e.statusCode == '401';
          if (!authProblem && e.statusCode == '403') {
            await _hold(op, 'La foto no se pudo subir: ${e.message}');
            waiting.add(op.id);
            continue;
          }
          if (!authProblem && const {'400', '413', '415'}.contains(e.statusCode)) {
            await _reject(op, 'La foto no se pudo subir: ${e.message}');
            bad++;
            continue;
          }
          return SyncResult(sent: sent, pending: q.length, online: false, rejected: bad);
        } on _PhotoGone {
          await _reject(op, 'La foto ya no estaba en el teléfono.');
          bad++;
          continue;
        } catch (e, st) {
          ErrorReporter.reportUnlessOffline(e, st, area: 'cola:${op.kind}');
          return SyncResult(sent: sent, pending: q.length, online: false, rejected: bad);
        }
      }
    } finally {
      _syncing = false;
    }
  }

  Future<void> _reject(GuardOp op, String why) async {
    if (op.kind == 'rotate') await _followMove(op, accepted: false);
    final q = outbox..removeWhere((o) => o.id == op.id);
    await _saveOutbox(q);
    if (_internalKinds.contains(op.kind)) return; // un extra rechazado no se le muestra al guarda
    op.error = why;
    if (op.failingSince != null) op.reported = false; // se avisó que se seguía intentando: ahora se avisa que no se aceptó
    await _put('rejected', [...rejected.map((r) => r.toJson()), op.toJson()]);
    final local = op.params['local_path'];
    if ((op.kind == 'photo' || op.kind == 'report' || op.kind == 'log_photo' || op.kind == 'verif_photo' ||
            op.kind == 'patrol_photo') &&
        local is String) {
      await deletePhoto(local);
    }
    if (op.kind == 'log') {
      // Si el reporte se rechaza, su foto no se sube (quedaría huérfana).
      final photos = q.where((o) => o.kind == 'log_photo' && o.params['p_log_id'] == op.id).toList();
      if (photos.isNotEmpty) {
        q.removeWhere((o) => o.kind == 'log_photo' && o.params['p_log_id'] == op.id);
        await _saveOutbox(q);
        for (final ph in photos) {
          final path = ph.params['local_path'];
          if (path is String) await deletePhoto(path);
        }
      }
    }
    if (op.kind == 'verification') {
      // Si el inicio de turno se rechaza, su selfie no se sube (quedaría huérfana).
      final photos = q.where((o) => o.kind == 'verif_photo' && o.params['p_verification_id'] == op.id).toList();
      if (photos.isNotEmpty) {
        q.removeWhere((o) => o.kind == 'verif_photo' && o.params['p_verification_id'] == op.id);
        await _saveOutbox(q);
        for (final ph in photos) {
          final path = ph.params['local_path'];
          if (path is String) await deletePhoto(path);
        }
      }
    }
    if (op.kind == 'entry' || op.kind == 'gate_entry') {
      // Un ingreso rechazado no se queda en "dentro" y su foto no se sube (quedaría huérfana).
      final site = op.params['p_site_id'] ?? op.params['_site'];
      if (site is String) await removeInside(site, op.id);
      final photos = q.where((o) => o.kind == 'photo' && o.params['entry_id'] == op.id).toList();
      if (photos.isNotEmpty) {
        q.removeWhere((o) => o.kind == 'photo' && o.params['entry_id'] == op.id);
        await _saveOutbox(q);
        for (final ph in photos) {
          final path = ph.params['local_path'];
          if (path is String) await deletePhoto(path);
        }
      }
    }
  }

  /// El servidor no reconoce el boleto (vencido, sesión cerrada).
  bool _isAuthFailure(PostgrestException e) =>
      e.code == 'PGRST301' || e.code == 'PGRST302' || e.code == 'PGRST303' || e.code == '401' ||
      e.message.toLowerCase().contains('jwt');

  /// Pánicos de la cola enviados con la llave de pánico (sin sesión): qué pasó con cada uno. Salen de la cola el que entró y el que
  /// el servidor no aceptará nunca; los demás se vuelven a intentar.
  Future<Map<String, TicketAnswer>> sendPanicsByTicket() async =>
      {for (final op in outbox.where((o) => o.kind == 'panic').toList()) op.id: await sendPanicByTicket(op)};

  static int _went(Map<String, TicketAnswer> r) => r.values.where((a) => a.result == TicketResult.sent).length;

  /// Uno solo, ya: el que se acaba de apretar no espera a que termine el intento de otro.
  Future<TicketAnswer> sendPanicByTicket(GuardOp op) async {
    final a = await PanicTicket.send(uid, op.params);
    if (a.result == TicketResult.sent) {
      await _saveOutbox(outbox..removeWhere((o) => o.id == op.id));
      unawaited(PanicLane.markSent(op.id));
      sentKinds.add(op.kind);
    }
    if (a.result == TicketResult.refused) await _refusePanic(op, a.message);
    return a;
  }

  Future<void> _refusePanic(GuardOp op, String why) async {
    unawaited(PanicLane.markRefused(op.id, why));
    await _reject(op, why);
  }

  /// La primera vez queda en "Fallos de la app" (una vez por registro, no en cada reintento).
  Future<void> _markFailing(GuardOp op, PostgrestException e) async {
    final q = outbox;
    final i = q.indexWhere((o) => o.id == op.id);
    if (i < 0 || q[i].failingSince != null) return;
    ErrorReporter.report(StateError('el servidor falló con un registro: ${e.code} ${e.message}'), StackTrace.current, area: 'cola:${op.kind}');
    q[i].failingSince = DateTime.now();
    await _saveOutbox(q);
    if (op.kind == 'rotate') askDuty = true;
  }

  /// Un cambio de puesto no entró: hay que preguntarle al servidor qué puesto le tiene, no suponer que sigue en el de antes
  /// (en un cruce ya se lo pudo recibir otro guarda).
  bool askDuty = false;

  static const _patrolKinds = {'patrol_scan', 'patrol_photo'};

  /// Una ronda por zona se cuenta para el puesto que el servidor le tiene al guarda: si el cambio o el relevo hacia ese puesto todavía
  /// no entró, espera. Si saliera antes quedaría como de otra zona. `_post` lo pone la pantalla de rondas (GuardSession.roundPost) y va
  /// vacío donde la ronda no es de un puesto: ahí el servidor la cuenta tenga el puesto que tenga, y no espera a nada (R8 de rondas).
  /// Novedades, fotos, ingresos y pánico no dependen del puesto.
  static bool _waitsForPost(GuardOp op, List<GuardOp> q, Set<String> waiting) {
    final post = op.params['_post'];
    return post != null && _patrolKinds.contains(op.kind) && q.any((o) => waiting.contains(o.id) &&
        (o.kind == 'rotate' && o.params['p_to_post'] == post ||
            o.kind == 'handover' && o.params['p_kind'] == 'reception' && o.params['p_post_id'] == post));
  }

  /// Inicio de turno y movimientos de puesto: el orden importa (recibir exige haber iniciado; entregar, haber recibido).
  static const _dutyKinds = {'verification', 'handover', 'rotate'};

  /// El teléfono sigue lo que el servidor contestó a un "Cambiar de puesto": aceptado, está en el nuevo; no aceptado, vuelve al que
  /// tenía y se le pregunta al servidor si todavía es suyo ([askDuty]). Vale también si la respuesta llega mucho después, y si un
  /// cambio retenido por fin entra. Si hay otro movimiento después en la cola, manda ese. El orden es el de la cola, no la hora
  /// del teléfono, que puede atrasarse. Se llama con [op] todavía en la cola.
  Future<void> _followMove(GuardOp op, {required bool accepted}) async {
    if (outbox.reversed.takeWhile((o) => o.id != op.id).any((o) => o.kind == 'handover' || o.kind == 'rotate')) return;
    if (!accepted) askDuty = true;
    final from = op.params['p_from_post'], to = op.params['p_to_post'];
    if (dutyPostId == (accepted ? from : to)) await setDuty((accepted ? to : from) as String?, keepSince: true);
  }

  /// Entró un movimiento de puesto posterior a un cambio que no había podido entrar: ese cambio ya no se reintenta, porque si
  /// entrara después lo devolvería a un puesto que ya dejó. Queda avisado al supervisor como no aceptado.
  /// Si lo que entró es una entrega (se va) y el servidor todavía le tiene el puesto de antes, ese también se entrega, con la
  /// revisión que hizo al cambiarse: si no, quedaría solo y nadie lo sabría. Se llama con [op] todavía en la cola.
  Future<void> _dropOldMoves(GuardOp op) async {
    final duty = context?['duty'];
    for (final o in outbox.takeWhile((o) => o.id != op.id).toList()) {
      if (o.kind == 'handover' && o.params['_left'] == true) await _saveOutbox(outbox..removeWhere((x) => x.id == o.id));
      if (o.kind != 'rotate') continue;
      await _reject(o, 'No se pudo registrar a tiempo y después hubo otro movimiento de puesto.');
      final from = o.params['p_from_post'];
      if (op.params['p_kind'] != 'delivery' || from == null || from == op.params['p_post_id'] || duty is! Map || duty['post_id'] != from) continue;
      await _saveOutbox(outbox
        ..add(GuardOp(
          id: newId(),
          kind: 'handover',
          label: 'Entrega del puesto anterior',
          at: o.at,
          params: {
            'p_client_id': o.params['p_client_id'],
            'p_post_id': from,
            'p_kind': 'delivery',
            'p_items': o.params['p_from_items'],
            'p_shift_id': o.params['p_shift_id'],
            'p_happened_at': o.params['p_happened_at'],
            '_clock': o.params['_clock'],
            '_left': true,
          },
        )));
    }
  }

  /// ¿El servidor está bien y lo que no pasa es este registro? No lo es cuando está caído, saturado o en mantenimiento, ni cuando
  /// el boleto venció: ahí fallarían todos igual, y se para hasta la próxima pasada.
  @visibleForTesting
  static bool failedOnlyThis(String? code) {
    if (code == null) return false;
    if (code.startsWith('PGRST')) return !code.startsWith('PGRST0') && !code.startsWith('PGRST3');
    if (!RegExp(r'^[0-9A-Z]{5}$').hasMatch(code)) return false; // 502, 504… : ni siquiera contestó la base
    // Conexión, solo lectura, sin recursos, consulta cancelada o apagándose, disco. Un choque entre dos a la vez (40P01) sí es solo de este.
    return !const {'08', '25', '53', '57', '58'}.contains(code.substring(0, 2));
  }

  /// Sin permiso o fuera de regla: puede cambiar (reactivan al guarda, lo asignan, prenden el módulo).
  bool _isHeld(PostgrestException e) => const {'42501', 'P0001'}.contains(e.code);

  /// El dato en sí nunca va a entrar.
  bool _isInvalid(PostgrestException e) => const {'22023', '23505', '23503', '23514', '22P02'}.contains(e.code);

  /// Registros que apuntan a otro: la foto a su ingreso, la salida al ingreso, la evidencia a su registro.
  static const _refKeys = ['entry_id', 'p_log_id', 'p_ref_id', 'p_id', 'p_panic_id'];
  bool _dependsOn(GuardOp op, Set<String> ids) =>
      _refKeys.any((k) => op.params[k] != op.id && ids.contains(op.params[k]));

  Future<void> _hold(GuardOp op, String why) async {
    final q = outbox;
    final i = q.indexWhere((o) => o.id == op.id);
    if (i < 0) return;
    // La primera vez se anota en nuestra base para que alguien lo revise.
    if (q[i].error == null) ErrorReporter.report(StateError('registro retenido: $why'), StackTrace.current, area: 'cola:${op.kind}');
    q[i].error = why;
    await _saveOutbox(q);
    if (op.kind == 'rotate') await _followMove(op, accepted: false);
  }

  Future<void> _markSynced(GuardOp op) async {
    final site = (op.params['p_site_id'] ?? op.params['_site']) as String?;
    if (site == null) return;
    final l = inside(site);
    final i = l.indexWhere((e) => e.id == op.id);
    if (i < 0) return;
    final e = l[i];
    l[i] = InsideEntry(
      id: e.id,
      kind: e.kind,
      enteredAt: e.enteredAt,
      plate: e.plate,
      personName: e.personName,
      docKind: e.docKind,
      docLast4: e.docLast4,
      companyName: e.companyName,
      destination: e.destination,
    );
    await setInside(site, l);
  }

  /// Va con lo que pasó desde el toque: con eso el servidor sabe a qué hora fue aunque el reloj del teléfono estuviera mal.
  Future<dynamic> _sendWithClock(String fn, GuardOp op) async => supabase.rpc(fn, params: {
        for (final e in op.params.entries) if (!e.key.startsWith('_')) e.key: e.value,
        'p_clock': await PhoneClock.toSend((op.params['_clock'] as Map?)?.cast<String, dynamic>()),
      });

  Future<dynamic> _send(GuardOp op) {
    switch (op.kind) {
      case 'verification':
        return _sendWithClock('record_verification', op);
      case 'handover':
        return _sendWithClock('record_handover', op);
      case 'rotate':
        return _sendWithClock('rotate_post', op);
      case 'no_entry':
        return _sendWithClock('guard_no_entry', op);
      case 'entry':
        return supabase.rpc('register_entry', params: op.params);
      case 'exit':
        return supabase.rpc('register_exit', params: op.params);
      case 'log':
        return supabase.rpc('add_log_entry', params: op.params);
      case 'panic':
        return supabase.rpc('trigger_panic', params: op.params);
      case 'panic_cancel':
        return supabase.rpc('panic_guard_cancel', params: op.params);
      case 'evidence':
        return supabase.rpc('record_location_evidence', params: op.params);
      case 'photo':
        return _sendPhoto(op);
      case 'log_photo':
        return _sendLogPhoto(op);
      case 'verif_photo':
        return _sendVerifPhoto(op);
      case 'incident':
        return supabase.rpc('submit_incident_report', params: op.params);
      case 'gate_entry':
        return supabase.rpc('gate_register_entry', params: _rpcParams(op));
      case 'gate_exit':
        return supabase.rpc('gate_register_exit', params: _rpcParams(op));
      case 'report':
        return _sendReport(op);
      case 'report_cannot':
        return supabase.rpc('photo_cannot_leave', params: op.params);
      case 'alert_reply':
        return supabase.rpc('alert_reply', params: op.params);
      case 'fault_reply':
        return supabase.rpc('fault_reply', params: op.params);
      case 'return_answer':
        return supabase.rpc('guard_return_answer', params: op.params);
      case 'consequence_answer':
        return supabase.rpc('case_consequence_answer', params: op.params);
      case 'patrol_scan':
        return supabase.rpc('patrol_scan', params: _rpcParams(op));
      case 'patrol_photo':
        return _sendPatrolPhoto(op);
      case 'op_saved':
        return supabase.rpc('report_op_saved', params: op.params);
      case 'clock_jump':
        return supabase.rpc('report_clock_jump', params: op.params);
    }
    throw StateError('registro desconocido: ${op.kind}');
  }

  /// Parámetros para el servidor: sin las claves locales (las que empiezan con "_").
  Map<String, dynamic> _rpcParams(GuardOp op) =>
      {for (final e in op.params.entries) if (!e.key.startsWith('_')) e.key: e.value};

  /// Sube la foto del documento y anota su ruta en el ingreso. Después la borra del teléfono.
  Future<bool> _sendPhoto(GuardOp op) async {
    final local = op.params['local_path'] as String;
    final path = op.params['path'] as String;
    final bytes = await readPhoto(local);
    if (bytes == null) throw const _PhotoGone();
    try {
      await supabase.storage.from('visitor_docs').uploadBinary(
            path,
            bytes,
            fileOptions: const FileOptions(contentType: 'image/jpeg'),
          );
    } on StorageException catch (e) {
      // Ya estaba arriba (se cortó la señal justo después de subirla): sigue normal.
      final duplicate = e.statusCode == '409' || e.message.toLowerCase().contains('exists');
      if (!duplicate) rethrow;
    }
    await supabase.rpc((op.params['rpc'] as String?) ?? 'set_entry_photo',
        params: {'p_entry_id': op.params['entry_id'], 'p_path': path});
    await deletePhoto(local);
    return true;
  }

  /// Foto de un incidente de la bitácora: sube la foto y la liga al reporte (set_log_photo).
  Future<bool> _sendLogPhoto(GuardOp op) async {
    final local = op.params['local_path'] as String;
    final path = op.params['path'] as String;
    final bytes = await readPhoto(local);
    if (bytes == null) throw const _PhotoGone();
    try {
      await supabase.storage.from('incident_photos').uploadBinary(
            path,
            bytes,
            fileOptions: const FileOptions(contentType: 'image/jpeg'),
          );
    } on StorageException catch (e) {
      // Ya estaba arriba (se cortó la señal justo después de subirla): sigue normal.
      final duplicate = e.statusCode == '409' || e.message.toLowerCase().contains('exists');
      if (!duplicate) rethrow;
    }
    await supabase.rpc('set_log_photo', params: {'p_log_id': op.params['p_log_id'], 'p_path': path});
    await deletePhoto(local);
    return true;
  }

  /// Selfie de un inicio de turno sin GPS: va después del inicio (la cola envía en orden) y se sube al bucket privado de
  /// fotos de incidente, en la ruta que el servidor ya anotó en el inicio de turno. El servidor solo la acepta del dueño.
  Future<bool> _sendVerifPhoto(GuardOp op) async {
    final local = op.params['local_path'] as String;
    final path = op.params['path'] as String;
    final bytes = await readPhoto(local);
    if (bytes == null) throw const _PhotoGone();
    try {
      await supabase.storage.from('incident_photos').uploadBinary(
            path,
            bytes,
            fileOptions: const FileOptions(contentType: 'image/jpeg'),
          );
    } on StorageException catch (e) {
      // Ya estaba arriba (se cortó la señal justo después de subirla): sigue normal.
      final duplicate = e.statusCode == '409' || e.message.toLowerCase().contains('exists');
      if (!duplicate) rethrow;
    }
    await deletePhoto(local);
    return true;
  }

  /// Reporte de punto con foto: sube la foto y después avisa al servidor (photo_submit).
  /// Si la foto ya estaba arriba (se cortó la señal), sigue; el servidor no duplica.
  Future<dynamic> _sendReport(GuardOp op) async {
    final local = op.params['local_path'] as String;
    final path = op.params['path'] as String;
    final bytes = await readPhoto(local);
    if (bytes == null) throw const _PhotoGone();
    try {
      await supabase.storage.from('photo_reports').uploadBinary(
            path,
            bytes,
            fileOptions: const FileOptions(contentType: 'image/jpeg'),
          );
    } on StorageException catch (e) {
      final m = e.message.toLowerCase();
      final duplicate = e.statusCode == '409' || m.contains('exists') || m.contains('duplicate');
      // 403 al reintentar: el aviso ya quedó hecho en el servidor. photo_submit lo confirma o lo rechaza.
      if (!duplicate && e.statusCode != '403') rethrow;
    }
    final r = await supabase.rpc('photo_submit', params: {
      'p_task': op.params['p_task'],
      'p_lat': op.params['p_lat'],
      'p_lng': op.params['p_lng'],
      'p_issue': op.params['p_issue'],
      'p_happened_at': op.params['p_happened_at'],
    });
    await deletePhoto(local);
    return r;
  }
}

extension on GuardStore {
  /// Ronda con foto: sube la foto (bucket privado patrol_photos) y después la registra (patrol_photo).
  /// Si ya estaba arriba (se cortó la señal), sigue; el servidor no duplica (mismo id).
  Future<dynamic> _sendPatrolPhoto(GuardOp op) async {
    final local = op.params['local_path'] as String;
    final path = op.params['path'] as String;
    final bytes = await readPhoto(local);
    if (bytes == null) throw const _PhotoGone();
    try {
      await supabase.storage.from('patrol_photos').uploadBinary(
            path,
            bytes,
            fileOptions: const FileOptions(contentType: 'image/jpeg'),
          );
    } on StorageException catch (e) {
      final m = e.message.toLowerCase();
      final duplicate = e.statusCode == '409' || m.contains('exists') || m.contains('duplicate');
      // 403 al reintentar: la foto ya quedó registrada en el servidor. patrol_photo responde "duplicate".
      if (!duplicate && e.statusCode != '403') rethrow;
    }
    final r = await supabase.rpc('patrol_photo', params: {
      for (final e in op.params.entries)
        if (e.key.startsWith('p_')) e.key: e.value,
    });
    await deletePhoto(local);
    return r;
  }
}

class _PhotoGone implements Exception {
  const _PhotoGone();
}
