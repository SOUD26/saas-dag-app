import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart' show FunctionException, PostgrestException;

import '../../alerts/alert_card.dart';
import '../../alerts/alert_engine.dart';
import '../../alerts/alert_return.dart';
import '../../supabase.dart';
import '../../util/orden.dart';
import '../../widgets/load_state.dart' show loadPart;
import '../../widgets/phone.dart';
import '../sites/alert_attend.dart' show AlertTake;
import '../sites/alert_cover.dart' show alertCoverSender;
import '../sites/post_state.dart';
import '../supervisor/site_board.dart' show SiteLevel;
import 'shift_day.dart';
import 'staff_file.dart';
import '../../util/clock.dart';
import '../../util/run_once.dart';
import '../../util/timed_http.dart' show ReadScope;

const _gt = Duration(hours: 6); // Guatemala = UTC-6 todo el año

String _2(int n) => n.toString().padLeft(2, '0');

/// Inicio del día de hoy en Guatemala, expresado en UTC (06:00 UTC).
DateTime todayStartUtc() {
  final g = DateTime.now().toUtc().subtract(_gt);
  return DateTime.utc(g.year, g.month, g.day, 6);
}

/// Convierte una fecha/hora escrita en hora de Guatemala a UTC.
DateTime gtToUtc(int y, int m, int d, int h, int min) =>
    DateTime.utc(y, m, d, h, min).add(_gt);

/// Fecha/hora en Guatemala (los campos de año, mes, día, hora son los locales).
DateTime gtLocal(DateTime t) => t.toUtc().subtract(_gt);

String fmtTime(DateTime t) {
  final l = t.toUtc().subtract(_gt);
  return timeOf(l);
}

String fmtDay(DateTime t) {
  final l = t.toUtc().subtract(_gt);
  return '${_2(l.day)}/${_2(l.month)}';
}

/// "Hoy 14:32" o "09/11 14:32".
String fmtWhen(DateTime t) {
  final today = !t.toUtc().isBefore(todayStartUtc());
  return '${today ? 'Hoy' : fmtDay(t)} ${fmtTime(t)}';
}

class Outcome {
  static const justified = 'justified';
  static const falseAlarm = 'false_alarm';
  static const action = 'action_required';
  static const all = [justified, falseAlarm, action];

  static String label(String? o) {
    switch (o) {
      case justified:
        return 'Justificada';
      case falseAlarm:
        return 'Falsa alarma';
      case action:
        return 'Falta del guarda';
      default:
        return 'Pendiente';
    }
  }
}

class AClient {
  const AClient(this.id, this.name, this.active);
  final String id;
  final String name;
  final bool active;
}

class ASite {
  const ASite({
    required this.id,
    required this.name,
    required this.radius,
    required this.active,
    this.clientId,
    this.lat,
    this.lng,
    this.status = 'approved',
    this.proposedBy,
    this.reviewNote,
  });
  final String id;
  final String name;
  final String? clientId;
  final double? lat;
  final double? lng;
  final int radius;
  final bool active;
  final String status; // draft | pending | returned | approved
  final String? proposedBy;
  final String? reviewNote;
  bool get hasCoords => lat != null && lng != null;
  bool get approved => status == 'approved';
}

/// Alerta de la bandeja única (verificaciones, relevos y, después, rondas y pánico).
class AAlert {
  const AAlert({
    required this.id,
    required this.source,
    required this.severity,
    required this.title,
    required this.createdAt,
    this.sourceId,
    this.detail,
    this.siteId,
    this.postId,
    this.guardId,
    this.relatedGuardId,
    this.reviewedAt,
    this.outcome,
    this.note,
    this.caseState = 'open',
    this.caseOutcome,
    this.faultType,
    this.closedName,
    this.closedRole,
    this.reviewPending = false,
    this.suggestedFault,
    this.escalatedAuto = false,
    this.caseNo,
    this.relatedAlertId,
    this.repeatCount = 0,
    this.attendState,
    this.attendName,
    this.coverShift,
    this.sentBy,
    this.motor,
    this.card = const AlertCard(),
    this.ret,
  });

  /// Si la causa terminó sola: cuánto duró, qué dijo el guarda, qué registró el teléfono y el veredicto.
  final AlertReturn? ret;

  /// Estado del motor nuevo de alertas (`alert_motor_estado`): solo viene si la empresa tiene el interruptor
  /// encendido. Vacío = la regla de siempre. Ver contrato v2 §3 y §9.
  final String? motor;

  /// Grupo, color y puesto según el servidor (la misma respuesta para todos los roles).
  final AlertCard card;
  final String? attendState;
  final String? attendName;
  final String? coverShift; // turno con el que va quien cubre
  final String? sentBy; // quién lo mandó, si no fue por su cuenta

  /// Quién la lleva, hasta qué hora y qué toca hacer (null si nadie, si ya no está abierta o si es un pánico).
  AlertTake? get take => pending && caseState != 'closed' ? AlertTake.from(card, source: source, state: attendState, name: attendName) : null;
  final int? caseNo;
  final String? relatedAlertId; // caso al que remite (p. ej. la alerta que el supervisor no atendió)
  final int repeatCount; // cuántas veces se repitió el mismo hecho dentro de este caso
  final String caseState; // open | escalated | closed
  final String? caseOutcome; // justified | fault
  final String? faultType;
  final String? closedName;
  final String? closedRole;
  final bool reviewPending;
  final String? suggestedFault;
  final bool escalatedAuto;
  bool get escalated => caseState == 'escalated';
  final String id;
  final String source; // verification | handover | round | panic | document | other
  final String? sourceId;
  final String severity; // red | orange | yellow
  final String title;
  final String? detail;
  final String? siteId;
  final String? postId;
  final String? guardId;
  final String? relatedGuardId;
  final DateTime createdAt;

  /// Desde cuándo dice lo que dice (`alert_card.since`). El orden y el historial siguen con [createdAt], que es cuándo nació.
  DateTime get since => card.since ?? createdAt;
  final DateTime? reviewedAt;
  final String? outcome;
  final String? note;
  /// Sigue abierta (se ve en la bandeja). Motor nuevo: todo lo que no está cerrado ni resuelto, sin ventana de tiempo.
  bool get pending => motor == null ? reviewedAt == null : card.serverGroup != null;

