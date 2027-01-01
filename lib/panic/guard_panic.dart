import 'dart:async';

import 'package:flutter/foundation.dart';

import '../auth/session_guard.dart';
import '../errors/error_reporter.dart';
import '../place.dart';
import '../screens/guard/guard_store.dart';
import '../screens/guard/readers.dart' show newId;
import 'emergency_calls.dart' show EmergencyNumber;
import 'panic_lane.dart';
import 'panic_sms.dart';
import 'panic_ticket.dart';

/// Arma el pánico de un guarda y lo entrega al CARRIL PROPIO del teléfono (servicio de Android con la llave del teléfono): no espera
/// en la cola de registros, no necesita sesión ni sitio elegido, y sigue aunque la app se cierre. Lo usan su pantalla y, si el
/// servidor le cerró la sesión con un turno sin entregar, la de entrar.
/// [onLane] = false: este teléfono no tiene carril (web, o todavía sin llave) y lo manda quien llama, con esos [params].
Future<({bool onLane, Map<String, dynamic> params})> fireGuardPanic({
  required GuardStore store,
  required String id,
  required Place pos,
  required DateTime pressedAt,
  required String? siteId,
  required String? siteName,
  required String? postId,
  required String senderName,
  required String? senderPhone,
  required bool noSession,
}) async {
  final info = await PanicLane.remembered(store.uid);
  // Sin sitio elegido el pánico sale igual: el servidor lo pone en el sitio del guarda (`panic_site_for`).
  final site = siteId ?? info['site_id'] as String?;
  final params = <String, dynamic>{
    'p_id': id,
    'p_site_id': site,
    'p_post_id': postId,
    'p_lat': pos.lat,
    'p_lng': pos.lng,
    'p_happened_at': pressedAt.toUtc().toIso8601String(),
  };
  if (site != null) unawaited(_evidence(store, id, site, pos, pressedAt));
  final onLane = await PanicLane.fire(
    uid: store.uid,
    id: id,
    siteId: site,
    postId: postId,
    pos: pos,
    senderName: senderName,
    senderPhone: senderPhone,
    siteName: panicGuardPlace(chosen: siteName, info: info),
    noSession: noSession,
  );
  return (onLane: onLane, params: params);
}

/// Dónde estaba al apretarlo. Con el teléfono lleno no se guarda, y el pánico sale igual: ya lleva su ubicación.
Future<void> _evidence(GuardStore store, String id, String site, Place pos, DateTime at) async {
  try {
    await store.noteEvidence('panic', id, site, pos, at);
  } catch (e, st) {
    ErrorReporter.report(e, st, area: 'evidencia');
  }
}

/// Los pánicos de un guarda al que el servidor le cerró la sesión, desde la pantalla de entrar: los que ya estaban en la cola y, si
/// [offered], los que apriete ahí. Salen con la llave del teléfono (`PanicTicket`), nunca con la sesión.
class PanicWithoutSession {
  PanicWithoutSession._(this._store, this.offered);

  static const every = Duration(seconds: 10);

  final GuardStore _store;

  /// Se ofrece el SOS: el teléfono tenía un turno sin entregar y tiene la llave de ese guarda. Sin llave no hay botón: no podría
  /// funcionar, y quedan los números de emergencia.
  final bool offered;

  static Future<PanicWithoutSession?> open(EndedSession? e) async {
    if (e == null || !e.guard) return null;
    return PanicWithoutSession._(await GuardStore.open(e.uid!), e.duty && await PanicTicket.tokenFor(e.uid!) != null);
  }

  final Map<String, ValueNotifier<PanicProgress>> _watched = {};
  final List<Timer> _following = [];
  Timer? _retry;
  bool _sending = false, _closed = false;

