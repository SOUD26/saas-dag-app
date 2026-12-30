import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../place.dart';
import '../../supabase.dart';
import '../../theme.dart';
import '../../util/orden.dart';
import '../../widgets/aviso_ronda_en_curso.dart';
import '../../widgets/load_state.dart';
import '../admin/admin_ui.dart' show Panel, Pill, SectionHead, toast, kOk;
import '../guard/patrol_code.dart';
import 'patrol_print.dart';
import 'site_data.dart' show kOrange;
import '../../util/clock.dart';
import '../../util/hora_sin_comprobar.dart';

// Rondas. Diseño: `plan-rondas-qr-y-sin-senal`, `rondas-por-zona` (2026-12-15) y contrato de rondas v1.2 (2026-12-18):
// método por sitio (foto o QR), horario fijo o aleatorio con garantía, "Validar GPS" medido al punto marcado,
// y lo que ve el cliente (resumen o detalle; solo lo cambia el administrador).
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
const _minRoundOptions = [2, 3, 4, 5, 6, 8, 10, 12];
const _gapOptions = [30, 45, 60, 90, 120, 180];
const _shiftOptions = [8, 12, 24];
const _keepOptions = [15, 30, 60, 90, 180];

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
        active = (m['active'] as bool?) ?? true,
        located = m['lat'] != null && m['lng'] != null,
        radius = (m['radius_m'] as num?)?.toInt() ?? 30;
  final String id;
  final bool located; // tiene su lugar marcado: la distancia se mide al punto
  final int radius;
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
  const PatrolSiteCard({super.key, required this.siteId, required this.siteName, this.asAdmin = false});
  final String siteId;
  final String siteName;
  final bool asAdmin;

  @override
  State<PatrolSiteCard> createState() => _PatrolSiteCardState();
}

class _PatrolSiteCardState extends State<PatrolSiteCard> {
  Map<String, dynamic>? _st;
  final _state = LoadState();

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
        _state.ok();
      });
    } catch (_) {
      if (mounted) setState(_state.fail);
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
    if (st != null) {
      if (!enabled) {
        line = points == 0 ? 'Apagadas · toque para crear los puntos' : 'Apagadas · ${_pointsText(points)}';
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
        line = st['schedule_mode'] == 'random'
            ? 'Al azar, mínimo ${st['min_rounds_per_shift']} por turno · ${_pointsText(points)}'
            : 'Cada ${_everyText((st['every_minutes'] as num).toInt())} · ${_pointsText(points)}';
        if (st['method'] == 'photo') line = 'Con foto · $line';
        if (last == 'missed') {
          line += ' · última: no hecha (${st['last_scanned']} de ${st['last_total']})';
          color = kOrange;
        } else if (last == 'done') {
          line += ' · última: hecha ${_when(st['last_due_at'] as String?)}';
          color = _state.good ? kOk : AppColors.muted;
        } else if (last == 'pending') {
          line += ' · en curso (${st['last_scanned']} de ${st['last_total']})';
        }
      }
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Panel(
        onTap: () async {
          await Navigator.of(context).push<void>(MaterialPageRoute(
              builder: (_) => PatrolPage(siteId: widget.siteId, siteName: widget.siteName, asAdmin: widget.asAdmin)));
          await _load();
        },
        child: Row(children: [
          Icon(st?['method'] == 'photo' ? Icons.photo_camera_rounded : Icons.qr_code_2_rounded, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Rondas', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              if (_state.failed) StaleStrip.card(since: _state.at, onRetry: _load),
              if (st != null || _state.waiting) Text(line, style: TextStyle(color: color)),
            ]),
          ),
          const Icon(Icons.chevron_right_rounded),
        ]),
      ),
    );
  }
}

class PatrolPage extends StatefulWidget {
  const PatrolPage({super.key, required this.siteId, required this.siteName, this.asAdmin = false, this.testData});
  final String siteId;
  final String siteName;

