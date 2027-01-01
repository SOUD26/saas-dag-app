import 'dart:async';
import '../../alerts/alert_return.dart' show alertOver;

import 'package:flutter/foundation.dart';

import '../../entry_qr/entry_qr.dart';
import '../../models/profile.dart';
import '../../supabase.dart';
import '../../util/orden.dart';
import 'guard_store.dart';
import 'my_entry.dart' show PostEntry;
import 'plates.dart' show loadMyCountry;
import 'shift_rules.dart' show loadDutyEnded, loadShiftRules;
import 'readers.dart' show newId;
import 'stay_on_post.dart' show StayShift, stayShiftOf;

/// El teléfono guarda "estoy en el puesto" al recibirlo y antes no lo volvía a preguntar: el guarda seguía
/// "En turno" de ayer mientras el supervisor no veía a nadie. Manda el servidor (`guard_context.duty.stale`),
/// salvo que quede un relevo por enviar o que la recepción del teléfono sea más nueva que la que él conoce.
bool dutyExpired(Object? serverDuty, {required DateTime? localSince, required bool handoverPending}) {
  if (handoverPending || localSince == null || serverDuty is! Map || serverDuty['stale'] != true) return false;
  final since = DateTime.tryParse('${serverDuty['since']}');
  return since != null && localSince.difference(since) < const Duration(hours: 1);
}

/// Qué hacer con el puesto que este teléfono cree tener, después de preguntarle al servidor.
enum LocalDuty {
  /// Se queda como está (también cuando todavía no se sabe).
  keep,

  /// El servidor lo terminó y dice por qué: lo cerró la administración, otro guarda lo recibió o lo liberó el sistema.
  ended,

  /// El inicio nunca llegó al servidor y no queda nada por enviar.
  startLost,

  /// El servidor le dice a este teléfono que suelte el turno: el guarda salió del sitio sin entregar.
  expired,
}

/// Una sola decisión para soltar el puesto local. `context` es la última respuesta del servidor: `duty`, `duty_ended`
/// y `duty_ended_unknown` (no se pudo preguntar por qué ya no lo tiene).
LocalDuty localDutyVerdict(
  Map<String, dynamic>? context, {
  required String localPost,
  required DateTime? localSince,
  required bool handoverPending,
  required bool verificationPending,
  required DateTime now,
}) {
  // Con un relevo por enviar no se decide nada: el teléfono sabe algo que el servidor todavía no.
  if (!handoverPending && context?['duty'] == null) {
    // Primero la razón que da el servidor. El fin de un turno anterior no explica un puesto que se volvió a recibir.
    final ended = context?['duty_ended'];
    if (ended is Map && ended['post_id'] == localPost) {
      final at = DateTime.tryParse('${ended['at']}');
      if (at != null && (localSince == null || at.isAfter(localSince))) return LocalDuty.ended;
    }
    // "No pude preguntar" no es "no hay razón": se decide en la próxima consulta, sin culpar al inicio de turno.
    if (context?['duty_ended_unknown'] == true) return LocalDuty.keep;
    if (localSince != null && now.difference(localSince) > const Duration(minutes: 2) && !verificationPending) {
      return LocalDuty.startLost;
    }
  }
  return dutyExpired(context?['duty'], localSince: localSince, handoverPending: handoverPending)
      ? LocalDuty.expired
      : LocalDuty.keep;
}

/// Estado del turno tal como lo puede afirmar el teléfono. Una sola regla para toda la pantalla del guarda.
enum DutyState {
  /// Sin puesto en el teléfono.
  none,

  /// El teléfono recibió el puesto pero el servidor todavía no lo sabe (sale cuando haya señal).
  pending,

  /// El servidor confirmó este turno hace poco.
  confirmed,

  /// El servidor lo confirmó, pero hace rato que no responde (sin señal): puede haber cambiado allá.
  unconfirmed,
}

/// Cuánto vale una confirmación del servidor. La app lo vuelve a preguntar cada 10 min; más 5 de margen.
const kDutyConfirmFor = Duration(minutes: 15);