  /// Suma en el número rojo del administrador. Motor nuevo: sin tomar (o compromiso vencido), pasadas a él y por decidir;
  /// lo tomado y "cuando se pueda" se ven pero no suman (decisión de Isaac 2026-12-16).
  bool get counts => motor == null ? pending : const {AlertGroup.actNow, AlertGroup.today, AlertGroup.toDecide}.contains(card.serverGroup);

  /// La causa terminó sola (volvió la señal o la ubicación) y la escalera está en pausa: se ve gris y no cuenta.
  bool get backAlone => card.serverGroup == AlertGroup.backAlone;

  /// Color con que se muestra. `severity` es solo el nivel guardado: nunca se pinta directo.
  String get shownSeverity => card.level(severity);

  /// Grupo de la bandeja en que va.
  AlertGroup get group => card.group(severity: severity, escalated: escalated);
  bool get urgent => group == AlertGroup.actNow;
  int get rank => shownSeverity == 'red' ? 3 : (shownSeverity == 'orange' ? 2 : 1);
}

class AGuard {
  const AGuard(this.id, this.name, this.active);
  final String id;
  final String name;
  final bool active;
}

class AShift {
  const AShift({
    required this.id,
    required this.siteId,
    required this.guardId,
    required this.startsAt,
    required this.endsAt,
    required this.grace,
    required this.cancelled,
    required this.status,
    this.arrivedAt,
    this.lateMinutes,
    this.flags = 0,
    this.notes,
    this.coveredBy,
    this.coveredFrom,
    this.coverNote,
    this.coverArrivedAt,
    this.coverNoGps = false,
    this.doubleShift = false,
    this.postId,
    this.postName,
    this.isCover = false,
    this.moved = false,
  });
  final String id;
  final String siteId;
  final String? postId; // el puesto que dice el turno; nulo solo en turnos viejos
  final String? postName;
  final bool isCover; // alguien tapando un hueco: no es el turno del puesto
  final bool moved; // cambió de puesto a media jornada: [id] y [postId] son los de lo que falta
  final String guardId;
  final DateTime startsAt;
  final DateTime endsAt;
  final int grace;
  final bool cancelled;
  final String status;
  final DateTime? arrivedAt;
  final int? lateMinutes;
  final int flags;
  final String? notes;
  final String? coveredBy; // quién cubrió de verdad (si el turno quedó cubierto)
  final DateTime? coveredFrom;
  final String? coverNote;
  final DateTime? coverArrivedAt; // cuándo llegó al sitio quien cubre
  final bool coverNoGps; // la llegada la marcó con el botón, sin una ubicación que lo pruebe
  final bool doubleShift; // el mismo guarda venía de otro turno en el mismo puesto

  /// Una fila de la vista `shift_log` (columnas de [kShiftLogCols]).
  factory AShift.fromRow(Map<String, dynamic> r) => AShift(
        id: r['shift_id'] as String,
        siteId: r['site_id'] as String,
        guardId: r['guard_id'] as String,
        startsAt: DateTime.parse(r['starts_at'] as String),
        endsAt: DateTime.parse(r['ends_at'] as String),
        grace: (r['grace_minutes'] as num?)?.toInt() ?? 10,
        cancelled: (r['cancelled'] as bool?) ?? false,
        status: (r['status'] as String?) ?? 'programado',
        arrivedAt: r['arrived_at'] == null ? null : DateTime.parse(r['arrived_at'] as String),
        lateMinutes: (r['late_minutes'] as num?)?.toInt(),
        flags: (r['flags'] as num?)?.toInt() ?? 0,
        notes: r['notes'] as String?,
        coveredBy: r['covered_by_name'] as String?,
        coveredFrom: r['covered_from'] == null ? null : DateTime.parse(r['covered_from'] as String),
        coverNote: r['cover_note'] as String?,
        coverArrivedAt: r['cover_arrived_at'] == null ? null : DateTime.parse(r['cover_arrived_at'] as String),
        coverNoGps: r['cover_no_gps'] == true,
        doubleShift: r['double_shift'] == true,
        postId: r['post_id'] as String?,
        postName: r['post_name'] as String?,
        isCover: r['is_cover'] == true,
        moved: r['moved'] == true,
      );
}

/// Columnas que el panel pide a la vista `shift_log`.
const kShiftLogCols =
    'shift_id, company_id, site_id, guard_id, starts_at, ends_at, grace_minutes, cancelled, notes, arrived_at, late_minutes, flags, status, covered_by_name, covered_from, cover_note, cover_arrived_at, cover_no_gps, double_shift, post_id, post_name, is_cover, moved';

/// Cuántos días hacia atrás muestran el Historial de turnos y la bitácora de cada guarda.
const kShiftHistoryDays = 30;

/// Tope de turnos que trae una consulta del historial; si se llega, la pantalla lo dice (nunca se corta en silencio).
const kShiftHistoryLimit = 500;

/// Turnos de días pasados, del más reciente al más viejo (los que terminaron en los últimos [kShiftHistoryDays] días).
/// El panel solo carga hoy y próximos; esto se pide al abrir el Historial o la ficha de un guarda. [companyId] acota
/// al súper administrador a la empresa que está mirando (a los demás ya los acota la base).
Future<List<AShift>> loadPastShifts({String? companyId, String? guardId}) async {
  var q = ShiftDay.today().onlyPast(supabase.from('shift_log').select(kShiftLogCols), days: kShiftHistoryDays);
  if (companyId != null) q = q.eq('company_id', companyId);
  if (guardId != null) q = q.eq('guard_id', guardId);
  final rows = await q.primeroLoMasNuevo('starts_at').limit(kShiftHistoryLimit);
  return [for (final r in rows) AShift.fromRow(r)];
}

/// Turnos de hoy en adelante (hasta 30 días), del más cercano al más lejano: si son más que el tope [kMaxRows], lo que
/// falta es lo lejano, nunca el turno en marcha.
Future<List<Map<String, dynamic>>> loadShiftsFromToday({String? companyId, String? guardId}) {
  var q = ShiftDay.today()
      .onlyFromToday(supabase.from('shift_log').select(kShiftLogCols))
      .lte('starts_at', DateTime.now().toUtc().add(const Duration(days: 30)).toIso8601String());
  if (companyId != null) q = q.eq('company_id', companyId);
  if (guardId != null) q = q.eq('guard_id', guardId);
  return runOnce(q.primeroLoMasViejo('starts_at', desempate: 'shift_id').limit(kMaxRows));
}

