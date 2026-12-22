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

  /// El teléfono no confirma lo que dijo el guarda (sin dato, o un dato que no prueba nada): queda para una persona.
  bool get unproven => state == 'sin_comprobar';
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

/// Bloque de la tarjeta: "sin señal de X a Y · volvió sola", con la respuesta del guarda junto al dato del teléfono.
class AlertReturnCard extends StatelessWidget {
  const AlertReturnCard({super.key, required this.info});
  final AlertReturn info;

  @override
  Widget build(BuildContext context) {
    final i = info;
    final review = i.mismatch;
    final color = review || i.unproven || i.state == 'sin_respuesta' ? AppColors.warn : AppColors.muted;
    final span = i.span.isEmpty ? 'Duró ${i.duration}' : i.span[0].toUpperCase() + i.span.substring(1);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.6)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.restore_rounded, color: color, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text('$span · volvió sola', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
        ]),
        if (i.asked) ...[
          const SizedBox(height: 10),
          _line('El guarda dijo', _guardText(), i.guard == null),
          const SizedBox(height: 6),
          _line('El teléfono guardó', _phoneText(), i.phone?['reason'] == null),
          if (review) ...[
            const SizedBox(height: 8),
            const Text('Revisar: lo que dijo el guarda no coincide con lo que guardó el teléfono, o no explica todo el corte.',
                style: TextStyle(color: AppColors.warn, fontWeight: FontWeight.w800, fontSize: 14)),
          ],
          if (i.unproven) ...[
            const SizedBox(height: 8),
            const Text('Sin comprobar: el teléfono no confirma lo que dijo el guarda. Queda para revisar.',
                style: TextStyle(color: AppColors.warn, fontWeight: FontWeight.w800, fontSize: 14)),
          ],
        ],
        if (i.state == 'repetido') ...[
          const SizedBox(height: 8),
          Text('Se repite: ${i.repeatN ?? 'varias'} veces en ${i.repeatDays ?? 7} días. Está en un caso para revisar.',
              style: const TextStyle(color: AppColors.warn, fontWeight: FontWeight.w800, fontSize: 14)),
        ],
      ]),
    );
  }

  String _guardText() {
    final g = info.guard;
    if (g == null) {
      return info.state == 'sin_respuesta' ? 'No respondió "¿Qué pasó?"' : 'Se le preguntó "¿Qué pasó?". Esperando su respuesta.';
    }
    final note = (g['note'] as String?) ?? '';
    return '${g['label'] ?? ''}${note.isEmpty ? '' : ': "$note"'}';
  }

  String _phoneText() {
    final p = info.phone;
    if (p == null || p['reason'] == null) return 'Sin dato del teléfono.';
    final battery = p['battery'];
    final from = DateTime.tryParse('${p['from']}')?.toLocal(), to = DateTime.tryParse('${p['to']}')?.toLocal();
    return [
      '${p['label'] ?? ''}',
      if (from != null && to != null) 'de ${timeOf(from)} a ${timeOf(to)}',
      if (battery is num) 'batería $battery%',
      if (p['model'] is String) '${p['model']}',
      if (p['android'] != null) 'Android ${p['android']}',
      if (p['build'] != null) 'versión ${p['build']}',
    ].join(' · ');
  }

  Widget _line(String label, String value, bool soft) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(color: AppColors.muted, fontSize: 13, fontWeight: FontWeight.w600)),
        Text(value,
            style: TextStyle(fontSize: 15, fontWeight: soft ? FontWeight.w500 : FontWeight.w800, color: soft ? AppColors.muted : null)),
      ]);
}