/// El servidor manda: "En turno" solo si su última respuesta (de hace [kDutyConfirmFor] o menos) tiene este puesto.
DutyState dutyStateOf({
  required String? localPost,
  required Object? serverDuty,
  required DateTime? serverAt,
  required DateTime now,
}) {
  if (localPost == null) return DutyState.none;
  if (serverDuty is! Map || serverDuty['post_id'] != localPost || serverDuty['stale'] == true) return DutyState.pending;
  if (serverAt == null || now.difference(serverAt) > kDutyConfirmFor) return DutyState.unconfirmed;
  return DutyState.confirmed;
}

/// Estado del guarda en el teléfono: lo que bajó del servidor, el sitio elegido y la cola de envío.
/// Con señal se actualiza solo; sin señal trabaja con lo guardado.
class GuardSession extends ChangeNotifier {
  GuardSession(this.store, this.profile);

  final GuardStore store;
  final Profile profile;
  // Al abrir, todavía no se sabe si hay red: eso no es "sin señal". Solo un intento real que falla lo es.
  bool _online = false;
  bool onlineKnown = false;
  bool get online => _online;
  set online(bool v) {
    _online = v;
    onlineKnown = true;
  }
  DateTime? lastRefresh;

  Map<String, dynamic>? get ctx => store.context;

  /// Inicio de turno estricto (interruptor de la empresa, `company_shift_rules`): sin GPS solo se inicia con selfie en el puesto.
  /// Sin señal se queda el último valor conocido; sin dato, apagado (como siempre).
  bool get strictStart => (ctx?['shift_rules'] as Map?)?['strict_start'] == true;

  List<Map<String, dynamic>> get sites => [
        for (final s in (ctx?['sites'] as List<dynamic>? ?? const []))
          Map<String, dynamic>.from(s as Map),
      ];

  Map<String, dynamic>? get site {
    final all = sites;
    final id = store.siteId;
    Map<String, dynamic>? found;
    for (final s in all) {
      if (s['site_id'] == id) found = s;
    }
    found ??= all.length == 1 ? all.first : null;
    if (found == null) return null;
    // Reglas de placa del país de la empresa (para marcar carro o moto en el ingreso).
    return {...found, 'plate_rules': (ctx?['country'] as Map?)?['plate_rules']};
  }

  String? get siteId => site?['site_id'] as String?;
  bool get visitorControl => (site?['visitor_control'] as bool?) ?? false;

  List<Map<String, dynamic>> postsOf(Map<String, dynamic>? s) => [
        for (final p in (s?['posts'] as List<dynamic>? ?? const []))
          Map<String, dynamic>.from(p as Map),
      ];

  List<Map<String, dynamic>> get posts => postsOf(site);

  Map<String, dynamic>? postById(String? id) {
    for (final p in posts) {
      if (p['id'] == id) return p;
    }
    return null;
  }

  /// Puesto en el que está de turno (si recibió y no ha entregado).
  Map<String, dynamic>? get dutyPost => postById(store.dutyPostId);

  /// El puesto al que lo pasó quien manda (`guard_context.move_to`), mientras este teléfono siga en el de antes. Vacío si no hay cambio.
  Map<String, dynamic>? get moveTo {
    final m = ctx?['move_to'];
    return m is Map && m['from_id'] == store.dutyPostId ? postById(m['to_id'] as String?) : null;
  }

  /// De qué puesto es la ronda que se está haciendo, si es por zona y es la del puesto que el teléfono le tiene al guarda. Vacío si el
  /// sitio no tiene rondas por zona, o si es de otro puesto (el que el servidor le tiene mientras el cambio no entra).
  String? roundPost(Map<String, dynamic>? round) {
    final name = round?['post_name'];
    return name is String && name == dutyPost?['name'] ? store.dutyPostId : null;
  }
  bool get onDuty => dutyPost != null;

  /// Va en camino a cubrir otro puesto y todavía no llega (null = no).
  Map<String, dynamic>? get coverOnWay {
    final c = ctx?['covering'];
    return c is Map && c['needs_arrival'] == true && c['arrived_at'] == null ? Map<String, dynamic>.from(c) : null;
  }