/// Persona de la empresa (cualquier rol menos súper admin) para el panel de accesos.
class AStaff {
  const AStaff({
    required this.id,
    required this.name,
    required this.role,
    required this.active,
    this.login,
    this.clientId,
    this.phone,
    this.avatarPath,
  });
  final String id;
  final String name;
  final String role; // company_admin, supervisor, guard, client, resident
  final bool active;
  final String? login; // correo o usuario
  final String? clientId;
  final String? phone;
  final String? avatarPath;
}

/// Permiso del catálogo (tabla `permissions`).
class APerm {
  const APerm({
    required this.key,
    required this.label,
    required this.module,
    required this.description,
    required this.grantableTo,
  });
  final String key;
  final String label;
  final String module;
  final String description;
  final List<String> grantableTo;
}

const roleLabels = <String, String>{
  'company_admin': 'Administrador',
  'supervisor': 'Supervisor',
  'monitoreo': 'Monitoreo',
  'guard': 'Guarda',
  'client': 'Cliente',
  'resident': 'Usuario',
};

class AVerif {
  const AVerif({
    required this.id,
    required this.kind,
    required this.flagged,
    required this.createdAt,
    this.guardId,
    this.siteId,
    this.reason,
    this.distance,
    this.score,
    this.reviewedAt,
    this.outcome,
  });
  final String id;
  final String? guardId;
  final String? siteId;
  final String kind;
  final bool flagged;
  final String? reason;
  final double? distance;
  final double? score;
  final DateTime createdAt;
  final DateTime? reviewedAt;
  final String? outcome;
  bool get reviewed => reviewedAt != null;
  bool get pending => flagged && !reviewed;

  /// ¿Cuenta como falta para "Reincidente"? Lo que alguien ya revisó y justificó (o era falsa alarma) no es falta.
  bool get countsAsFault => flagged && outcome != Outcome.justified && outcome != Outcome.falseAlarm;
}

class ARepeatReview {
  const ARepeatReview({required this.at, required this.note, this.by});
  final DateTime at;
  final String note;
  final String? by;
}

/// Las partes del panel. Cuáles se piden y cuándo lo decide `admin_parts.dart`.
enum AdminPart {
  who('datos de la empresa'),
  clients('clientes'),
  sites('sitios'),
  guards('guardas'),
  staff('personal'),
  perms('permisos'),
  userPerms('permisos'),
  assign('guardas de cada sitio'),
  verifs('verificaciones'),
  alerts('alertas'),
  shifts('turnos'),
  supervisors('supervisores de cada sitio'),
  repeats('guardas reincidentes'),
  docs('documentos'),
  posts('estado de los puestos'),

  // Lo que cada pestaña pide por su cuenta, solo con ella a la vista.
  gaps.ofTab('perfiles por completar'),
  photos.ofTab('fotos'),
  justifications.ofTab('justificaciones'),
  board.ofTab('estado de los sitios'),
  regions.ofTab('provincia y orden'),
  history.ofTab('historial de turnos');

  const AdminPart(this.label) : ofTab = false;
  const AdminPart.ofTab(this.label) : ofTab = true;
  final String label;
  final bool ofTab;

  /// Sin una de estas no hay panel: la primera vez no se arma, y mientras esté vieja nada de él se da por confirmado.
  bool get holdsPanel => const {clients, sites, guards, staff, perms, userPerms, assign, verifs}.contains(this);
}

/// Lo que le falta a un sitio: sale contado en el Panel y, al tocar la tarjeta, Sitios muestra solo esos.
enum SiteGap {
  guards('sin guardas'),
  alone('con un puesto sin guarda'),
  supervisor('sin supervisor'),
  check('ningún guarda verificó en turnos de hoy');

  const SiteGap(this.label);
  final String label;
}

class AdminData {
  AdminData({
    required this.companyId,
    required this.clients,
    required this.sites,
    required this.guards,
    required this.assign,
    required this.verifs,
    this.companies = const [],
    this.isSuper = false,
    this.shifts = const [],
    this.moreShifts = false,
    this.stale = const {},
    this.at = const {},
    this.came = const {},
    this.staff = const [],
    this.perms = const [],
    this.userPerms = const {},
    this.myId = '',
    this.avatarUrls = const {},
    this.docAlerts = const [],
    this.alerts = const [],
    this.supAssign = const {},
    this.repeatReviews = const {},
    this.posts = const [],
  });

  /// Cómo está cada puesto de sus sitios activos.
  final List<PostState> posts;

  /// Sitios que ve cada supervisor (tabla `supervisor_sites`): supervisorId -> siteIds.
  final Map<String, Set<String>> supAssign;

  /// Bandeja de alertas de los últimos 7 días (más recientes primero).
  final List<AAlert> alerts;

  /// Pendientes, de la más grave a la menos grave y luego por fecha.
  List<AAlert> get pendingAlerts {
    final l = alerts.where((a) => a.pending).toList();
    l.sort((a, b) {
      // Lo que urge ahora va primero y, dentro, lo que le pasaron al administrador.
      if (a.urgent != b.urgent) return a.urgent ? -1 : 1;
      if (a.escalated != b.escalated) return a.escalated ? -1 : 1;
      final r = b.rank.compareTo(a.rank);
      return r != 0 ? r : b.createdAt.compareTo(a.createdAt);
    });
    return l;
  }

  /// Número rojo de la pestaña Alertas (con el motor nuevo, el mismo que dan las demás pantallas).
  int get alertBadge => alerts.where((a) => a.counts).length;

  int pendingAlertsAt(String siteId) => alerts.where((a) => a.counts && a.siteId == siteId).length;

  /// Peor nivel pendiente en un sitio (o null).
  String? worstAt(String siteId) {
    String? w;
    var r = 0;
    for (final a in alerts) {
      if (a.counts && a.siteId == siteId && a.rank > r) {
        r = a.rank;
        w = a.shownSeverity;
      }
    }
    return w;
  }

  List<ASite> get sitesToApprove => sites.where((s) => s.status == 'pending').toList();

  /// Enlaces temporales de las fotos de perfil: personId -> enlace.
  final Map<String, String> avatarUrls;

  /// Documentos vencidos, por vencer (30 días) y faltantes de la empresa.
  final List<DocAlert> docAlerts;

