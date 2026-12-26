import 'package:flutter/material.dart';

import '../../errors/error_reporter.dart';
import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import '../../util/clock.dart';

/// Ficha del guarda: qué versión de la app tiene su teléfono, cuándo reportó por última vez y qué le falta
/// preparar. Lo dice el último latido del teléfono (RPC `guard_app_info`); qué cuenta como falta lo decide el
/// servidor. Sin latidos todavía, lo dice.
class GuardPhoneInfo extends StatefulWidget {
  const GuardPhoneInfo({super.key, required this.guardId});

  final String guardId;

  @override
  State<GuardPhoneInfo> createState() => _GuardPhoneInfoState();
}

class _GuardPhoneInfoState extends State<GuardPhoneInfo> {
  Map<String, dynamic>? _info;
  final LoadState _state = LoadState();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await supabase.rpc('guard_app_info', params: {'p_guard': widget.guardId}).timeout(const Duration(seconds: 10));
      if (!mounted) return;
      setState(() {
        _info = r is Map ? Map<String, dynamic>.from(r) : null;
        _state.ok();
      });
    } catch (e, st) {
      ErrorReporter.reportUnlessOffline(e, st, area: 'ficha-telefono-guarda');
      if (mounted) setState(_state.fail);
    }
  }

  Widget _row(String k, String v, {Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 90, child: Text(k, style: const TextStyle(color: AppColors.muted))),
            Expanded(child: Text(v, style: TextStyle(fontWeight: FontWeight.w600, color: color))),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (_state.failed) return StaleStrip.card(since: _state.at, what: 'app del guarda', onRetry: _load);
    if (_state.waiting) return _row('App', 'Leyendo…', color: AppColors.muted);
    final i = _info;
    if (i == null) return _row('App', 'Este guarda todavía no ha reportado desde un teléfono.', color: AppColors.muted);
    final seen = DateTime.tryParse('${i['seen_at']}')?.toLocal();
    final build = (i['app_build'] as String?) ?? '';
    final missing = [for (final m in (i['missing'] as List? ?? const [])) '$m'];
    final label = (i['phone_label'] as String?) ?? '';
    final model = (i['phone_model'] as String?) ?? '';
    final android = (i['android'] as String?) ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _row('App', build.isEmpty ? 'Versión anterior (no dice su número)' : 'Versión $build'),
        if (seen != null) _row('Reportó', fmtWhen(seen)),
        if (label.isNotEmpty) _row('Teléfono', label),
        if (model.isNotEmpty) _row('Modelo', android.isEmpty ? model : '$model, Android $android'),
        if (missing.isNotEmpty) _row('Le falta', missing.join(', '), color: AppColors.danger),
      ],
    );
  }
}