  /// Llegó a cubrir, no ha recibido y sigue a cargo (null = no). Cuándo termina lo dice el servidor, no la hora del turno.
  Map<String, dynamic>? get coverHere {
    final c = ctx?['covering'];
    return c is Map && c['here'] == true ? Map<String, dynamic>.from(c) : null;
  }

  /// ¿Su teléfono debe reportar? De turno, en camino a cubrir (así la llegada se marca sola al entrar al sitio) o cubriendo sin haber
  /// recibido: si callara, el puesto se vería solo con él adentro.
  bool get reports => onDuty || coverOnWay != null || coverHere != null;

  /// Lo que dice la notificación fija del teléfono mientras reporta.
  String get reportsAt {
    if (!onDuty && coverOnWay != null) return '${coverOnWay!['site_name'] ?? 'su sitio'} (en camino)';
    if (!onDuty && coverHere != null) return '${coverHere!['site_name'] ?? 'su sitio'}';
    return '${site?['name'] ?? 'su sitio'}';
  }

  /// Su puesto habitual en el sitio (o el primero).
  Map<String, dynamic>? get myPost {
    final p = postById(site?['my_post_id'] as String?);
    if (p != null) return p;
    final all = posts;
    return all.isEmpty ? null : all.first;
  }

  /// La hora del servidor según este teléfono: la suya, corregida con la última diferencia que se midió.
  DateTime serverNow() => DateTime.now().add(Duration(milliseconds: ((store.clockOffsetS ?? 0) * 1000).round()));

  /// Qué puesto puede recibir en este sitio y desde cuándo. Vacío (`null`) si el servidor todavía no lo ha contestado.
  List<PostEntry>? get entries => PostEntry.listOf(site, saidAt: store.contextAt);

  /// El puesto que recibe al tocar el botón. Sin respuesta del servidor, el suyo de siempre: al recibir contesta él.
  Map<String, dynamic>? get entryPost {
    final all = entries;
    if (all == null) return myPost;
    final now = serverNow(), e = PostEntry.pick(all, now);
    return e != null && e.canReceive(now) ? postById(e.postId) : null;
  }

  List<Map<String, dynamic>> get supervisors => [
        for (final s in (site?['supervisors'] as List<dynamic>? ?? const []))
          Map<String, dynamic>.from(s as Map),
      ];

  List<Map<String, dynamic>> get docs => [
        for (final d in (ctx?['docs'] as List<dynamic>? ?? const []))
          Map<String, dynamic>.from(d as Map),
      ];

  /// Todos los pánicos del guarda que todavía no tienen informe, el más nuevo primero. No sale el que ya está
  /// en la cola esperando señal. Un servidor anterior solo da el último (`pending_report`).
  List<Map<String, dynamic>> get pendingReports {
    final all = ctx?['pending_reports'];
    final one = ctx?['pending_report'];
    return [
      for (final p in all is List ? all : [if (one is Map) one])
        if (p is Map &&
            !store.doneReports.contains(p['panic_id']) &&
            !store.outbox.any((o) => o.kind == 'incident' && o.params['p_panic_id'] == p['panic_id']))
          Map<String, dynamic>.from(p),
    ];
  }

  /// Conversaciones de las alertas del guarda (se bajan con cada actualización; sin señal quedan las últimas).
  List<Map<String, dynamic>> alertThreads = [];

  /// Una sola regla para "caso cerrado" en toda la app del guarda (2026-12-19): el estado del caso manda; la fecha de
  /// resuelto también cuenta. Antes la lista de inicio miraba solo la fecha y el chat miraba las dos, y un caso
  /// cerrado por el sistema sin fecha (#280) salía en Inicio como nuevo.
  static bool isThreadClosed(Map<String, dynamic> t) => alertOver(t);

  /// Casos abiertos: son los únicos que salen en la pantalla de inicio.
  List<Map<String, dynamic>> get openThreads => [for (final t in alertThreads) if (!isThreadClosed(t)) t];

  /// Casos cerrados: solo en el historial discreto.
  List<Map<String, dynamic>> get closedThreads => [for (final t in alertThreads) if (isThreadClosed(t)) t];

