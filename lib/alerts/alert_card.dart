import '../util/clock.dart';
import 'alert_fault.dart';

/// Lo que el servidor dice de una alerta para pintar su fila (`public.alert_card`): en qué grupo va, de qué color y de qué
/// puesto habla. Es la única respuesta a "¿todavía urge?" para administrador, supervisor y monitoreo: las pantallas la leen,
/// no la vuelven a calcular con `severity` (ese es el nivel con que nació).
///
/// Con el motor nuevo apagado el servidor no manda grupo ni color y [level] y [group] siguen la regla de siempre.
enum AlertGroup { actNow, today, toDecide, inProgress, backAlone, whenPossible }

const kDecideTitle = 'Por decidir falta';
const kInProgressTitle = 'En curso';
const kInProgressHint =
    'Alguien ya la atiende, va en camino o está en el sitio. No cuentan como por atender hasta que vuelvan a rojo.';

/// Quién se comprometió con la alerta, hasta qué hora y por qué (`alert_card.who`). No viene si nadie se ha comprometido, si quien iba ya
/// está en el puesto o si es un pánico, que tiene su propio motor.
class AlertWho {
  const AlertWho({required this.name, required this.how, this.id, this.until, this.note, this.moved = false, this.valid = true, this.asked, this.askedNote, this.mine = false});

  static AlertWho? parse(Object? json) => json is! Map
      ? null
      : AlertWho(
          id: json['id'] as String?,
          name: (json['name'] as String?) ?? 'Alguien',
          how: '${json['how']}',
          until: _at(json['until']),
          note: json['note'] as String?,
          moved: json['moved'] == true,
          valid: json['valid'] == true,
          asked: _at(json['asked']),
          askedNote: json['asked_note'] as String?,
          mine: json['mine'] == true,
        );

  static DateTime? _at(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;

  final String? id;
  final String name;

  /// `cubre` (va a un puesto sin guarda), `va` (va a ver la alerta) o `llamada` (confirmó por teléfono que el guarda está).
  final String how;
  final DateTime? until;
  final String? note;

  /// Su hora ya se corrió una vez.
  final bool moved;

  /// Todavía se le espera. Si no, la alerta vuelve a sonar y alguien tiene que decidir.
  final bool valid;

  /// La hora que pidió después y que nadie ha decidido.
  final DateTime? asked;
  final String? askedNote;

  /// Es quien está mirando.
  final bool mine;
}

class AlertCard {
  const AlertCard({
    this.serverGroup, this.serverLevel, this.post, this.rings = false, this.kind, this.needsCover, this.phoneGrant,
    this.who, this.unattended, this.step, this.next, this.adminOnly, this.closeWarning, this.callMax, this.canWait = false, this.decides, this.passed,
    this.since, this.offHours = false, this.fault = const AlertFault(),
  });

  factory AlertCard.parse(Object? json) {
    if (json is! Map) return const AlertCard();
    return AlertCard(
      serverGroup: _groups[json['group']],
      serverLevel: _levels[json['color']],
      post: json['post'] as String?,
      rings: json['rings'] == true,
      kind: json['kind'] as String?,
      needsCover: json['needs_cover'] as bool?,
      phoneGrant: json['phone_grant'] as bool?,
      who: AlertWho.parse(json['who']),
      unattended: json['unattended'] as bool?,
      step: (json['step'] as num?)?.toInt(),
      next: json['next'] as String?,
      adminOnly: json['admin_only'] as String?,
      closeWarning: json['close_warning'] as String?,
      callMax: (json['call_max'] as num?)?.toInt(),
      canWait: json['wait'] == true,
      decides: json['decides'] as String?,
      passed: json['passed'] as String?,
      since: AlertWho._at(json['since']),
      offHours: json['off_hours'] == true,
      fault: AlertFault.parse(json['fault']) ?? const AlertFault(),
    );
  }