  List<DocAlert> alertsOf(String personId) =>
      docAlerts.where((a) => a.ownerKind == 'staff' && a.ownerId == personId).toList();

  /// Panel de accesos: personas, catálogo de permisos y permisos otorgados.
  final List<AStaff> staff;
  final List<APerm> perms;
  final Map<String, Set<String>> userPerms; // userId -> keys
  final String myId;

  AStaff? staffById(String id) {
    for (final x in staff) {
      if (x.id == id) return x;
    }
    return null;
  }

  /// Turnos de hoy y los próximos 30 días (con su resultado), del más cercano al más lejano.
  final List<AShift> shifts;

  /// La consulta llegó al tope: hay turnos más lejanos que no vinieron y la lista lo dice.
  final bool moreShifts;

  /// A qué hora salió la pregunta que contestó cada parte.
  final Map<AdminPart, DateTime> at;

  /// En qué carga llegó cada parte. Si cambia, llegó de nuevo.
  final Map<AdminPart, int> came;

  /// Partes que no se pudieron renovar (el resto sí) y de qué hora es lo que se conserva de cada una; null = nunca
  /// cargó. Lo que sale de ellas no se escribe como "0" ni como "sin asignar", y no se edita.
  final Map<AdminPart, DateTime?> stale;

  bool fresh(AdminPart p) => !stale.containsKey(p);

  /// Lo que sostiene al panel entero está al día.
  bool get solid => !stale.keys.any((p) => p.holdsPanel);

  /// Hora del último dato bueno de una parte (null = nunca cargó).
  DateTime? partAt(AdminPart p) => fresh(p) ? at[p] ?? _made : stale[p];
  final DateTime _made = DateTime.now();

  /// Lo que hay que decir de las partes viejas: qué y de qué hora (la más vieja). Las que nunca cargaron van aparte.
  List<(String, DateTime?)> get staleNotes {
    String names(Iterable<AdminPart> l) => {for (final p in l) p.label}.join(', ');
    final never = [for (final e in stale.entries) if (e.value == null) e.key];
    final old = [for (final e in stale.entries) if (e.value != null) e.key];
    return [
      if (never.isNotEmpty) (names(never), null),
      if (old.isNotEmpty)
        (names(old), old.map((p) => stale[p]!).reduce((a, b) => a.isBefore(b) ? a : b)),
    ];
  }

  List<AShift> shiftsOf(String guardId) =>
      shifts.where((x) => x.guardId == guardId).toList();

  /// Solo para el súper administrador: empresas entre las que puede elegir.
  final List<(String, String)> companies;
  final bool isSuper;
  final String? companyId;
  final List<AClient> clients;
  final List<ASite> sites;
  final List<AGuard> guards;
  final Map<String, Set<String>> assign; // guardId -> siteIds
  final List<AVerif> verifs; // últimos 7 días, más recientes primero

  List<AVerif> get flags => verifs.where((v) => v.flagged).toList();
  List<AVerif> get pending => verifs.where((v) => v.pending).toList();

  /// Última revisión ("Revisado / plan de acción") de cada guarda: guardId -> revisión.
  final Map<String, ARepeatReview> repeatReviews;

  /// Faltas (banderas) del guarda desde su última revisión, o de los últimos 7 días si nunca se revisó.
  int flagsSinceReview(String guardId) {
    final since = repeatReviews[guardId]?.at;
    return verifs
        .where((v) => v.countsAsFault && v.guardId == guardId && (since == null || v.createdAt.isAfter(since)))
        .length;
  }

  /// Guardas reincidentes que necesitan acción: 2 o más banderas en 7 días; si ya se revisó
  /// su caso, vuelve a aparecer apenas haya UNA falta nueva después de la revisión.
  Set<String> get repeatGuards {
    final ids = {
      for (final v in verifs)
        if (v.countsAsFault && v.guardId != null) v.guardId!,
    };
    return {
      for (final g in ids)
        if (flagsSinceReview(g) >= (repeatReviews.containsKey(g) ? 1 : 2)) g,
    };
  }

  /// Guardas con 2 o más banderas en 7 días cuyo caso ya se revisó y siguen sin faltas nuevas.
  Set<String> get repeatInFollowUp {
    final open = repeatGuards;
    return {
      for (final e in repeatReviews.entries)
        if (!open.contains(e.key) && verifs.where((v) => v.countsAsFault && v.guardId == e.key).length >= 2) e.key,
    };
  }

  int flagCount(String guardId) =>
      verifs.where((v) => v.flagged && v.guardId == guardId).length;

  /// Turnos de hoy en adelante, no cancelados, a los que su guarda ya llegó. La llegada la dice la base.
  Iterable<AShift> _arrivedFromToday(ShiftDay day) =>
      shifts.where((x) => !x.cancelled && x.arrivedAt != null && day.isFromToday(x));

  /// Guardas verificados en turnos de hoy: quien se verificó hoy y quien ya llegó a un turno de hoy en adelante, siga
  /// en marcha o haya terminado (el de noche se verificó ayer y no por eso deja de contar a medianoche).
  Set<String> verifiedGuards(ShiftDay day) => {
        for (final v in verifs)
          if (v.guardId != null && !v.createdAt.isBefore(day.dayStart)) v.guardId!,
        for (final x in _arrivedFromToday(day)) x.guardId,
      };
  Set<String> get verifiedTodayGuards => verifiedGuards(ShiftDay.today());

  /// Sitios donde ningún guarda verificó en turnos de hoy, con la misma cuenta.
  List<ASite> sitesWithoutCheck(ShiftDay day) {
    final covered = {
      for (final v in verifs)
        if (v.siteId != null && !v.createdAt.isBefore(day.dayStart)) v.siteId!,
      for (final x in _arrivedFromToday(day)) x.siteId,
    };
    return sites.where((s) => s.active && s.approved && !covered.contains(s.id)).toList();
  }

