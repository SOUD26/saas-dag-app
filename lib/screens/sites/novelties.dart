import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import '../../util/clock.dart';
import '../../util/hora_sin_comprobar.dart';
import '../admin/admin_ui.dart' show Panel, Pill, toast;
import 'site_data.dart' show siteDbError;

// Novedades del guarda (Isaac, 2026-12-15). Una novedad es una nota de la bitácora: NO es alerta, no suena,
// no escala y no manda aviso. Supervisor, administrador y monitoreo la ven con un contador discreto.
// - Supervisor y administrador deciden si el cliente la ve (interruptor "Visible al cliente").
// - Supervisor, administrador y monitoreo pueden tocar "Esto es un incidente": nace una alerta real con su
//   número de caso y avisa de inmediato. La novedad original no se borra.
// Todo lo decide el servidor (novelty_counts, site_novelties, novelty_set_visible, novelty_to_incident).

/// Cuántas novedades nuevas (sin abrir) tiene esta persona, por sitio.
Future<Map<String, int>> loadNoveltyCounts() async {
  final rows = await supabase.rpc('novelty_counts');
  return {
    for (final r in (rows as List<dynamic>))
      (r as Map)['site_id'] as String: ((r['unseen'] as num?) ?? 0).toInt(),
  };
}

/// Contador discreto: neutro (no rojo, no suena), solo dice cuántas hay sin abrir. null = no se pudo contar: "—".
class NoveltyBadge extends StatelessWidget {
  const NoveltyBadge(this.count, {super.key});
  final int? count;

  @override
  Widget build(BuildContext context) {
    final count = this.count;
    if (count == null) return const Text(kNoData, style: TextStyle(color: AppColors.muted, fontWeight: FontWeight.w800));
    if (count <= 0) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(color: AppColors.navy.withValues(alpha: 0.09), borderRadius: BorderRadius.circular(12)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.edit_note_rounded, size: 15, color: AppColors.navy),
        const SizedBox(width: 4),
        Flexible(
          child: Text(count == 1 ? '1 novedad' : '$count novedades',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppColors.navy)),
        ),
      ]),
    );
  }
}

/// Tarjeta "Novedades del guarda" de un sitio.
/// [canManage]: puede decidir qué ve el cliente (supervisor del sitio y administrador; monitoreo solo mira y convierte).
class NoveltiesCard extends StatefulWidget {
  const NoveltiesCard({super.key, required this.siteId, this.canManage = false, this.onChanged, this.testRows});
  final String siteId;
  final bool canManage;
  final Future<void> Function()? onChanged;

  /// Solo para pruebas de pantalla: datos fijos en lugar de llamar al servidor.
  @visibleForTesting
  final List<Map<String, dynamic>>? testRows;

  @override
  State<NoveltiesCard> createState() => _NoveltiesCardState();
}

final _compact = ButtonStyle(minimumSize: WidgetStateProperty.all(const Size(0, 44)));

