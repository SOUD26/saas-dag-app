import 'dart:async';

import 'package:flutter/material.dart';

import '../../errors/error_reporter.dart';
import '../../supabase.dart';
import '../../theme.dart';
import '../../util/clock.dart';
import 'admin_ui.dart' show Panel, Pill, kOk;

/// Quién recibe avisos (un teléfono = un usuario): cada persona activa de la cadena de avisos y si tiene un
/// teléfono donde le suenen. Primero los que NO reciben. Lo ve la administración (`company_push_status`).
/// El servidor decide quién "recibe": solo cuentan los teléfonos con la sesión de esa persona abierta.
class PushPeopleCard extends StatefulWidget {
  const PushPeopleCard({super.key, this.companyId, @visibleForTesting this.testRows, @visibleForTesting this.testFailed = false});

  /// Solo el súper administrador (no tiene empresa propia) la manda: la empresa que está viendo.
  final String? companyId;

  @visibleForTesting
  final List<Map<String, dynamic>>? testRows;
  @visibleForTesting
  final bool testFailed;

  @override
  State<PushPeopleCard> createState() => _PushPeopleCardState();
}

class _PushPeopleCardState extends State<PushPeopleCard> {
  List<Map<String, dynamic>>? _rows;
  bool _failed = false;
  bool _all = false;

  bool get _isTest => widget.testRows != null || widget.testFailed;

  @override
  void initState() {
    super.initState();
    _rows = widget.testRows;
    _failed = widget.testFailed;
    if (!_isTest) _load();
  }

  @override
  void didUpdateWidget(covariant PushPeopleCard old) {
    super.didUpdateWidget(old);
    if (old.companyId != widget.companyId && !_isTest) _load();
  }

  Future<void> _load() async {
    try {
      final r = await supabase.rpc('company_push_status', params: {'p_company': widget.companyId}) as List;
      if (!mounted) return;
      setState(() {
        _rows = [for (final x in r) Map<String, dynamic>.from(x as Map)];
        _failed = false;
      });
    } catch (e, st) {
      ErrorReporter.reportUnlessOffline(e, st, area: 'push-personas');
      if (mounted) setState(() => _failed = true);
    }
  }

  static const _roles = {
    'company_admin': 'Administración',
    'monitoreo': 'Monitoreo',
    'supervisor': 'Supervisor',
    'guard': 'Guarda',
  };

  static int _phones(Map<String, dynamic> r) => ((r['phones'] as num?) ?? 0).toInt();

  /// Tiene la página web abierta y sonando ahora mismo.
  static bool _web(Map<String, dynamic> r) => r['web'] == true;

  /// No tiene dónde recibir: ni teléfono con la app ni la página abierta.
  static bool _deaf(Map<String, dynamic> r) => _phones(r) == 0 && !_web(r);

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    if (rows == null && !_failed) return const SizedBox.shrink(); // primera carga en curso
    final without = rows == null ? 0 : rows.where(_deaf).length;
    // Con mucha gente, la lista abre solo con los que NO reciben; el resto se ve con "Ver a todos".
    final shown = rows == null
        ? const <Map<String, dynamic>>[]
        : (_all || rows.length <= 8 ? rows : rows.where(_deaf).toList());
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(without > 0 || rows == null ? Icons.notifications_off_outlined : Icons.notifications_active_outlined,
                color: without > 0 ? AppColors.danger : AppColors.navy),
            const SizedBox(width: 10),
            const Expanded(
                child: Text('Quién recibe avisos', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
            IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh_rounded), onPressed: _isTest ? null : _load),
          ]),
          if (rows == null) ...[
            const Text('No se pudo cargar quién recibe avisos. Toque actualizar.',
                style: TextStyle(color: AppColors.danger, fontSize: 14, fontWeight: FontWeight.w700)),
          ] else ...[
            Text(
                without == 0
                    ? 'Todos tienen dónde les suenen las alarmas (teléfono con la app o la página abierta).'
                    : '$without de ${rows.length} ${rows.length == 1 ? 'persona' : 'personas'} no '
                        '${without == 1 ? 'tiene' : 'tienen'} dónde recibir ahora: ni teléfono con la app ni la página '
                        'abierta. Las alarmas no les suenan. Deben instalar la app en un teléfono y entrar con su usuario.',
                style: TextStyle(color: without > 0 ? AppColors.danger : AppColors.muted, fontSize: 13)),
            if (_failed)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text('No se pudo actualizar: esta lista puede estar atrasada.',
                    style: TextStyle(color: AppColors.warn, fontSize: 13, fontWeight: FontWeight.w700)),
              ),
            const SizedBox(height: 8),
            for (final r in shown) _row(r),
            if (rows.length > 8)
              TextButton(
                onPressed: () => setState(() => _all = !_all),
                child: Text(_all ? 'Ver solo a quienes no reciben' : 'Ver a todos (${rows.length})'),
              ),
          ],
        ]),
      ),
    );
  }

  Widget _row(Map<String, dynamic> r) {
    final n = _phones(r);
    final labels = [for (final l in (r['labels'] as List? ?? const [])) '$l'];
    final since = DateTime.tryParse('${r['since'] ?? ''}')?.toLocal();
    final version = (r['app_version'] as String?)?.trim();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
              child: Text('${r['name'] ?? 'Sin nombre'}',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
          const SizedBox(width: 6),
          n > 0 || _web(r) ? const Pill('Recibe avisos', kOk) : const Pill('No recibe avisos', AppColors.danger),
        ]),
        Text(
            n == 0
                ? '${_roles[r['role']] ?? 'Persona'} · ${_web(r) ? 'solo con la página abierta (ahora lo está); sin teléfono registrado' : 'sin teléfono registrado ni página abierta'}'
                : [
                    _roles[r['role']] ?? 'Persona',
                    labels.join(', '),
                    if (version != null && version.isNotEmpty) 'versión $version',
                    if (since != null) 'desde ${fmtDayTime(since)}',
                    if (_web(r)) 'página abierta ahora',
                  ].join(' · '),
            style: TextStyle(color: _deaf(r) ? AppColors.danger : AppColors.muted, fontSize: 13)),
      ]),
    );
  }
}
