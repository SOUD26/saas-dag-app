// Datos del módulo de condóminos (plan-condominos). Todo pasa por funciones SQL con permisos propios.
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:url_launcher/url_launcher.dart';

import '../../supabase.dart';
import '../../widgets/phone.dart';
import '../admin/admin_ui.dart' show toast;
import '../../util/clock.dart';

/// Verde de "todo en orden" (el tema aún no tiene uno).
const kOk = Color(0xFF2E7D32);

Map<String, dynamic> asMap(Object? v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};
List<Map<String, dynamic>> asList(Object? v) => [for (final x in (v as List?) ?? const []) asMap(x)];

String condoError(Object e) {
  if (e is PostgrestException) return e.code == '42501' ? 'No tiene permiso para hacer esto.' : e.message;
  return 'No se guardó. Revise su conexión.';
}

/// Corre una acción, muestra el error en español y devuelve true si salió bien.
Future<bool> condoRun(BuildContext context, Future<void> Function() job, {String? done}) async {
  try {
    await job();
    if (done != null && context.mounted) toast(context, done);
    return true;
  } catch (e) {
    if (context.mounted) toast(context, condoError(e));
    return false;
  }
}

const relationLabels = {'owner': 'Propietario', 'tenant': 'Inquilino', 'family': 'Familiar'};
const occupancyLabels = {'unknown': 'Sin indicar', 'owner': 'Vive el propietario', 'tenant': 'Alquilada', 'empty': 'Vacía'};
const passKindLabels = {
  'visit': 'Visita (un día)',
  'frequent': 'Visita frecuente',
  'delivery': 'Delivery',
  'worker': 'Trabajador (limpieza, jardín…)',
  'works': 'Obra',
};
const noticeKindLabels = {'info': 'Aviso', 'urgent': 'Urgente', 'outage': 'Corte de agua o luz', 'meeting': 'Reunión'};
const weekDays = ['L', 'M', 'X', 'J', 'V', 'S', 'D'];

String hhmmOf(Object? t) => t is String && t.length >= 5 ? t.substring(0, 5) : '';

String fmtDay(Object? iso) {
  if (iso is! String || iso.length < 10) return '';
  return '${iso.substring(8, 10)}/${iso.substring(5, 7)}';
}

String fmtLocal(Object? iso) {
  if (iso is! String) return '';
  final d = DateTime.tryParse(iso)?.toLocal();
  if (d == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)} ${timeOf(d)}';
}

String isoDay(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Enlace de invitación. En la web, la misma dirección que se está usando (front o principal).
String inviteUrl(String token) {
  final base = kIsWeb ? Uri.base.origin : 'https://saas-dag.pages.dev';
  return '$base/?invitacion=$token';
}

/// Crea el enlace y ofrece mandarlo por WhatsApp o copiarlo.
Future<void> sendInvite(BuildContext context, String memberId, {required String unit}) async {
  Map<String, dynamic> inv;
  try {
    inv = asMap(await supabase.rpc('create_member_invite', params: {'p_member': memberId}));
  } catch (e) {
    if (context.mounted) toast(context, condoError(e));
    return;
  }
  if (!context.mounted) return;
  final url = inviteUrl(inv['token'] as String);
  final name = (inv['full_name'] as String?) ?? '';
  final msg = 'Hola $name. Esta es su invitación a la app del condominio para la casa $unit. '
      'Ábrala desde su teléfono y cree su contraseña (vence en 72 horas, sirve una sola vez): $url';
  final phone = ((inv['phone'] as String?) ?? '').replaceAll(RegExp(r'[^0-9]'), '');
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Invitación lista'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Para $name · $unit. Vence en 72 horas y sirve una sola vez. Si se pierde, genere otra: la anterior deja de servir.'),
        const SizedBox(height: 10),
        SelectableText(url, style: const TextStyle(fontSize: 12)),
      ]),
      actions: [
        TextButton(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: msg));
            if (ctx.mounted) {
              Navigator.pop(ctx);
              toast(context, 'Mensaje copiado. Péguelo en WhatsApp o SMS.');
            }
          },
          child: const Text('Copiar'),
        ),
        FilledButton.icon(
          onPressed: () {
            final to = PhoneRules.current.dialable(phone);
            launchUrl(Uri.parse('https://wa.me/$to?text=${Uri.encodeComponent(msg)}'), mode: LaunchMode.externalApplication);
            Navigator.pop(ctx);
          },
          icon: const Icon(Icons.chat_rounded),
          label: const Text('WhatsApp'),
        ),
      ],
    ),
  );
}

/// Selector de días de la semana (1 = lunes … 7 = domingo).
class DaysPicker extends StatelessWidget {
  const DaysPicker({super.key, required this.days, required this.onChanged});
  final Set<int> days;
  final ValueChanged<Set<int>> onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(spacing: 4, children: [
      for (var i = 1; i <= 7; i++)
        FilterChip(
          label: Text(weekDays[i - 1]),
          selected: days.contains(i),
          onSelected: (on) => onChanged(on ? ({...days, i}) : ({...days}..remove(i))),
        ),
    ]);
  }
}

/// Botón que abre el reloj y muestra la hora elegida (HH:MM).
class TimeButton extends StatelessWidget {
  const TimeButton({super.key, required this.label, required this.value, required this.onChanged});
  final String label;
  final String? value; // HH:MM
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: () async {
        final parts = (value ?? '07:00').split(':');
        final t = await showTimePicker(
          context: context,
          helpText: label,
          initialTime: TimeOfDay(hour: int.tryParse(parts[0]) ?? 7, minute: int.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0),
          builder: (ctx, child) =>
              MediaQuery(data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: Clock.use24h), child: child!),
        );
        if (t != null) onChanged(Clock.store(t.hour, t.minute));
      },
      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
      icon: const Icon(Icons.schedule_rounded),
      label: Text('$label ${value == null ? '—' : fmtTimeText(value)}'),
    );
  }
}

/// Botón de fecha (calendario en español).
class DayButton extends StatelessWidget {
  const DayButton({super.key, required this.label, required this.value, required this.onChanged, this.lastDays = 366});
  final String label;
  final DateTime value;
  final ValueChanged<DateTime> onChanged;
  final int lastDays;

  @override
  Widget build(BuildContext context) {
    final today = DateTime.now();
    return OutlinedButton.icon(
      onPressed: () async {
        final d = await showDatePicker(
          context: context,
          initialDate: value,
          firstDate: DateTime(today.year, today.month, today.day),
          lastDate: today.add(Duration(days: lastDays)),
          helpText: label,
        );
        if (d != null) onChanged(d);
      },
      icon: const Icon(Icons.event_rounded),
      label: Text('$label ${value.day.toString().padLeft(2, '0')}/${value.month.toString().padLeft(2, '0')}'),
    );
  }
}