class _NoveltiesCardState extends State<NoveltiesCard> {
  List<Map<String, dynamic>>? _rows;
  final LoadState _state = LoadState();
  String? _busy;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (widget.testRows != null) {
      setState(() {
        _rows = widget.testRows;
        _state.ok();
      });
      return;
    }
    try {
      final r = await supabase.rpc('site_novelties', params: {'p_site': widget.siteId, 'p_limit': 30});
      final rows = await withHourDoubts([for (final x in (r as List<dynamic>)) Map<String, dynamic>.from(x as Map)], late: const []);
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _state.ok();
      });
      // Al abrirla, el contador de esta persona vuelve a cero. Las "Nueva" de esta vista se quedan marcadas.
      try {
        await supabase.rpc('novelty_mark_seen', params: {'p_site': widget.siteId});
        await widget.onChanged?.call();
      } catch (_) {
        // La lista sí cargó. El contador las sigue dando por nuevas: se intenta otra vez al volver a abrirla.
      }
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  Future<void> _setVisible(Map<String, dynamic> n, bool v) async {
    setState(() => _busy = n['id'] as String);
    try {
      await supabase.rpc('novelty_set_visible', params: {'p_id': n['id'], 'p_visible': v});
      if (mounted) {
        setState(() => n['client_visible'] = v);
        toast(context, v ? 'El cliente ya puede ver esta novedad.' : 'El cliente ya no la ve.');
      }
    } on PostgrestException catch (e) {
      if (mounted) toast(context, siteDbError(e));
    } catch (_) {
      if (mounted) toast(context, 'No se pudo guardar. Revise su conexión.');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _toIncident(Map<String, dynamic> n) async {
    final ctl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Esto es un incidente'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text(
              'Se crea una alerta con su número de caso y se avisa ya al supervisor del sitio (o al administrador). '
              'La novedad queda como está en la bitácora.',
              style: TextStyle(fontSize: 13.5)),
          const SizedBox(height: 12),
          TextField(
            controller: ctl,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Nota (opcional)', hintText: 'Ej.: lo confirmé por teléfono'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Crear la alerta')),
        ],
      ),
    );
    final note = ctl.text.trim();
    ctl.dispose();
    if (ok != true || !mounted) return;
    setState(() => _busy = n['id'] as String);
    try {
      await supabase.rpc('novelty_to_incident', params: {'p_id': n['id'], 'p_note': note.isEmpty ? null : note});
      if (mounted) toast(context, 'Alerta creada. Ya se avisó.');
      await _load();
      await widget.onChanged?.call();
    } on PostgrestException catch (e) {
      if (mounted) toast(context, siteDbError(e));
    } catch (_) {
      if (mounted) toast(context, 'No se pudo crear la alerta. Revise su conexión.');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Widget _row(Map<String, dynamic> n) {
    final at = DateTime.tryParse('${n['happened_at']}')?.toLocal();
    final converted = n['converted_at'] != null;
    final caseNo = n['case_no'];
    final who = (n['author_name'] as String?) ?? 'Guarda';
    final visible = n['client_visible'] == true;
    final busy = _busy == n['id'];
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: n['is_new'] == true ? AppColors.navy : AppColors.line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Text('$who${at == null ? '' : ' · ${fmtDayTime(at)}'}',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.muted)),
          ),
          if (n['is_new'] == true) const Pill('Nueva', AppColors.navy),
          if (converted) ...[
            const SizedBox(width: 6),
            Pill(caseNo == null ? 'Incidente' : 'Incidente · caso #$caseNo', AppColors.danger),
          ],
        ]),
        const SizedBox(height: 4),
        Text('${n['body'] ?? ''}', style: const TextStyle(fontSize: 15, height: 1.3)),
        HourDoubt(n),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          if (widget.canManage)
            FilterChip(
              label: Text(visible ? 'El cliente la ve' : 'Mostrar al cliente'),
              selected: visible,
              onSelected: busy ? null : (v) => _setVisible(n, v),
            ),
          if (!converted)
            OutlinedButton.icon(
              style: _compact,
              onPressed: busy ? null : () => _toIncident(n),
              icon: const Icon(Icons.report_gmailerrorred_rounded, size: 18),
              label: const Text('Esto es un incidente'),
            ),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final fresh = rows == null ? 0 : rows.where((r) => r['is_new'] == true).length;
    return Panel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.edit_note_rounded, color: AppColors.navy),
          const SizedBox(width: 8),
          const Expanded(child: Text('Novedades del guarda', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
          NoveltyBadge(fresh),
        ]),
        const SizedBox(height: 4),
        const Text('Notas del guarda en la bitácora. No suenan ni escalan: si algo es grave, tóquelo como incidente.',
            style: TextStyle(fontSize: 13, color: AppColors.muted)),
        LoadGate.card(
          load: _state,
          onRetry: _load,
          builder: (_) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (rows!.isEmpty)
              const Padding(padding: EdgeInsets.only(top: 10), child: NoneText('Sin novedades todavía.')),
            for (final n in rows) _row(n),
          ]),
        ),
      ]),
    );
  }
}

/// Abre las novedades de un sitio en una hoja (para la tarjeta de supervisor y de monitoreo).
Future<void> openNovelties(BuildContext context, {required String siteId, required String siteName, bool canManage = false, Future<void> Function()? onChanged}) {
  return Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => Scaffold(
      appBar: AppBar(title: Text(siteName)),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(14),
          child: NoveltiesCard(siteId: siteId, canManage: canManage, onChanged: onChanged),
        ),
      ),
    ),
  ));
}
