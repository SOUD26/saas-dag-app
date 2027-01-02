import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../auth/session_guard.dart';
import '../../errors/error_reporter.dart';
import '../../models/profile.dart' show AppRole;
import '../../notebook/notebook.dart';
import '../../panic/panic_lane.dart' show PanicLane, panicRefusedForever;
import '../../panic/panic_ticket.dart';
import '../../place.dart';
import '../../supabase.dart';
import 'duty_phone.dart';
import 'readers.dart' show newId;

/// Un pánico, o su "fue un error", que espera en la cola de la app.
class GuardOp {
  GuardOp({required this.id, required this.kind, required this.params, required this.label, required this.at, this.error, this.reported = false});

  final String id; // mismo id que viaja al servidor: si llega dos veces, no se duplica
  final String kind; // panic | panic_cancel
  final Map<String, dynamic> params; // parámetros de la función del servidor
  final String label;
  final DateTime at;

  /// Por qué el servidor no lo aceptará nunca.
  String? error;

  /// De eso ya quedó aviso en el servidor.
  final bool reported;

  Map<String, dynamic> toJson() =>
      {'id': id, 'kind': kind, 'params': params, 'label': label, 'at': at.toIso8601String(), 'error': error, 'reported': reported};

  static GuardOp fromJson(Map<String, dynamic> j) => GuardOp(
        id: j['id'] as String,
        kind: j['kind'] as String,
        params: Map<String, dynamic>.from(j['params'] as Map),
        label: (j['label'] as String?) ?? '',
        at: DateTime.parse(j['at'] as String),
        error: j['error'] as String?,
        reported: j['reported'] == true,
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

/// Lo que el teléfono guarda para que el guarda trabaje sin señal. Todo va por usuario: si en el
/// teléfono del sitio entra otro guarda, no ve ni envía lo del anterior.
class GuardStore {
  GuardStore._(this._p, this.uid, this.book);

  final SharedPreferences _p;
  final String uid;

  /// Lo anotado que espera al servidor.
  final Notebook book;

  /// De quién es en el cuaderno. Lo demás de la garita se guarda aparte, con su propio nombre.
  String get person => uid.replaceFirst('gate:', '');

  static Future<GuardStore> open(String uid) async => GuardStore._(await SharedPreferences.getInstance(), uid, await Notebook.open());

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

  /// Le aplicaron el inicio que había quedado por revisar: en qué puesto y desde cuándo está. Queda hasta que lo lee.
  ({String post, DateTime since})? get startApplied => switch (_map('start_applied')) {
        {'post': final String post, 'since': final String since} => (post: post, since: DateTime.parse(since).toLocal()),
        _ => null,
      };
  Future<void> setStartApplied(String? post, DateTime since) async =>
      post == null ? await _p.remove(_k('start_applied')) : await _put('start_applied', {'post': post, 'since': since.toUtc().toIso8601String()});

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
      await _p.remove(_k('start_applied'));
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
      for (final n in book.pendingOf(person))
        if (n.kind == 'exit') n.data['p_id'] as String,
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

  // ───── Lo que el guarda anota ─────

  /// Guarda en el cuaderno lo que esta persona acaba de hacer; lo manda el cartero. Lanza [NotSaved] si el teléfono está lleno.
  Future<Note> note({
    required String kind,
    required String label,
    required Map<String, dynamic> data,
    String? id,
    DateTime? at,
    Object? site,
    String? photo,
    Attached? attached,
  }) async {
    final n = await book.add(
        person: person, kind: kind, label: label, data: data, id: id, at: at, site: site, photo: photo, attached: attached, goodAt: serverSeenAt);
    // Cada registro del guarda lleva su evidencia de ubicación (precisión y GPS falso).
    final evidence = _evidenceKinds[kind];
    if (evidence != null) unawaited(_attachPlace(n, evidence));
    return n;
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

  /// Lee la ubicación en segundo plano y la guarda como evidencia del registro. Nunca estorba al guarda.
  Future<void> _attachPlace(Note n, String kind) async {
    try {
      await noteEvidence(kind, n.id, n.site, await readPlace(limit: const Duration(seconds: 6), quiet: true), n.at);
    } catch (e, st) {
      // La evidencia es un extra: si falla, el registro ya está guardado y sale igual.
      ErrorReporter.report(e, st, area: 'evidencia');
    }
  }

  Future<void> noteEvidence(String kind, String refId, String? siteId, Place pos, DateTime at) async {
    final id = newId();
    await book.add(person: person, kind: 'evidence', label: 'Ubicación', id: id, at: at, site: siteId, goodAt: serverSeenAt, data: {
      'p_id': id,
      'p_kind': kind,
      'p_ref_id': refId,
      'p_site_id': siteId,
      'p_lat': pos.lat,
      'p_lng': pos.lng,
      'p_accuracy_m': pos.accuracyM,
      'p_is_mocked': pos.mocked,
    });
  }

  /// Lo suyo que falta por subir, sin lo que solo acompaña a otro registro.
  List<Note> get pendingNotes => [for (final n in book.pendingOf(person)) if (!n.silent) n];

  /// Lo que el servidor contestó de un ingreso cambia la lista de quién está dentro.
  Future<void> followEntry(Note n) async {
    final site = n.site;
    if (site == null || n.kind != 'entry' && n.kind != 'gate_entry') return;
    if (n.end?.answer == NoteAnswer.refused) return removeInside(site, n.id);
    if (n.end?.answer != NoteAnswer.applied) return;
    final l = inside(site), i = l.indexWhere((e) => e.id == n.id);
    if (i < 0) return;
    l[i] = InsideEntry.fromJson({...l[i].toJson(), 'synced': true});
    await setInside(site, l);
  }

  // ───── Cola del pánico ─────
  // Solo el pánico y su "fue un error", cuando el teléfono no tiene carril propio (`PanicLane`): no esperan nada de lo demás.

  static const _panicKinds = {'panic', 'panic_cancel'};

  /// La lista guardada entera: recién actualizada la app trae también lo que va a pasar al cuaderno (`OldNotebooks`), y no se toca.
  List<GuardOp> get _queue => [for (final j in _list('outbox')) GuardOp.fromJson(j)];
  Future<void> _saveQueue(List<GuardOp> l) => _put('outbox', [for (final o in l) o.toJson()]);

  List<GuardOp> get panics => _queue.where((o) => _panicKinds.contains(o.kind)).toList();

  /// Este pánico sigue en la cola de la app, sin llegar.
  bool panicWaiting(String id) => panics.any((o) => o.kind == 'panic' && o.id == id);

  /// Los que el servidor no aceptará nunca.
  List<GuardOp> get refusedPanics => [for (final j in _list('rejected')) GuardOp.fromJson(j)].where((o) => o.kind == 'panic').toList();

  Future<void> enqueuePanic(GuardOp op) => _saveQueue(_queue..add(op));

  Future<void> _dropPanic(GuardOp op) => _saveQueue(_queue..removeWhere((o) => o.id == op.id));

  bool _syncing = false;

  /// Intenta los que esperan. Un pánico nunca se descarta: solo sale con un "no" para siempre, que se le muestra.
  Future<void> syncPanics() async {
    if (_syncing || panics.isEmpty && refusedPanics.every((o) => o.reported)) return;
    _syncing = true;
    try {
      // Sin sesión, o sin poder renovarla, sale con la llave de pánico.
      final session = supabase.auth.currentSession;
      var open = session != null;
      if (session?.isExpired ?? false) {
        try {
          await supabase.auth.refreshSession();
        } catch (_) {
          open = false;
        }
      }
      if (!open) {
        await sendPanicsByTicket();
        return;
      }
      // Primero el pánico; su "fue un error" va detrás.
      for (final op in [...panics.where((o) => o.kind == 'panic'), ...panics.where((o) => o.kind != 'panic')]) {
        if (op.kind == 'panic_cancel' && panicWaiting('${op.params['p_id']}')) continue;
        if (!await _trySession(op)) break;
      }
      await _reportRefused();
    } finally {
      _syncing = false;
    }
  }

  /// Uno, con la sesión. false: no hay señal, o el servidor no contesta.
  Future<bool> _trySession(GuardOp op) async {
    try {
      await supabase.rpc(op.kind == 'panic' ? 'trigger_panic' : 'panic_guard_cancel', params: op.params);
      await _dropPanic(op);
      if (op.kind == 'panic') unawaited(PanicLane.markSent(op.id)); // su notificación deja de decir que falta
      return true;
    } on PostgrestException catch (e) {
      if (op.kind == 'panic') {
        // Boleto vencido o rechazado (sesión cerrada): el pánico no espera a que el guarda vuelva a entrar.
        if (_isAuthFailure(e)) {
          await sendPanicByTicket(op);
        } else if (panicRefusedForever(e.code)) {
          // P. ej. se presionó con la cuenta desactivada. Sin esto sonaba al reactivarla días después.
          await _refusePanic(op, e.message);
          return true;
        }
      }
      if (e.code == '42501') unawaited(SessionGuard.verify(role: AppRole.guard));
      ErrorReporter.report(StateError('pánico retenido: ${e.code} ${e.message}'), StackTrace.current, area: 'cola:${op.kind}');
      return true;
    } catch (e, st) {
      ErrorReporter.reportUnlessOffline(e, st, area: 'cola:${op.kind}');
      return false;
    }
  }

  /// El servidor no reconoce el boleto (vencido, sesión cerrada).
  bool _isAuthFailure(PostgrestException e) =>
      e.code == 'PGRST301' || e.code == 'PGRST302' || e.code == 'PGRST303' || e.code == '401' ||
      e.message.toLowerCase().contains('jwt');

  /// Pánicos de la cola enviados con la llave de pánico (sin sesión): qué pasó con cada uno. Salen de la cola el que entró y el que
  /// el servidor no aceptará nunca; los demás se vuelven a intentar.
  Future<Map<String, TicketAnswer>> sendPanicsByTicket() async =>
      {for (final op in panics.where((o) => o.kind == 'panic')) op.id: await sendPanicByTicket(op)};

  /// Uno solo, ya: el que se acaba de apretar no espera a que termine el intento de otro.
  Future<TicketAnswer> sendPanicByTicket(GuardOp op) async {
    final a = await PanicTicket.send(uid, op.params);
    if (a.result == TicketResult.sent) {
      await _dropPanic(op);
      unawaited(PanicLane.markSent(op.id));
    }
    if (a.result == TicketResult.refused) await _refusePanic(op, a.message);
    return a;
  }

  Future<void> _refusePanic(GuardOp op, String why) async {
    unawaited(PanicLane.markRefused(op.id, why));
    await _dropPanic(op);
    await _put('rejected', [..._list('rejected'), (op..error = why).toJson()]);
  }

  /// Un pánico que no se aceptó queda avisado en el servidor; sin señal se repite después.
  Future<void> _reportRefused() async {
    for (final o in refusedPanics.where((o) => !o.reported)) {
      final site = o.params['p_site_id'];
      try {
        await supabase.rpc('report_rejected_op', params: {
          'p_id': o.id, 'p_site_id': site is String ? site : null, 'p_kind': o.kind, 'p_label': o.label, 'p_error': o.error,
          'p_happened_at': o.at.toUtc().toIso8601String(), 'p_retrying': false,
        });
      } on PostgrestException catch (e, st) {
        ErrorReporter.report(e, st, area: 'cola:panic'); // ya no está en ese sitio: no hay a quién avisarle
      } catch (_) {
        return; // sin señal
      }
      await _put('rejected', [for (final j in _list('rejected')) j['id'] == o.id ? {...j, 'reported': true} : j]);
    }
  }

  /// El guarda ya los leyó.
  Future<void> clearRefusedPanics() => _put('rejected', [for (final j in _list('rejected')) if (j['kind'] != 'panic' || j['reported'] != true) j]);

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
      if (const {'42501', 'P0001', '22023', '23505', '23503', '23514', '22P02'}.contains(e.code)) await _p.remove(_k('beat'));
    } catch (_) {
      // Sin señal: se reintenta.
    }
  }
}