  /// Sitios activos con un faltante, y si se sabe con certeza. Única respuesta para el Panel y para la lista de Sitios.
  /// Lo que se alcanzó a ver se cuenta; una lista vacía solo quiere decir "ninguno" cuando [known] es verdadero.
  ({List<ASite> sites, bool known}) sitesMissing(SiteGap gap) {
    final live = sites.where((s) => s.active && s.approved);
    switch (gap) {
      case SiteGap.guards:
        return (sites: live.where((s) => guardsAt(s.id).isEmpty).toList(), known: true);
      case SiteGap.alone:
        final ids = {for (final p in alonePosts) p.siteId};
        return (sites: live.where((s) => ids.contains(s.id)).toList(), known: ids.isNotEmpty || postsKnown);
      case SiteGap.supervisor:
        final covered = {for (final v in supAssign.values) ...v};
        final seen = partAt(AdminPart.supervisors) != null;
        final out = seen ? live.where((s) => !covered.contains(s.id)).toList() : const <ASite>[];
        return (sites: out, known: out.isNotEmpty || fresh(AdminPart.supervisors));
      case SiteGap.check:
        return (sites: checksKnown ? sitesWithoutCheck(ShiftDay.today()) : const [], known: checksKnown);
    }
  }

  /// Los puestos que piden guarda y no lo tienen, el peor primero. Lo contesta la base (`post_states`).
  List<PostState> get alonePosts =>
      [for (final p in posts) if (p.alone) p]..sort((a, b) => b.level.index.compareTo(a.level.index));

  /// Sin esto, "ninguno está solo" no se puede afirmar.
  bool get postsKnown => fresh(AdminPart.posts) && posts.every((p) => p.level != SiteLevel.unknown);

  /// Sin los turnos no se sabe quién sigue desde anoche: "nadie verificó" sería falso.
  bool get checksKnown => fresh(AdminPart.shifts);

  int pendingAt(String siteId) => pendingAlertsAt(siteId);

  ASite? site(String? id) {
    for (final s in sites) {
      if (s.id == id) return s;
    }
    return null;
  }

  AGuard? guard(String? id) {
    for (final g in guards) {
      if (g.id == id) return g;
    }
    return null;
  }

  String siteName(String? id) => site(id)?.name ?? 'Sitio sin nombre';
  /// Nombre de una persona: primero los guardas, luego el resto del personal (supervisor, monitoreo, administrador).
  String guardName(String? id) {
    final g = guard(id);
    if (g != null) return g.name;
    for (final s in staff) {
      if (s.id == id) return s.name;
    }
    return 'Persona no identificada';
  }

  String clientName(String? id) {
    for (final c in clients) {
      if (c.id == id) return c.name;
    }
    return 'Sin cliente';
  }

  List<AGuard> guardsAt(String siteId) => guards
      .where((g) => (assign[g.id] ?? const <String>{}).contains(siteId))
      .toList();
}

double? _num(dynamic v) => v == null ? null : (v as num).toDouble();

/// Lo que contestó una parte, tal como vino de la base.
class PartAnswer {
  const PartAnswer(this.value, this.at);
  final Object? value;

  /// A qué hora salió la pregunta.
  final DateTime at;
}

/// Quién entró y qué empresa mira. El súper administrador no pertenece a una: elige cuál administrar.
typedef AdminWho = ({bool isSuper, String? cid, List<(String, String)> companies});

typedef _Rows = List<Map<String, dynamic>>;
typedef _Staff = ({_Rows rows, Map<String, String> signed});

/// Pide [parts] a la vez, cada una sola vez y sin que una arrastre a las demás: la que falla no sale en la respuesta.
/// [who] es lo que ya se sabía; sin eso, [parts] tiene que traer [AdminPart.who]. [early] recibe las alertas apenas llegan, sin esperar al resto.
Future<Map<AdminPart, PartAnswer>> askAdminParts(
  Set<AdminPart> parts, {
  String? selectedCompanyId,
  AdminWho? who,
  void Function(PartAnswer alerts)? early,
}) async {
  final uid = supabase.auth.currentUser!.id;
  final now = DateTime.now();
  final since = now.toUtc().subtract(const Duration(days: 7)).toIso8601String();
  final whoF = parts.contains(AdminPart.who) ? runOnce(_askWho(uid, selectedCompanyId)) : null;
  // Si no se pudo preguntar, vale lo que ya se sabía de la empresa.
  Future<AdminWho> known() => whoF == null
      ? Future.value(who!)
      : who == null
          ? whoF
          : whoF.then((w) => w, onError: (Object _) => who);

  Future<Object?> ask(AdminPart p) => switch (p) {
        AdminPart.who => whoF!,
        AdminPart.clients =>
          supabase.from('clients').select('id, name, active, company_id').alfabetico('name').limit(kMaxRows),
        AdminPart.sites => supabase
            .from('sites')
            .select('id, client_id, name, lat, lng, radius_m, active, company_id, status, proposed_by, review_note')
            .alfabetico('name')
            .limit(kMaxRows),
        AdminPart.guards => supabase
            .from('profiles')
            .select('id, full_name, active, company_id')
            .eq('role', 'guard')
            .alfabetico('full_name')
            .limit(kMaxRows),
        AdminPart.staff => _askStaff(known()),
        AdminPart.perms => supabase
            .from('permissions')
            .select('key, description, label, module, grantable_to')
            .alfabetico('key')
            .limit(kMaxRows),
        AdminPart.userPerms => supabase.from('user_permissions').select('user_id, permission, company_id').limit(kMaxRows),
        AdminPart.assign => supabase.from('guard_sites').select('guard_id, site_id, active').limit(kMaxRows),
        AdminPart.verifs => supabase
            .from('shift_verifications')
            .select('id, guard_id, site_id, kind, flagged, flag_reason, distance_m, face_score, created_at, reviewed_at, review_outcome')
            .gte('created_at', since)
            .primeroLoMasNuevo('created_at')
            .limit(1000),
        AdminPart.alerts => _askAlerts(selectedCompanyId, since),
        // Solo hoy y próximos: el Historial y la bitácora de cada guarda se piden al abrirlos (loadPastShifts). Espera a saber
        // la empresa porque con ella la base usa el índice y para al llegar al tope: con 3.600 turnos, 1 s en vez de 4.
        AdminPart.shifts => known().then((w) => loadShiftsFromToday(companyId: w.cid)),
        AdminPart.supervisors => supabase.from('supervisor_sites').select('supervisor_id, site_id').limit(kMaxRows),
        AdminPart.repeats => supabase
            .from('guard_repeat_reviews')
            .select('guard_id, note, reviewed_at, reviewer:profiles!guard_repeat_reviews_reviewed_by_fkey(full_name)')
            .primeroLoMasNuevo('reviewed_at')
            .limit(500),
        AdminPart.posts => supabase.rpc('post_states').then((r) => r as List),
        // `document_alerts` no está en `kReads`: se pide fuera de las lecturas que esta carga puede cancelar.
        AdminPart.docs => known().then(
            (w) => w.cid == null ? const <DocAlert>[] : ReadScope.shared(() => loadDocAlerts(w.cid!))),
        _ => throw ArgumentError('$p lo pide su pestaña'),
      };

  final asked = {for (final p in parts) if (!p.ofTab) p: loadPart<Object?>(runOnce(ask(p)))};
  if (early != null && asked.length > 1) {
    unawaited(asked[AdminPart.alerts]?.then((r) {
      if (r.ok) early(PartAnswer(r.or(null), now));
    }));
  }
  final out = <AdminPart, PartAnswer>{};
  for (final MapEntry(key: p, value: f) in asked.entries) {
    final r = await f;
    if (r.ok) out[p] = PartAnswer(r.or(null), now);
  }
  return out;
}

