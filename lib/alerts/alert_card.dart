/// Lo que el servidor dice de una alerta para pintar su fila (`public.alert_card`): en qué grupo va, de qué color y de qué
/// puesto habla. Es la única respuesta a "¿todavía urge?" para administrador, supervisor y monitoreo: las pantallas la leen,
/// no la vuelven a calcular con `severity` (ese es el nivel con que nació).
///
/// Con el motor nuevo apagado el servidor no manda grupo ni color y [level] y [group] siguen la regla de siempre.
enum AlertGroup { actNow, today, toDecide, inProgress, backAlone, whenPossible }

const kDecideTitle = 'Por decidir falta';
const kDecideHint = 'El guarda ya llegó. Decida si fue falta o justifíquela.';
const kInProgressTitle = 'En curso';
const kInProgressHint =
    'Alguien ya la atiende, va en camino o está en el sitio. No cuentan como por atender hasta que vuelvan a rojo.';

class AlertCard {
  const AlertCard({this.serverGroup, this.serverLevel, this.post, this.rings = false, this.kind, this.needsCover, this.phoneGrant});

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