  /// Manda lo que haya en la cola, y sigue probando mientras quede alguno.
  Future<void> flush() async {
    if (_sending || _closed) return;
    _sending = true;
    try {
      (await _store.sendPanicsByTicket()).forEach(_tell);
    } finally {
      _sending = false;
    }
    if (_closed) return;
    final left = _store.panics.any((o) => o.kind == 'panic');
    if (!left) _retry?.cancel();
    _retry = left ? _retry ?? Timer.periodic(every, (_) => unawaited(flush())) : null;
  }

  void _tell(String id, TicketAnswer a) {
    final p = _watched[id];
    if (p != null && !p.value.received) p.value = _after(p.value, a);
  }

  static PanicProgress _after(PanicProgress p, TicketAnswer a) => switch (a.result) {
        TicketResult.sent => p.copyWith(receivedAt: DateTime.now()),
        TicketResult.refused => p.copyWith(refused: true, serverMessage: a.message),
        TicketResult.keyBad => p.copyWith(keyBad: true),
        TicketResult.retry || TicketResult.noKey => p,
      };

  Map<String, dynamic>? get _site {
    final all = [for (final s in (_store.context?['sites'] as List?) ?? const []) Map<String, dynamic>.from(s as Map)];
    return all.where((s) => s['site_id'] == _store.siteId).firstOrNull ?? (all.length == 1 ? all.first : null);
  }

  Map<dynamic, dynamic>? get _me => _store.context?['guard'] as Map?;

  /// La misma forma que `PanicContext.guardSend`.
  Future<bool> send(String id, Place pos, ValueNotifier<PanicProgress> progress) async {
    progress.value = progress.value.copyWith(noSession: true);
    final start = progress.value.pressedAt;
    final site = _site;
    final fired = await fireGuardPanic(
      store: _store,
      id: id,
      pos: pos,
      pressedAt: start,
      siteId: site?['site_id'] as String?,
      siteName: site?['name'] as String?,
      postId: _store.dutyPostId,
      senderName: (_me?['name'] as String?) ?? 'Guarda',
      senderPhone: _me?['phone'] as String?,
      noSession: true,
    );
    if (fired.onLane) {
      // Sigue solo aunque la app se cierre; aquí solo se cuenta cómo va, mientras algo pueda cambiar.
      final t = PanicLane.follow(id, progress);
      _following.addAll([t, Timer(const Duration(minutes: 15), t.cancel)]);
      if (_closed) t.cancel();
      return true;
    }
    progress.value = progress.value.copyWith(onlyWhileOpen: true); // sin carril, lo intenta la app
    _watched[id] = progress;
    final op = GuardOp(id: id, kind: 'panic', label: 'Pánico', at: start, params: fired.params);
    await _store.enqueuePanic(op);
    // Sale ya, sin esperar a otro que se esté intentando; la pantalla cuenta la respuesta cuando llegue.
    unawaited(_store.sendPanicByTicket(op).then((a) => _tell(id, a)));
    if (!_closed) _retry ??= Timer.periodic(every, (_) => unawaited(flush()));
    return true;
  }

  /// "Fue un error": el pánico sale igual. La nota necesita la sesión, así que espera en la cola a que el guarda entre.
  Future<void> cancel(String id) async {
    unawaited(PanicLane.cancel(id));
    await _store.enqueuePanic(GuardOp(id: newId(), kind: 'panic_cancel', label: 'Pánico: fue un error', at: DateTime.now(), params: {'p_id': id}));
  }

  ({List<EmergencyNumber> local, String? supName, String? supPhone}) info() {
    final site = _site;
    final sup = ((site?['supervisors'] as List?)?.whereType<Map>())?.firstOrNull;
    return (
      local: [for (final n in (site?['emergency'] as List?)?.whereType<Map>() ?? const <Map>[]) EmergencyNumber.fromMap(n)],
      supName: sup?['name'] as String?,
      supPhone: sup?['phone'] as String?,
    );
  }

  /// Se cierra la pantalla de entrar. Lo que lleva el carril sigue solo; lo de la cola sale al entrar.
  void close() {
    _closed = true;
    _retry?.cancel();
    for (final t in _following) {
      t.cancel();
    }
  }
}