Future<AdminWho> _askWho(String uid, String? selectedCompanyId) async {
  final me = await supabase.from('profiles').select('company_id').eq('id', uid).maybeSingle();
  final own = me?['company_id'] as String?;
  if (own != null) return (isSuper: false, cid: own, companies: const <(String, String)>[]);
  final rows = await supabase.from('companies').select('id, name').alfabetico('name').limit(kMaxRows);
  final companies = [for (final r in rows) (r['id'] as String, r['name'] as String)];
  final cid = companies.any((c) => c.$1 == selectedCompanyId)
      ? selectedCompanyId
      : (companies.isNotEmpty ? companies.first.$1 : null);
  if (cid != null) await PhoneRules.loadForCompany(cid);
  return (isSuper: true, cid: cid, companies: companies);
}

/// El personal con los enlaces de sus fotos.
Future<_Staff> _askStaff(Future<AdminWho> who) async {
  final (rows, w) = await (
    runOnce(supabase
        .from('profiles')
        .select('id, full_name, role, active, username, email, company_id, client_id, phone, avatar_path')
        .neq('role', 'super_admin')
        .alfabetico('full_name')
        .limit(kMaxRows)),
    who,
  ).wait;
  final signed = await signedAvatarUrls([
    for (final r in rows)
      if (_mine(w, r) && r['avatar_path'] is String) r['avatar_path'] as String,
  ]);
  return (rows: rows, signed: signed);
}

/// Motor nuevo de alertas: la columna calculada solo existe desde la migración del paso 2 y solo se pide si la empresa tiene el
/// interruptor encendido (si no se pudo preguntar, falla la parte: no se adivina).
Future<_Rows> _askAlerts(String? company, String since) async {
  final engine = await AlertEngine.load(company: company);
  return supabase
      .from('alerts')
      .select(
          'id, company_id, site_id, post_id, guard_id, related_guard_id, source, source_id, severity, title, detail, created_at, reviewed_at, review_outcome, review_note, case_state, case_outcome, fault_type, closed_name, closed_role, '
          'review_pending, suggested_fault, escalated_auto, case_no, related_alert_id, repeat_count, cover_shift, attend_state, attend_name, response_kind, response_name, '
          'alert_card${engine ? ', alert_motor_estado, alert_return_card' : ''}')
      .or('created_at.gte.$since,reviewed_at.is.null')
      .primeroLoMasNuevo('created_at')
      .limit(1000);
}

/// El súper administrador ve las filas de todas las empresas: cuentan las de la que mira.
bool _mine(AdminWho who, Map<String, dynamic> r) => !who.isSuper || r['company_id'] == who.cid;

/// Lo último que contestó cada parte. El panel se arma con lo nuevo de lo que se pidió y lo guardado de lo demás.
class AdminRows {
  const AdminRows.none()
      : _kept = const {},
        _came = const {},
        _failed = const {},
        _load = 0;
  const AdminRows._(this._kept, this._came, this._failed, this._load);

  final Map<AdminPart, PartAnswer> _kept;
  final Map<AdminPart, int> _came;
  final Set<AdminPart> _failed;
  final int _load;

  AdminWho? get who => _kept[AdminPart.who]?.value as AdminWho?;
  DateTime? at(AdminPart p) => _kept[p]?.at;

  /// Hay con qué armar el panel.
  bool get ready =>
      AdminPart.values.every((p) => !(p.holdsPanel || p == AdminPart.who || p == AdminPart.alerts) || _kept.containsKey(p));

  /// Terminó la carga de [asked]: lo que contestó reemplaza a lo suyo; lo que no, se conserva y queda como viejo.
  AdminRows after(Set<AdminPart> asked, Map<AdminPart, PartAnswer> answers) {
    final load = _load + 1;
    return AdminRows._(
      {..._kept, ...answers},
      {..._came, for (final p in asked) if (p.ofTab || answers.containsKey(p)) p: load},
      {
        for (final p in _failed)
          if (!asked.contains(p)) p,
        for (final p in asked)
          if (!p.ofTab && !answers.containsKey(p)) p,
      },
      load,
    );
  }

  /// Las alertas se adelantan: se ven ya, y la carga todavía no termina.
  AdminRows ahead(PartAnswer alerts) =>
      AdminRows._({..._kept, AdminPart.alerts: alerts}, _came, {..._failed}..remove(AdminPart.alerts), _load);

  _Rows _rows(AdminPart p) => _kept[p]?.value as _Rows? ?? const [];

