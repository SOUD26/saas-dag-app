// Ficha de la empresa (súper admin): quién aceptó los términos de uso y cuándo.
import 'package:flutter/material.dart';

import '../screens/admin/admin_ui.dart' show Panel, kOk, kWarn;
import '../screens/admin/staff_file.dart' show fmtDate;
import '../supabase.dart';
import '../theme.dart';
import '../util/orden.dart';
import '../widgets/load_state.dart';

class TermsStatusPanel extends StatefulWidget {
  const TermsStatusPanel({super.key, required this.companyId});
  final String companyId;

  @override
  State<TermsStatusPanel> createState() => _TermsStatusPanelState();
}

class _TermsStatusPanelState extends State<TermsStatusPanel> {
  List<Map<String, dynamic>> _rows = const [];
  final LoadState _state = LoadState();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await supabase
          .from('terms_acceptances')
          .select('version, accepted_at, profiles(full_name)')
          .eq('company_id', widget.companyId)
          .primeroLoMasNuevo('accepted_at')
          .limit(10);
      if (!mounted) return;
      setState(() {
        _rows = [for (final x in r) Map<String, dynamic>.from(x as Map)];
        _state.ok();
      });
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return Panel(
      child: LoadGate.card(load: _state, onRetry: _load, builder: (_) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (rows.isEmpty)
          const NoneText('Ningún administrador ha aceptado los términos todavía.',
              style: TextStyle(color: kWarn, fontWeight: FontWeight.w700))
        else ...[
          const Text('Términos aceptados', style: TextStyle(color: kOk, fontWeight: FontWeight.w700)),
          for (final r in rows)
            Text(
              '${(r['profiles'] as Map?)?['full_name'] ?? 'Administrador'} · ${fmtDate(DateTime.parse(r['accepted_at'] as String).toLocal())} · ${r['version']}',
              style: const TextStyle(color: AppColors.muted),
            ),
        ],
      ])),
    );
  }
}
