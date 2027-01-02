import 'package:flutter/material.dart';

import '../../alerts/coalesced_loader.dart';
import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import 'admin_data.dart';
import 'admin_parts.dart' show asksAgain;
import 'admin_sheets.dart' show Reload;
import 'admin_ui.dart' show Panel, Pill, toast;
import 'staff_form.dart';

/// "Perfiles por completar": guardas y supervisores a los que aún les falta algo (teléfono, foto, DPI,
/// nacimiento, dirección, contacto de emergencia). El plazo (7 días por defecto, lo cambia el administrador)
/// solo sube la urgencia del aviso; nunca bloquea al guarda ni su pánico. Datos: `profile_gaps`.
class ProfileGapsCard extends StatefulWidget {
  const ProfileGapsCard({super.key, required this.d, required this.companyId, required this.reload});
  final AdminData d;
  final String companyId;
  final Reload reload;

  @override
  State<ProfileGapsCard> createState() => _ProfileGapsCardState();
}

class _ProfileGapsCardState extends State<ProfileGapsCard> {
  List<Map<String, dynamic>>? _rows;
  final LoadState _state = LoadState();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant ProfileGapsCard old) {
    super.didUpdateWidget(old);
    if (asksAgain(AdminPart.gaps, old.d, widget.d, failed: _state.failed)) _load();
  }

  /// Una a la vez: si le toca otra mientras espera, sale al contestar.
  late final _loads = CoalescedLoader((turn) async {
    final r = await loadPart(supabase
        .rpc('profile_gaps', params: {'p_company': widget.companyId})
        .then((v) => [for (final x in v as List) Map<String, dynamic>.from(x as Map)]));
    if (!turn.current) return true;
    setState(() {
      _rows = r.ok ? r.or(const []) : _rows;
      r.mark(_state);
    });
    return r.ok;
  });

  Future<void> _load() => _loads.load();

  @override
  void dispose() {
    _loads.dispose();
    super.dispose();
  }

  Future<void> _changeGrace() async {
    final c = TextEditingController(text: '7');
    final days = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Plazo para completar el perfil'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Días desde que se crea la persona. Pasado el plazo el aviso se pone en rojo; '
              'el guarda sigue trabajando normal.'),
          const SizedBox(height: 12),
          TextField(
            controller: c,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Días (1 a 60)'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, int.tryParse(c.text.trim())), child: const Text('Guardar')),
        ],
      ),
    );
    if (days == null) return;
    if (days < 1 || days > 60) {
      if (mounted) toast(context, 'Escriba un número entre 1 y 60.');
      return;
    }
    try {
      await supabase.rpc('set_profile_grace', params: {'p_company': widget.companyId, 'p_days': days});
      await _load();
      if (mounted) toast(context, 'Plazo guardado: $days días.');
    } catch (_) {
      if (mounted) toast(context, 'No se pudo guardar el plazo. Revise su conexión.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    if (rows == null || (rows.isEmpty && _state.failed)) {
      return _state.failed
          ? Padding(
              padding: const EdgeInsets.only(top: 16),
              child: StaleStrip.card(since: _state.at, what: 'perfiles por completar', onRetry: _load))
          : const SizedBox.shrink();
    }
    if (rows.isEmpty) return const SizedBox.shrink();
    final late = rows.where((r) => r['overdue'] == true).length;
    final tone = late > 0 ? AppColors.danger : AppColors.warn;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.assignment_ind_outlined, color: tone),
            const SizedBox(width: 10),
            Expanded(
              child: Text('Perfiles por completar (${rows.length})',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            ),
            TextButton(onPressed: _changeGrace, child: const Text('Cambiar plazo')),
          ]),
          const SizedBox(height: 2),
          const Text('Toque a la persona para completar lo que falta. Mientras tanto puede trabajar normal.',
              style: TextStyle(color: AppColors.muted, fontSize: 13)),
          const SizedBox(height: 8),
          if (_state.failed) StaleStrip.card(since: _state.at, onRetry: _load),
          for (final r in rows) _row(r),
        ]),
      ),
    );
  }

  Widget _row(Map<String, dynamic> r) {
    final overdue = r['overdue'] == true;
    final left = ((r['days_left'] as num?) ?? 0).toInt();
    final missing = [for (final m in (r['missing'] as List? ?? const [])) '$m'];
    final p = widget.d.staffById('${r['profile_id']}');
    return InkWell(
      onTap: p == null
          ? null
          : () async {
              await openStaffForm(context, d: widget.d, companyId: widget.companyId, reload: widget.reload, person: p);
              await _load();
            },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text('${r['full_name'] ?? 'Persona'}',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
            ),
            if (overdue)
              const Pill('Plazo vencido', AppColors.danger)
            else
              Pill(left <= 1 ? 'Queda 1 día' : 'Quedan $left días', AppColors.warn),
          ]),
          Text('Falta: ${missing.join(', ')}', style: const TextStyle(color: AppColors.muted, fontSize: 13)),
        ]),
      ),
    );
  }
}
