import '../util/clock.dart';
import 'panic_screens.dart';

/// Lo que dice la pantalla de un pánico según vaya por un sitio (el del guarda) o por la persona (`site_id` vacío: el
/// SOS en ruta del supervisor y del administrador, y el del guarda que no está de turno y no tiene sitio). Una sola
/// lectura de la fila de `panic_events` para la alarma, la franja roja y el caso: ninguna pantalla decide por su cuenta
/// qué es "en ruta" ni qué es "no está de turno".
class PanicRouteView {
  PanicRouteView(this.e);
  final Map<String, dynamic> e;

  /// Va por la persona = sin sitio.
  bool get route => e['site_id'] == null && e['sites'] is! Map;

  /// El guarda que pidió ayuda sin estar de turno y sin sitio (en el servidor: `private.panic_off_duty`).
  bool get offDuty => route && e['sender_role'] == 'guard';

  String get name => e['sender_name'] as String? ?? 'Alguien';
  String get firstName => name.split(' ').first;

  /// Título grande de la alarma para quien la recibe.
  String get heading => !route
      ? PanicScreens.of('suena', PanicEye.goes).title
      : offDuty
          ? 'PIDIÓ AYUDA'
          : (e['sender_role'] == 'company_admin' ? 'SOS DEL ADMINISTRADOR' : 'SOS DEL SUPERVISOR');

  /// Dónde: el nombre del sitio, "En ruta" o "No está de turno".
  String get place => offDuty
      ? 'No está de turno'
      : route
          ? 'En ruta'
          : ((e['sites'] is Map ? (e['sites'] as Map)['name'] : null) as String? ?? 'Sitio');

  /// Botón de llegada: en ruta se llega junto a la persona, no a un sitio.
  String get arriveButton => route ? 'LLEGUÉ' : 'LLEGUÉ AL SITIO';

  /// A quién le vuelve a sonar si nadie marca la llegada. El de un guarda que no está de turno no despierta de una vez al
  /// administrador (Isaac, 24 dic); cuándo le toca lo decide el servidor (`private.panic_ring`).
  String get ringsAgain =>
      offDuty ? 'a supervisores y monitoreo y, si nadie lo atiende, después al administrador' : 'a todos';

  String get arriveHelp => route
      ? 'Al llegar junto a $firstName toque "LLEGUÉ". Si nadie lo marca en 10 min, el pánico vuelve a sonar $ringsAgain.'
      : 'Al llegar toque "LLEGUÉ AL SITIO". Si nadie lo marca en 10 min, el pánico vuelve a sonar a todos.';

  /// Adónde ir. En ruta: la posición MÁS RECIENTE de la persona (`pos_*`), no la de cuando apretó; el sitio no existe.
  /// Con sitio: donde apretó el guarda y, si no hay, el sitio.
  ({double lat, double lng})? get target {
    double? n(Object? v) => (v as num?)?.toDouble();
    final site = e['sites'] is Map ? e['sites'] as Map : const {};
    final (lat, lng) = route && e['pos_lat'] != null && e['pos_lng'] != null
        ? (n(e['pos_lat']), n(e['pos_lng']))
        : (e['lat'] != null && e['lng'] != null ? (n(e['lat']), n(e['lng'])) : (n(site['lat']), n(site['lng'])));
    return lat == null || lng == null ? null : (lat: lat, lng: lng);
  }

  /// Cuándo se tomó la posición que se muestra cuando va por la persona.
  DateTime? get _posAt => DateTime.tryParse('${e['pos_at'] ?? e['happened_at'] ?? ''}')?.toLocal();

  /// La posición es de ANTES de que pidiera ayuda (más de 10 minutos): es donde estuvo, no donde está. Le pasa al
  /// guarda que no está de turno, cuyo teléfono dejó de reportar al cerrar el turno (puede ser de hace días).
  bool get targetIsOld {
    final at = _posAt;
    if (!route || target == null || at == null) return false;
    final asked = DateTime.tryParse('${e['happened_at'] ?? e['created_at'] ?? ''}')?.toLocal() ?? DateTime.now();
    return asked.difference(at) > const Duration(minutes: 10);
  }

  /// Qué es esa ubicación, con su fecha y hora y su precisión cuando va por la persona (una posición sin fecha engaña:
  /// la de hace 20 días se leería como de hoy). [now] es solo para las pruebas.
  String? targetLabelAt({DateTime? now}) {
    if (target == null) return route ? 'Sin ubicación de $firstName todavía: llámelo.' : null;
    if (!route) return e['lat'] != null && e['lng'] != null ? 'Ubicación del guarda' : 'Ubicación del sitio';
    final at = _posAt;
    final acc = (e['pos_accuracy_m'] as num?)?.round();
    return '${targetIsOld ? 'ÚLTIMA ubicación de $firstName, NO es de ahora' : 'Ubicación de $firstName'}'
        '${at == null ? '' : ' · ${fmtWhen(at, now: now)}'}'
        '${acc == null ? '' : ' · precisión $acc m'}'
        '${targetIsOld ? '. Llame a $firstName para saber dónde está.' : ''}';
  }

  String? get targetLabel => targetLabelAt();
}
