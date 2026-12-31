import 'package:flutter/material.dart';

import '../../alerts/alert_return.dart' show alertOver;
import '../../supabase.dart';
import '../../widgets/load_state.dart';
import '../../util/run_once.dart';
import '../admin/admin_ui.dart' show toast;
import '../supervisor/shift_cover.dart' show serverSays, showSiteCoverPicker, siteAsksForGuard;

/// Lo que puede hacer quien atiende "llegó y no puede recibir" (docs/disenos/llego-y-no-puede-recibir.md). Llegó antes de su hora (el
/// aviso trae su turno): dejarlo entrar ya. Si no, asignarle un puesto que pida guarda; si ninguno pide, dice por qué no hay botón.
class NoEntryActions extends StatefulWidget {
  const NoEntryActions({super.key, required this.alert, required this.guardName, required this.onDone});
  final Map<String, dynamic> alert;
  final String? guardName; // vacío mientras no carga
  final Future<void> Function() onDone;

  static bool on(Map<String, dynamic>? a) => a?['kind'] == 'llego_sin_turno' && !alertOver(a);

  @override
  State<NoEntryActions> createState() => _NoEntryActionsState();
}

class _NoEntryActionsState extends State<NoEntryActions> {
  final LoadState _state = LoadState();
  bool _asks = false, _busy = false;
  String? _done; // ya lo dejó entrar: lo que contestó el servidor

  String? get _shift => widget.alert['shift_id'] as String?;
  String get _site => widget.alert['site_id'] as String;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_shift != null) return;
    try {
      final asks = await siteAsksForGuard(_site);
      if (mounted) setState(() => [_asks = asks, _state.ok()]);
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  Future<void> _run(Future<void> Function() what) async {
    setState(() => _busy = true);
    try {
      await what();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _letIn() async {
    try {
      final said = await runOnce(supabase.rpc('shift_early_ok', params: {'p_shift': _shift}));
      if (!mounted) return;
      setState(() => _done = '$said');
      await widget.onDone();
    } catch (e) {
      if (mounted) toast(context, serverSays(e, 'No se pudo autorizar. Revise su conexión e intente de nuevo.'));
    }
  }

  Future<void> _assign() async {
    final ok = await showSiteCoverPicker(context, _site, guardId: widget.alert['guard_id'] as String?);
    await _load(); // mientras escogía, el puesto pudo ocuparse
    if (ok) await widget.onDone();
  }

  Widget _button(IconData icon, String label, Future<void> Function() what) => FilledButton.icon(
      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)), onPressed: _busy ? null : () => _run(what), icon: Icon(icon), label: Text(label));

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: _done != null
            ? _text(_done!)
            : _shift != null
                ? _button(Icons.login_rounded, 'Dejarlo entrar ya', _letIn)
                : LoadGate.card(
                    load: _state,
                    what: 'puestos que piden guarda',
                    onRetry: _load,
                    builder: (_) => _asks ? _button(Icons.person_add_alt_1_rounded, 'Asignarle un puesto', _assign) : _text(_nowhere)),
      );

  String get _nowhere {
    final site = (widget.alert['sites'] as Map?)?['name'] ?? 'este sitio';
    return 'Ahora ningún puesto de $site pide guarda, así que no hay cuál asignarle. Llame ${widget.guardName == null ? 'al guarda' : 'a ${widget.guardName}'} para decirle qué hacer y cierre este aviso.';
  }

  Widget _text(String s) => Text(s, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700));
}
