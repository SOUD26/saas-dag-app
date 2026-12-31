import 'package:flutter/material.dart';

import '../supabase.dart';
import '../theme.dart';
import '../util/clock.dart';

/// Cómo se nombra el resultado de una alerta cerrada. Una alerta que cerró el sistema NO la justificó nadie:
/// decir "Justificada" ahí es inventar una decisión humana. Única dueña de este texto.
String closedLabel(String? outcome, String? closedRole, {String fault = 'Falta del guarda'}) => outcome == 'fault'
    ? fault
    : closedRole == 'system'
        ? 'Se cerró sola'
        : 'Justificada';

/// ¿El caso está cerrado? Lo dice su estado. Que la alerta ya no urja ([alertOver]) no lo cierra: puede faltar decidir la falta.
bool caseClosed(Map<String, dynamic>? a) {
  final state = a?['case_state'];
  return state == 'closed' || state == null && a?['resolved_at'] != null;
}

/// Ya no hay a qué ir ni por qué sonar: el caso se cerró, o alguien la reportó y falta decidir.
bool alertOver(Map<String, dynamic>? a) => a?['resolved_at'] != null || caseClosed(a);

/// Cómo terminó la alerta, dicho al pie de su conversación. Vacío si sigue viva. Quien la cerró es `closed_name`;
/// `resolved_name` es quien hizo que dejara de sonar, y puede ser otra persona. [hint] es lo que falta decidir, según la base.
String? endedText(Map<String, dynamic>? a, {String? hint}) {
  if (!alertOver(a)) return null;
  if (!caseClosed(a)) return hint ?? 'Ya no suena. El caso sigue abierto.';
  final note = ((a?['case_note'] as String?) ?? (a?['resolved_note'] as String?) ?? '').trim();
  final who = a?['closed_name'] as String?;
  final how = a?['closed_role'] == 'system' ? 'Este caso se cerró solo' : 'Este caso está cerrado${who == null ? '' : ' por $who'}';
  // Un solo punto al final aunque la persona ya lo haya puesto.
  final said = note.isEmpty ? '.' : ': $note${RegExp(r'[.!?…]$').hasMatch(note) ? '' : '.'}';
  return '$how$said Un caso cerrado solo se cambia reabriéndolo desde administración.';
}

/// Por qué la tiene la administración, en una fila. "Nadie atendió" solo si nadie había respondido cuando subió.
String passedLabel(Map<String, dynamic> a) {
  if (a['escalated_auto'] != true || AlertReturn.parse(a['alert_return_card'])?.needsPerson == true) return 'Pasado al administrador';
  final first = DateTime.tryParse('${a['first_response_at']}'), passed = DateTime.tryParse('${a['escalated_at']}');
  if (first == null) return 'Escalado (nadie atendió)';
  return passed != null && first.isAfter(passed) ? 'Escalado (nadie atendió a tiempo)' : 'Pasado al administrador';
}

/// Lo que se sabe de una alerta cuya causa terminó sola (`alert_return_info`): cuánto duró, qué dijo el guarda
/// y qué guardó su teléfono. Las reglas (si queda en pausa, si no coincide, si se repite) las da el servidor.
class AlertReturn {
  const AlertReturn(this._j);
  final Map<String, dynamic> _j;

  static AlertReturn? parse(Object? v) => v is Map && v['to'] != null ? AlertReturn(Map<String, dynamic>.from(v)) : null;

  static Future<AlertReturn?> load(String alertId) async =>
      parse(await supabase.rpc('alert_return_info', params: {'p_alert': alertId}));

  bool get hold => _j['hold'] == true;
  bool get mismatch => _j['mismatch'] == true;

  /// Dicen lo mismo, pero ese motivo no cubre todo el corte.
  bool get partial => _j['partial'] == true;

  /// En esta alerta el teléfono se apagó o se quedó sin internet A MANO: solo la cierra el administrador.
  bool get byHand => _j['by_hand'] == true;

  /// Hasta cuándo tiene el guarda para contestar.
  DateTime? get askUntil => DateTime.tryParse('${_j['ask_until']}')?.toLocal();
  int get minutes => (_j['minutes'] as num?)?.toInt() ?? 0;
  String get state => (_j['state'] as String?) ?? '';
  String get span => (_j['span'] as String?) ?? '';
  int? get repeatN => (_j['repeat_n'] as num?)?.toInt();
  int? get repeatDays => (_j['repeat_days'] as num?)?.toInt();
  Map<String, dynamic>? get guard => _map('guard');
  Map<String, dynamic>? get phone => _map('phone');

  Map<String, dynamic>? _map(String k) => _j[k] is Map ? Map<String, dynamic>.from(_j[k] as Map) : null;

  String get duration => minutes < 1
      ? 'menos de 1 min'
      : minutes < 60
          ? '$minutes min'
          : '${minutes ~/ 60} h${minutes % 60 == 0 ? '' : ' ${minutes % 60} min'}';

  /// ¿Se le preguntó al guarda "¿Qué pasó?"? (solo "Sin señales", y solo si su aplicación sabe contestar)
  bool get asked => guard != null || state == 'preguntando' || state == 'sin_respuesta';
}