  /// Solo el administrador cambia lo que ve el cliente y cuánto se guardan las fotos (el servidor lo hace cumplir).
  final bool asAdmin;

  /// Datos de prueba (sin servidor) para la prueba de diseño: points, posts, settings, zones, rounds, scanned.
  @visibleForTesting
  final Map<String, dynamic>? testData;

  @override
  State<PatrolPage> createState() => _PatrolPageState();
}

class _PatrolPageState extends State<PatrolPage> {
  final _state = LoadState();
  bool _busy = false;
  List<PatrolPoint> _points = [];
  bool _enabled = false;
  bool _byZone = false;
  int _every = 120;
  int _window = 30;
  String? _method; // null = todavía no se eligió (sitio que nunca tuvo rondas)
  String _mode = 'fixed';
  int _minRounds = 4;
  int _gap = 60;
  int _shiftHours = 12;
  bool _validateGps = true;
  String _clientView = 'summary';
  int _keepDays = 30;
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
    _method = set?['method'] as String?;
    _mode = set?['schedule_mode'] == 'random' ? 'random' : 'fixed';
    _minRounds = (set?['min_rounds_per_shift'] as num?)?.toInt() ?? 4;
    _gap = (set?['min_gap_minutes'] as num?)?.toInt() ?? 60;
    _shiftHours = (set?['shift_hours'] as num?)?.toInt() ?? 12;
    _validateGps = set?['gps_mode'] != 'record';
    _clientView = set?['client_view'] == 'detail' ? 'detail' : 'summary';
    _keepDays = (set?['photo_retention_days'] as num?)?.toInt() ?? 30;
    _zones = [
      for (final p in posts)
        PatrolZone((p as Map)['id'] as String, p['name'] as String,
            every: (own[p['id']]?['every_minutes'] as num?)?.toInt(), window: (own[p['id']]?['window_minutes'] as num?)?.toInt())
    ];
    _rounds = [for (final r in rounds) Map<String, dynamic>.from(r as Map)];
    _scanned = scanned;
    _state.ok();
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
          .select('id, name, instructions, code, active, post_id, lat, lng, radius_m')
          .eq('site_id', widget.siteId)
          .ordenDeLaEmpresa(desempate: 'created_at').limit(kMaxRows);
      final set = await supabase.from('patrol_settings').select().eq('site_id', widget.siteId).maybeSingle();
      final posts = await supabase
          .from('site_posts')
          .select('id, name')
          .eq('site_id', widget.siteId)
          .eq('active', true)
          .ordenDeLaEmpresa(desempate: 'name')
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
          .primeroLoMasNuevo('due_at')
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
      if (mounted) setState(_state.fail);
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
        if (!await _rondaEnCursoOk(list)) return;
        await supabase.rpc('save_patrol_points', params: {'p_site': widget.siteId, 'p_points': list});
        await _load();
        if (ok != null && mounted) toast(context, ok);
      });

  /// Si alguien está haciendo una ronda que este cambio toca, se le dice a quien guarda. Se pregunta en el momento, no con lo cargado al
  /// abrir; si la pregunta falla, no se guarda y [_run] lo dice.
  Future<bool> _rondaEnCursoOk(List<Map<String, dynamic>> list) async {
    final Recorrido antes = {for (final p in _points) if (p.active) p.id: p.postId};
    final Recorrido despues = {
      for (final (i, p) in list.indexed) if (p['active'] == true) (p['id'] as String?) ?? 'nuevo $i': p['post_id'] as String?
    };
    if (mapEquals(antes, despues)) return true; // solo cambió un nombre o una instrucción
    final estado = await supabase.rpc('patrol_status', params: {'p_site': widget.siteId}) as Map;
    final aviso = avisoRondaEnCurso(estado['en_curso'] as List, antes, despues);
    return aviso == null || (mounted && await confirmarRondaEnCurso(context, aviso));
  }

  Future<void> _saveSettings({bool? enabled, bool? byZone, String? method}) => _run(() async {
        await supabase.rpc('save_patrol_settings', params: {
          'p_site': widget.siteId,
          'p_data': {
            'enabled': enabled ?? _enabled,
            'by_zone': byZone ?? _byZone,
            'every_minutes': _every,
            'window_minutes': _window,
            if ((method ?? _method) != null) 'method': method ?? _method,
            'schedule_mode': _mode,
            if (_mode == 'random') 'min_rounds_per_shift': _minRounds,
            if (_mode == 'random') 'min_gap_minutes': _gap,
            'shift_hours': _shiftHours,
            'gps_mode': _validateGps ? 'validate' : 'record',
            // Lo del cliente y las fotos solo lo manda el administrador (el servidor rechaza al supervisor).
            if (widget.asAdmin) 'client_view': _clientView,
            if (widget.asAdmin) 'photo_retention_days': _keepDays,
          },
        });
        await _load();
      }, ok: 'Guardado');

  /// Encender por primera vez: no hay método por defecto, se elige (contrato R7).
  Future<String?> _askMethod({String? current}) => showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('¿Cómo se marca cada punto?'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.photo_camera_rounded, color: AppColors.navy),
              title: const Text('Foto'),
              subtitle: const Text('El guarda toma una foto en cada punto. Nada que imprimir. '
                  'Marque el lugar de cada punto parado ahí. Necesita la app nueva en el teléfono del guarda.'),
              selected: current == 'photo',
              onTap: () => Navigator.pop(ctx, 'photo'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.qr_code_2_rounded, color: AppColors.navy),
              title: const Text('Código QR'),
              subtitle: const Text('Se imprime un QR por punto y el guarda lo escanea.'),
              selected: current == 'qr',
              onTap: () => Navigator.pop(ctx, 'qr'),
            ),
          ]),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar'))],
        ),
      );

  Future<void> _setEnabled(bool v) async {
    if (v && _method == null) {
      final m = await _askMethod();
      if (m == null || !mounted) return;
      await _saveSettings(enabled: true, method: m);
      return;
    }
    await _saveSettings(enabled: v);
  }

  Future<void> _changeMethod() async {
    final m = await _askMethod(current: _method);
    if (m == null || m == _method || !mounted) return;
    if (_enabled) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(m == 'photo' ? '¿Pasar a rondas con foto?' : '¿Pasar a rondas con QR?'),
          content: const Text('La ronda que esté en curso se cancela sin alerta; la siguiente ya sale con el método nuevo.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Cambiar')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    await _saveSettings(method: m);
  }

  /// "Marcar este lugar": el GPS del teléfono, parado en el punto. Desde ahí la distancia se mide al punto.
  Future<void> _locate(PatrolPoint p) async {
    int radius = p.radius;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text('Marcar el lugar de ${p.name}'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Párese en el punto, al aire libre si se puede, y toque "Marcar aquí". '
                'Con "Validar GPS", una foto o escaneo más lejos que el radio no cuenta.'),
            const SizedBox(height: 10),
            DropdownButtonFormField<int>(
              initialValue: radius,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Radio del punto'),
              items: [for (final m in _withCurrent(const [20, 30, 50, 80, 120], radius)) DropdownMenuItem(value: m, child: Text('$m m'))],
              onChanged: (v) => set(() => radius = v ?? radius),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Marcar aquí')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    await _run(() async {
      final pos = await readPlace(limit: const Duration(seconds: 15));
      if (!pos.hasFix) throw PostgrestException(message: 'El teléfono no dio ubicación. Active el GPS y vuelva a intentar.');
      await supabase.rpc('patrol_point_locate', params: {
        'p_point': p.id,
        'p_lat': pos.lat,
        'p_lng': pos.lng,
        'p_accuracy_m': pos.accuracyM,
        'p_radius_m': radius,
      });
      await _load();
    }, ok: 'Lugar marcado');
  }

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
          if (p == null && _usesQr)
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
      await _savePoints(list,
          ok: _usesQr ? 'Punto creado. Toque "Ver QR" para imprimirlo.' : 'Punto creado. Toque el punto para marcar su lugar.');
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
            if (!p.active)
              const Text('Punto desactivado: ya no sale en rondas nuevas. Su QR solo sirve para terminar una ronda que ya lo tenía.',
                  textAlign: TextAlign.center, style: TextStyle(color: kOrange)),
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
          const SectionHead('Cómo son las rondas'),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Rondas encendidas'),
            subtitle: Text(hasActive
                ? 'Si una ronda no se hace a tiempo, el supervisor recibe una alerta.'
                : 'Cree al menos un punto para encenderlas.'),
            value: _enabled,
            onChanged: _busy || (!hasActive && !_enabled) ? null : _setEnabled,
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(_method == 'photo' ? Icons.photo_camera_rounded : Icons.qr_code_2_rounded, color: AppColors.navy),
            title: const Text('Método'),
            subtitle: Text(switch (_method) {
              'photo' => 'Foto en cada punto',
              'qr' => 'Código QR en cada punto',
              _ => 'Se elige al encender las rondas',
            }),
            trailing: _method == null
                ? null
                : TextButton(onPressed: _busy ? null : _changeMethod, child: const Text('Cambiar')),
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
          const SizedBox(height: 4),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'fixed', label: Text('Horario fijo')),
              ButtonSegment(value: 'random', label: Text('Al azar')),
            ],
            selected: {_mode},
            onSelectionChanged: _busy ? null : (v) => setState(() => _mode = v.first),
          ),
          const SizedBox(height: 10),
          if (_mode == 'random') ..._randomFields(),
          if (_mode == 'fixed')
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
          const SizedBox(height: 6),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Validar GPS en cada punto'),
            subtitle: Text(_validateGps
                ? 'Si el guarda está lejos del punto (o del sitio, si el punto no tiene lugar marcado), no cuenta y avisa.'
                : 'Cuenta siempre, pero queda guardada la ubicación de cada ${_method == 'photo' ? 'foto' : 'escaneo'}.'),
            value: _validateGps,
            onChanged: _busy ? null : (v) => setState(() => _validateGps = v),
          ),
          ..._clientFields(),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(onPressed: _busy ? null : () => _saveSettings(), child: const Text('Guardar')),
          ),
        ]),
      ),
    );
  }

  List<Widget> _randomFields() {
    final tramo = _shiftHours * 60 ~/ _minRounds;
    return [
      Row(children: [
        Expanded(
          child: DropdownButtonFormField<int>(
            initialValue: _shiftHours,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Turno de'),
            items: [for (final h in _shiftOptions) DropdownMenuItem(value: h, child: Text('$h h'))],
            onChanged: _busy ? null : (v) => setState(() => _shiftHours = v ?? _shiftHours),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: DropdownButtonFormField<int>(
            initialValue: _minRounds,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Mínimo'),
            items: [for (final m in _withCurrent(_minRoundOptions, _minRounds)) DropdownMenuItem(value: m, child: Text('$m rondas'))],
            onChanged: _busy ? null : (v) => setState(() => _minRounds = v ?? _minRounds),
          ),
        ),
      ]),
      Row(children: [
        Expanded(
          child: DropdownButtonFormField<int>(
            initialValue: _gap,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Separación'),
            items: [for (final m in _withCurrent(_gapOptions, _gap)) DropdownMenuItem(value: m, child: Text(_everyText(m)))],
            onChanged: _busy ? null : (v) => setState(() => _gap = v ?? _gap),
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
      Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(
          _gap > tramo || _window > tramo
              ? 'No cabe: con $_minRounds rondas en $_shiftHours h cada tramo dura ${_everyText(tramo)}. '
                  'Baje la separación o el plazo, o el mínimo de rondas.'
              : 'Una ronda a una hora al azar en cada tramo de ${_everyText(tramo)} (turnos desde las 6:00), '
                  'nunca a menos de ${_everyText(_gap)} de la anterior. El guarda no puede saber la hora.',
          style: TextStyle(color: _gap > tramo || _window > tramo ? AppColors.danger : AppColors.muted),
        ),
      ),
    ];
  }

  List<Widget> _clientFields() {
    final viewText = _clientView == 'detail'
        ? 'Detalle: hora, punto${_method == 'photo' ? ' y foto' : ''} de cada ronda (sin el nombre del guarda).'
        : 'Resumen: cuántas rondas se hicieron hoy (por ejemplo, 5 de 6).';
    if (!widget.asAdmin) {
      return [
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Lo que ve el cliente'),
          subtitle: Text('$viewText Solo el administrador lo cambia.'),
        ),
      ];
    }
    return [
      const Padding(
        padding: EdgeInsets.only(top: 4, bottom: 6),
        child: Text('Lo que ve el cliente', style: TextStyle(fontWeight: FontWeight.w700)),
      ),
      SegmentedButton<String>(
        segments: const [
          ButtonSegment(value: 'summary', label: Text('Resumen')),
          ButtonSegment(value: 'detail', label: Text('Detalle')),
        ],
        selected: {_clientView},
        onSelectionChanged: _busy ? null : (v) => setState(() => _clientView = v.first),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
            _clientView == 'detail' && _method == 'photo'
                ? '$viewText El cliente verá fotos tomadas por los guardas: avíseles (aviso de privacidad).'
                : viewText,
            style: const TextStyle(color: AppColors.muted)),
      ),
      if (_method == 'photo') ...[
        const SizedBox(height: 8),
        DropdownButtonFormField<int>(
          initialValue: _keepDays,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Las fotos de ronda se borran a los'),
          items: [for (final d in _withCurrent(_keepOptions, _keepDays)) DropdownMenuItem(value: d, child: Text('$d días'))],
          onChanged: _busy ? null : (v) => setState(() => _keepDays = v ?? _keepDays),
        ),
      ],
    ];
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
            const NoneText('Ninguna zona tiene puntos todavía. Edite cada punto y elija su zona.'),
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

  bool get _usesQr => _method != 'photo';

  Widget _pointTile(PatrolPoint p) => ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(_usesQr ? Icons.qr_code_2_rounded : Icons.photo_camera_rounded,
            color: p.active ? AppColors.navy : AppColors.muted),
        title: Text(p.name, style: TextStyle(fontWeight: FontWeight.w700, color: p.active ? null : AppColors.muted)),
        subtitle: Text([
          if (!p.active) 'Desactivado',
          if (!_byZone && _zones.isNotEmpty) _zoneName(p.postId) ?? 'Todo el sitio',
          p.located ? 'Lugar marcado (${p.radius} m)' : 'Sin lugar marcado: se mide al centro del sitio',
          if (p.instructions != null && p.instructions!.isNotEmpty) p.instructions!,
        ].join(' · ')),
        onTap: _usesQr ? () => _showQr(p) : () => _locate(p),
        trailing: PopupMenuButton<String>(
          onSelected: (v) {
            switch (v) {
              case 'qr':
                _showQr(p);
              case 'place':
                _locate(p);
              case 'edit':
                _editPoint(p);
              case 'code':
                _regenerate(p);
              case 'toggle':
                _toggle(p);
            }
          },
          itemBuilder: (_) => [
            if (_usesQr) const PopupMenuItem(value: 'qr', child: Text('Ver QR')),
            PopupMenuItem(value: 'place', child: Text(p.located ? 'Volver a marcar el lugar' : 'Marcar este lugar')),
            PopupMenuItem(value: 'edit', child: Text(_zones.isEmpty ? 'Editar nombre' : 'Editar nombre o zona')),
            if (_usesQr) const PopupMenuItem(value: 'code', child: Text('Cambiar código (QR nuevo)')),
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
            Text(
                _usesQr
                    ? 'Aún no hay puntos. Agregue los lugares que el guarda debe recorrer; cada uno tendrá su QR.'
                    : 'Aún no hay puntos. Agregue los lugares que el guarda debe fotografiar y marque cada lugar parado ahí.',
                style: const TextStyle(color: AppColors.muted)),
          if (_byZone) ..._groupedPoints() else ..._points.map(_pointTile),
          if (_usesQr && _points.any((p) => p.active)) ...[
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
        if (_rounds.isEmpty) const NoneText('Todavía no hay rondas.'),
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
    return InkWell(
      onTap: widget.testData != null ? null : () => _roundDetail(r),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Expanded(child: Text([_when(r['due_at'] as String?), if (zone != null) zone].join(' · '))),
          Text('$scanned de $total  '),
          Pill(label, color),
        ]),
      ),
    );
  }

  /// Qué se hizo en una ronda: cada punto con su hora, distancia y foto (si es con foto). Incluye los intentos fuera
  /// del lugar que no contaron.
  Future<void> _roundDetail(Map<String, dynamic> r) async {
    List<Map<String, dynamic>> scans;
    try {
      final rows = await supabase
          .from('patrol_scans')
          .select('id, point_id, scanned_at, method, photo_path, photo_deleted_at, distance_m, point_distance_m, outside, '
              'round_id, offline, time_review, is_mocked')
          .or('round_id.eq.${r['id']},attempt_round_id.eq.${r['id']}')
          .primeroLoMasViejo('scanned_at', desempate: 'id')
          .limit(200);
      scans = await withHourDoubts([for (final x in rows) Map<String, dynamic>.from(x)]);
    } catch (_) {
      if (mounted) toast(context, 'No se pudo cargar la ronda. Revise la señal.');
      return;
    }
    final urls = <String, String>{};
    for (final x in scans) {
      final path = x['photo_path'] as String?;
      if (path == null || x['photo_deleted_at'] != null) continue;
      try {
        urls[x['id'] as String] = await supabase.storage.from('patrol_photos').createSignedUrl(path, 600);
      } catch (_) {}
    }
    if (!mounted) return;
    final names = {for (final p in _points) p.id: p.name};
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Ronda ${_when(r['due_at'] as String?)}'),
        content: SizedBox(
          width: 420,
          child: scans.isEmpty
              ? const Text('No se marcó ningún punto.')
              : ListView(shrinkWrap: true, children: [
                  for (final x in scans)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(names[x['point_id']] ?? 'Punto', style: const TextStyle(fontWeight: FontWeight.w700)),
                        Text(
                          [
                            timeOf(DateTime.parse(x['scanned_at'] as String).toLocal()),
                            x['method'] == 'photo' ? 'foto' : 'QR',
                            if ((x['point_distance_m'] ?? x['distance_m']) != null)
                              'a ${((x['point_distance_m'] ?? x['distance_m']) as num).round()} m'
                                  '${x['point_distance_m'] != null ? ' del punto' : ' del sitio'}',
                            if (x['round_id'] == null) 'NO CONTÓ (fuera del lugar)',
                            if (x['offline'] == true) 'enviado sin señal',
                            if (x['photo_deleted_at'] != null) 'foto ya borrada por antigüedad',
                          ].join(' · '),
                          style: TextStyle(color: x['round_id'] == null ? AppColors.danger : AppColors.muted),
                        ),
                        HourDoubt(x),
                        if (x['photo_path'] != null && x['photo_deleted_at'] == null && urls[x['id']] == null)
                          const Text('Foto: $kNoData', style: TextStyle(color: AppColors.muted)),
                        if (urls[x['id']] != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: Image.network(urls[x['id']]!, height: 180, fit: BoxFit.cover),
                            ),
                          ),
                      ]),
                    ),
                ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cerrar'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Rondas')),
      body: LoadGate(
          load: _state,
          onRetry: _load,
          builder: (_) => RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 760),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        EditLock(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            _pointsCard(),
                            _settingsCard(),
                            if (_byZone) _zonesCard(),
                          ]),
                        ),
                        _historyCard(),
                      ]),
                    ),
                  ),
                ],
              ),
            )),
    );
  }
}
