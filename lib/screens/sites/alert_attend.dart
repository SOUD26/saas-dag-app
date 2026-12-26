import 'dart:async';
import '../../alerts/alert_card.dart';
import '../../place.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../admin/admin_ui.dart' show kOk, toast;
import '../supervisor/cover_arrive.dart' show CoverArriveAction, coverButtonHere, coverHintFor;
import 'alert_cover.dart' show alertCoverSender;
import 'site_data.dart' show kYellow;
import '../../util/clock.dart';

// Quién lleva una alerta, hasta qué hora y qué toca hacer. Lo decide el servidor (`alert_card.who`, contrato: una sola escalera); aquí solo
// se dice en palabras, igual en la fila, la hoja, la conversación y la ficha del administrador. El pánico tiene su propio motor y sigue
// leyendo sus columnas `attend_*`.

const attendColumns = 'attend_state, attend_name, attend_eta, attend_by, attend_arrived_at';

/// Filtro para las listas: lo rojo y lo naranja, y lo que se mira cuando se pueda.
const attendOrFilter = 'severity.in.(red,orange,yellow)';

/// Cómo va quien se comprometió con la alerta.
enum TakePhase {
  /// Va en camino y se le espera.
  going,

  /// Se hizo cargo hasta una hora, sin tener que ir.
  handling,

  /// Habló con el guarda por teléfono: se espera a que su teléfono vuelva.
  call,

  /// Llegó: tiene unos minutos para resolverla.
  onSite,

  /// Pidió otra hora y nadie ha decidido si se le espera.
  asked,

  /// No cumplió, o avisó que no puede.
  late,

  /// El puesto ya tiene a alguien.
  covered,
}

class AlertTake {
  const AlertTake._(this.phase, this.name, this.card);
  final TakePhase phase;
  final String name;
  final AlertCard card;

  AlertWho? get who => card.who;

  /// Va a un puesto sin guarda ("Voy a cubrir"), no a ver la alerta.
  bool get covering => who?.how == 'cubre';

  /// Alguien va al puesto y se le espera, o ya está en él.
  bool get covered => phase == TakePhase.covered || covering && valid;

  /// Se le espera: mientras tanto no le suena a nadie.
  bool get valid => const {TakePhase.going, TakePhase.handling, TakePhase.call, TakePhase.onSite}.contains(phase);

  /// Quien lleva la alerta, o null si nadie se ha comprometido, si está cerrada o si es un pánico.
  static AlertTake? of(Map<String, dynamic>? a) => a == null || a['resolved_at'] != null || a['case_state'] == 'closed'
      ? null
      : from(AlertCard.parse(a['alert_card']), source: '${a['source']}', state: a['attend_state'] as String?, name: a['attend_name'] as String?);

  static AlertTake? from(AlertCard card, {required String source, String? state, String? name}) {
    if (source == 'panic') return null;
    // En una alerta de presencia el puesto ya tenía guarda: que terminó lo dice la propia alerta.
    if (state == 'cumplido') return source == 'presence' ? null : AlertTake._(TakePhase.covered, name ?? 'Alguien', card);
    final w = card.who;
    if (w == null) return null;
    final phase = w.asked != null
        ? TakePhase.asked
        : !w.valid
            ? TakePhase.late
            : switch (w.how) {
                'llamada' => TakePhase.call,
                'cubre' => TakePhase.going,
                _ => switch (state) { 'en_sitio' => TakePhase.onSite, 'tomada' => TakePhase.handling, _ => TakePhase.going },
              };
    return AlertTake._(phase, w.name, card);
  }

  String get _hm => who?.until == null ? '' : timeOf(who!.until!);

  /// La hora prometida ya pasó. Si no, dejó de valer antes: avisó que no puede.
  bool get _missed => who?.until != null && !who!.until!.isAfter(DateTime.now());

  /// Dos o tres palabras, para la etiqueta de color.
  String get label => switch (phase) {
        TakePhase.going => 'En camino',
        TakePhase.handling => 'Alguien a cargo',
        TakePhase.call => 'Confirmado por llamada',
        TakePhase.onSite => 'En el sitio',
        TakePhase.asked => 'Pide otra hora',
        TakePhase.late => !covering ? 'No cumplió' : _missed ? 'No llegó a la hora' : 'No puede llegar',
        TakePhase.covered => 'Cubierto',
      };

  Color get color => phase == TakePhase.covered ? kOk : (valid ? kYellow : AppColors.danger);

  IconData get icon => switch (phase) {
        TakePhase.going => Icons.directions_walk_rounded,
        TakePhase.handling => Icons.visibility_rounded,
        TakePhase.call => Icons.phone_in_talk_rounded,
        TakePhase.onSite => Icons.place_rounded,
        TakePhase.asked => Icons.schedule_rounded,
        TakePhase.late => Icons.warning_amber_rounded,
        TakePhase.covered => Icons.verified_rounded,
      };

