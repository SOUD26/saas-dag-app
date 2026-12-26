import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import '../admin/admin_ui.dart' show Panel, Pill, toast;
import 'site_data.dart' show kOrange, siteDbError;

// "A quién le suena y cuándo" del sitio, tipo por tipo: el supervisor de inmediato, monitoreo y la administración a los minutos que diga
// la tabla. La leen y la guardan `site_alert_steps` y `set_site_alert_steps`: los minutos, los límites, qué tipos avisan una sola vez y de
// dónde sale cada tiempo los decide la base; un tipo nuevo aparece solo. Cuándo nace una alerta de presencia es otra pantalla
// ("Tiempos de alertas").

const siteAlertStepsTitle = 'A quién le suena y cuándo';

/// Los botones del tema ocupan todo el ancho: dentro de una fila hay que achicarlos.
final _compact = ButtonStyle(minimumSize: WidgetStateProperty.all(const Size(0, 44)));

const _who = {'supervisor': 'al supervisor', 'monitoreo': 'a monitoreo', 'admin': 'a la administración'};

/// "Suena al supervisor de inmediato, a monitoreo a los 8 min y a la administración a los 18."
String alertStepsText(Map<String, dynamic> r) {
  if (r['changeable'] == true) {
    return 'Suena al supervisor de inmediato, a monitoreo a los ${r['at_monitoreo']} min y a la administración a los ${r['at_admin']}.';
  }
  final who = [for (final w in '${r['first_who']}'.split(',')) _who[w] ?? w];
  final all = who.length == 1 ? who.first : '${who.sublist(0, who.length - 1).join(', ')} y ${who.last}, a la vez';
  return 'Avisa una sola vez, $all. No tiene minutos que cambiar.';
}

class SiteAlertStepsCard extends StatefulWidget {
  const SiteAlertStepsCard({super.key, required this.siteId, this.testRows, this.testSave});
  final String siteId;

  /// Solo para pruebas de pantalla: datos fijos en lugar de llamar al servidor.
  @visibleForTesting
  final List<Map<String, dynamic>>? testRows;
  @visibleForTesting
  final Future<String> Function(String kind, int? supervisor, int? monitoreo)? testSave;

  @override
  State<SiteAlertStepsCard> createState() => _SiteAlertStepsCardState();
}

class _SiteAlertStepsCardState extends State<SiteAlertStepsCard> {
  List<Map<String, dynamic>> _rows = const [];
  final LoadState _state = LoadState();
  String? _busy;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = widget.testRows ?? await supabase.rpc('site_alert_steps', params: {'p_site': widget.siteId}) as List;
      if (!mounted) return;
      setState(() {
        _rows = [for (final x in r) Map<String, dynamic>.from(x as Map)];
        _state.ok();
      });
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  Future<String> _send(String kind, int? supervisor, int? monitoreo) async =>
      widget.testSave != null
          ? await widget.testSave!(kind, supervisor, monitoreo)
          : await supabase.rpc('set_site_alert_steps',
              params: {'p_site': widget.siteId, 'p_kind': kind, 'p_supervisor': supervisor, 'p_monitoreo': monitoreo}) as String;

  Future<void> _edit(Map<String, dynamic> r) async {
    final said = await showDialog<String>(context: context, builder: (_) => _StepsDialog(row: r, save: (s, m) => _send('${r['kind']}', s, m)));
    if (said == null || !mounted) return;
    toast(context, said);
    await _load();
  }