  /// El panel, tal como se ve. Solo con [ready].
  AdminData build() {
    final w = who!;
    final cid = w.cid;
    bool mine(Map<String, dynamic> r) => _mine(w, r);
    final clientRows = _rows(AdminPart.clients).where(mine).toList();
    final siteRows = _rows(AdminPart.sites).where(mine).toList();
    final guardRows = _rows(AdminPart.guards).where(mine).toList();
    final guardIds = {for (final r in guardRows) r['id'] as String};
    final siteIds = {for (final r in siteRows) r['id'] as String};
    final shiftRows = _rows(AdminPart.shifts);

    final assign = <String, Set<String>>{};
    for (final r in _rows(AdminPart.assign)) {
      if (r['active'] == false) continue;
      if (!guardIds.contains(r['guard_id']) || !siteIds.contains(r['site_id'])) continue;
      (assign[r['guard_id'] as String] ??= <String>{}).add(r['site_id'] as String);
    }

    // Sitios de cada supervisor.
    final supAssign = <String, Set<String>>{};
    for (final r in _rows(AdminPart.supervisors)) {
      if (!siteIds.contains(r['site_id'])) continue;
      (supAssign[r['supervisor_id'] as String] ??= <String>{}).add(r['site_id'] as String);
    }

    final people = _kept[AdminPart.staff]!.value as _Staff;
    final staffRows = people.rows.where(mine).toList();
    final avatarPaths = <String, String>{
      for (final r in staffRows)
        if (r['avatar_path'] is String) r['id'] as String: r['avatar_path'] as String,
    };
    final signed = people.signed;

    // Revisiones de guardas reincidentes (solo administración).
    final repeatReviews = <String, ARepeatReview>{};
    for (final r in _rows(AdminPart.repeats)) {
      final g = r['guard_id'] as String;
      if (repeatReviews.containsKey(g) || !guardIds.contains(g)) continue;
      repeatReviews[g] = ARepeatReview(
        at: DateTime.parse(r['reviewed_at'] as String),
        note: (r['note'] as String?) ?? '',
        by: (r['reviewer'] as Map?)?['full_name'] as String?,
      );
    }

    return AdminData(
      repeatReviews: repeatReviews,
      supAssign: supAssign,
      companyId: cid,
      myId: supabase.auth.currentUser!.id,
      avatarUrls: {
        for (final e in avatarPaths.entries)
          if (signed[e.value] != null) e.key: signed[e.value]!,
      },
      docAlerts: _kept[AdminPart.docs]?.value as List<DocAlert>? ?? const [],
      staff: [
        for (final r in staffRows)
          AStaff(
            id: r['id'] as String,
            name: (r['full_name'] as String?) ?? 'Sin nombre',
            role: r['role'] as String,
            active: (r['active'] as bool?) ?? true,
            login: (r['email'] as String?) ?? (r['username'] as String?),
            clientId: r['client_id'] as String?,
            phone: r['phone'] as String?,
            avatarPath: r['avatar_path'] as String?,
          ),
      ],
      perms: [
        for (final r in _rows(AdminPart.perms))
          APerm(
            key: r['key'] as String,
            label: (r['label'] as String?) ?? (r['key'] as String),
            module: (r['module'] as String?) ??
                (r['key'] as String).split('.').first,
            description: (r['description'] as String?) ?? '',
            grantableTo: [
              for (final x in (r['grantable_to'] as List<dynamic>? ?? const []))
                x.toString(),
            ],
          ),
      ],
      userPerms: () {
        final m = <String, Set<String>>{};
        for (final r in _rows(AdminPart.userPerms).where(mine)) {
          (m[r['user_id'] as String] ??= <String>{}).add(r['permission'] as String);
        }
        return m;
      }(),
      companies: w.companies,
      isSuper: w.isSuper,
      clients: [
        for (final r in clientRows)
          AClient(r['id'] as String, r['name'] as String, (r['active'] as bool?) ?? true),
      ],
      sites: [
        for (final r in siteRows)
          ASite(
            id: r['id'] as String,
            name: r['name'] as String,
            clientId: r['client_id'] as String?,
            lat: _num(r['lat']),
            lng: _num(r['lng']),
            radius: (r['radius_m'] as num?)?.toInt() ?? 0,
            active: (r['active'] as bool?) ?? true,
            status: (r['status'] as String?) ?? 'approved',
            proposedBy: r['proposed_by'] as String?,
            reviewNote: r['review_note'] as String?,
          ),
      ],
      alerts: [
        for (final r in _rows(AdminPart.alerts).where(mine))
          AAlert(
            id: r['id'] as String,
            source: (r['source'] as String?) ?? 'other',
            sourceId: r['source_id'] as String?,
            severity: (r['severity'] as String?) ?? 'yellow',
            title: (r['title'] as String?) ?? 'Alerta',
            detail: r['detail'] as String?,
            siteId: r['site_id'] as String?,
            postId: r['post_id'] as String?,
            guardId: r['guard_id'] as String?,
            relatedGuardId: r['related_guard_id'] as String?,
            createdAt: DateTime.parse(r['created_at'] as String),
            reviewedAt: r['reviewed_at'] == null ? null : DateTime.parse(r['reviewed_at'] as String),
            outcome: r['review_outcome'] as String?,
            note: r['review_note'] as String?,
            caseState: (r['case_state'] as String?) ?? 'open',
            caseOutcome: r['case_outcome'] as String?,
            faultType: r['fault_type'] as String?,
            closedName: r['closed_name'] as String?,
            closedRole: r['closed_role'] as String?,
            reviewPending: r['review_pending'] == true,
            suggestedFault: r['suggested_fault'] as String?,
            escalatedAuto: r['escalated_auto'] == true,
            caseNo: r['case_no'] as int?,
            relatedAlertId: r['related_alert_id'] as String?,
            repeatCount: (r['repeat_count'] as num?)?.toInt() ?? 0,
            attendState: r['attend_state'] as String?,
            attendName: r['attend_name'] as String?,
            coverShift: r['cover_shift'] as String?,
            sentBy: alertCoverSender(r),
            motor: r['alert_motor_estado'] as String?,
            ret: AlertReturn.parse(r['alert_return_card']),
            card: AlertCard.parse(r['alert_card']),
          ),
      ],
      guards: [
        for (final r in guardRows)
          AGuard(
            r['id'] as String,
            (r['full_name'] as String?) ?? 'Sin nombre',
            (r['active'] as bool?) ?? true,
          ),
      ],
      assign: assign,
      posts: [
        for (final r in _kept[AdminPart.posts]?.value as List? ?? const [])
          if (siteIds.contains((r as Map)['site_id'])) PostState(r),
      ],
      stale: {for (final p in _failed) p: at(p)},
      at: {for (final e in _kept.entries) e.key: e.value.at},
      came: _came,
      shifts: [for (final r in shiftRows) AShift.fromRow(r)],
      moreShifts: shiftRows.length >= kMaxRows,
      verifs: [
        for (final r in _rows(AdminPart.verifs).where((r) => !w.isSuper || siteIds.contains(r['site_id'])))
          AVerif(
            id: r['id'] as String,
            guardId: r['guard_id'] as String?,
            siteId: r['site_id'] as String?,
            kind: (r['kind'] as String?) ?? '',
            flagged: (r['flagged'] as bool?) ?? false,
            reason: r['flag_reason'] as String?,
            distance: _num(r['distance_m']),
            score: _num(r['face_score']),
            createdAt: DateTime.parse(r['created_at'] as String),
            reviewedAt: r['reviewed_at'] == null
                ? null
                : DateTime.parse(r['reviewed_at'] as String),
            outcome: r['review_outcome'] as String?,
          ),
      ],
    );
  }
}