  /// Una línea, para las filas de las listas.
  String get line => switch (phase) {
        TakePhase.going => 'En camino: $name${_hm.isEmpty ? '' : ' · llega $_hm'}',
        TakePhase.handling => 'A cargo de $name${_hm.isEmpty ? '' : ' · hasta las $_hm'}',
        TakePhase.call => 'Confirmado por llamada: $name${_hm.isEmpty ? '' : ' · se espera hasta las $_hm'}',
        TakePhase.onSite => 'En el sitio: $name${_hm.isEmpty ? '' : ' · resolver antes de las $_hm'}',
        TakePhase.asked => '$name pide llegar a las ${timeOf(who!.asked!)} · falta decidir',
        TakePhase.late => '$label: $name',
        TakePhase.covered => 'Cubierto: $name',
      };

  /// Qué pasa ahora, para la tarjeta de la alerta.
  String get title => switch (phase) {
        TakePhase.going => '$name va en camino${covering ? ' a cubrir el puesto' : ''}${_hm.isEmpty ? '' : ' · llega a las $_hm'}.',
        TakePhase.handling => '$name se hizo cargo${_hm.isEmpty ? '' : ' hasta las $_hm'}.',
        TakePhase.call => '$name habló con el guarda por teléfono: está en el puesto.${_hm.isEmpty ? '' : ' Se espera a su teléfono hasta las $_hm.'}',
        TakePhase.onSite => '$name ya está en el sitio${_hm.isEmpty ? '' : ' · debe resolverla antes de las $_hm'}.',
        TakePhase.asked => '$name iba a llegar${_hm.isEmpty ? '' : ' a las $_hm'} y ahora dice que a las ${timeOf(who!.asked!)}.',
        TakePhase.late when !covering => who?.how == 'llamada'
            ? '$name confirmó por llamada que el guarda está, pero su teléfono no volvió${_hm.isEmpty ? '' : ' a las $_hm'}.'
            : '$name se había comprometido${_hm.isEmpty ? '' : ' hasta las $_hm'} y la alerta sigue sin resolver.',
        TakePhase.late => _missed
            ? '$name iba a cubrir y no llegó${_hm.isEmpty ? '' : ' a las $_hm'}. El puesto puede estar sin guarda.'
            : '$name ya no puede ir a cubrir${_hm.isEmpty ? '' : ': lo esperaban a las $_hm'}. El puesto puede estar sin guarda.',
        TakePhase.covered => 'Cubierto: $name ya está en el puesto.',
      };

  /// Qué toca hacer o qué va a pasar.
  String get next => switch (phase) {
        TakePhase.covered => 'La emergencia está resuelta. La alerta sigue abierta hasta que se decida el resultado del caso.',
        TakePhase.asked => card.canWait ? 'Decida: esperar a $name o mandar a otra persona.' : card.decides ?? 'Falta decidir si se le espera.',
        TakePhase.late => covering ? (card.canWait ? 'Mande a otra persona, espere a $name o llame.' : card.decides ?? 'Mande a alguien o llame.') : 'Atiéndala usted o llame.',
        _ => 'Si a esa hora no ${phase == TakePhase.going ? 'llegó' : 'se resolvió'}, vuelve a sonar${card.step == 3 ? '' : ' y sube ${card.toNext}'}.',
      };

  /// El motivo de la hora que vale (o de la que pidió), si lo dio.
  String? get reason {
    final n = (phase == TakePhase.asked ? who?.askedNote : who?.note)?.trim() ?? '';
    if (n.isEmpty || phase == TakePhase.covered) return null;
    return phase == TakePhase.call ? 'Lo que dijo: $n' : '${who!.moved && phase == TakePhase.going ? 'La hora ya se cambió una vez. ' : ''}Motivo: $n';
  }
}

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

/// Texto corto del estado para las filas de las listas (null si nadie se ha comprometido).
String? attendSummary(Map<String, dynamic> a) {
  if (a['source'] != 'panic') return AlertTake.of(a)?.line;
  final name = (a['attend_name'] as String?) ?? 'Alguien';
  final eta = attendHm(a['attend_eta'] as String?);
  return switch (a['attend_state']) {
    'a_distancia' => 'Lo atiende a distancia: $name',
    'en_camino' => 'En camino: $name${eta.isEmpty ? '' : ' · llega $eta'}',
    'tomada' => 'Tomada por $name${eta.isEmpty ? '' : ' · resolver antes de $eta'}',
    'en_sitio' => 'En el sitio: $name${eta.isEmpty ? '' : ' · resolver antes de $eta'}',
    'tarde' => 'Volvió a sonar: nadie marcó la llegada',
    _ => null,
  };
}