/// Encabezado de las alertas en pausa: el mismo para administración, supervisión y monitoreo.
const kBackAloneTitle = 'Volvió sola · falta la respuesta del guarda';
const kBackAloneHint = 'La señal ya volvió y se le preguntó al guarda qué pasó. Si no responde, vuelve a subir.';

/// El veredicto en una línea y su color: "No coincide: el guarda dijo X, el teléfono registró Y".
class ReturnVerdict {
  const ReturnVerdict(this.title, this.text, this.color, this.icon);
  final String title;
  final String text;
  final Color color;
  final IconData icon;

  String get line => text.isEmpty ? title : '$title: $text';
}

/// Única dueña del texto del veredicto: lo usan las listas, la conversación y la hoja del administrador.
/// Qué veredicto es lo decide el servidor (`return_check`); aquí solo se escribe.
extension AlertReturnText on AlertReturn {
  /// Ya hay resultado, o fue un corte a mano y se le acabó el plazo al guarda: subió porque lo decide una persona, no
  /// porque nadie la atendiera.
  bool get needsPerson =>
      const {'revisar', 'a_mano', 'sin_comprobar', 'repetido'}.contains(state) || (byHand && state == 'sin_respuesta');

  String get _said {
    final note = ((guard?['note'] as String?) ?? '').trim();
    return '"${guard?['reason'] == 'otro' && note.isNotEmpty ? note : guard?['label'] ?? 'otro motivo'}"';
  }

  bool get hasPhone => phone?['reason'] != null;

  /// "9:52 PM a 10:10 PM": desde y hasta cuándo lo registró el teléfono.
  String? get phoneSpan {
    final from = DateTime.tryParse('${phone?['from']}')?.toLocal(), to = DateTime.tryParse('${phone?['to']}')?.toLocal();
    return from == null || to == null ? null : '${timeOf(from)} a ${timeOf(to)}';
  }

  String get _registered => '${phone?['label'] ?? ''}${phoneSpan == null ? '' : ' ($phoneSpan)'}';
  String get _phoneSays => hasPhone ? 'el teléfono registró $_registered' : 'el teléfono no guardó el dato';

  /// "sin señal de 9:51 PM a 10:10 PM", sin la duración (va en el título).
  String get spanShort => span.split(' (').first;

  ReturnVerdict get verdict => switch (state) {
        'revisar' when partial => ReturnVerdict('No explica todo el corte',
            'el guarda dijo $_said; el teléfono lo registró solo ${phoneSpan == null ? 'una parte' : 'de $phoneSpan'}', AppColors.danger, Icons.report_rounded),
        'revisar' when guard?['reason'] == 'otro' =>
          ReturnVerdict('Dio otro motivo', 'el guarda dijo $_said; $_phoneSays', AppColors.danger, Icons.report_rounded),
        'revisar' => ReturnVerdict('No coincide', 'el guarda dijo $_said; $_phoneSays', AppColors.danger, Icons.report_rounded),
        // La cerraron con el teléfono todavía apagado: al guarda no se le preguntó.
        'a_mano' when guard == null => ReturnVerdict('Cortado a mano',
            'se supo cuando ya la habían cerrado; $_phoneSays. El administrador decide si es falta', AppColors.danger, Icons.pan_tool_rounded),
        'a_mano' => ReturnVerdict(
            'Cortado a mano', 'el guarda dijo $_said; $_phoneSays. El administrador decide si es falta', AppColors.danger, Icons.pan_tool_rounded),
        'sin_comprobar' => ReturnVerdict('Sin comprobar', 'el guarda dijo $_said; $_phoneSays', AppColors.orange, Icons.help_rounded),
        'repetido' => ReturnVerdict('Se repite', '${repeatN ?? 'varias'} veces en ${repeatDays ?? 7} días. El guarda dijo $_said; $_phoneSays',
            AppColors.orange, Icons.repeat_rounded),
        'sin_respuesta' when byHand => ReturnVerdict(
            'Cortado a mano, el guarda no responde', 'no dijo qué pasó; $_phoneSays', AppColors.danger, Icons.pan_tool_rounded),
        'sin_respuesta' =>
          ReturnVerdict('El guarda no responde', 'no dijo qué pasó; $_phoneSays', AppColors.danger, Icons.phone_missed_rounded),
        'coincide' => ReturnVerdict('Coincide', 'el guarda y el teléfono dicen lo mismo, $_said', AppColors.muted, Icons.check_circle_rounded),
        _ when hold && phone != null => ReturnVerdict(
            'Falta la respuesta del guarda',
            '${askUntil == null ? '' : 'tiene hasta las ${timeOf(askUntil!)}; '}$_phoneSays',
            AppColors.muted,
            Icons.hourglass_top_rounded),
        _ => const ReturnVerdict('Volvió sola', '', AppColors.muted, Icons.restore_rounded),
      };
}

/// El veredicto dentro de una fila de lista: se lee completo sin abrir la alerta.
class ReturnVerdictLine extends StatelessWidget {
  const ReturnVerdictLine(this.info, {super.key});
  final AlertReturn info;