  Future<void> _loadThreads() async {
    try {
      final rows = await supabase.rpc('guard_alert_threads');
      alertThreads = [for (final r in (rows as List<dynamic>)) Map<String, dynamic>.from(r as Map)];
    } catch (_) {
      // Sin señal: se quedan las que ya estaban.
    }
  }

  /// Historial de faltas del guarda (solo lectura): vigentes, anuladas y en revisión.
  List<Map<String, dynamic>> faults = [];
  int get toSign => faults.where((f) => f['consequence'] is Map && (f['consequence'] as Map)['state'] == 'notified').length;
  /// Las que le reportaron y la administración todavía no decide.
  int get pendingFaults => faults.where((f) => f['pending'] == true).length;
  int get activeFaults => faults.where((f) => f['status'] == 'active').length;

  /// Solo las conversaciones (ligero): lo usa el chat abierto para ver mensajes nuevos sin bajar todo el contexto.
  Future<void> refreshThreads() async {
    await _loadThreads();
    notifyListeners();
  }

  Future<void> _loadFaults() async {
    try {
      final rows = await supabase.rpc('guard_faults');
      faults = [for (final r in (rows as List<dynamic>)) Map<String, dynamic>.from(r as Map)];
    } catch (_) {
      // Sin señal: se quedan las que ya estaban.
    }
  }

  /// Marca la conversación como leída (al abrirla).
  Future<void> markThreadRead(String alertId) async {
    for (final t in alertThreads) {
      if (t['alert_id'] == alertId) t['unread'] = false;
    }
    notifyListeners();
    try {
      await supabase.rpc('alert_mark_read', params: {'p_alert_id': alertId});
    } catch (_) {}
  }

  /// Respuestas del supervisor a lo que reportó el guarda (últimas 12 h).
  List<Map<String, dynamic>> get responses => [
        for (final r in (ctx?['responses'] as List?) ?? const [])
          if (r is Map) Map<String, dynamic>.from(r),
      ];

  /// Turno de hoy en este sitio (el que está en curso o el próximo).
  Map<String, dynamic>? get shift {
    final now = DateTime.now();
    Map<String, dynamic>? best;
    for (final raw in (ctx?['shifts'] as List<dynamic>? ?? const [])) {
      final s = Map<String, dynamic>.from(raw as Map);
      if (s['site_id'] != siteId) continue;
      final end = DateTime.tryParse(s['ends_at'] as String? ?? '');
      if (end == null || end.isBefore(now)) continue;
      best ??= s;
    }
    return best;
  }

  /// Inicios de turno hechos desde que se abrió la app: el servidor ya aceptó uno, pero puede que todavía no se haya vuelto
  /// a bajar el contexto que lo dice.
  final List<GuardOp> _starts = [];

  /// Su siguiente turno en el mismo puesto, sin confirmar todavía (turno doble).
  StayShift? get stay => stayShiftOf(ctx?['stay'],
      siteId: siteId,
      postId: store.dutyPostId,
      now: DateTime.now(),
      confirmedAt: [
        for (final o in [...store.outbox, ..._starts.where((o) => store.results[o.id] != null)])
          if (o.params['p_kind'] == 'shift_start' && o.params['p_site_id'] == siteId) o.at,
      ]);

  /// Si cubre el turno de otro guarda en este sitio: {for_name, since, ends_at, site_name}.
  Map<String, dynamic>? get covering {
    final c = ctx?['covering'];
    if (c is! Map || c['site_id'] != siteId) return null;
    final end = DateTime.tryParse('${c['ends_at']}');
    if (coverHere == null && (end == null || end.isBefore(DateTime.now()))) return null;
    return Map<String, dynamic>.from(c);
  }

  int get pending => store.outbox.length;
  int get rejectedCount => store.rejected.length;
  int get heldCount => store.held.length;

  Future<void> chooseSite(String id) async {
    await store.setSiteId(id);
    notifyListeners();
    await refresh();
  }

