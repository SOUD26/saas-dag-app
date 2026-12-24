import 'dart:async';
import '../../place.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../alerts/alert_card.dart';
import '../../supabase.dart';
import '../../theme.dart';
import '../admin/admin_ui.dart' show toast;
import 'site_data.dart' show kYellow;
import '../../util/clock.dart';

// Segundo reloj de las alertas (Tanda A): "Voy en camino" con hora, "Llegué al sitio" con GPS y el estado
// en pantalla (en camino / tomada / en el sitio / no llegó a la hora). La lógica vive en el servidor
// (alert_respond, alert_arrive, attend_tick); aquí solo se muestra y se piden la hora y el GPS.

const attendColumns = 'attend_state, attend_name, attend_eta, attend_by, attend_arrived_at, attend_since, call_confirmed_at, call_reason';

/// Filtro para las listas: lo rojo/naranja y también lo que alguien ya tomó (amarillo) sigue visible.
const attendOrFilter = 'severity.in.(red,orange,yellow),cover_state.in.(en_camino,tarde,cubierto),attend_state.in.(en_camino,tomada,en_sitio,tarde)';

String attendHm(String? iso) {
  final d = DateTime.tryParse(iso ?? '')?.toLocal();
  if (d == null) return '';
  return timeOf(d);
}

/// ¿Se resuelve yendo al lugar? (igual que private.attend_needs_presence en el servidor)
bool alertNeedsPresence(Map<String, dynamic>? a) =>
    a != null &&
    a['site_id'] is String &&
    const ['late_start', 'relief', 'other', 'round', 'verification', 'handover', 'overstay', 'curfew'].contains(a['source']);

/// ¿Lo que la frena es una llamada que confirmó que el guarda está en el puesto? (falta que el teléfono lo compruebe)
bool alertCallHold(Map<String, dynamic>? a) => a?['attend_state'] == 'tomada' && _lastWasCall(a);

/// ¿El último compromiso de la alerta fue esa llamada? (vigente o ya vencido)
bool _lastWasCall(Map<String, dynamic>? a) => a?['call_confirmed_at'] != null && a?['call_confirmed_at'] == a?['attend_since'];

/// ¿El guarda contestó que se quedó sin internet? (contrato de alertas, N9)
bool _noData(Map<String, dynamic>? a) => a?['call_reason'] == 'sin_internet';

/// ¿Se ofrece "Hablé con él: está en el puesto"? Solo donde el teléfono del guarda puede comprobarlo después, una vez por
/// alerta y si nadie se comprometió ya (igual que public.alert_respond con 'call_ok' en el servidor).
bool alertCanCallConfirm(Map<String, dynamic>? a) =>
    a != null &&
    a['source'] == 'presence' &&
    a['guard_id'] != null &&
    a['call_confirmed_at'] == null &&
    (a['attend_state'] == null || a['attend_state'] == 'tarde') &&
    a['cover_state'] == null &&
    a['resolved_at'] == null &&
    a['case_state'] != 'closed';

/// Texto corto del estado para las filas de las listas (null si la alerta no tiene reloj en marcha).
String? attendSummary(Map<String, dynamic> a) {
  final name = (a['attend_name'] as String?) ?? 'Alguien';
  final eta = attendHm(a['attend_eta'] as String?);
  switch (a['attend_state']) {
    case 'a_distancia':
      return 'Lo atiende a distancia: $name';
    case 'en_camino':
      return 'En camino: $name${eta.isEmpty ? '' : ' · llega $eta'}';
    case 'tomada' when alertCallHold(a) && _noData(a):
      return 'Sin internet, confirmado por llamada: $name${eta.isEmpty ? '' : ' · espera hasta las $eta'}';
    case 'tomada' when alertCallHold(a):
      return 'Confirmado por llamada: $name${eta.isEmpty ? '' : ' · falta el teléfono antes de $eta'}';
    case 'tomada':
      return 'Tomada por $name${eta.isEmpty ? '' : ' · resolver antes de $eta'}';
    case 'en_sitio':
      return 'En el sitio: $name${eta.isEmpty ? '' : ' · resolver antes de $eta'}';
    case 'tarde' when a['source'] == 'panic':
      return 'Volvió a sonar: nadie marcó la llegada';
    case 'tarde' when _lastWasCall(a):
      return 'Volvió a rojo: $name lo confirmó por llamada y el teléfono sigue sin reportar';
    case 'tarde':
      return 'Volvió a rojo: $name no cumplió a tiempo';
  }
  return null;
}

/// Pregunta en cuántos minutos llega (o, si la alerta no se resuelve yendo al sitio, en cuántos la resuelve).
/// Devuelve la hora del compromiso, o null si cancela.
Future<DateTime?> askArrivalEta(BuildContext context, {bool presence = true}) async {
  var min = 15;
  return showDialog<DateTime>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        title: Text(presence ? '¿En cuántos minutos llega?' : '¿En cuántos minutos la resuelve?'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final m in const [10, 15, 20, 30, 45])
              ChoiceChip(label: Text('$m min'), selected: min == m, onSelected: (_) => setS(() => min = m)),
          ]),
          const SizedBox(height: 10),
          Text(
              presence
                  ? 'Debe marcar "Llegué al sitio" con el GPS a esa hora. Si no, la alerta vuelve a rojo y suena otra vez.'
                  : 'Queda a su nombre con esa hora y deja de sonar a los demás. Si a esa hora sigue abierta, vuelve a rojo y suena otra vez.',
              style: const TextStyle(color: AppColors.muted, fontSize: 12)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, DateTime.now().add(Duration(minutes: min))), child: Text(presence ? 'Voy en camino' : 'Me comprometo')),
        ],
      ),
    ),
  );
}

