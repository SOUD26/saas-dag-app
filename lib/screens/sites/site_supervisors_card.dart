import '../../util/orden.dart';
import '../../widgets/phone.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../panic/emergency_calls.dart' show callNumber;
import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import '../admin/admin_ui.dart' show Panel, kWarn, toast;
import '../../util/server_error.dart';

// Supervisores del sitio (tabla supervisor_sites). Los asigna solo el administrador
// (set_site_supervisors). Sin supervisor, las alertas del sitio llegan a los administradores.

class SiteSupervisorsCard extends StatefulWidget {
  const SiteSupervisorsCard({super.key, required this.siteId, required this.companyId, required this.asAdmin});
  final String siteId;
  final String? companyId;
  final bool asAdmin;

  @override
  State<SiteSupervisorsCard> createState() => _SiteSupervisorsCardState();
}

class _SiteSupervisorsCardState extends State<SiteSupervisorsCard> {
  List<Map<String, dynamic>>? _rows;
  final LoadState _state = LoadState();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await supabase.rpc('site_supervisors', params: {'p_site': widget.siteId});
      if (!mounted) return;
      setState(() {
        _rows = [for (final x in r as List) Map<String, dynamic>.from(x as Map)];
        _state.ok();
      });
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  Future<void> _edit() async {
    if (widget.companyId == null) return;
    List<Map<String, dynamic>> all;
    try {
      all = await supabase
          .from('profiles')
          .select('id, full_name, active')
          .eq('company_id', widget.companyId!)
          .eq('role', 'supervisor')
          .alfabetico('full_name').limit(kMaxRows);
    } catch (_) {
      if (mounted) toast(context, 'No se pudo cargar la lista. Revise su conexión.');
      return;
    }
    if (!mounted) return;
    final current = {for (final r in _rows ?? const <Map<String, dynamic>>[]) r['id'] as String};
    final options = all.where((p) => p['active'] == true || current.contains(p['id'])).toList();
    if (options.isEmpty) {
      toast(context, 'La empresa no tiene supervisores. Créelos en Personal → Nuevo usuario.');
      return;
    }
    final sel = {...current};
    final res = await showDialog<Set<String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Supervisores del sitio'),
          content: SizedBox(
            width: 420,
            child: ListView(shrinkWrap: true, children: [
              for (final p in options)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: sel.contains(p['id']),
                  title: Text((p['full_name'] as String?) ?? 'Sin nombre'),
                  subtitle: p['active'] == true ? null : const Text('Cuenta inactiva'),
                  onChanged: (v) => set(() => v == true ? sel.add(p['id'] as String) : sel.remove(p['id'])),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(ctx, sel), child: const Text('Guardar')),
          ],
        ),
      ),
    );
    if (res == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await supabase.rpc('set_site_supervisors', params: {'p_site': widget.siteId, 'p_supervisor_ids': res.toList()});
      if (mounted) toast(context, 'Supervisores guardados');
      await _load();
    } on PostgrestException catch (e) {
      if (mounted) toast(context, serverText(e, 'No se guardó. Intente de nuevo; si sigue igual, avise a quien le creó la cuenta.'));
    } catch (_) {
      if (mounted) toast(context, 'No se guardó. Revise su conexión.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              const Expanded(
                  child: Text('Supervisores', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
              if (widget.asAdmin)
                TextButton.icon(
                  // Sin saber quién supervisa hoy no se edita: guardar quitaría a los que ya están.
                  onPressed: _busy || !_state.good ? null : _edit,
                  icon: const Icon(Icons.manage_accounts_rounded),
                  label: const Text('Asignar'),
                ),
            ]),
            if (_state.failed) StaleStrip.card(since: _state.at, onRetry: _load),
            if (_state.waiting)
              const LinearProgressIndicator()
            else if (_state.good && rows!.isEmpty)
              const Text(
                'Sin supervisor: las alertas y el pánico de este sitio llegan directo a la administración.',
                style: TextStyle(color: kWarn, fontWeight: FontWeight.w600),
              )
            else
              for (final r in rows ?? const <Map<String, dynamic>>[])
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.shield_moon_rounded, color: AppColors.navy),
                  title: Text((r['full_name'] as String?) ?? 'Supervisor'),
                  subtitle: Text([
                    (r['phone'] as String?) == null ? 'Sin teléfono (no le llegaría el SMS de pánico)' : PhoneRules.current.show(r['phone'] as String?),
                    if (r['active'] != true) 'Cuenta inactiva',
                  ].join(' · ')),
                  trailing: (r['phone'] as String?) == null
                      ? null
                      : IconButton(
                          tooltip: 'Llamar',
                          onPressed: () => callNumber(r['phone'] as String),
                          icon: const Icon(Icons.call_rounded),
                        ),
                ),
          ],
        ),
      ),
    );
  }
}
