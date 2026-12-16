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

// Rondas con puntos QR. Diseño: `plan-rondas-qr-y-sin-senal` y `rondas-por-zona` (2026-12-15).
// El administrador y el supervisor del sitio crean los puntos (el código se asigna solo), imprimen el QR
// y fijan cada cuánto toca la ronda. El servidor crea las rondas, vence las que no se hacen y avisa al supervisor.
// "Rondas por zona" (apagado por defecto): cada punto pertenece a un puesto (zona) y cada puesto tiene su ronda,
// con su horario o el del sitio; la hace quien tiene ese puesto. Los puntos sin zona son "Todo el sitio".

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

/// Las opciones de la lista MÁS el valor guardado si no está entre ellas (p. ej. 90 min puesto desde otro lado):
/// así la pantalla muestra lo que de verdad hay y guardar no lo cambia sin avisar.
List<int> _withCurrent(List<int> options, int? current) =>
    current == null || options.contains(current) ? options : ([...options, current]..sort());

String _pointsText(int n) => '$n ${n == 1 ? 'punto' : 'puntos'}';

class PatrolPoint {
  PatrolPoint(Map<String, dynamic> m)
      : id = m['id'] as String,
        name = m['name'] as String,
        instructions = m['instructions'] as String?,
        code = m['code'] as String,
        postId = m['post_id'] as String?,
        active = (m['active'] as bool?) ?? true;
  final String id;
  String name;
  String? instructions;
  String code;
  String? postId;
  bool active;

  Map<String, dynamic> toSave() =>
      {'id': id, 'name': name, 'instructions': instructions, 'active': active, 'post_id': postId};
}

/// Puesto del sitio (zona de ronda) y su horario propio (null = el del sitio).
class PatrolZone {
  PatrolZone(this.id, this.name, {this.every, this.window});
  final String id;
  final String name;
  int? every;
  int? window;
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
        line = points == 0 ? 'Sin puntos · toque para crear los QR' : 'Apagadas · ${_pointsText(points)}';
      } else if (st['by_zone'] == true) {
        final zones = [for (final z in (st['zones'] as List? ?? const [])) Map<String, dynamic>.from(z as Map)]
            .where((z) => ((z['points'] as num?)?.toInt() ?? 0) > 0)
            .toList();
        final missed = zones.where((z) => z['last_status'] == 'missed').map((z) => z['name']).toList();
        line = 'Por zona · ${zones.length} ${zones.length == 1 ? 'zona' : 'zonas'} · ${_pointsText(points)}';
        if (missed.isNotEmpty) {
          line += ' · última no hecha: ${missed.join(', ')}';
          color = kOrange;
        }
      } else {
        line = 'Cada ${_everyText((st['every_minutes'] as num).toInt())} · ${_pointsText(points)}';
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
  const PatrolPage({super.key, required this.siteId, required this.siteName, this.testData});
  final String siteId;
  final String siteName;

  /// Datos de prueba (sin servidor) para la prueba de diseño: points, posts, settings, zones, rounds, scanned.
  @visibleForTesting
  final Map<String, dynamic>? testData;

  @override
  State<PatrolPage> createState() => _PatrolPageState();
}