/// Última lectura de [readGps] con su precisión y marca de GPS falso.
Place lastGpsPlace = Place.none;

/// Lee el GPS (null si no hay permiso, no hay señal o el GPS está apagado).
Future<({double lat, double lng})?> readGps() async {
  lastGpsPlace = Place.none;
  try {
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
    final allowed = perm != LocationPermission.denied && perm != LocationPermission.deniedForever;
    if (allowed && await Geolocator.isLocationServiceEnabled()) {
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 20)),
      );
      lastGpsPlace = Place.fromPosition(p); // precisión y GPS falso de esta lectura (para la evidencia)
      return (lat: p.latitude, lng: p.longitude);
    }
  } catch (_) {
    // Sin GPS: el servidor lo rechaza y lo anota.
  }
  return null;
}

String _msg(Object e, String fallback) => e is PostgrestException && e.message.isNotEmpty ? e.message : fallback;

/// "Llegué al sitio" en una alerta. Devuelve true si el servidor aceptó la llegada.
Future<bool> alertArrive(BuildContext context, String alertId) async {
  final pos = await readGps();
  final place = lastGpsPlace;
  try {
    final r = await supabase.rpc('alert_arrive', params: {'p_alert_id': alertId, 'p_lat': pos?.lat, 'p_lng': pos?.lng});
    if (place.hasFix) unawaited(sendPlaceEvidence('arrival', alertId, place));
    final m = Map<String, dynamic>.from(r as Map);
    if (!context.mounted) return m['ok'] == true;
    if (m['ok'] == true) {
      toast(context, 'Llegada marcada. Ahora resuelva la alerta.');
      return true;
    }
    toast(context, '${m['message'] ?? 'No se pudo marcar la llegada.'}');
    return false;
  } catch (e) {
    if (context.mounted) toast(context, _msg(e, 'No se pudo marcar la llegada. Revise su conexión e intente de nuevo.'));
    return false;
  }
}

/// Tarjeta con el estado del segundo reloj. Con [onArrive] sale el botón "Llegué al sitio". [card]: el grupo más
/// reciente del servidor, si quien la muestra ya lo leyó; si no, el que trae la fila.
Widget attendCard(Map<String, dynamic>? a, {AlertCard? card, VoidCallback? onArrive, bool busy = false}) {
  final st = a?['attend_state'] as String?;
  if (st == null || a?['resolved_at'] != null || a?['case_state'] == 'closed') return const SizedBox.shrink();
  // La llamada esperaba al teléfono y el teléfono ya volvió: no queda nada que esperar.
  if (_lastWasCall(a) && (card ?? AlertCard.parse(a?['alert_card'])).serverGroup == AlertGroup.backAlone) return const SizedBox.shrink();
  final name = (a?['attend_name'] as String?) ?? 'Alguien';
  final eta = attendHm(a?['attend_eta'] as String?);
  final (IconData, Color, String) v = switch (st) {
    // Monitoreo no se mueve de su puesto: sin hora ni llegada suya.
    'a_distancia' => (Icons.support_agent_rounded, kYellow, '$name lo atiende a distancia, desde monitoreo: nadie va en camino todavía. A los 10 min vuelve a sonar y ahí el supervisor puede tocar "VOY EN CAMINO".'),
    'en_camino' => (Icons.directions_walk_rounded, kYellow, '$name va en camino${eta.isEmpty ? '' : ' · llega a las $eta'}. Debe marcar "Llegué al sitio".'),
    'en_sitio' => (Icons.place_rounded, kYellow, '$name ya está en el sitio${eta.isEmpty ? '' : ' · debe resolverla antes de las $eta'}.'),
    'tarde' when a?['source'] == 'panic' =>
      (Icons.warning_amber_rounded, AppColors.danger, 'El pánico volvió a sonar: nadie marcó "Llegué al sitio" a tiempo.'),
    'tarde' when _lastWasCall(a) => (
        Icons.warning_amber_rounded,
        AppColors.danger,
        '$name confirmó por llamada que el guarda está en el puesto${_noData(a) ? ' sin internet' : ''}, pero su teléfono sigue sin reportar. La alerta suena otra vez: vaya o mande a alguien.'
      ),
    'tarde' => (Icons.warning_amber_rounded, AppColors.danger, '$name no cumplió a tiempo. La alerta volvió a rojo y suena otra vez.'),
    'tomada' when alertCallHold(a) && _noData(a) => (
        Icons.signal_wifi_off_rounded,
        kYellow,
        'Sin internet, confirmado por llamada. $name habló con el guarda: está en el puesto. Se espera a su teléfono${eta.isEmpty ? '' : ' hasta las $eta'}. Si no reporta, vuelve a sonar.'
      ),
    'tomada' when alertCallHold(a) => (
        Icons.phone_in_talk_rounded,
        kYellow,
        '$name habló con el guarda: dice que está en el puesto. Falta que su teléfono lo compruebe${eta.isEmpty ? '' : ' antes de las $eta'}. Si no reporta, vuelve a sonar.'
      ),
    _ => (Icons.visibility_rounded, kYellow, '$name se comprometió a resolverla${eta.isEmpty ? '' : ' antes de las $eta'}.'),
  };
  return Container(
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: v.$2.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: v.$2),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(v.$1, color: v.$2),
        const SizedBox(width: 10),
        Expanded(child: Text(v.$3, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15))),
      ]),
      if (onArrive != null && st != 'en_sitio') ...[
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: busy ? null : onArrive,
          icon: const Icon(Icons.my_location_rounded),
          label: const Text('Llegué al sitio'),
        ),
      ],
    ]),
  );
}
