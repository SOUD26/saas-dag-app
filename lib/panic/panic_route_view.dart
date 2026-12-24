import '../util/clock.dart';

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

  /// A los supervisores ese SOS les suena solo desde que el servidor lo subió a ellos (`supervisors_at`): primero
  /// es de monitoreo. Verlo en la lista lo ven desde que nace.
  bool get waitsForSupervisors => offDuty && e['supervisors_at'] == null;

  String get name => e['sender_name'] as String? ?? 'Alguien';
  String get firstName => name.split(' ').first;

  /// Título grande de la alarma para quien la recibe.
  String get heading => !route
      ? 'PÁNICO'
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

  String get arriveHelp => route
      ? 'Al llegar junto a $firstName toque "LLEGUÉ". Si nadie lo marca en 10 min, el pánico vuelve a sonar a todos.'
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

  /// Qué es esa ubicación, con su hora y precisión cuando va por la persona (una posición sin hora engaña).
  String? get targetLabel {
    if (target == null) return route ? 'Sin ubicación de $firstName todavía: llámelo.' : null;
    if (!route) return e['lat'] != null && e['lng'] != null ? 'Ubicación del guarda' : 'Ubicación del sitio';
    final at = DateTime.tryParse('${e['pos_at'] ?? e['happened_at'] ?? ''}')?.toLocal();
    final acc = (e['pos_accuracy_m'] as num?)?.round();
    return 'Ubicación de $firstName'
        '${at == null ? '' : ' · ${timeOf(at)}'}'
        '${acc == null ? '' : ' · precisión $acc m'}';
  }
}