  /// Baja todo lo necesario para trabajar sin señal y envía lo pendiente.
  /// Responde si el turno de este teléfono quedó comparado con el del servidor: no, si falló antes de llegar, o si el
  /// servidor no tiene turno y no se pudo leer por qué (la copia se queda sin decidir). Lo que falle después no lo cambia.
  Future<bool> refresh() async {
    var compared = false;
    try {
      unawaited(EntryQr.load());
      final t0 = DateTime.now();
      final c = await supabase.rpc('guard_context');
      final t1 = DateTime.now();
      final fresh = Map<String, dynamic>.from(c as Map);
      await _checkClock(fresh['server_time'], t0, t1);
      fresh['country'] = await loadMyCountry() ?? ctx?['country']; // sin señal o sin reglas: se queda la última
      fresh['shift_rules'] = await loadShiftRules() ?? ctx?['shift_rules'];
      // Con turno en el servidor no hay nada que preguntar; sin él, puede que se lo hayan terminado.
      if (fresh['duty'] == null) {
        final ended = await loadDutyEnded();
        fresh['duty_ended'] = ended ?? ctx?['duty_ended'];
        fresh['duty_ended_unknown'] = ended == null;
      }
      await store.setContext(fresh);
      await store.markContextFresh(DateTime.now());
      online = true;
      lastRefresh = DateTime.now();
      final s = site;
      if (s != null) _adoptServerDuty(s); // apenas llega: una lista que falle abajo no deja el turno sin comparar
      compared = fresh['duty_ended_unknown'] != true;
      await _loadThreads();
      await _loadFaults();
      if (s != null) {
        // La lista del relevo de cada puesto del sitio.
        for (final p in postsOf(s)) {
          final rows = await supabase.rpc('post_checklist', params: {'p_post_id': p['id']});
          await store.setChecklist(p['id'] as String, [
            for (final r in (rows as List<dynamic>)) Map<String, dynamic>.from(r as Map),
          ]);
        }
        if (visitorControl) {
          final vc = await supabase.from('visitor_companies').select('id, name, sort_order').eq('active', true).ordenDeLaEmpresa(desempate: 'name').limit(kMaxRows);
          await store.setVisitorCompanies(vc);
          await refreshInside();
        }
      }
    } catch (_) {
      online = false;
    }
    await sync();
    return compared;
  }

  /// Reloj: compara la hora del servidor con la del teléfono. Si la diferencia cambió de golpe (más de 3 min),
  /// el reloj del teléfono se movió: se avisa al servidor para que las llegadas hechas desde la última vez
  /// que estaba bien NO reciban puntualidad automática y un supervisor las revise.
  /// (Una hora que simplemente llega tarde por falta de señal no cuenta: lo que se mide es el salto.)
  Future<void> _checkClock(dynamic serverTime, DateTime t0, DateTime t1) async {
    final server = DateTime.tryParse('$serverTime');
    if (server == null) return;
    final mid = t0.add(t1.difference(t0) ~/ 2);
    final offset = server.difference(mid).inMilliseconds / 1000.0;
    final last = store.clockOffsetS;
    final since = store.clockGoodAt;
    if (last != null && since != null && (offset - last).abs() > 180) {
      final id = newId();
      await store.enqueue(GuardOp(
        id: id,
        kind: 'clock_jump',
        label: 'Aviso: la hora del teléfono cambió',
        at: DateTime.now(),
        params: {'p_id': id, 'p_since': since.toIso8601String(), 'p_offset_s': (offset - last).round()},
      ));
    }
    await store.setClockOffset(offset, DateTime.now());
    _serverClockCheck();
  }

  /// Segunda red: el servidor compara SU hora con la de este teléfono ahora mismo (no la de un registro viejo).
  /// Atrapa un reloj que ya estaba mal antes de abrir la app, que el salto de arriba no ve. No es cola: la hora
  /// que cuenta es la de este instante. Sin señal simplemente se vuelve a intentar en la próxima recarga.
  Future<void> _serverClockCheck() async {
    try {
      await supabase.rpc('guard_clock_check', params: {'p_device_now': DateTime.now().toUtc().toIso8601String()});
    } catch (_) {}
  }

  /// Ya no tiene el puesto y aún no ha recibido otro: por qué, cuál y a qué hora (`guard_duty_ended`).
  Map<String, dynamic>? get dutyEnded {
    final e = ctx?['duty_ended'];
    if (e is! Map || e['post_id'] == null || store.dutyPostId != null || e['site_id'] != siteId) return null;
    return Map<String, dynamic>.from(e);
  }