/// Pregunta en cuántos minutos llega. Devuelve la hora estimada, o null si cancela.
Future<DateTime?> askArrivalEta(BuildContext context) async {
  var min = 15;
  return showDialog<DateTime>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        title: const Text('¿En cuántos minutos llega?'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final m in const [10, 15, 20, 30, 45])
              ChoiceChip(label: Text('$m min'), selected: min == m, onSelected: (_) => setS(() => min = m)),
          ]),
          const SizedBox(height: 10),
          const Text(
              'Marque "Llegué al sitio" con el GPS al llegar. Si a esa hora no llegó, la alerta vuelve a sonar y sube al siguiente.',
              style: TextStyle(color: AppColors.muted, fontSize: 12)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, DateTime.now().add(Duration(minutes: min))), child: const Text('Voy en camino')),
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

/// Quién lleva la alerta, hasta qué hora y qué toca hacer. Con [onArrive] sale "Llegué al sitio" (quien cubre
/// la marca con el QR si el sitio lo tiene, y solo desde el teléfono). Con [onWait], "Esperar a…" si a quien mira le toca decidirlo.
Widget attendCard(Map<String, dynamic>? a, {VoidCallback? onArrive, VoidCallback? onWait, bool busy = false}) {
  if (a?['source'] == 'panic') return _panicCard(a!, onArrive: onArrive, busy: busy);
  final t = AlertTake.of(a);
  if (t == null) return const SizedBox.shrink();
  return takeCard(t, sender: alertCoverSender(a!), shiftId: a['cover_shift'] as String?, siteId: a['site_id'] as String?, onArrive: onArrive, onWait: onWait, busy: busy);
}

Widget takeCard(AlertTake t,
    {String? sender, String? shiftId, String? siteId, VoidCallback? onArrive, VoidCallback? onWait, bool busy = false, List<Widget> actions = const []}) {
  final arrive = onArrive != null && t.phase != TakePhase.onSite && t.phase != TakePhase.covered;
  return _box(t.icon, t.color, t.title, lines: [
    if (sender != null) 'Lo mandó $sender.',
    if (t.reason != null) t.reason!,
    t.next,
  ], actions: [
    if (onWait != null && t.covering && !t.valid && t.card.canWait)
      OutlinedButton.icon(
        style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
        onPressed: busy ? null : onWait,
        icon: const Icon(Icons.schedule_rounded),
        label: Text('Esperar a ${t.name}'),
      ),
    if (arrive && t.covering && coverButtonHere)
      CoverArriveAction(
        shiftId: '$shiftId',
        siteId: siteId,
        builder: (label, _) => FilledButton(onPressed: busy ? null : onArrive, child: Text(label)),
      )
    else if (arrive && t.covering)
      Text(coverHintFor(siteId))
    else if (arrive)
      _arriveButton(onArrive, busy),
    ...actions,
  ]);
}

Widget _arriveButton(VoidCallback onArrive, bool busy) => FilledButton.icon(
      onPressed: busy ? null : onArrive,
      icon: const Icon(Icons.my_location_rounded),
      label: const Text('Llegué al sitio'),
    );

/// El pánico: su motor escribe las columnas `attend_*` y tiene sus propios plazos.
Widget _panicCard(Map<String, dynamic> a, {VoidCallback? onArrive, bool busy = false}) {
  final st = a['attend_state'] as String?;
  if (st == null || a['resolved_at'] != null || a['case_state'] == 'closed') return const SizedBox.shrink();
  final name = (a['attend_name'] as String?) ?? 'Alguien';
  final eta = attendHm(a['attend_eta'] as String?);
  final (IconData, Color, String) v = switch (st) {
    // Monitoreo no se mueve de su puesto: sin hora ni llegada suya.
    'a_distancia' => (Icons.support_agent_rounded, kYellow, '$name lo atiende a distancia, desde monitoreo: nadie va en camino todavía. A los 10 min vuelve a sonar y ahí el supervisor puede tocar "VOY EN CAMINO".'),
    'en_camino' => (Icons.directions_walk_rounded, kYellow, '$name va en camino${eta.isEmpty ? '' : ' · llega a las $eta'}. Debe marcar "Llegué al sitio".'),
    'en_sitio' => (Icons.place_rounded, kYellow, '$name ya está en el sitio${eta.isEmpty ? '' : ' · debe resolverla antes de las $eta'}.'),
    'tarde' => (Icons.warning_amber_rounded, AppColors.danger, 'El pánico volvió a sonar: nadie marcó "Llegué al sitio" a tiempo.'),
    _ => (Icons.visibility_rounded, kYellow, '$name la tomó${eta.isEmpty ? '' : ' · debe resolverla antes de las $eta'}.'),
  };
  return _box(v.$1, v.$2, v.$3, actions: [if (onArrive != null && st != 'en_sitio') _arriveButton(onArrive, busy)]);
}

Widget _box(IconData icon, Color color, String title, {List<String> lines = const [], List<Widget> actions = const []}) => Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
              for (final l in lines) Padding(padding: const EdgeInsets.only(top: 4), child: Text(l, style: const TextStyle(fontSize: 14))),
            ]),
          ),
        ]),
        for (final b in actions) ...[const SizedBox(height: 10), b],
      ]),
    );
