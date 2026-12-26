import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../../util/orden.dart';
import '../../widgets/load_state.dart';
import '../../util/clock.dart';
import '../admin/admin_ui.dart' show smallOutline, toast;

/// Cerrar desde la web el turno de un guarda que se fue sin entregar (contrato de turnos, R15). Solo el administrador:
/// quién puede y qué pasa al cerrar lo decide el servidor (`duty_close_preview`, `duty_close_by_admin`).

/// Lo que el administrador ve antes de confirmar.
class DutyClosePreview {
  const DutyClosePreview({
    required this.receptionId,
    required this.post,
    required this.since,
    required this.alone,
    this.lastBeatAt,
    this.inside,
    this.ofShift = false,
  });
  final String receptionId;
  final String post;
  final DateTime since;

  /// Nadie más tiene el puesto: al cerrar queda sin guarda.
  final bool alone;
  final DateTime? lastBeatAt;
  final bool? inside;

  /// Recibió este puesto para el turno por el que se preguntó. Lo decide el servidor (`private.shift_for`).
  final bool ofShift;

  factory DutyClosePreview.fromJson(Map<String, dynamic> j) => DutyClosePreview(
        receptionId: j['reception_id'] as String,
        post: j['post'] as String? ?? 'el puesto',
        since: DateTime.parse(j['since'] as String),
        alone: j['alone'] == true,
        lastBeatAt: DateTime.tryParse('${j['last_beat_at']}'),
        inside: j['inside'] as bool?,
        ofShift: j['of_shift'] == true,
      );

  /// Su teléfono reportó hace poco dentro del sitio: quizá sigue trabajando.
  bool stillThere(DateTime now) =>
      inside == true && lastBeatAt != null && now.difference(lastBeatAt!) < const Duration(minutes: 10);
}

/// null = ese guarda ya no tiene un puesto en ese sitio. Con [shiftId] dice además si ese puesto es de ese turno.
Future<DutyClosePreview?> loadDutyClosePreview(String siteId, String guardId, {String? shiftId}) async {
  final r = await supabase.rpc('duty_close_preview',
      params: {'p_site': siteId, 'p_guard': guardId, if (shiftId != null) 'p_shift': shiftId});
  return r is Map ? DutyClosePreview.fromJson(Map<String, dynamic>.from(r)) : null;
}

String _when(DateTime t) {
  final l = t.toLocal();
  final n = DateTime.now();
  final today = l.year == n.year && l.month == n.month && l.day == n.day;
  String two(int x) => x.toString().padLeft(2, '0');
  return today ? timeOf(l) : '${two(l.day)}/${two(l.month)} ${timeOf(l)}';
}

/// Lo que se le dice al administrador después de cerrar: lo que el servidor dice que pasó con el caso (`alert`), no lo
/// que debería haber pasado.
String closeDutyResult(Map<dynamic, dynamic> r, {required String guardName, required String post}) {
  if (r['closed'] != true) return 'No se cerró: $guardName entregó o cambió de puesto mientras tanto.';
  if (r['empty'] == true) {
    return r['alert'] == 'red'
        ? 'Turno cerrado. $post quedó sin guarda: hay una alerta roja abierta.'
        : 'Turno cerrado. $post quedó sin guarda. Su caso sigue abierto en Alertas: revise si alguien va en camino.';
  }
  return r['alert'] == 'closed'
      ? 'Turno cerrado. El caso de $guardName ya se había cerrado antes.'
      : 'Turno cerrado. El caso quedó en Alertas para decidir si fue falta.';
}

/// Pide el motivo y cierra. Devuelve true si algo cambió y hay que volver a cargar la pantalla.
Future<bool> closeGuardDuty(BuildContext context,
    {required String siteId, required String guardId, required String guardName}) async {
  final DutyClosePreview? p;
  try {
    p = await loadDutyClosePreview(siteId, guardId);
  } catch (_) {
    if (context.mounted) toast(context, 'No se pudo consultar el turno. Revise su conexión.');
    return false;
  }
  if (!context.mounted) return false;
  if (p == null) {
    toast(context, '$guardName ya no tiene el puesto.');
    return true;
  }
  final preview = p;
  final reason = await showDialog<String>(
    context: context,
    builder: (_) => CloseDutyDialog(guardName: guardName, preview: preview),
  );
  if (reason == null) return false;
  try {
    final r = await supabase
        .rpc('duty_close_by_admin', params: {'p_reception': preview.receptionId, 'p_reason': reason}) as Map;
    if (context.mounted) {
      toast(
          context,
          closeDutyResult(r, guardName: guardName, post: preview.post));
    }
    return true;
  } on PostgrestException catch (e) {
    if (context.mounted) {
      toast(context, e.code == '22023' ? e.message : 'No se pudo cerrar el turno. Vuelva a intentar.');
    }
    return false;
  } catch (_) {
    if (context.mounted) toast(context, 'No se pudo cerrar el turno. Revise su conexión.');
    return false;
  }
}