  @override
  Widget build(BuildContext context) {
    final v = info.verdict;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Text.rich(
        TextSpan(children: [
          TextSpan(text: v.title, style: TextStyle(color: v.color, fontWeight: FontWeight.w700)),
          if (v.text.isNotEmpty) TextSpan(text: ': ${v.text}.'),
        ]),
        style: const TextStyle(color: AppColors.ink, fontSize: 14, height: 1.3),
      ),
    );
  }
}

/// Lo primero de la tarjeta abierta: el veredicto en grande y debajo las dos versiones, una junto a la otra.
class AlertReturnCard extends StatelessWidget {
  const AlertReturnCard({super.key, required this.info});
  final AlertReturn info;

  @override
  Widget build(BuildContext context) {
    final i = info;
    final v = i.verdict;
    final span = i.spanShort.isEmpty ? 'Duró ${i.duration}' : '${i.spanShort[0].toUpperCase()}${i.spanShort.substring(1)}';
    final p = i.phone;
    final device = [
      if (p?['model'] is String) '${p!['model']}',
      if (p?['android'] != null) 'Android ${p!['android']}',
      if (p?['build'] != null) 'versión ${p!['build']}',
    ].join(' · ');
    return Container(
      margin: const EdgeInsets.only(top: 12),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: v.color == AppColors.muted ? AppColors.line : v.color, width: 1.5),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          color: v.color == AppColors.muted ? AppColors.tile : v.color.withValues(alpha: 0.10),
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Row(children: [
            Icon(v.icon, color: v.color, size: 26),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(v.title, style: TextStyle(color: v.color == AppColors.muted ? AppColors.ink : v.color, fontWeight: FontWeight.w700, fontSize: 19, height: 1.2)),
                const SizedBox(height: 2),
                Text(_hint(i) ?? span, style: const TextStyle(fontSize: 14.5, height: 1.3)),
              ]),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (i.asked) ...[
              LayoutBuilder(builder: (context, box) {
                final said = _side('El guarda dijo', _guardText(), i.guard == null);
                final kept = _side('El teléfono registró', _phoneText(), !i.hasPhone);
                return box.maxWidth < 420
                    ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [said, const SizedBox(height: 10), kept])
                    : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: said), const SizedBox(width: 16), Expanded(child: kept)]);
              }),
              const SizedBox(height: 10),
            ],
            Text([if (_hint(i) != null) span, if (device.isNotEmpty) device].join(' · ').ifEmpty('Duró ${i.duration}'),
                style: const TextStyle(color: AppColors.muted, fontSize: 13)),
          ]),
        ),
      ]),
    );
  }

  /// Qué toca hacer con este resultado (null: nada, se muestra cuándo pasó).
  String? _hint(AlertReturn i) => switch (i.state) {
        'revisar' => i.partial
            ? 'Los dos dicen lo mismo, pero eso no cubre todo el tiempo sin señal.'
            : 'No dicen lo mismo. El administrador decide con qué resultado se cierra.',
        'a_mano' => 'Alguien apagó el teléfono o le cortó el internet durante el turno. Solo el administrador la cierra y decide si es falta.',
        'sin_comprobar' => 'El teléfono no confirma lo que dijo el guarda. Lo decide una persona.',
        'repetido' => 'Van ${i.repeatN ?? 'varias'} veces en ${i.repeatDays ?? 7} días. Revise el teléfono, la cobertura o al guarda.',
        'sin_respuesta' when i.byHand =>
          'Alguien apagó el teléfono o le cortó el internet, y el guarda no contestó qué pasó. Llámelo; solo el administrador la cierra.',
        'sin_respuesta' => 'La señal volvió, pero no contestó qué pasó. Llámelo.',
        _ when i.hold && i.askUntil != null => 'Tiene hasta las ${timeOf(i.askUntil!)} para responder. Si no, vuelve a subir.',
        _ => null,
      };

  String _guardText() {
    final g = info.guard;
    if (g == null) return info.state == 'sin_respuesta' ? 'No respondió "¿Qué pasó?"' : 'Todavía no responde';
    final note = ((g['note'] as String?) ?? '').trim(), label = '${g['label'] ?? ''}';
    return note.isEmpty ? _cap(label) : '${_cap(label)}: "$note"';
  }

  String _phoneText() {
    if (!info.hasPhone) return 'Sin dato del teléfono';
    final battery = info.phone?['battery'];
    return [
      _cap('${info.phone?['label'] ?? ''}'),
      if (info.phoneSpan != null) 'de ${info.phoneSpan}',
      if (battery is num) 'batería $battery%',
    ].join(' · ');
  }

  static String _cap(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

  Widget _side(String label, String value, bool soft) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(color: AppColors.muted, fontSize: 13, fontWeight: FontWeight.w600)),
        const SizedBox(height: 2),
        Text(value,
            style: TextStyle(fontSize: 16, height: 1.3, fontWeight: soft ? FontWeight.w500 : FontWeight.w700, color: soft ? AppColors.muted : null)),
      ]);
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}
