import 'package:flutter/material.dart';

import '../supervisor/shift_cover.dart' show showSiteCoverPicker;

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

/// ¿Se le ofrece "Voy a cubrir" a quien mira esta alerta? Tenga o no guarda la alerta: lo que falta es gente en el puesto.
/// No a monitoreo (no va al sitio), ni en una alerta cerrada, ni si ya hay alguien en camino o cubriendo ("tarde" = dijo
/// que iba y no llegó: se puede mandar a otro). Si de verdad se puede lo decide el servidor al abrir (`site_cover_options`).
bool alertOffersCover(Map<String, dynamic>? a, String role) =>
    role != 'monitor' &&
    alertNeedsCover(a) &&
    a?['resolved_at'] == null &&
    a?['case_state'] != 'closed' &&
    (a?['cover_state'] == null || a?['cover_state'] == 'tarde');

/// Qué decirle a quien abre una alerta de puesto que no tiene guarda, según cómo va su cobertura (`alerts.cover_state`).
/// Quien cubre cuenta como el guarda desde que llega (contrato de turnos, R17): con alguien ahí no se dice "sin guarda".
String alertPostHint(Map<String, dynamic> a) => switch (a['cover_state']) {
      'en_camino' => 'Ya va alguien en camino a cubrir el puesto. Si no llega a la hora que dijo, la alerta vuelve a rojo.',
      'cubierto' => 'El puesto ya tiene quien lo cubre. La alerta sigue abierta hasta que un guarda lo reciba o se cierre el caso.',
      'tarde' => 'Quien iba a cubrir no ha llegado: el puesto sigue sin guarda. Se puede mandar a otra persona.',
      _ => 'El puesto está sin guarda: deja de sonar cuando alguien va a cubrirlo o un guarda lo recibe.',
    };

/// Abre "¿quién cubre?" para el puesto de la alerta (el mismo flujo de cubrir turno: en camino, hora estimada y llegada
/// que se marca sola). Devuelve true si se guardó.
Future<bool> coverFromAlert(BuildContext context, Map<String, dynamic> a) =>
    showSiteCoverPicker(context, a['site_id'] as String, postId: a['post_id'] as String?);

/// El botón. [wide] = a todo el ancho (hoja corta, o alerta sin conversación); si no, una ficha entre las respuestas rápidas.
class AlertCoverButton extends StatelessWidget {
  const AlertCoverButton({super.key, required this.onPressed, this.wide = false});
  final VoidCallback? onPressed;
  final bool wide;

  static const label = 'Voy a cubrir';

  @override
  Widget build(BuildContext context) => wide
      ? FilledButton.icon(
          onPressed: onPressed,
          icon: const Icon(Icons.directions_walk_rounded),
          label: const Text(label),
        )
      : ActionChip(
          avatar: const Icon(Icons.directions_walk_rounded, size: 18),
          label: const Text(label, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          onPressed: onPressed,
        );
}