class _PatrolPageState extends State<PatrolPage> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  List<PatrolPoint> _points = [];
  bool _enabled = false;
  bool _byZone = false;
  int _every = 120;
  int _window = 30;
  List<PatrolZone> _zones = [];
  List<Map<String, dynamic>> _rounds = [];
  Map<String, int> _scanned = {};

  @override
  void initState() {
    super.initState();
    final t = widget.testData;
    if (t != null) {
      _apply(
        pts: t['points'] as List? ?? const [],
        set: t['settings'] as Map<String, dynamic>?,
        posts: t['posts'] as List? ?? const [],
        zoneSet: t['zones'] as List? ?? const [],
        rounds: t['rounds'] as List? ?? const [],
        scanned: Map<String, int>.from(t['scanned'] as Map? ?? const {}),
      );
      return;
    }
    _load();
  }

  void _apply({
    required List pts,
    required Map<String, dynamic>? set,
    required List posts,
    required List zoneSet,
    required List rounds,
    required Map<String, int> scanned,
  }) {
    final own = {for (final z in zoneSet) (z as Map)['post_id'] as String: z};
    _points = [for (final p in pts) PatrolPoint(Map<String, dynamic>.from(p as Map))];
    _enabled = set?['enabled'] == true;
    _byZone = set?['by_zone'] == true;
    _every = (set?['every_minutes'] as num?)?.toInt() ?? 120;
    _window = (set?['window_minutes'] as num?)?.toInt() ?? 30;
    _zones = [
      for (final p in posts)
        PatrolZone((p as Map)['id'] as String, p['name'] as String,
            every: (own[p['id']]?['every_minutes'] as num?)?.toInt(), window: (own[p['id']]?['window_minutes'] as num?)?.toInt())
    ];
    _rounds = [for (final r in rounds) Map<String, dynamic>.from(r as Map)];
    _scanned = scanned;
    _loading = false;
    _error = null;
  }

  String? _zoneName(String? postId) {
    if (postId == null) return null;
    for (final z in _zones) {
      if (z.id == postId) return z.name;
    }
    return 'Puesto quitado';
  }

  Future<void> _load() async {
    try {
      final pts = await supabase
          .from('patrol_points')
          .select('id, name, instructions, code, active, post_id')
          .eq('site_id', widget.siteId)
          .order('sort_order')
          .order('created_at').limit(kMaxRows);
      final set = await supabase.from('patrol_settings').select().eq('site_id', widget.siteId).maybeSingle();
      final posts = await supabase
          .from('site_posts')
          .select('id, name')
          .eq('site_id', widget.siteId)
          .eq('active', true)
          .order('sort_order')
          .limit(kMaxRows);
      final zoneSet = await supabase
          .from('patrol_post_settings')
          .select('post_id, every_minutes, window_minutes')
          .eq('site_id', widget.siteId)
          .limit(kMaxRows);
      final rounds = await supabase
          .from('patrol_rounds')
          .select('id, due_at, expires_at, status, points_total, post_id, zoned')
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
      setState(() => _apply(
            pts: pts,
            set: set,
            posts: posts,
            zoneSet: zoneSet,
            rounds: rounds,
            scanned: {for (final e in per.entries) e.key: e.value.length},
          ));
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

  Future<void> _saveSettings({bool? enabled, bool? byZone}) => _run(() async {
        await supabase.rpc('save_patrol_settings', params: {
          'p_site': widget.siteId,
          'p_data': {
            'enabled': enabled ?? _enabled,
            'by_zone': byZone ?? _byZone,
            'every_minutes': _every,
            'window_minutes': _window,
          },
        });
        await _load();
      }, ok: 'Guardado');

  Future<void> _setByZone(bool v) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(v ? '¿Encender rondas por zona?' : '¿Volver a una sola ronda?'),
        content: Text(v
            ? 'Cada puesto tendrá su propia ronda con sus puntos, y la hará el guarda que tenga ese puesto. '
                'Asigne cada punto a su zona con "Editar". Los puntos sin zona quedan como "Todo el sitio". '
                'La ronda que esté en curso se cancela sin alerta.'
            : 'Todos los puntos vuelven a una sola ronda del sitio. Las zonas asignadas se guardan por si las vuelve a encender. '
                'Las rondas en curso se cancelan sin alerta.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(v ? 'Encender' : 'Apagar')),
        ],
      ),
    );
    if (ok == true && mounted) await _saveSettings(byZone: v);
  }

  Future<void> _editZone(PatrolZone z) async {
    int? every = z.every;
    int? window = z.window;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text('Horario de ${z.name}'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<int?>(
              initialValue: every,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Cada cuánto'),
              items: [
                DropdownMenuItem(value: null, child: Text('Igual que el sitio (${_everyText(_every)})')),
                for (final m in _withCurrent(_everyOptions, every)) DropdownMenuItem(value: m, child: Text(_everyText(m))),
              ],
              onChanged: (v) => set(() => every = v),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<int?>(
              initialValue: window,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Plazo para hacerla'),
              items: [
                DropdownMenuItem(value: null, child: Text('Igual que el sitio ($_window min)')),
                for (final m in _withCurrent(_windowOptions, window)) DropdownMenuItem(value: m, child: Text('$m min')),
              ],
              onChanged: (v) => set(() => window = v),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Guardar')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    await _run(() async {
      await supabase.rpc('save_patrol_post_settings', params: {
        'p_post': z.id,
        'p_data': {'every_minutes': every, 'window_minutes': window},
      });
      await _load();
    }, ok: 'Guardado');
  }

  Future<void> _editPoint(PatrolPoint? p) async {
    final name = TextEditingController(text: p?.name ?? '');
    final ins = TextEditingController(text: p?.instructions ?? '');
    String? zone = p?.postId;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setZone) => AlertDialog(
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
          if (_zones.isNotEmpty)
            DropdownButtonFormField<String?>(
              initialValue: _zones.any((z) => z.id == zone) ? zone : null,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: 'Zona (puesto)',
                helperText: _byZone ? null : 'Solo se usa con "Rondas por zona" encendido.',
              ),
              items: [
                const DropdownMenuItem(value: null, child: Text('Todo el sitio')),
                for (final z in _zones) DropdownMenuItem(value: z.id, child: Text(z.name, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => setZone(() => zone = v),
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
      ),
    );
    final n = name.text.trim();
    final i = ins.text.trim();
    name.dispose();
    ins.dispose();
    if (ok != true || !mounted) return;
    final list = [for (final x in _points) x.toSave()];
    if (p == null) {
      list.add({'name': n, 'instructions': i.isEmpty ? null : i, 'active': true, 'post_id': zone});
      await _savePoints(list, ok: 'Punto creado. Toque "Ver QR" para imprimirlo.');
    } else {
      final idx = list.indexWhere((x) => x['id'] == p.id);
      list[idx] = {'id': p.id, 'name': n, 'instructions': i.isEmpty ? null : i, 'active': p.active, 'post_id': zone};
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
          if (_zones.isNotEmpty)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Rondas por zona'),
              subtitle: const Text('Cada puesto tiene su ronda con sus puntos y la hace el guarda de ese puesto.'),
              value: _byZone,
              onChanged: _busy ? null : _setByZone,
            ),
          if (_byZone)
            const Padding(
              padding: EdgeInsets.only(bottom: 6),
              child: Text('Horario por defecto de cada zona (cada una puede tener el suyo abajo):',
                  style: TextStyle(color: AppColors.muted)),
            ),
          Row(children: [
            Expanded(
              child: DropdownButtonFormField<int>(
                initialValue: _every,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Cada cuánto'),
                items: [for (final m in _withCurrent(_everyOptions, _every)) DropdownMenuItem(value: m, child: Text(_everyText(m)))],
                onChanged: _busy ? null : (v) => setState(() => _every = v ?? _every),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: DropdownButtonFormField<int>(
                initialValue: _window,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Plazo'),
                items: [for (final m in _withCurrent(_windowOptions, _window)) DropdownMenuItem(value: m, child: Text('$m min'))],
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

  Widget _zonesCard() {
    final used = [
      for (final z in _zones)
        if (_points.any((p) => p.active && p.postId == z.id)) z
    ];
    final general = _points.where((p) => p.active && p.postId == null).length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SectionHead('Zonas'),
          if (used.isEmpty)
            const Text('Ninguna zona tiene puntos todavía. Edite cada punto y elija su zona.',
                style: TextStyle(color: AppColors.muted)),
          for (final z in used)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.place_rounded, color: AppColors.navy),
              title: Text(z.name, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text([
                _pointsText(_points.where((p) => p.active && p.postId == z.id).length),
                'cada ${_everyText(z.every ?? _every)}${z.every == null ? ' (del sitio)' : ''}',
                'plazo ${z.window ?? _window} min${z.window == null ? ' (del sitio)' : ''}',
              ].join(' · ')),
              trailing: TextButton(onPressed: _busy ? null : () => _editZone(z), child: const Text('Cambiar')),
            ),
          if (general > 0)
            Text('Todo el sitio: $general ${general == 1 ? 'punto' : 'puntos'} con el horario del sitio '
                '(los hace el guarda que entró primero).',
                style: const TextStyle(color: AppColors.muted)),
          const SizedBox(height: 6),
          const Text('La ronda es del puesto: si hay relevo o cambio de puesto, quien llega la sigue con el mismo plazo. '
              'Un puesto sin guarda no tiene ronda.',
              style: TextStyle(color: AppColors.muted)),
        ]),
      ),
    );
  }

  Widget _pointTile(PatrolPoint p) => ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(Icons.qr_code_2_rounded, color: p.active ? AppColors.navy : AppColors.muted),
        title: Text(p.name, style: TextStyle(fontWeight: FontWeight.w700, color: p.active ? null : AppColors.muted)),
        subtitle: Text([
          if (!p.active) 'Desactivado',
          if (!_byZone && _zones.isNotEmpty) _zoneName(p.postId) ?? 'Todo el sitio',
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
            PopupMenuItem(value: 'edit', child: Text(_zones.isEmpty ? 'Editar nombre' : 'Editar nombre o zona')),
            const PopupMenuItem(value: 'code', child: Text('Cambiar código (QR nuevo)')),
            PopupMenuItem(value: 'toggle', child: Text(p.active ? 'Desactivar' : 'Activar')),
          ],
        ),
      );

  List<Widget> _groupedPoints() {
    Widget head(String t) => Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 2),
          child: Text(t, style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.muted)),
        );
    final out = <Widget>[];
    for (final z in _zones) {
      final mine = _points.where((p) => p.postId == z.id).toList();
      if (mine.isEmpty) continue;
      out
        ..add(head(z.name))
        ..addAll(mine.map(_pointTile));
    }
    final rest = _points.where((p) => p.postId == null || !_zones.any((z) => z.id == p.postId)).toList();
    if (rest.isNotEmpty) {
      out
        ..add(head('Todo el sitio'))
        ..addAll(rest.map(_pointTile));
    }
    return out;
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
          if (_byZone) ..._groupedPoints() else ..._points.map(_pointTile),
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
    final zone = r['zoned'] == true ? (_zoneName(r['post_id'] as String?) ?? 'Todo el sitio') : null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Expanded(child: Text([_when(r['due_at'] as String?), if (zone != null) zone].join(' · '))),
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
                        if (_byZone) _zonesCard(),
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
