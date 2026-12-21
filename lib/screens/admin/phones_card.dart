import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../../util/clock.dart';
import 'admin_ui.dart' show Panel, Pill, toast;

/// Teléfonos de la empresa, en el panel del administrador: los guardas piden el registro de su teléfono desde la app
/// y aquí se aprueban o se dan de baja. El interruptor "Solo teléfonos de la empresa" exige un teléfono aprobado
/// SOLO para iniciar turno (nunca bloquea pánico, entrada ni cierre de sesión). Datos: `phones_list`,
/// `phone_decide`, `set_phones_required`.
class PhonesCard extends StatefulWidget {
  const PhonesCard({super.key, required this.companyId, @visibleForTesting this.initialRows, @visibleForTesting this.initialRequired});
  final String? companyId;

  /// Solo para pruebas de diseño: evita leer del servidor.
  final List<Map<String, dynamic>>? initialRows;
  final bool? initialRequired;

  @override
  State<PhonesCard> createState() => _PhonesCardState();
}

/// Cada cuánto se revisa si llegó un pedido nuevo.
const kPhonesRefresh = Duration(seconds: 30);

/// Aviso arriba del Panel del administrador: "N guardas piden registrar su teléfono". Se revisa solo cada
/// [kPhonesRefresh]; si no hay pedidos (o no se pudo leer) no ocupa lugar. Al tocarlo abre la pantalla de teléfonos.
class PhonesRequestBanner extends StatefulWidget {
  const PhonesRequestBanner({super.key, required this.companyId, @visibleForTesting this.initialPending});
  final String? companyId;
  final int? initialPending;

  @override
  State<PhonesRequestBanner> createState() => _PhonesRequestBannerState();
}

class _PhonesRequestBannerState extends State<PhonesRequestBanner> {
  int _pending = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    final injected = widget.initialPending;
    if (injected != null) {
      _pending = injected;
      return;
    }
    _check();
    _timer = Timer.periodic(kPhonesRefresh, (_) => _check());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    final cid = widget.companyId;
    if (cid == null) return;
    try {
      final rows = await supabase.rpc('phones_list', params: {'p_company': cid}).limit(kMaxRows);
      final n = (rows as List).where((r) => (r as Map)['status'] == 'pending').length;
      if (mounted && n != _pending) setState(() => _pending = n);
    } catch (_) {
      // sin red: se queda lo último que se vio
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_pending == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: AppColors.warn.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => Navigator.of(context)
              .push(MaterialPageRoute<void>(builder: (_) => PhonesPage(companyId: widget.companyId)))
              .then((_) => _check()),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              const Icon(Icons.phone_android_rounded, color: AppColors.warn),
              const SizedBox(width: 10),
              Expanded(
                  child: Text(
                      _pending == 1 ? 'Un guarda pide registrar su teléfono' : '$_pending guardas piden registrar su teléfono',
                      style: const TextStyle(fontWeight: FontWeight.w700))),
              const Icon(Icons.chevron_right_rounded),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Pantalla completa con la tarjeta de teléfonos: a donde lleva el aviso "Un guarda pide registrar su teléfono".
class PhonesPage extends StatelessWidget {
  const PhonesPage({super.key, required this.companyId, @visibleForTesting this.initialRows, @visibleForTesting this.initialRequired});
  final String? companyId;
  final List<Map<String, dynamic>>? initialRows;
  final bool? initialRequired;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Teléfonos de la empresa')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [PhonesCard(companyId: companyId, initialRows: initialRows, initialRequired: initialRequired)],
          ),
        ),
      );
}

class _PhonesCardState extends State<PhonesCard> {
  List<Map<String, dynamic>>? _rows;
  bool? _required;
  bool _failed = false; // no se pudo leer: NO se dibuja como "sin teléfonos" ni como "apagado"
  bool _busy = false;
  Timer? _refresh;