  /// Ya debía salir, no entregó y su teléfono lo vio fuera del sitio: el puesto sigue a su nombre, pero este teléfono ya no lo da por "en turno".
  bool staleReception = false;

  /// El puesto que el servidor le tiene, aunque este teléfono ya lo haya soltado.
  String get serverPostName => _postName((ctx?['duty'] as Map?)?['post_id']);

  /// El servidor reconoce este turno (puesto recibido y vigente). Hasta entonces el teléfono NO dice "En turno":
  /// dice "Pendiente de enviar" (Isaac 2026-12-15: un teléfono no puede creerse de turno si el servidor no lo sabe).
  DutyState get dutyState => dutyStateOf(
      localPost: store.dutyPostId, serverDuty: ctx?['duty'], serverAt: store.contextAt, now: DateTime.now());

  /// El servidor confirmó este turno hace poco (ver [dutyStateOf]).
  bool get dutyConfirmed => dutyState == DutyState.confirmed;

  /// El inicio de turno de este teléfono no llegó al servidor y no queda nada por enviar: se avisa al guarda.
  bool startLost = false;

  /// Dónde está de turno este guarda lo decide el servidor (una sola regla, `guard_context.duty`):
  /// recibió el puesto, no lo entregó ni se lo recibieron, sin importar cuántas horas lleve (regla base 27).
  void _adoptServerDuty(Map<String, dynamic> s) {
    staleReception = false;
    if (store.context?['duty'] != null) startLost = false;
    if (store.dutyPostId != null) {
      // El teléfono cree estar de turno: el servidor recién consultado manda (nunca se queda "en turno" falso) y al
      // guarda se le dice la razón de verdad.
      switch (localDutyVerdict(
        store.context,
        localPost: store.dutyPostId!,
        localSince: store.dutySince,
        // Un cambio retenido no cuenta: el servidor ya contestó que no, y manda el puesto que él le tiene.
        handoverPending: store.outbox.any((o) => o.kind == 'handover' || o.kind == 'rotate' && o.error == null),
        verificationPending: store.outbox.any((o) => o.kind == 'verification'),
        now: DateTime.now(),
      )) {
        case LocalDuty.keep:
          return;
        case LocalDuty.ended:
          store.setDuty(null);
          startLost = false;
        case LocalDuty.startLost:
          store.setDuty(null);
          startLost = true;
        case LocalDuty.expired:
          store.setDuty(null);
          staleReception = true;
      }
      return;
    }
    final pendingDelivery = store.outbox.any((o) => o.kind == 'handover' && o.params['p_kind'] == 'delivery');
    if (pendingDelivery) return;
    final duty = store.context?['duty'];
    if (duty is! Map) return;
    if (duty['stale'] == true) {
      staleReception = true;
      return;
    }
    final postId = duty['post_id'] as String?;
    if (postId != null && postById(postId) != null) {
      // El teléfono no tenía el turno y el servidor sí: se recupera con la hora real de recepción (no la de ahora) y
      // se le dice al guarda que lo que anotó sin señal antes pudo perderse. Si la recepción la acaba de enviar este
      // mismo teléfono (la tenía retenida y el servidor por fin la aceptó), no se perdió nada: no se avisa.
      store.setDuty(postId, since: DateTime.tryParse('${duty['since']}'));
      if (!store.sentKinds.contains('handover') && !store.sentKinds.contains('rotate')) store.setRecovered(DateTime.now());
    }
  }

  Future<List<InsideEntry>> refreshInside() async {
    final id = siteId;
    if (id == null) return const [];
    try {
      final rows = await supabase.rpc('site_inside', params: {'p_site_id': id});
      final server = [
        for (final r in (rows as List<dynamic>))
          InsideEntry.fromJson({...Map<String, dynamic>.from(r as Map), 'synced': true}),
      ];
      online = true;
      return await store.mergeInside(id, server);
    } catch (_) {
      return store.inside(id);
    }
  }

