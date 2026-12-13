import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../admin/admin_ui.dart' show Panel, Pill, SectionHead, toast, kOk;
import '../guard/patrol_code.dart';
import 'patrol_print.dart';
import 'site_data.dart' show kOrange;
import '../../util/clock.dart';

// Rondas con puntos QR. Diseño: `plan-rondas-qr-y-sin-senal`.
// El administrador y el supervisor del sitio crean los puntos (el código se asigna solo), imprimen el QR
// y fijan cada cuánto toca la ronda. El servidor crea las rondas, vence las que no se hacen y avisa al supervisor.

String _two(int n) => n.toString().padLeft(2, '0');
String _when(String? iso) {
  if (iso == null) return '—';
  final d = DateTime.parse(iso).toLocal();
  return '${_two(d.day)}/${_two(d.month)} ${timeOf(d)}';
}

String _everyText(int minutes) {
  if (minutes < 60) return '$minutes min';
  final h = minutes ~/ 60;
  final m = minutes % 60;
  return m == 0 ? '$h h' : '$h h $m min';
}

const _everyOptions = [60, 120, 180, 240, 360, 480];
const _windowOptions = [15, 30, 45, 60];

class PatrolPoint {
  PatrolPoint(Map<String, dynamic> m)
      : id = m['id'] as String,
        name = m['name'] as String,
        instructions = m['instructions'] as String?,
        code = m['code'] as String,
        active = (m['active'] as bool?) ?? true;
  final String id;
  String name;
  String? instructions;
  String code;
  bool active;

  Map<String, dynamic> toSave() => {'id': id, 'name': name, 'instructions': instructions, 'active': active};
}

/// Tarjeta de la ficha del sitio.
class PatrolSiteCard extends StatefulWidget {
  const PatrolSiteCard({super.key, required this.siteId, required this.siteName});
  final String siteId;
  final String siteName;

  @override
  State<PatrolSiteCard> createState() => _PatrolSiteCardState();
}

class _PatrolSiteCardState extends State<PatrolSiteCard> {
  Map<String, dynamic>? _st;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await supabase.rpc('patrol_status', params: {'p_site': widget.siteId});
      if (mounted) setState(() {
        _st = Map<String, dynamic>.from(r as Map);
        _loaded = true;
      });
    } catch (_) {
      if (mounted) setState(() => _loaded = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = _st;
    final enabled = st?['enabled'] == true;
    final points = (st?['points'] as num?)?.toInt() ?? 0;
    final last = st?['last_status'] as String?;
    var line = 'Cargando…';
    var color = AppColors.muted;
    if (_loaded) {
      if (st == null) {
        line = 'No se pudo cargar';
      } else if (!enabled) {
        line = points == 0 ? 'Sin puntos · toque para crear los QR' : 'Apagadas · $points puntos';
      } else {
        line = 'Cada ${_everyText((st['every_minutes'] as num).toInt())} · $points puntos';
        if (last == 'missed') {
          line += ' · última: no hecha (${st['last_scanned']} de ${st['last_total']})';
          color = kOrange;
        } else if (last == 'done') {
          line += ' · última: hecha ${_when(st['last_due_at'] as String?)}';
          color = kOk;
        } else if (last == 'pending') {
          line += ' · en curso (${st['last_scanned']} de ${st['last_total']})';
        }
      }
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Panel(
        onTap: () async {
          await Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => PatrolPage(siteId: widget.siteId, siteName: widget.siteName)));
          await _load();
        },
        child: Row(children: [
          Icon(Icons.qr_code_2_rounded, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Rondas con QR', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              Text(line, style: TextStyle(color: color)),
            ]),
          ),
          const Icon(Icons.chevron_right_rounded),
        ]),
      ),
    );
  }
}

class PatrolPage extends StatefulWidget {
  const PatrolPage({super.key, required this.siteId, required this.siteName});
  final String siteId;
  final String siteName;

  @override
  State<PatrolPage> createState() => _PatrolPageState();
}

