import 'dart:async';

import 'package:flutter/material.dart';

import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import '../../util/time_text.dart';
import '../sites/site_data.dart' show kOrange;
import 'admin_ui.dart' show Panel, Pill, kOk;
import 'supervisor_file_page.dart';

/// Quién vigila al que vigila: cada supervisor con su última actividad en la app y los avisos de sus
/// sitios que siguen sin respuesta. Lo ven el administrador y monitoreo (`supervisors_status`).
/// "Sin actividad" solo se marca si tiene guardas de turno (límite en minutos por empresa).
class SupervisorsStatusCard extends StatefulWidget {
  const SupervisorsStatusCard({super.key, this.companyId});

  /// Solo el súper administrador (no tiene empresa propia) la manda: la empresa que está viendo.
  final String? companyId;

  /// Su nombre propio: lo que aparezca a su lado no la hace empezar de cero.
  @override
  Key get key => super.key ?? ValueKey(('supervisores', companyId));

  @override
  State<SupervisorsStatusCard> createState() => _SupervisorsStatusCardState();
}

class _SupervisorsStatusCardState extends State<SupervisorsStatusCard> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  List<Map<String, dynamic>>? _rows;
  int _limit = 30;
  final LoadState _state = LoadState();
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
    _poll = Timer.periodic(const Duration(seconds: 60), (_) => _load());
  }

  @override
  void didUpdateWidget(covariant SupervisorsStatusCard old) {
    super.didUpdateWidget(old);
    if (old.companyId != widget.companyId) {
      _rows = null;
      _state.reset();
      _load();
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await supabase.rpc('supervisors_status', params: {'p_company': widget.companyId}) as Map;
      if (!mounted) return;
      setState(() {
        _limit = ((r['limit_minutes'] as num?) ?? 30).toInt();
        _rows = [for (final x in (r['supervisors'] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];
        _state.ok();
      });
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  static String _ago(int? min) {
    if (min == null) return 'todavía no ha usado la app';
    return agoMinutes(min);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final rows = _rows;
    if (rows == null) {
      return _state.failed
          ? Padding(
              padding: const EdgeInsets.only(top: 16),
              child: StaleStrip.card(since: null, what: 'supervisores', onRetry: _load))
          : const SizedBox.shrink();
    }
    if (rows.isEmpty) return const SizedBox.shrink();
    final bad = rows.where((r) => r['idle'] == true || ((r['unanswered'] as num?) ?? 0) > 0).length;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(bad > 0 ? Icons.warning_amber_rounded : Icons.verified_user_outlined,
                color: bad > 0 ? kOrange : AppColors.navy),
            const SizedBox(width: 10),
            const Expanded(
                child: Text('Supervisores', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
          ]),
          const SizedBox(height: 2),
          Text(
              'Se marca "sin actividad" si no usan la app por más de $_limit min mientras hay guardas de turno en sus sitios.',
              style: const TextStyle(color: AppColors.muted, fontSize: 13)),
          const SizedBox(height: 8),
          if (_state.failed) StaleStrip.card(since: _state.at, onRetry: _load),
          for (final r in rows) _row(r),
        ]),
      ),
    );
  }

  Widget _row(Map<String, dynamic> r) {
    final idle = r['idle'] == true;
    final un = ((r['unanswered'] as num?) ?? 0).toInt();
    final onDuty = ((r['on_duty_sites'] as num?) ?? 0).toInt();
    final sites = [for (final s in (r['sites'] as List? ?? const [])) '$s'];
    final min = (r['idle_minutes'] as num?)?.toInt();
    return InkWell(
      onTap: () => openSupervisorFile(context, '${r['id']}', name: '${r['name'] ?? 'Supervisor'}'),
      child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
              child: Text('${r['name'] ?? 'Supervisor'}',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
          if (idle) const Pill('Sin actividad', AppColors.danger),
          if (un > 0) ...[
            const SizedBox(width: 6),
            Pill('$un sin responder', kOrange),
          ],
          if (!idle && un == 0 && _state.good && LoadScope.of(context)) Pill(onDuty > 0 ? 'Activo' : 'Sin turnos cargados ahora', kOk),
        ]),
        Text(
            'Última actividad: ${_ago(min)}'
            '${sites.isEmpty ? ' · sin sitios asignados' : ' · ${sites.join(', ')}'}',
            style: TextStyle(color: idle ? AppColors.danger : AppColors.muted, fontSize: 13)),
        const Text('Ver ficha y desempeño ›', style: TextStyle(color: AppColors.navy, fontSize: 13, fontWeight: FontWeight.w700)),
      ]),
    ));
  }
}
