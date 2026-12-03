import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../admin/admin_ui.dart' show toast;

/// Mensaje en español de un error del servidor (las funciones del turno ya explican en claro).
String _msg(Object e, String fallback) =>
    e is PostgrestException && e.message.isNotEmpty && !e.message.startsWith('no autorizado') ? e.message : fallback;

String _hm(DateTime d) {
  final l = d.toLocal();
  return '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
}

/// ¿Se puede cubrir un turno en este estado? (lo mismo que valida el servidor)
bool canCoverState(String? state) =>
    const {'programado', 'esperando', 'sin_llegada', 'ausente', 'en_puesto', 'tarde', 'tarde_visto', 'reloj_revisar'}
        .contains(state);

/// "Cubrir turno": el guarda avisó que no llega, se enfermó o se retiró. Se anota quién cubre de verdad
/// (otro guarda del sitio, o quien está llamando) y desde qué hora; queda para la planilla.
/// Devuelve true si se guardó.
Future<bool> showCoverDialog(BuildContext context,
    {required String shiftId, required String guardName, DateTime? startsAt}) async {
  List<Map<String, dynamic>> guards = const [];
  try {
    final r = await supabase.rpc('shift_cover_candidates', params: {'p_shift': shiftId});
    guards = [for (final x in (r as List)) Map<String, dynamic>.from(x as Map)];
  } catch (e) {
    if (context.mounted) toast(context, _msg(e, 'No se pudo cargar la lista de guardas. Revise su conexión.'));
    return false;
  }
  if (!context.mounted) return false;
  String? who; // null = yo
  // Turno que aún no empieza: se cubre por adelantado y la hora "desde" es su inicio.
  final advance = startsAt != null && startsAt.isAfter(DateTime.now());
  var from = advance ? startsAt : DateTime.now();
  final note = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        title: const Text('Cubrir turno'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Turno de $guardName. ¿Quién lo cubre?', style: const TextStyle(color: AppColors.muted)),
            RadioListTile<String?>(
              contentPadding: EdgeInsets.zero,
              value: null,
              groupValue: who,
              onChanged: (v) => setS(() => who = v),
              title: const Text('Yo'),
            ),
            for (final g in guards)
              RadioListTile<String?>(
                contentPadding: EdgeInsets.zero,
                value: g['id'] as String,
                groupValue: who,
                onChanged: (v) => setS(() => who = v),
                title: Text(g['name'] as String? ?? 'Guarda'),
              ),
            if (guards.isEmpty)
              const Padding(
                padding: EdgeInsets.only(bottom: 6),
                child: Text('No hay otros guardas asignados a este sitio.',
                    style: TextStyle(color: AppColors.muted, fontSize: 13)),
              ),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(
                  child: Text(advance ? 'Cubre desde que empieza el turno (${_hm(from)})' : 'Cubre desde las ${_hm(from)}',
                      style: const TextStyle(fontWeight: FontWeight.w700))),
              if (!advance)
              TextButton(
                onPressed: () async {
                  final t = await showTimePicker(context: ctx, initialTime: TimeOfDay.fromDateTime(from.toLocal()));
                  if (t == null) return;
                  final n = DateTime.now();
                  var d = DateTime(n.year, n.month, n.day, t.hour, t.minute);
                  if (d.isAfter(n.add(const Duration(minutes: 15)))) d = d.subtract(const Duration(days: 1));
                  setS(() => from = d);
                },
                child: const Text('Cambiar hora'),
              ),
            ]),
            TextField(
              controller: note,
              maxLines: 2,
              maxLength: 300,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(hintText: 'Motivo. Ej.: el guarda avisó que está enfermo.'),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(
            onPressed: () async {
              if (note.text.trim().length < 3) {
                toast(ctx, 'Escriba el motivo (mínimo 3 letras).');
                return;
              }
              try {
                await supabase.rpc('shift_cover', params: {
                  'p_shift': shiftId,
                  'p_covered_by': who,
                  'p_from': advance ? null : from.toUtc().toIso8601String(),
                  'p_note': note.text.trim(),
                });
                if (ctx.mounted) Navigator.pop(ctx, true);
              } catch (e) {
                if (ctx.mounted) toast(ctx, _msg(e, 'No se pudo guardar. Revise su conexión e intente de nuevo.'));
              }
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    ),
  );
  note.dispose();
  return ok == true;
}

/// "Hora por revisar": el teléfono del guarda cambió de hora (o traía una hora imposible), así que la llegada
/// no recibió puntualidad automática. Quien revisa elige qué hora vale. Devuelve true si se guardó.
Future<bool> showClockReviewDialog(BuildContext context,
    {required String shiftId, required String guardName, DateTime? phoneAt, DateTime? serverAt}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      Future<void> pick(String decision) async {
        try {
          await supabase.rpc('shift_clock_review', params: {'p_shift': shiftId, 'p_decision': decision});
          if (ctx.mounted) Navigator.pop(ctx, true);
        } catch (e) {
          if (ctx.mounted) toast(ctx, _msg(e, 'No se pudo guardar. Revise su conexión e intente de nuevo.'));
        }
      }

      return AlertDialog(
        title: const Text('Hora por revisar'),
        content: Text(
            'El teléfono de $guardName cambió de hora o traía una hora imposible, por eso no se calculó si llegó a tiempo. '
            '¿Qué hora vale?'
            '${phoneAt != null ? '\n\nHora del teléfono: ${_hm(phoneAt)}' : ''}'
            '${serverAt != null ? '\nHora en que llegó al servidor: ${_hm(serverAt)}' : ''}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          OutlinedButton(onPressed: () => pick('adjust'), child: const Text('Usar la del servidor')),
          FilledButton(onPressed: () => pick('accept'), child: const Text('Aceptar la del teléfono')),
        ],
      );
    },
  );
  return ok == true;
}

/// Botón-atajo "Cubrir turno" por sitio: busca los turnos que se pueden cubrir ahora
/// (en el puesto, por llegar, sin llegada…) y abre el mismo diálogo. Devuelve true si se guardó.
Future<bool> showSiteCoverPicker(BuildContext context, String siteId) async {
  List<Map<String, dynamic>> shifts;
  try {
    final r = await supabase.rpc('site_cover_shifts', params: {'p_site': siteId});
    shifts = [for (final x in (r as List)) Map<String, dynamic>.from(x as Map)];
  } catch (e) {
    if (context.mounted) toast(context, _msg(e, 'No se pudo cargar los turnos. Revise su conexión.'));
    return false;
  }
  if (!context.mounted) return false;
  if (shifts.isEmpty) {
    toast(context, 'No hay turnos para cubrir ahora en este sitio.');
    return false;
  }
  Map<String, dynamic>? pick = shifts.length == 1 ? shifts.first : null;
  if (pick == null) {
    pick = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 6),
              child: Text('¿Qué turno cubre?', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
          for (final s in shifts)
            ListTile(
              title: Text('${s['guard'] ?? 'Guarda'}'),
              subtitle: Text(
                  '${_hm(DateTime.parse('${s['starts_at']}'))} a ${_hm(DateTime.parse('${s['ends_at']}'))}'),
              onTap: () => Navigator.pop(ctx, s),
            ),
        ]),
      ),
    );
  }
  if (pick == null || !context.mounted) return false;
  return showCoverDialog(context,
      shiftId: '${pick['shift_id']}',
      guardName: (pick['guard'] as String?) ?? 'el guarda',
      startsAt: DateTime.tryParse('${pick['starts_at']}')?.toLocal());
}