class _PatrolPageState extends State<PatrolPage> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  List<PatrolPoint> _points = [];
  bool _enabled = false;
  int _every = 120;
  int _window = 30;
  List<Map<String, dynamic>> _rounds = [];
  Map<String, int> _scanned = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final pts = await supabase
          .from('patrol_points')
          .select('id, name, instructions, code, active')
          .eq('site_id', widget.siteId)
          .order('sort_order')
          .order('created_at').limit(kMaxRows);
      final set = await supabase.from('patrol_settings').select().eq('site_id', widget.siteId).maybeSingle();
      final rounds = await supabase
          .from('patrol_rounds')
          .select('id, due_at, expires_at, status, points_total')
          .eq('site_id', widget.siteId)
          .neq('status', 'cancelled')
          .order('due_at', ascending: false)
          .limit(15);
      final ids = [for (final r in rounds) r['id'] as String];
      final scans = ids.isEmpty
          ? <dynamic>[]
          : await supabase.from('patrol_scans').select('round_id, point_id').inFilter('round_id', ids).limit(kMaxRows);
      final per = <String, Set<String>>{};
      for (final s in scans) {
        (per[s['round_id'] as String] ??= {}).add(s['point_id'] as String);
      }
      if (!mounted) return;
      setState(() {
        _points = [for (final p in pts) PatrolPoint(Map<String, dynamic>.from(p))];
        _enabled = set?['enabled'] == true;
        _every = (set?['every_minutes'] as num?)?.toInt() ?? 120;
        _window = (set?['window_minutes'] as num?)?.toInt() ?? 30;
        _rounds = [for (final r in rounds) Map<String, dynamic>.from(r)];
        _scanned = {for (final e in per.entries) e.key: e.value.length};
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() {
        _error = 'No se pudo cargar. Jale hacia abajo para reintentar.';
        _loading = false;
      });
    }
  }

  Future<void> _run(Future<void> Function() f, {String? ok}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await f();
      if (ok != null && mounted) toast(context, ok);
    } on PostgrestException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (_) {
      if (mounted) toast(context, 'No se pudo guardar. Revise la señal e intente otra vez.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _savePoints(List<Map<String, dynamic>> list, {String? ok}) => _run(() async {
        await supabase.rpc('save_patrol_points', params: {'p_site': widget.siteId, 'p_points': list});
        await _load();
      }, ok: ok);

  Future<void> _saveSettings({bool? enabled}) => _run(() async {
        await supabase.rpc('save_patrol_settings', params: {
          'p_site': widget.siteId,
          'p_data': {'enabled': enabled ?? _enabled, 'every_minutes': _every, 'window_minutes': _window},
        });
        await _load();
      }, ok: 'Guardado');

  Future<void> _editPoint(PatrolPoint? p) async {
    final name = TextEditingController(text: p?.name ?? '');
    final ins = TextEditingController(text: p?.instructions ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(p == null ? 'Nuevo punto de ronda' : 'Editar punto'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: name,
            autofocus: true,
            maxLength: 80,
            decoration: const InputDecoration(labelText: 'Nombre (Ej.: Portón, Parqueo, Azotea)'),
          ),
          TextField(
            controller: ins,
            maxLength: 300,
            maxLines: 2,
            decoration: const InputDecoration(labelText: 'Indicación para el guarda (opcional)'),
          ),
          if (p == null)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('El código del QR se asigna solo al guardar.', style: TextStyle(color: AppColors.muted)),
            ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(
            onPressed: () {
              if (name.text.trim().length < 2) return;
              Navigator.pop(ctx, true);
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    final n = name.text.trim();
    final i = ins.text.trim();
    name.dispose();
    ins.dispose();
    if (ok != true || !mounted) return;
    final list = [for (final x in _points) x.toSave()];
    if (p == null) {
      list.add({'name': n, 'instructions': i.isEmpty ? null : i, 'active': true});
      await _savePoints(list, ok: 'Punto creado. Toque "Ver QR" para imprimirlo.');
    } else {
      final idx = list.indexWhere((x) => x['id'] == p.id);
      list[idx] = {'id': p.id, 'name': n, 'instructions': i.isEmpty ? null : i, 'active': p.active};
      await _savePoints(list, ok: 'Guardado');
    }
  }

  Future<void> _toggle(PatrolPoint p) {
    final list = [for (final x in _points) x.toSave()];
    final idx = list.indexWhere((x) => x['id'] == p.id);
    list[idx]['active'] = !p.active;
    return _savePoints(list, ok: p.active ? 'Punto desactivado' : 'Punto activado');
  }

  Future<void> _regenerate(PatrolPoint p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('¿Cambiar el código de ${p.name}?'),
        content: const Text('El QR impreso que está pegado deja de servir. Tendrá que imprimir y pegar el nuevo.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Cambiar código')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _run(() async {
      await supabase.rpc('patrol_regenerate_code', params: {'p_point': p.id});
      await _load();
    }, ok: 'Código nuevo. Imprima el QR otra vez.');
  }

  void _showQr(PatrolPoint p) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(p.name, textAlign: TextAlign.center),
        content: SizedBox(
          width: 280,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              color: Colors.white,
              padding: const EdgeInsets.all(8),
              child: QrImageView(data: patrolPayload(p.code), size: 250),
            ),
            const SizedBox(height: 8),
            Text(widget.siteName, style: const TextStyle(color: AppColors.muted)),
            if (!p.active) const Text('Punto desactivado: este QR no se acepta.', style: TextStyle(color: kOrange)),
          ]),
        ),
        actions: [
          if (qrPrintSupported)
            TextButton(
              onPressed: () => printQrSheet(widget.siteName, [QrSheetItem(p.name, patrolPayload(p.code), instructions: p.instructions)]),
              child: const Text('Imprimir'),
            ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cerrar')),
        ],
      ),
    );
  }

  Future<void> _printAll() async {
    final items = [
      for (final p in _points)
        if (p.active) QrSheetItem(p.name, patrolPayload(p.code), instructions: p.instructions)
    ];
    if (items.isEmpty) {
      toast(context, 'No hay puntos activos.');
      return;
    }
    final ok = await printQrSheet(widget.siteName, items);
    if (!ok && mounted) toast(context, 'No se pudo abrir la hoja. Permita las ventanas emergentes e intente otra vez.');
  }

  Widget _settingsCard() {
    final hasActive = _points.any((p) => p.active);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SectionHead('Horario de rondas'),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Rondas encendidas'),
            subtitle: Text(hasActive
                ? 'Si una ronda no se hace a tiempo, el supervisor recibe una alerta.'
                : 'Cree al menos un punto para encenderlas.'),
            value: _enabled,
            onChanged: _busy || (!hasActive && !_enabled) ? null : (v) => _saveSettings(enabled: v),
          ),
          Row(children: [
            Expanded(
              child: DropdownButtonFormField<int>(
                initialValue: _everyOptions.contains(_every) ? _every : 120,
                decoration: const InputDecoration(labelText: 'Cada cuánto'),
                items: [for (final m in _everyOptions) DropdownMenuItem(value: m, child: Text(_everyText(m)))],
                onChanged: _busy ? null : (v) => setState(() => _every = v ?? _every),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: DropdownButtonFormField<int>(
                initialValue: _windowOptions.contains(_window) ? _window : 30,
                decoration: const InputDecoration(labelText: 'Plazo para hacerla'),
                items: [for (final m in _windowOptions) DropdownMenuItem(value: m, child: Text('$m min'))],
                onChanged: _busy ? null : (v) => setState(() => _window = v ?? _window),
              ),
            ),
          ]),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(onPressed: _busy ? null : () => _saveSettings(), child: const Text('Guardar horario')),
          ),
        ]),
      ),
    );
  }

  Widget _pointsCard() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SectionHead('Puntos de ronda',
              trailing: TextButton.icon(
                  onPressed: _busy ? null : () => _editPoint(null), icon: const Icon(Icons.add_rounded), label: const Text('Agregar'))),
          if (_points.isEmpty)
            const Text('Aún no hay puntos. Agregue los lugares que el guarda debe recorrer; cada uno tendrá su QR.',
                style: TextStyle(color: AppColors.muted)),
          for (final p in _points)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.qr_code_2_rounded, color: p.active ? AppColors.navy : AppColors.muted),
              title: Text(p.name, style: TextStyle(fontWeight: FontWeight.w700, color: p.active ? null : AppColors.muted)),
              subtitle: Text([
                if (!p.active) 'Desactivado',
                if (p.instructions != null && p.instructions!.isNotEmpty) p.instructions!,
              ].join(' · ')),
              onTap: () => _showQr(p),
              trailing: PopupMenuButton<String>(
                onSelected: (v) {
                  switch (v) {
                    case 'qr':
                      _showQr(p);
                    case 'edit':
                      _editPoint(p);
                    case 'code':
                      _regenerate(p);
                    case 'toggle':
                      _toggle(p);
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'qr', child: Text('Ver QR')),
                  const PopupMenuItem(value: 'edit', child: Text('Editar nombre')),
                  const PopupMenuItem(value: 'code', child: Text('Cambiar código (QR nuevo)')),
                  PopupMenuItem(value: 'toggle', child: Text(p.active ? 'Desactivar' : 'Activar')),
                ],
              ),
            ),
          if (_points.any((p) => p.active)) ...[
            const SizedBox(height: 8),
            qrPrintSupported
                ? OutlinedButton.icon(
                    onPressed: _printAll, icon: const Icon(Icons.print_rounded), label: const Text('Imprimir todos los QR'))
                : const Text('Para imprimir todos los QR abra esta pantalla en la versión web (saas-dag.pages.dev).',
                    style: TextStyle(color: AppColors.muted)),
          ],
        ]),
      ),
    );
  }

  Widget _historyCard() {
    return Panel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SectionHead('Últimas rondas'),
        if (_rounds.isEmpty) const Text('Todavía no hay rondas.', style: TextStyle(color: AppColors.muted)),
        for (final r in _rounds) _roundRow(r),
      ]),
    );
  }

  Widget _roundRow(Map<String, dynamic> r) {
    final status = r['status'] as String;
    final scanned = _scanned[r['id']] ?? 0;
    final total = (r['points_total'] as num?)?.toInt() ?? 0;
    final (label, color) = switch (status) {
      'done' => ('Hecha', kOk),
      'missed' => (scanned == 0 ? 'No hecha' : 'Incompleta', AppColors.danger),
      _ => ('En curso', AppColors.muted),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Expanded(child: Text(_when(r['due_at'] as String?))),
        Text('$scanned de $total  '),
        Pill(label, color),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Rondas con QR')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 760),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(_error!)),
                        _pointsCard(),
                        _settingsCard(),
                        _historyCard(),
                      ]),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
