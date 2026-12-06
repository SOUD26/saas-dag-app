import 'package:flutter/material.dart';

/// Campo de hora con reloj (24 h). Se toca y se elige; no se escribe a mano.
/// Guarda el texto como "HH:mm" (por ejemplo 07:00), igual que antes: los horarios ya guardados siguen valiendo.
class TimeField extends StatelessWidget {
  const TimeField({
    super.key,
    required this.controller,
    required this.label,
    required this.onChanged,
    this.enabled = true,
  });

  final TextEditingController controller;
  final String label;
  final ValueChanged<String> onChanged;
  final bool enabled;

  static TimeOfDay _parse(String v) {
    final m = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(v.trim());
    if (m == null) return const TimeOfDay(hour: 7, minute: 0);
    final h = int.parse(m.group(1)!), mi = int.parse(m.group(2)!);
    if (h > 23 || mi > 59) return const TimeOfDay(hour: 7, minute: 0);
    return TimeOfDay(hour: h, minute: mi);
  }

  static String format(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Future<void> _pick(BuildContext context) async {
    final t = await showTimePicker(
      context: context,
      initialTime: _parse(controller.text),
      helpText: label,
      builder: (ctx, child) =>
          MediaQuery(data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (t == null) return;
    controller.text = format(t);
    onChanged(controller.text);
  }

  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        readOnly: true,
        enabled: enabled,
        onTap: () => _pick(context),
        decoration: InputDecoration(
          labelText: label,
          suffixIcon: const Icon(Icons.access_time_rounded),
        ),
      );
}