  /// Vacío: motor apagado, o la alerta ya no está abierta.
  final AlertGroup? serverGroup;
  final String? serverLevel;

  /// Puesto del que habla la alerta, si su título no lo dice ya.
  final String? post;

  /// Ya subió al administrador y nadie la atiende: la alarma le sigue sonando también al supervisor y a monitoreo.
  final bool rings;

  /// Qué pasó (`alerts.kind`), si le falta un guarda y si se resuelve aprobando el teléfono. Lo decide la base; la app nunca lo saca del
  /// título. Vacío = todavía no se sabe (la fila llegó sin el dato): no es un "no", y se vuelve a pedir la alerta.
  final String? kind;
  final bool? needsCover;
  final bool? phoneGrant;

  final AlertWho? who;

  /// Nadie la lleva: le está sonando a quien le toca. Vacío = pánico o cerrada.
  final bool? unattended;

  /// En qué paso va (1 supervisor, 2 monitoreo, 3 administración) y a quién le suena después: "monitoreo", "la administración".
  final int? step;
  final String? next;

  /// Por qué solo la cierra el administrador. Vacío = la puede cerrar cualquiera de los que la atienden.
  final String? adminOnly;

  /// Qué va a pasar si se cierra ahora, con la causa todavía viva.
  final String? closeWarning;

  /// Hasta cuántos minutos se puede esperar si se confirma por llamada. Vacío = esta alerta no se confirma así.
  final int? callMax;

  /// Quien mira puede decidir que se espere a [who]; si no, [decides] dice quién.
  final bool canWait;
  final String? decides;

  /// Por qué la tiene la administración, si la pasó el sistema: nadie la atendió, sigue a otra que ya la tenía o el puesto ya está cubierto.
  /// Vacío = no está con administración, o la pasó una persona.
  final String? passed;

  /// Desde cuándo la alerta dice lo que dice: si empeoró, desde entonces; si no, desde que nació. Lo decide la base (`private.alert_fact`).
  final DateTime? since;

  /// No le suena a nadie porque a esta hora el puesto no pide guarda (`private.alert_off_hours`).
  final bool offHours;

  /// La falta: quién la decide, si está por decidir y quién la reportó (`private.alert_card_fault`).
  final AlertFault fault;

  /// Por qué la ve y no la oye. Vacío = suena como siempre.
  String? get quiet => offHours ? 'No suena: a esta hora el puesto no pide guarda.' : null;

  /// "Alerta desde hoy 10:06 AM". [createdAt] vale mientras el servidor no mande la hora.
  String sinceText(DateTime? createdAt) {
    final at = since ?? createdAt?.toLocal();
    return at == null ? '' : 'Alerta desde ${fmtNear(at)}';
  }

  /// "a monitoreo", "a la administración", "al supervisor".
  String get toNext => alertToNext(next);

  static const _groups = {
    'actuar_ya': AlertGroup.actNow,
    'hoy': AlertGroup.today,
    'por_decidir': AlertGroup.toDecide,
    'en_curso': AlertGroup.inProgress,
    'volvio_sola': AlertGroup.backAlone,
    'cuando_se_pueda': AlertGroup.whenPossible,
  };
  static const _levels = {'rojo': 'red', 'naranja': 'orange', 'amarillo': 'yellow', 'gris': 'none', 'verde': 'none'};

  /// Nivel con que se pinta: red | orange | yellow | none.
  String level(String severity) => serverLevel ?? severity;

  AlertGroup group({required String severity, required bool escalated}) =>
      serverGroup ??
      (escalated || severity == 'red'
          ? AlertGroup.actNow
          : severity == 'orange'
              ? AlertGroup.today
              : AlertGroup.whenPossible);

  /// "Puesto sin guarda · Portón": con dos puestos solos, cada fila dice cuál es.
  String title(String title) => post == null ? title : '$title · $post';
}

String alertToNext(String? next) => 'a ${next ?? 'la administración'}'.replaceFirst('a el ', 'al ');