  Future<void> _reset(Map<String, dynamic> r) async {
    setState(() => _busy = '${r['kind']}');
    try {
      final said = await _send('${r['kind']}', null, null);
      if (mounted) toast(context, 'Vuelve a los minutos de fábrica. $said');
      await _load();
    } catch (e) {
      if (mounted) toast(context, _error(e));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) => LoadGate.card(load: _state, onRetry: _load, builder: (_) => EditLock(child: _list()));

  Widget _list() {
    bool all(Map<String, dynamic> r) => r['kind'] == 'roja' || r['kind'] == 'naranja';
    final colors = _rows.where(all).toList()..sort((a, b) => '${b['kind']}'.compareTo('${a['kind']}'));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Padding(
        padding: EdgeInsets.fromLTRB(4, 0, 4, 12),
        child: Text(
            'Cada alerta suena primero al supervisor del sitio, después a monitoreo y por último a la administración. '
            'Si alguien dice a qué hora la atiende, se le espera. Solo cambia este sitio. El pánico es fijo y no está aquí.',
            style: TextStyle(color: AppColors.muted)),
      ),
      for (final r in colors) _row(r, others: [for (final x in _rows) if (!all(x) && x['color'] == r['color'] && (x['own'] == true || x['source'] == 'tipo')) '${x['label']}']),
      const Padding(
        padding: EdgeInsets.fromLTRB(4, 6, 4, 8),
        child: Text('TIPO POR TIPO', style: TextStyle(color: AppColors.muted, fontSize: 12, fontWeight: FontWeight.w600, letterSpacing: 0.8)),
      ),
      for (final r in _rows.where((r) => !all(r))) _row(r),
    ]);
  }

  Widget _row(Map<String, dynamic> r, {List<String> others = const []}) {
    final red = r['color'] == 'roja';
    final own = r['source'] == 'tipo';
    final busy = _busy == r['kind'];
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Container(width: 12, height: 12, decoration: BoxDecoration(color: red ? AppColors.danger : kOrange, shape: BoxShape.circle)),
            const SizedBox(width: 8),
            Expanded(child: Text('${r['label']}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
            if (own) const Pill('Cambiado', kOrange),
          ]),
          const SizedBox(height: 4),
          Text(alertStepsText(r), style: const TextStyle(fontSize: 14)),
          if (others.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('No cambia estas, que tienen sus propios pasos: ${others.join(', ')}.', style: const TextStyle(color: AppColors.muted, fontSize: 13)),
            ),
          if (r['changeable'] == true)
            Wrap(alignment: WrapAlignment.end, spacing: 8, children: [
              if (own) TextButton(style: _compact, onPressed: busy ? null : () => _reset(r), child: const Text('Volver a los de fábrica')),
              OutlinedButton(style: _compact, onPressed: busy ? null : () => _edit(r), child: const Text('Cambiar minutos')),
            ]),
        ]),
      ),
    );
  }
}

String _error(Object e) => e is PostgrestException ? siteDbError(e) : 'No se guardó. Revise su conexión e intente de nuevo.';

class _StepsDialog extends StatefulWidget {
  const _StepsDialog({required this.row, required this.save});
  final Map<String, dynamic> row;
  final Future<String> Function(int supervisor, int monitoreo) save;

  @override
  State<_StepsDialog> createState() => _StepsDialogState();
}

class _StepsDialogState extends State<_StepsDialog> {
  late final _sup = TextEditingController(text: '${widget.row['wait_supervisor']}');
  late final _mon = TextEditingController(text: '${widget.row['wait_monitoreo']}');
  String? _err;
  bool _busy = false;

  @override
  void dispose() {
    _sup.dispose();
    _mon.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final s = int.tryParse(_sup.text.trim());
    final m = int.tryParse(_mon.text.trim());
    if (s == null || m == null) return setState(() => _err = 'Escriba los dos tiempos en minutos.');
    setState(() {
      _err = null;
      _busy = true;
    });
    try {
      final said = await widget.save(s, m);
      if (mounted) Navigator.pop(context, said);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _err = _error(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    final s = int.tryParse(_sup.text.trim());
    final m = int.tryParse(_mon.text.trim());
    Widget field(TextEditingController c, String label, String who) => Padding(
          padding: const EdgeInsets.only(top: 10),
          child: TextField(
            controller: c,
            keyboardType: TextInputType.number,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: label, helperText: 'De ${r['min_$who']} a ${r['max_$who']}. De fábrica: ${r['def_$who']}.', helperMaxLines: 2),
          ),
        );
    return AlertDialog(
      title: Text('${r['label']}'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          field(_sup, 'Minutos para el supervisor', 'supervisor'),
          field(_mon, 'Minutos para monitoreo', 'monitoreo'),
          const SizedBox(height: 12),
          if (s != null && m != null)
            Text('Quedaría así: ${alertStepsText({...r, 'at_monitoreo': s, 'at_admin': s + m})}', style: const TextStyle(color: AppColors.muted)),
          if (_err != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_err!, style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.w700)),
            ),
        ]),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(style: _compact, onPressed: _busy ? null : _save, child: Text(_busy ? 'Guardando…' : 'Guardar')),
      ],
    );
  }
}