  @override
  void initState() {
    super.initState();
    _rows = widget.initialRows;
    _required = widget.initialRequired;
    if (_rows == null) {
      _load();
      // Un pedido nuevo aparece solo, sin recargar la página.
      _refresh = Timer.periodic(kPhonesRefresh, (_) {
        if (!_busy) _load();
      });
    }
  }

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final cid = widget.companyId;
    if (cid == null) return;
    try {
      final rows = await supabase.rpc('phones_list', params: {'p_company': cid}).limit(kMaxRows);
      final c = await supabase.from('companies').select('phones_required').eq('id', cid).single();
      if (!mounted) return;
      setState(() {
        _rows = [for (final r in (rows as List)) Map<String, dynamic>.from(r as Map)];
        _required = (c['phones_required'] as bool?) ?? false;
        _failed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _run(Future<void> Function() job, String ok) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await job();
      if (mounted) toast(context, ok);
      await _load();
    } on PostgrestException catch (e) {
      if (mounted) toast(context, e.code == '42501' ? 'No tienes permiso para hacer esto.' : e.message);
    } catch (_) {
      if (mounted) toast(context, 'No se guardó. Revisa tu conexión.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _approve(Map<String, dynamic> p) async {
    final c = TextEditingController(text: '${p['label'] ?? ''}');
    // Al teclear se reemplaza, no se mezcla. Se marca TAMBIÉN al abrir el cuadro: el foco automático puede mover el cursor.
    void selectAll() => c.selection = TextSelection(baseOffset: 0, extentOffset: c.text.length);
    selectAll();
    WidgetsBinding.instance.addPostFrameCallback((_) => selectAll());
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Aprobar este teléfono'),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLength: 80,
          decoration: const InputDecoration(labelText: 'Nombre del teléfono (ej. Teléfono Garita 1)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Aprobar')),
        ],
      ),
    );
    if (name == null) return;
    await _run(
      () => supabase.rpc('phone_decide', params: {'p_id': p['id'], 'p_approve': true, 'p_label': name.isEmpty ? null : name}),
      'Teléfono aprobado',
    );
  }

  Future<void> _revoke(Map<String, dynamic> p, {required bool pending}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(pending ? '¿Rechazar este pedido?' : '¿Dar de baja este teléfono?'),
        content: Text(pending
            ? 'El guarda no podrá iniciar turno desde ese teléfono. Puede volver a pedirlo.'
            : 'Desde ese teléfono nadie podrá iniciar turno mientras el interruptor esté encendido. Queda en la bitácora.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(pending ? 'Rechazar' : 'Dar de baja')),
        ],
      ),
    );
    if (ok != true) return;
    await _run(() => supabase.rpc('phone_decide', params: {'p_id': p['id'], 'p_approve': false}),
        pending ? 'Pedido rechazado' : 'Teléfono dado de baja');
  }

  String _when(Object? iso) {
    final d = DateTime.tryParse('$iso')?.toLocal();
    return d == null ? '' : fmtDayTime(d);
  }

  Widget _row(Map<String, dynamic> p) {
    final status = p['status'] as String? ?? 'pending';
    final pending = status == 'pending';
    final approved = status == 'approved';
    final seen = _when(p['last_seen_at']);
    final who = (p['requested_by_name'] as String?) ?? '';
    // Preparación que reporta el propio teléfono (al pedir el registro y en cada latido). Qué falta lo decide el servidor.
    final readyKnown = p['ready_known'] == true;
    final missing = [for (final m in (p['ready_missing'] as List? ?? const [])) '$m'];
    final notReady = missing.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('${p['label'] ?? 'Teléfono'}', style: const TextStyle(fontWeight: FontWeight.w700))),
          const SizedBox(width: 8),
          Pill(pending ? 'Pide registro' : approved ? 'Aprobado' : 'De baja', pending ? AppColors.warn : AppColors.muted),
        ]),
        Text(
          [
            if (who.isNotEmpty) 'Lo pidió $who',
            if (seen.isNotEmpty) 'Visto $seen',
          ].join(' · '),
          style: const TextStyle(color: AppColors.muted, fontSize: 13),
        ),
        if (status != 'revoked')
          Text(
            notReady
                ? 'Falta preparar: ${missing.join(', ')}.${pending ? ' Abra SaaS-DAG en ese teléfono, complete "Preparar este teléfono" y vuelva a pedir el registro.' : ''}'
                : readyKnown
                    ? 'Teléfono preparado: permisos completos.'
                    : 'Preparación: sin datos (ese teléfono tiene una versión anterior de la app).',
            style: TextStyle(
                color: notReady ? AppColors.danger : readyKnown ? Colors.green.shade700 : AppColors.muted,
                fontSize: 13,
                fontWeight: notReady ? FontWeight.w700 : FontWeight.w400),
          ),
        if (!(status == 'revoked'))
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Wrap(spacing: 8, runSpacing: 4, children: [
              if (pending)
                FilledButton(
                  style: const ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(0, 44))),
                  // Sin preparar no se aprueba (el servidor también lo impide): el motivo está en la línea de arriba.
                  onPressed: _busy || notReady ? null : () => _approve(p),
                  child: const Text('Aprobar'),
                ),
              OutlinedButton(
                style: const ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(0, 44))),
                onPressed: _busy ? null : () => _revoke(p, pending: pending),
                child: Text(pending ? 'Rechazar' : 'Dar de baja'),
              ),
            ]),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.companyId == null && widget.initialRows == null) return const SizedBox.shrink();
    final rows = _rows;
    final req = _required;
    final pending = rows?.where((r) => r['status'] == 'pending').length ?? 0;
    final visible = [...?rows?.where((r) => r['status'] != 'revoked')];
    final revoked = (rows?.length ?? 0) - visible.length;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Icon(Icons.phone_android_rounded, color: AppColors.navy),
            const SizedBox(width: 8),
            const Expanded(child: Text('Teléfonos de la empresa', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
            if (pending > 0) Pill('$pending pide${pending == 1 ? '' : 'n'} registro', AppColors.warn),
          ]),
          if (rows == null && _failed)
            Row(children: [
              const Expanded(
                  child: Text('No se pudo leer la lista de teléfonos. Revisa tu conexión.', style: TextStyle(color: AppColors.muted))),
              TextButton(onPressed: _load, child: const Text('Reintentar')),
            ])
          else if (rows == null)
            const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator())
          else ...[
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Solo teléfonos de la empresa'),
              subtitle: const Text(
                  'Encendido: el guarda solo puede iniciar turno desde un teléfono aprobado. El pánico, la entrada y cerrar sesión nunca se bloquean.'),
              value: req ?? false,
              onChanged: _busy
                  ? null
                  : (v) => _run(() => supabase.rpc('set_phones_required', params: {'p_company': widget.companyId, 'p_required': v}),
                      v ? 'Solo teléfonos aprobados pueden iniciar turno' : 'Cualquier teléfono puede iniciar turno'),
            ),
            if (req == true && visible.where((r) => r['status'] == 'approved').isEmpty)
              const Padding(
                padding: EdgeInsets.only(bottom: 4),
                child: Text('Ojo: no hay ningún teléfono aprobado, nadie podrá iniciar turno.',
                    style: TextStyle(color: AppColors.danger, fontWeight: FontWeight.w700, fontSize: 13)),
              ),
            if (visible.isEmpty)
              const Text('Todavía ningún guarda ha pedido registrar su teléfono. Cuando alguien intente iniciar turno con el interruptor encendido, el pedido aparece aquí.',
                  style: TextStyle(color: AppColors.muted, fontSize: 13)),
            for (final p in visible) _row(p),
            if (revoked > 0)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text('$revoked dado${revoked == 1 ? '' : 's'} de baja (queda${revoked == 1 ? '' : 'n'} en la bitácora)',
                    style: const TextStyle(color: AppColors.muted, fontSize: 13)),
              ),
          ],
        ]),
      ),
    );
  }
}