Future<void> reviewAlert(String id, String outcome, {String? note}) =>
    supabase.rpc('review_alert', params: {'p_id': id, 'p_outcome': outcome, 'p_note': note});

Future<void> reopenAlert(String id) => supabase.rpc('reopen_alert', params: {'p_id': id});

Future<void> reviewVerif(String id, String outcome) =>
    supabase.rpc('review_verification', params: {'p_id': id, 'p_outcome': outcome});

Future<void> reopenVerif(String id) =>
    supabase.rpc('reopen_verification', params: {'p_id': id});

/// Error con mensaje listo para mostrar al usuario.
class UserCreateError implements Exception {
  const UserCreateError(this.message);
  final String message;
}

/// Crea un usuario con la función de servidor `admin-users` y devuelve su id.
/// Las reglas de quién puede crear a quién se validan en el servidor (SQL).
Future<String> createUserAccount({
  required String role,
  required String companyId,
  required String fullName,
  String? email,
  String? username,
  String? password,
  String? clientId,
}) async {
  try {
    final res = await supabase.functions.invoke('admin-users', body: {
      'action': 'create_user',
      'role': role,
      'company_id': companyId,
      'full_name': fullName,
      if (email != null) 'email': email,
      if (username != null) 'username': username,
      if (password != null && password.isNotEmpty) 'password': password,
      if (clientId != null) 'client_id': clientId,
    });
    final data = res.data;
    final id = data is Map ? data['id'] as String? : null;
    if (id == null) throw const UserCreateError('El servidor no devolvió el usuario creado.');
    return id;
  } on FunctionException catch (e) {
    final det = e.details;
    final msg = det is Map && det['error'] is String
        ? det['error'] as String
        : 'No se pudo crear el usuario.';
    throw UserCreateError(msg);
  }
}

Future<void> createClient(String companyId, String name) =>
    supabase.from('clients').insert({'company_id': companyId, 'name': name});

/// Error de turnos con mensaje listo para mostrar.
class ShiftError implements Exception {
  const ShiftError(this.message);
  final String message;
}

/// Lo que la base rechazó, dicho a quien carga el turno. Si el turno cabe o no lo decide la base: aquí solo se explica.
/// [rows] son los turnos completos como iban a quedar y [not] el turno que se está cambiando.
Future<ShiftError> _shiftError(PostgrestException e, List<Map<String, dynamic>> rows, {String? not}) async {
  final none = rows.length > 1 ? ' No se guardó ninguno.' : '';
  if (e.code == '22023') return ShiftError('${e.message}$none');
  if (e.code == '23P01') return ShiftError('${await _clashText(rows, not)}$none');
  if (e.code == '42501') {
    return const ShiftError('Su cuenta no tiene permiso para cambiar turnos de ese sitio. Si lo necesita, pídalo a quien le creó la cuenta.');
  }
  return const ShiftError('No se pudo guardar el turno.');
}

/// Con cuál turno choca. La base lo contesta con los permisos de quien pregunta: si no lo puede ver, no dice cuál es.
Future<String> _clashText(List<Map<String, dynamic>> rows, String? not) async {
  for (final r in rows) {
    final found = await supabase.rpc('shift_clash', params: {
      'p_guard': r['guard_id'], 'p_post': r['post_id'], 'p_from': r['starts_at'], 'p_to': r['ends_at'], 'p_not': not,
    }) as List<dynamic>;
    if (found.isEmpty) continue;
    final x = Map<String, dynamic>.from(found.first as Map);
    final who = x['guard_name'] ?? 'otro guarda', post = x['post_name'] ?? 'otro puesto';
    final span = fmtSpan(gtLocal(DateTime.parse(x['starts_at'] as String)), gtLocal(DateTime.parse(x['ends_at'] as String)), day: true);
    return x['same_post'] == true
        ? '$post ya tiene a $who de $span. Cambie las horas o cancele ese turno primero.'
        : '$who ya tiene turno en $post de $span. Cambie las horas o escoja a otro guarda.';
  }
  return 'Ese guarda ya tiene otro turno a esa hora en un sitio que usted no ve. Pregunte a la administración.';
}

Future<void> insertShifts(List<Map<String, dynamic>> rows) async {
  try {
    await supabase.from('shifts').insert(rows);
  } on PostgrestException catch (e) {
    throw await _shiftError(e, rows);
  }
}

/// Cambia [values] del turno [x]. Si choca, se explica con el turno como iba a quedar, también si lo que cambia no son sus horas.
Future<void> updateShift(AShift x, Map<String, dynamic> values) async {
  try {
    await supabase.from('shifts').update({
      ...values,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }).eq('id', x.id);
  } on PostgrestException catch (e) {
    final whole = {
      'guard_id': x.guardId, 'post_id': x.postId,
      'starts_at': x.startsAt.toUtc().toIso8601String(), 'ends_at': x.endsAt.toUtc().toIso8601String(),
      ...values,
    };
    throw await _shiftError(e, [whole], not: x.id);
  }
}

Future<void> setUserActive(String userId, bool active) async {
  await supabase.from('profiles').update({'active': active}).eq('id', userId);
}

Future<void> grantPermission(String userId, String key, String companyId) =>
    supabase.from('user_permissions').insert({
      'user_id': userId,
      'permission': key,
      'company_id': companyId,
      'granted_by': supabase.auth.currentUser!.id,
    });

Future<void> revokePermission(String userId, String key) => supabase
    .from('user_permissions')
    .delete()
    .eq('user_id', userId)
    .eq('permission', key);

/// Cambia la contraseña de otra persona con la función de servidor `admin-users`.
Future<void> resetUserPassword(String userId, String password) async {
  try {
    await supabase.functions.invoke('admin-users', body: {
      'action': 'reset_password',
      'user_id': userId,
      'password': password,
    });
  } on FunctionException catch (e) {
    final det = e.details;
    final msg = det is Map && det['error'] is String
        ? det['error'] as String
        : 'No se pudo cambiar la contraseña.';
    throw UserCreateError(msg);
  }
}