/// Ventana de confirmación. Devuelve el motivo, o null si se canceló.
class CloseDutyDialog extends StatefulWidget {
  const CloseDutyDialog({super.key, required this.guardName, required this.preview});
  final String guardName;
  final DutyClosePreview preview;

  static const reasons = ['Se fue sin entregar', 'Se retiró enfermo', 'Olvidó entregar al salir'];

  @override
  State<CloseDutyDialog> createState() => _CloseDutyDialogState();
}

class _CloseDutyDialogState extends State<CloseDutyDialog> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Widget _notice(String text, Color bg, Color border) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
            color: bg, borderRadius: BorderRadius.circular(10), border: Border.all(color: border)),
        child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600, height: 1.35)),
      );

  @override
  Widget build(BuildContext context) {
    final p = widget.preview;
    final beat = p.lastBeatAt;
    final there = p.stillThere(DateTime.now());
    final place = p.inside == null ? '' : (p.inside! ? ', dentro del sitio' : ', fuera del sitio');
    final ready = _reason.text.trim().length >= 5;
    return AlertDialog(
      title: Text('¿Cerrar el turno de ${widget.guardName}?'),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${p.post} · desde ${_when(p.since)}', style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(beat == null
                ? 'Su teléfono no ha reportado en este turno.'
                : 'Último reporte de su teléfono: ${_when(beat)}$place.'),
            if (there)
              _notice('Ojo: su teléfono reportó hace poco dentro del sitio. Llámelo antes de cerrar.',
                  const Color(0xFFFFF4E5), const Color(0xFFF2B866)),
            if (p.alone)
              _notice('El puesto queda sin guarda: sale la alerta roja «Puesto sin guarda» en el acto. '
                  'Si a esta hora el puesto no pide guarda, queda a la vista sin sonar.',
                  const Color(0xFFFDECEC), AppColors.danger),
            const SizedBox(height: 14),
            Wrap(spacing: 8, runSpacing: 4, children: [
              for (final r in CloseDutyDialog.reasons)
                ActionChip(
                  label: Text(r),
                  onPressed: () => setState(() => _reason.text = r),
                ),
            ]),
            const SizedBox(height: 8),
            TextField(
              controller: _reason,
              maxLines: 3,
              minLines: 2,
              maxLength: 300,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'Motivo (obligatorio)'),
            ),
            const Text('Queda en el historial con su nombre. La falta no se registra sola: se decide en el caso.',
                style: TextStyle(color: AppColors.muted, fontSize: 13)),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
          onPressed: ready ? () => Navigator.pop(context, _reason.text.trim()) : null,
          child: Text(ready ? 'Cerrar turno' : 'Escriba el motivo'),
        ),
      ],
    );
  }
}

/// En el detalle de un turno (administrador): si fue cerrado sin entrega, quién y por qué; si el guarda todavía tiene el
/// puesto de ese turno, el botón para cerrarlo.
class ShiftClosureSection extends StatefulWidget {
  const ShiftClosureSection({
    super.key,
    required this.shiftId,
    required this.siteId,
    required this.guardId,
    required this.guardName,
    required this.onClosed,
  });
  final String shiftId;
  final String siteId;
  final String guardId;
  final String guardName;
  final Future<void> Function() onClosed;

  @override
  State<ShiftClosureSection> createState() => _ShiftClosureSectionState();
}

class _ShiftClosureSectionState extends State<ShiftClosureSection> {
  Map<String, dynamic>? _closure;
  bool _holds = false;
  final LoadState _state = LoadState();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final closure = await supabase
          .from('shift_events')
          .select('reason, happened_at')
          .eq('shift_id', widget.shiftId)
          .eq('event', 'delivered')
          .eq('via', 'manual')
          .primeroLoMasNuevo('happened_at')
          .limit(1)
          .maybeSingle();
      // Solo el turno en que recibió el puesto que tiene ahora (no uno viejo del mismo guarda).
      final p = await loadDutyClosePreview(widget.siteId, widget.guardId, shiftId: widget.shiftId);
      if (mounted) {
        setState(() {
          _closure = closure;
          _holds = p?.ofShift ?? false;
          _state.ok();
        });
      }
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _closure;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      if (_state.failed)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: StaleStrip.card(since: _state.at, what: 'si el turno sigue abierto', onRetry: _load),
        ),
      if (c != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const SizedBox(
                width: 110,
                child: Text('Cierre sin entrega', style: TextStyle(color: AppColors.muted, fontSize: 13))),
            Expanded(child: Text('${c['reason'] ?? 'Sin motivo'}', style: const TextStyle(fontWeight: FontWeight.w600))),
          ]),
        ),
      if (_holds)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: OutlinedButton.icon(
            style: smallOutline(),
            onPressed: () async {
              final changed = await closeGuardDuty(context,
                  siteId: widget.siteId, guardId: widget.guardId, guardName: widget.guardName);
              if (!changed) return;
              await _load();
              await widget.onClosed();
            },
            icon: const Icon(Icons.logout_rounded),
            label: const Text('Cerrar turno'),
          ),
        ),
    ]);
  }
}