  bool _gone = false;

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }

  /// Un envío puede terminar cuando la pantalla ya se cerró: lo guardado vale igual, pero no queda a quién avisarle.
  @override
  void notifyListeners() {
    if (!_gone) super.notifyListeners();
  }

  bool _confirming = false;

  Future<SyncResult> sync() async {
    store.sentKinds.clear();
    final r = await store.sync();
    if (r.online != null) online = r.online!;
    // Todo rechazo queda avisado en el servidor (alerta para supervisor/administrador); nunca en silencio.
    await store.reportRejected();
    // Si salió un inicio de turno o un puesto, se relee el turno al servidor para confirmarlo. Si un cambio de puesto no entró,
    // también: qué puesto tiene lo dice el servidor.
    final duty = {'verification', 'handover', 'rotate'};
    if (!_confirming && (store.askDuty || store.sentKinds.any(duty.contains))) {
      _confirming = true;
      store.askDuty = false;
      try {
        await refresh();
      } finally {
        _confirming = false;
      }
    }
    notifyListeners();
    return r;
  }

  /// Recibe ([reception]) o entrega un puesto. El teléfono anota el cambio ANTES de enviarlo: al confirmar, el servidor
  /// contesta con el puesto ya cambiado y, si el teléfono no lo tiene anotado, parece un turno que se perdió y sale un
  /// aviso falso ("Su turno se recuperó del servidor" al recibir, "Su inicio no quedó registrado" al entregar).
  /// Si el servidor no lo acepta, el teléfono vuelve a como estaba.
  Future<void> handover(GuardOp op, {required String postId, required bool reception}) async {
    final before = store.dutyRaw;
    await enqueue(op);
    await store.setDuty(reception ? postId : null, since: op.at);
    await sync();
    if (![...store.held, ...store.rejected].any((o) => o.id == op.id)) return;
    if (before != null) {
      await store.restoreDuty(before);
    } else if (reception) {
      await store.setDuty(null);
    }
  }

  /// "Cambiar de puesto". Mientras no salga, el teléfono trabaja con el puesto nuevo (rondas, consignas) y la pantalla dice que
  /// falta confirmarlo ([unconfirmedMove]). Lo que conteste el servidor, ahora o después, lo sigue la cola.
  Future<void> rotate(GuardOp op) async {
    await enqueue(op);
    // Pudo salir ya con un envío que estaba en marcha: entonces la cola ya puso el puesto que es.
    if (store.outbox.any((o) => o.id == op.id && o.error == null)) {
      await store.setDuty(op.params['p_to_post'] as String, keepSince: true);
    }
    await sync();
  }

  /// Su cambio de puesto que falta por confirmar, y qué puesto le tiene el servidor mientras tanto (null: no hay cambio por
  /// confirmar, o antes va otro registro del turno que el servidor tampoco conoce).
  UnconfirmedMove? get unconfirmedMove {
    final q = store.outbox.where((o) => o.error == null && const {'verification', 'handover', 'rotate'}.contains(o.kind)).toList();
    if (dutyConfirmed || q.isEmpty || q.any((o) => o.kind != 'rotate') || q.last.params['p_to_post'] != store.dutyPostId) return null;
    final duty = ctx?['duty'];
    return UnconfirmedMove(
      from: _postName(q.first.params['p_from_post']),
      to: _postName(store.dutyPostId),
      has: duty is Map && duty['stale'] != true ? _postName(duty['post_id']) : null,
    );
  }

  String _postName(Object? id) => '${postById(id as String?)?['name'] ?? 'su puesto'}';

  Future<void> enqueue(GuardOp op) async {
    if (op.kind == 'verification') _starts.add(op);
    await store.enqueue(op);
    notifyListeners();
  }
}

/// "Cambiar de puesto" sin confirmar. [has]: el puesto que le tiene el servidor (null: ninguno, ya lo recibió otro).
class UnconfirmedMove {
  const UnconfirmedMove({required this.from, required this.to, required this.has});
  final String from, to;
  final String? has;

  String get text => has == null
      ? 'Ya no tiene $from y el cambio a $to no ha entrado: avise a su supervisor'
      : 'Cambio de puesto sin confirmar · para su empresa sigue en $has';
}
