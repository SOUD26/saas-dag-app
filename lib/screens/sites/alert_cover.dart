import 'package:flutter/material.dart';

import '../supervisor/shift_cover.dart' show coverReplaceLabel, showSiteCoverPicker;

/// "Voy a cubrir" desde una alerta: una sola regla de cuándo sale y un solo botón, para la conversación de la alerta
/// (alert_chat.dart) y para la hoja corta de las alertas que no tienen guarda (site_alerts_card.dart).
///
/// Antes el botón vivía dentro de la conversación con el guarda, y la roja que nace cuando quien cubría toca "Me voy"
/// no tiene guarda: se abría la hoja corta, que nunca tuvo el botón (22 dic, fallas-pantalla-pr199-206, punto 5).
/// El contrato de turnos (R15, R17) dice que se cubre desde la alerta de ese puesto: el botón sale según la alerta.

/// ¿Es una alerta que se resuelve poniendo a alguien en el puesto? (puesto sin guarda / guarda sin iniciar turno)
bool alertNeedsCover(Map<String, dynamic>? a) =>
    a != null &&
    a['site_id'] is String &&
    (a['source'] == 'late_start' ||
        (a['source'] == 'relief' &&
            // El caso del relevo toma el título de los 30 min si ese aviso se le juntó.
            ('${a['title']}' == 'Puesto sin guarda' ||
                '${a['title']}'.startsWith('El puesto sigue sin guarda') ||
                '${a['title']}'.startsWith('El relevo no llegó (30 min)'))));

bool _open(Map<String, dynamic>? a) => a?['resolved_at'] == null && a?['case_state'] != 'closed';

/// ¿Se le ofrece cubrir a quien mira esta alerta? Tenga o no guarda la alerta: lo que falta es gente en el puesto.
/// Estas pantallas solo las abren la administración, el supervisor y monitoreo; [role] decide cómo se llama el botón.
/// A la administración y al supervisor, "Voy a cubrir"; a monitoreo, "Mandar a alguien" (no sale de su puesto: manda a un
/// guarda; Isaac, 23 dic). No en una alerta cerrada, ni si ya hay alguien en camino o cubriendo ("tarde" = quien iba no
/// llegó o avisó que no puede llegar: se manda a otro). Si de verdad se puede lo decide el servidor al abrir.
bool alertOffersCover(Map<String, dynamic>? a, String role) =>
    alertNeedsCover(a) && _open(a) && (a?['cover_state'] == null || a?['cover_state'] == 'tarde');

/// ¿Se le ofrece "Cambiar a quien va"? Solo con alguien EN CAMINO: entonces cubrir no se ofrece (nadie le pasa por encima
/// sin enterarse) y esta es la acción secundaria, que pide confirmar con el nombre. Quién puede de verdad lo decide el
/// servidor (supervisores del sitio y administración; monitoreo, solo a quien mandó monitoreo) y, si no, lo explica.
bool alertOffersReplace(Map<String, dynamic>? a, String role) =>
    alertNeedsCover(a) && _open(a) && a?['cover_state'] == 'en_camino';

/// Cómo se llama cubrir para quien mira.
String alertCoverLabel(String role) => role == 'monitor' ? 'Mandar a alguien' : AlertCoverButton.label;

/// Quién mandó a quien va en camino, si no se mandó solo (`response_name` = quien lo decidió; lo pone el servidor al
/// guardar la cobertura). Así el supervisor del sitio ve que fue monitoreo u otra persona.
String? alertCoverSender(Map<String, dynamic> a) {
  final by = (a['response_name'] as String?)?.trim() ?? '';
  if (a['cover_state'] != 'en_camino' || a['response_kind'] != 'on_way' || by.isEmpty || by == a['cover_name']) return null;
  return by;
}

/// Qué decirle a quien abre una alerta de puesto que no tiene guarda, según cómo va su cobertura (`alerts.cover_state`).
/// Quien cubre cuenta como el guarda desde que llega (contrato de turnos, R17): con alguien ahí no se dice "sin guarda".
String alertPostHint(Map<String, dynamic> a) => switch (a['cover_state']) {
      'en_camino' => '${a['cover_name'] ?? 'Alguien'} ya va en camino a cubrir el puesto${alertCoverSender(a) == null ? '' : ' (lo mandó ${alertCoverSender(a)})'}. Si no llega a la hora que dijo o avisa '
          'que no puede llegar, la alerta vuelve a rojo.',
      'cubierto' => 'El puesto ya tiene quien lo cubre. La alerta sigue abierta hasta que un guarda lo reciba o se cierre el caso.',
      'tarde' => 'Quien iba a cubrir no llegó o avisó que no puede llegar: el puesto sigue sin guarda. Se puede mandar a otra persona.',
      _ => 'El puesto está sin guarda: deja de sonar cuando alguien va a cubrirlo o un guarda lo recibe.',
    };

/// Abre "¿quién cubre?" para el puesto de la alerta (el mismo flujo de cubrir turno: en camino, hora estimada y llegada
/// que se marca sola). Devuelve true si se guardó.
Future<bool> coverFromAlert(BuildContext context, Map<String, dynamic> a) =>
    showSiteCoverPicker(context, a['site_id'] as String, postId: a['post_id'] as String?);

/// El botón. [wide] = a todo el ancho (hoja corta, o alerta sin conversación); si no, una ficha entre las respuestas rápidas.
class AlertCoverButton extends StatelessWidget {
  const AlertCoverButton({super.key, required this.onPressed, this.wide = false, this.role = 'supervisor'});
  final VoidCallback? onPressed;
  final bool wide;
  final String role;

  static const label = 'Voy a cubrir';

  @override
  Widget build(BuildContext context) {
    final text = alertCoverLabel(role);
    final icon = role == 'monitor' ? Icons.person_add_alt_1_rounded : Icons.directions_walk_rounded;
    return wide
        ? FilledButton.icon(onPressed: onPressed, icon: Icon(icon), label: Text(text))
        : ActionChip(
            avatar: Icon(icon, size: 18),
            label: Text(text, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            onPressed: onPressed,
          );
  }
}

/// "Cambiar a quien va": acción secundaria (sin relleno) que sale en vez de cubrir cuando ya va alguien en camino.
class AlertReplaceButton extends StatelessWidget {
  const AlertReplaceButton({super.key, required this.onPressed, this.wide = false});
  final VoidCallback? onPressed;
  final bool wide;

  @override
  Widget build(BuildContext context) => wide
      ? OutlinedButton.icon(
          onPressed: onPressed,
          icon: const Icon(Icons.published_with_changes_rounded),
          label: const Text(coverReplaceLabel),
        )
      : ActionChip(
          avatar: const Icon(Icons.published_with_changes_rounded, size: 18),
          label: const Text(coverReplaceLabel, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          onPressed: onPressed,
        );
}
