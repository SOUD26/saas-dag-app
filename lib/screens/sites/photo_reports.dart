import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../admin/admin_ui.dart' show Panel, Pill, SectionHead, toast, kOk;
import 'alert_chat.dart' show AlertChatPage;
import 'site_data.dart' show EditContact, kOrange;

// Reportes de punto con foto (fase 1). Diseño en `plan-reportes-foto`.
// El servidor sortea los avisos, vence los que no se cumplen (pg_cron) y crea las alertas.
// Aquí el admin o el supervisor del sitio configura puntos y horarios, ve la línea de tiempo y
// crea solicitudes de foto (administrador, supervisor o, si lo piden, un contacto del cliente).

String agoText(int? minutes) {
  if (minutes == null) return '—';
  if (minutes < 1) return 'hace menos de 1 min';
  if (minutes < 60) return 'hace $minutes min';
  final h = minutes ~/ 60;
  final m = minutes % 60;
  if (h < 24) return m == 0 ? 'hace $h h' : 'hace $h h $m min';
  final d = h ~/ 24;
  return d == 1 ? 'hace 1 día' : 'hace $d días';
}

Color levelColor(String level) {
  switch (level) {
    case 'red':
      return AppColors.danger;
    case 'orange':
      return kOrange;
    case 'ok':
      return kOk;
  }
  return AppColors.muted;
}

String _two(int n) => n.toString().padLeft(2, '0');
String _when(String? iso) {
  if (iso == null) return '—';
  final d = DateTime.parse(iso).toLocal();
  return '${_two(d.day)}/${_two(d.month)} ${_two(d.hour)}:${_two(d.minute)}';
}

const _statusLabel = {
  'pending': 'Pendiente',
  'done': 'Hecha',
  'expired': 'Vencida',
  'cannot_leave': 'No pudo tomarla',
  'cancelled': 'Cancelada',
};

Color _statusColor(String s) {
  switch (s) {
    case 'done':
      return kOk;
    case 'expired':
      return AppColors.danger;
    case 'cannot_leave':
      return kOrange;
  }
  return AppColors.muted;
}

class PhotoStatus {
  PhotoStatus(Map<String, dynamic> m)
      : siteId = m['site_id'] as String,
        siteName = m['site_name'] as String? ?? 'Sitio',
        enabled = (m['enabled'] as bool?) ?? false,
        onDuty = (m['on_duty'] as bool?) ?? false,
        guardName = m['guard_name'] as String?,
        minutesSince = (m['minutes_since'] as num?)?.toInt(),
        limitMinutes = (m['limit_minutes'] as num?)?.toInt() ?? 0,
        level = m['level'] as String? ?? 'off',
        inRest = (m['in_rest'] as bool?) ?? false,
        pending = (m['pending'] as num?)?.toInt() ?? 0,
        points = (m['points'] as num?)?.toInt() ?? 0;

  final String siteId;
  final String siteName;
  final bool enabled;
  final bool onDuty;
  final String? guardName;
  final int? minutesSince;
  final int limitMinutes;
  final String level;
  final bool inRest;
  final int pending;
  final int points;

  String get line {
    if (!enabled) return 'Apagado';
    if (points == 0) return 'Sin puntos configurados';
    if (!onDuty) return 'Sin guarda de turno';
    return 'Último reporte ${agoText(minutesSince)}${inRest ? ' · en descanso' : ''}';
  }
}

Future<List<PhotoStatus>> loadPhotoOverview(String? companyId) async {
  final rows = await supabase.rpc('photo_overview', params: {'p_company': companyId});
  return [for (final r in (rows as List<dynamic>)) PhotoStatus(Map<String, dynamic>.from(r as Map))];
}

// ───────────────────────── Panel del admin ─────────────────────────

/// "Último reporte hace X" por sitio, en naranja/rojo si pasó el máximo. Se calcula al leer, así que
/// sirve de respaldo si la tarea programada falla. Si ningún sitio usa reportes con foto, no se muestra.
class PhotoOverviewCard extends StatefulWidget {
  const PhotoOverviewCard({super.key, required this.companyId, required this.onOpenSite, this.refresh});
  final String? companyId;
  final void Function(String siteId) onOpenSite;

  /// Cuando cambia (el panel recargó sus datos), se vuelve a pedir el resumen SIN vaciar lo que ya se ve.
  final Object? refresh;

  @override
  State<PhotoOverviewCard> createState() => _PhotoOverviewCardState();
}

class _PhotoOverviewCardState extends State<PhotoOverviewCard> {
  List<PhotoStatus> _rows = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(PhotoOverviewCard old) {
    super.didUpdateWidget(old);
    if (old.companyId != widget.companyId || !identical(old.refresh, widget.refresh)) _load();
  }

  Future<void> _load() async {
    try {
      final rows = await loadPhotoOverview(widget.companyId);
      if (mounted) setState(() => _rows = rows.where((r) => r.enabled).toList());
    } catch (_) {
      // Si falla, el panel sigue sin esta tarjeta.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_rows.isEmpty) return const SizedBox.shrink();
    const rank = {'red': 0, 'orange': 1, 'ok': 2, 'off': 3};
    final rows = [..._rows]..sort((a, b) => (rank[a.level] ?? 9).compareTo(rank[b.level] ?? 9));
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHead('Reportes con foto'),
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Panel(
                onTap: () => widget.onOpenSite(r.siteId),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: [
                    Icon(Icons.photo_camera_rounded, color: levelColor(r.level)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(r.siteName, style: const TextStyle(fontWeight: FontWeight.w700)),
                          Text(r.line,
                              style: TextStyle(
                                  color: r.level == 'ok' || r.level == 'off' ? AppColors.muted : levelColor(r.level),
                                  fontWeight: r.level == 'ok' || r.level == 'off' ? FontWeight.w400 : FontWeight.w700,
                                  fontSize: 13)),
                        ],
                      ),
                    ),
                    if (r.pending > 0) Pill('${r.pending} en curso', kOrange),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ───────────────────────── Tarjeta en la ficha del sitio ─────────────────────────

class PhotoReportsSiteCard extends StatefulWidget {
  const PhotoReportsSiteCard({super.key, required this.siteId, required this.contacts, this.asAdmin = false});
  final String siteId;
  final List<EditContact> contacts;
  final bool asAdmin;

  @override
  State<PhotoReportsSiteCard> createState() => _PhotoReportsSiteCardState();
}

class _PhotoReportsSiteCardState extends State<PhotoReportsSiteCard> {
  PhotoStatus? _st;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = await loadPhotoOverview(null);
      PhotoStatus? st;
      for (final r in rows) {
        if (r.siteId == widget.siteId) st = r;
      }
      if (mounted) setState(() {
        _st = st;
        _loaded = true;
      });
    } catch (_) {
      if (mounted) setState(() => _loaded = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = _st;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Panel(
        onTap: () async {
          await Navigator.of(context).push<void>(MaterialPageRoute(
            builder: (_) => PhotoReportsPage(siteId: widget.siteId, contacts: widget.contacts, asAdmin: widget.asAdmin),
          ));
          await _load();
        },
        child: Row(
          children: [
            Icon(Icons.photo_camera_rounded, color: st == null ? AppColors.muted : levelColor(st.level)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Reportes con foto', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  Text(
                    !_loaded ? 'Cargando…' : (st == null ? 'Apagado · toca para configurar' : st.line),
                    style: TextStyle(
                        color: st == null || st.level == 'ok' || st.level == 'off' ? AppColors.muted : levelColor(st.level)),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────── Página completa ─────────────────────────

class _Point {
  _Point({this.id, this.name = '', this.instructions = '', this.active = true});
  String? id;
  String name;
  String instructions;
  bool active;
  Map<String, dynamic> toJson() => {
        if (id != null) 'id': id,
        'name': name.trim(),
        'instructions': instructions.trim(),
        'active': active,
      };
}

class PhotoReportsPage extends StatefulWidget {
  const PhotoReportsPage({super.key, required this.siteId, required this.contacts, this.asAdmin = false});
  final String siteId;
  final List<EditContact> contacts;
  final bool asAdmin; // solo el admin cambia cuánto tiempo se guardan las fotos

  @override
  State<PhotoReportsPage> createState() => _PhotoReportsPageState();
}

class _PhotoReportsPageState extends State<PhotoReportsPage> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  Map<String, dynamic> _cfg = {};
  List<_Point> _points = [];
  List<Map<String, dynamic>> _tasks = [];
  final Map<String, String> _urls = {};
  final Map<String, TextEditingController> _num = {};
  final _retention = TextEditingController(text: '180');

  static const _numFields = [
    ('min_gap_minutes', 'Aviso como mínimo cada (min)', 150),
    ('max_gap_minutes', 'Aviso como máximo cada (min)', 240),
    ('response_minutes', 'Minutos para responder', 10),
    ('postpones_per_12h', 'Veces que puede posponer cada 12 h', 2),
    ('postpone_minutes', 'Minutos de cada posposición', 10),
    ('rest_gap_minutes', 'En descanso: un aviso cada (min)', 180),
    ('requests_per_day', 'Solicitudes del cliente por día', 3),
    ('request_minutes', 'Minutos para responder una solicitud', 15),
  ];

  @override
  void initState() {
    super.initState();
    for (final f in _numFields) {
      _num[f.$1] = TextEditingController(text: '${f.$3}');
    }
    _load();
  }

  @override
  void dispose() {
    for (final c in _num.values) {
      c.dispose();
    }
    _retention.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final cfg = await supabase.from('photo_settings').select().eq('site_id', widget.siteId).maybeSingle();
      final site = await supabase.from('sites').select('photo_retention_days').eq('id', widget.siteId).maybeSingle();
      final pts = await supabase
          .from('photo_points')
          .select('id, name, instructions, active, sort_order')
          .eq('site_id', widget.siteId)
          .eq('adhoc', false)
          .order('sort_order').limit(kMaxRows);
      final since = DateTime.now().toUtc().subtract(const Duration(days: 7)).toIso8601String();
      final tasks = await supabase
          .from('photo_tasks')
          .select('id, point_id, kind, status, notify_at, expires_at, done_at, postponed_count, entry_paused, '
              'in_rest, note, response_note, reviewed_at, photo_path, photo_deleted_at, photo_distance_m, offline, keep, '
              'done:profiles!photo_tasks_done_by_fkey(full_name), contact:site_contacts(full_name), '
              'point:photo_points(name), requester:profiles!photo_tasks_requested_by_fkey(full_name, role)')
          .eq('site_id', widget.siteId)
          .neq('status', 'cancelled')
          .lte('notify_at', DateTime.now().toUtc().toIso8601String())
          .gte('notify_at', since)
          .order('notify_at', ascending: false)
          .limit(150);
      final paths = [
        for (final t in tasks)
          if (t['photo_path'] != null && t['photo_deleted_at'] == null) t['photo_path'] as String,
      ];
      if (paths.isNotEmpty) {
        try {
          final signed = await supabase.storage.from('photo_reports').createSignedUrls(paths, 3600);
          for (final s in signed) {
            if (s.signedUrl.isNotEmpty) _urls[s.path] = s.signedUrl;
          }
        } catch (_) {
          // Sin miniaturas; la línea de tiempo se muestra igual.
        }
      }
      if (!mounted) return;
      setState(() {
        _cfg = cfg == null ? {} : Map<String, dynamic>.from(cfg);
        final ret = site?['photo_retention_days'];
        if (ret != null) _retention.text = '$ret';
        for (final f in _numFields) {
          final v = _cfg[f.$1];
          if (v != null) _num[f.$1]!.text = '$v';
        }
        _points = [
          for (final p in pts)
            _Point(
              id: p['id'] as String,
              name: p['name'] as String? ?? '',
              instructions: p['instructions'] as String? ?? '',
              active: (p['active'] as bool?) ?? true,
            ),
        ];
        _tasks = [for (final t in tasks) Map<String, dynamic>.from(t)];
        _loading = false;
        _error = null;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'No se pudo cargar. Revisa tu conexión.';
        });
      }
    }
  }

  bool get _enabled => (_cfg['enabled'] as bool?) ?? false;
  bool get _restOn => (_cfg['rest_enabled'] as bool?) ?? false;
  bool get _wake => (_cfg['rest_wake_allowed'] as bool?) ?? false;

  TimeOfDay? _time(String key) {
    final s = _cfg[key] as String?;
    if (s == null || s.length < 5) return null;
    return TimeOfDay(hour: int.parse(s.substring(0, 2)), minute: int.parse(s.substring(3, 5)));
  }

  String _fmtTime(TimeOfDay? t) => t == null ? 'elegir' : '${_two(t.hour)}:${_two(t.minute)}';

  Future<void> _saveSettings() async {
    final data = <String, dynamic>{
      'enabled': _enabled,
      'rest_enabled': _restOn,
      'rest_wake_allowed': _wake,
      'rest_from': _cfg['rest_from'],
      'rest_to': _cfg['rest_to'],
    };
    for (final f in _numFields) {
      final n = int.tryParse(_num[f.$1]!.text.trim());
      if (n == null) {
        toast(context, 'Revisa: ${f.$2}');
        return;
      }
      data[f.$1] = n;
    }
    if ((data['min_gap_minutes'] as int) > (data['max_gap_minutes'] as int)) {
      toast(context, 'El mínimo no puede ser mayor que el máximo.');
      return;
    }
    if (_restOn && (_cfg['rest_from'] == null || _cfg['rest_to'] == null)) {
      toast(context, 'Elige el horario de descanso.');
      return;
    }
    if (_enabled && !_points.any((p) => p.id != null && p.active)) {
      toast(context, 'Primero agrega y guarda al menos un punto.');
      return;
    }
    await _do(() => supabase.rpc('save_photo_settings', params: {'p_site': widget.siteId, 'p_data': data}), 'Ajustes guardados');
  }

  Future<void> _saveRetention() async {
    final n = int.tryParse(_retention.text.trim());
    if (n == null || n < 7 || n > 365) {
      toast(context, 'El plazo debe estar entre 7 y 365 días.');
      return;
    }
    await _do(() => supabase.rpc('set_site_photo_retention', params: {'p_site': widget.siteId, 'p_days': n}),
        'Plazo guardado');
  }

  Future<void> _savePoints() async {
    if (_points.any((p) => p.name.trim().length < 2)) {
      toast(context, 'Cada punto necesita un nombre.');
      return;
    }
    await _do(
      () => supabase.rpc('save_photo_points',
          params: {'p_site': widget.siteId, 'p_points': [for (final p in _points) p.toJson()]}),
      'Puntos guardados',
    );
  }

  Future<void> _do(Future<dynamic> Function() job, String ok) async {
    setState(() => _busy = true);
    try {
      await job();
      if (!mounted) return;
      toast(context, ok);
      await _load();
    } on PostgrestException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (_) {
      if (mounted) toast(context, 'No se pudo guardar. Revisa tu conexión.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _request() async {
    final points = _points.where((p) => p.id != null && p.active).toList();
    final contacts = widget.contacts.where((c) => c.id != null).toList();
    // Lugar: un punto existente o escrito libre. Cliente: opcional, solo si lo pide un contacto.
    String? point = points.isEmpty ? null : points.first.id;
    bool free = points.isEmpty;
    bool byClient = false;
    String? contact = contacts.isEmpty ? null : contacts.first.id;
    final place = TextEditingController();
    final note = TextEditingController();
    String? err;
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Pedir foto al guarda'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('La solicitud queda a tu nombre. Sirve en cualquier sitio, tenga o no rondas con foto.',
                    style: TextStyle(color: AppColors.muted, fontSize: 12)),
                const SizedBox(height: 8),
                if (points.isNotEmpty)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Escribir otro lugar'),
                    value: free,
                    onChanged: (v) => set(() => free = v),
                  ),
                if (free)
                  TextField(
                    controller: place,
                    maxLength: 80,
                    decoration: const InputDecoration(labelText: 'Lugar a fotografiar', hintText: 'Ej.: portón trasero'),
                  )
                else
                  DropdownButtonFormField<String>(
                    value: point,
                    decoration: const InputDecoration(labelText: 'Punto'),
                    items: [for (final p in points) DropdownMenuItem(value: p.id, child: Text(p.name))],
                    onChanged: (v) => set(() => point = v),
                  ),
                const SizedBox(height: 8),
                TextField(
                  controller: note,
                  maxLength: 300,
                  decoration: const InputDecoration(labelText: 'Qué debe verse', hintText: 'Ej.: que se vea el candado'),
                ),
                if (contacts.isNotEmpty) ...[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('La pide un contacto del cliente'),
                    value: byClient,
                    onChanged: (v) => set(() => byClient = v),
                  ),
                  if (byClient)
                    DropdownButtonFormField<String>(
                      value: contact,
                      decoration: const InputDecoration(labelText: 'Contacto autorizado'),
                      items: [for (final c in contacts) DropdownMenuItem(value: c.id, child: Text(c.name))],
                      onChanged: (v) => set(() => contact = v),
                    ),
                ],
                if (err != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(err!, style: const TextStyle(color: Colors.red))),
                const SizedBox(height: 8),
                const Text(
                  'El guarda tiene un plazo para responder y puede contestar "No puedo salir". '
                  'Ojo: pedir fotos de puntos lejanos puede usarse para sacarlo de la garita.',
                  style: TextStyle(color: AppColors.muted, fontSize: 12),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: () {
                if (free && place.text.trim().length < 2) {
                  set(() => err = 'Escribe el lugar a fotografiar.');
                  return;
                }
                Navigator.of(ctx).pop(true);
              },
              child: const Text('Enviar solicitud'),
            ),
          ],
        ),
      ),
    );
    final text = note.text;
    final placeText = place.text.trim();
    note.dispose();
    place.dispose();
    if (go != true || !mounted) return;
    await _do(
      () => supabase.rpc('photo_request', params: {
        'p_site': widget.siteId,
        'p_point': free ? null : point,
        'p_place': free ? placeText : null,
        'p_contact': byClient ? contact : null,
        'p_note': text,
      }),
      'Solicitud enviada al guarda',
    );
  }

  Future<void> _pickTime(String key) async {
    final t = await showTimePicker(context: context, initialTime: _time(key) ?? const TimeOfDay(hour: 22, minute: 0));
    if (t == null) return;
    setState(() => _cfg[key] = '${_two(t.hour)}:${_two(t.minute)}:00');
  }

  void _showPhoto(String url, String title) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(padding: const EdgeInsets.all(12), child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700))),
            Flexible(child: InteractiveViewer(child: Image.network(url, fit: BoxFit.contain))),
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cerrar')),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Reportes con foto'), actions: [
        IconButton(
          tooltip: '¿Cómo funciona?',
          icon: const Icon(Icons.info_outline_rounded),
          onPressed: () => showPhotoReportsHelp(context),
        ),
      ]),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : (_error != null
              ? Center(child: Text(_error!))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 760),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [_reviewBanner(), _timeline(), _pointsCard(), _settingsCard(), _retentionCard()],
                          ),
                        ),
                      ),
                    ],
                  ),
                )),
    );
  }

  /// Reportes que faltaron en las últimas 24 h y nadie ha revisado.
  int get _unreviewedMisses {
    final cut = DateTime.now().toUtc().subtract(const Duration(hours: 24));
    return _tasks.where((t) {
      final s = t['status'];
      return (s == 'expired' || s == 'cannot_leave') &&
          t['reviewed_at'] == null &&
          DateTime.parse(t['notify_at'] as String).isAfter(cut);
    }).length;
  }

  Future<void> _reviewMisses() async {
    final note = TextEditingController();
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Marcar como revisado'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Queda anotado en la bitácora con su nombre y la hora. El historial no se borra.'),
          const SizedBox(height: 10),
          TextField(
            controller: note,
            minLines: 2,
            maxLines: 4,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(hintText: 'Qué pasó o qué se hizo (ej.: dejamos de usar rondas con foto)'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Marcar revisado')),
        ],
      ),
    );
    final text = note.text;
    note.dispose();
    if (go != true || !mounted) return;
    await _do(() => supabase.rpc('review_photo_misses', params: {'p_site': widget.siteId, 'p_note': text}),
        'Marcado como revisado');
  }

  Widget _reviewBanner() {
    final n = _unreviewedMisses;
    if (n == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Icon(Icons.warning_amber_rounded, color: kOrange),
            const SizedBox(width: 8),
            Expanded(
              child: Text('$n reporte${n == 1 ? '' : 's'} sin hacer en las últimas 24 h',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            ),
          ]),
          const SizedBox(height: 4),
          const Text('Revíselos en la línea de tiempo. Cuando los haya visto, márquelos como revisados y dejan de aparecer como pendientes.',
              style: TextStyle(color: AppColors.muted)),
          const SizedBox(height: 10),
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
            onPressed: _busy ? null : _reviewMisses,
            icon: const Icon(Icons.task_alt_rounded),
            label: const Text('Marcar como revisado'),
          ),
        ]),
      ),
    );
  }

  Widget _section(String title, List<Widget> children, {Widget? trailing}) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Expanded(child: Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
                if (trailing != null) trailing,
              ]),
              const SizedBox(height: 8),
              ...children,
            ],
          ),
        ),
      );

  Widget _timeline() {
    final byPoint = <String, List<Map<String, dynamic>>>{};
    final names = <String, String>{};
    for (final t in _tasks) {
      final id = t['point_id'] as String;
      byPoint.putIfAbsent(id, () => []).add(t);
      final pt = t['point'];
      names[id] = pt is Map ? (pt['name'] as String? ?? 'Lugar') : 'Lugar';
    }
    return _section(
      'Línea de tiempo (7 días)',
      [
        if (_tasks.isEmpty) const Text('Aún no hay reportes.', style: TextStyle(color: AppColors.muted)),
        for (final e in byPoint.entries) ...[
          const SizedBox(height: 6),
          Text(names[e.key]!, style: const TextStyle(fontWeight: FontWeight.w800)),
          for (final t in e.value) _taskRow(t, names[e.key]!),
          const Divider(),
        ],
      ],
      trailing: FilledButton.icon(
        style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
        onPressed: _busy ? null : _request,
        icon: const Icon(Icons.add_a_photo_rounded),
        label: const Text('Pedir foto'),
      ),
    );
  }

  /// "Solicitud de María (supervisor)": quién pidió la foto.
  String _askedBy(Map<String, dynamic> t, String? contact) {
    if (contact != null) return 'Solicitud de $contact (cliente)';
    final r = t['requester'];
    if (r is Map && r['full_name'] != null) {
      final role = switch (r['role']) {
        'supervisor' => 'supervisor',
        'monitoreo' => 'monitoreo',
        _ => 'administrador',
      };
      return 'Solicitud de ${r['full_name']} ($role)';
    }
    return 'Solicitud de la central';
  }

  /// Conversación de la solicitud: ahí llega la respuesta del guarda y se le puede preguntar.
  Future<void> _openChat(String taskId) async {
    try {
      final r = await supabase
          .from('alerts')
          .select('id, title')
          .eq('source', 'photo')
          .eq('source_id', taskId)
          .maybeSingle();
      if (!mounted) return;
      if (r == null) {
        toast(context, 'Esta solicitud es anterior a las conversaciones.');
        return;
      }
      await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => AlertChatPage(alertId: r['id'] as String, title: r['title'] as String?, onChanged: _load)));
      if (mounted) _load();
    } catch (_) {
      if (mounted) toast(context, 'No se pudo abrir la conversación. Revisa tu conexión.');
    }
  }

  Widget _taskRow(Map<String, dynamic> t, String pointName) {
    final status = t['status'] as String? ?? 'pending';
    final path = t['photo_path'] as String?;
    final url = path == null ? null : _urls[path];
    final done = t['done'] is Map ? (t['done'] as Map)['full_name'] as String? : null;
    final contact = t['contact'] is Map ? (t['contact'] as Map)['full_name'] as String? : null;
    final late = t['done_at'] != null &&
        DateTime.parse(t['done_at'] as String).isAfter(DateTime.parse(t['expires_at'] as String));
    final extras = <String>[
      if (t['kind'] == 'request') _askedBy(t, contact),
      if ((t['note'] as String?)?.isNotEmpty ?? false) '“${t['note']}”',
      if (((t['postponed_count'] as num?) ?? 0) > 0) 'pospuesta ${t['postponed_count']}',
      if (t['entry_paused'] == true) 'pospuesto por ingreso',
      if (t['in_rest'] == true) 'en descanso',
      if (late) 'llegó tarde',
      if (t['reviewed_at'] != null) 'revisado',
      if (t['offline'] == true) 'enviada sin señal',
      if ((t['photo_distance_m'] as num?) != null) 'a ${(t['photo_distance_m'] as num).round()} m del sitio',
      if ((t['response_note'] as String?)?.isNotEmpty ?? false) 'Guarda: ${t['response_note']}',
      if (t['photo_deleted_at'] != null) 'foto borrada (plazo vencido)',
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: url == null ? null : () => _showPhoto(url, '$pointName · ${_when(t['done_at'] as String?)}'),
            child: Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(color: AppColors.bg, borderRadius: BorderRadius.circular(8)),
              clipBehavior: Clip.antiAlias,
              child: url == null
                  ? const Icon(Icons.no_photography_outlined, color: AppColors.muted)
                  : Image.network(url, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image)),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Pill(_statusLabel[status] ?? status, _statusColor(status)),
                  const SizedBox(width: 8),
                  Text(_when((t['done_at'] ?? t['notify_at']) as String?), style: const TextStyle(fontWeight: FontWeight.w600)),
                ]),
                if (done != null) Text(done, style: const TextStyle(fontSize: 13)),
                if (extras.isNotEmpty) Text(extras.join(' · '), style: const TextStyle(color: AppColors.muted, fontSize: 13)),
                if (t['kind'] == 'request')
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, 40)),
                      onPressed: () => _openChat(t['id'] as String),
                      icon: const Icon(Icons.forum_outlined, size: 18),
                      label: Text(status == 'cannot_leave' || status == 'expired'
                          ? 'Ver respuesta y preguntar al guarda'
                          : 'Conversación con el guarda'),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _pointsCard() {
    return _section(
      'Puntos a fotografiar',
      [
        const Text('Ej.: Entrada principal, Parqueo, Patio de maniobras. Cada aviso pide el punto que lleva más tiempo sin foto.',
            style: TextStyle(color: AppColors.muted, fontSize: 13)),
        for (final p in _points)
          Padding(
            key: ObjectKey(p),
            padding: const EdgeInsets.only(top: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    children: [
                      TextFormField(
                        initialValue: p.name,
                        decoration: const InputDecoration(labelText: 'Nombre del punto'),
                        onChanged: (v) => p.name = v,
                      ),
                      const SizedBox(height: 6),
                      TextFormField(
                        initialValue: p.instructions,
                        decoration: const InputDecoration(labelText: 'Qué debe verse (opcional)'),
                        onChanged: (v) => p.instructions = v,
                      ),
                    ],
                  ),
                ),
                Column(
                  children: [
                    Switch(value: p.active, onChanged: (v) => setState(() => p.active = v)),
                    Text(p.active ? 'Activo' : 'Apagado', style: const TextStyle(fontSize: 12)),
                    if (p.id == null)
                      IconButton(
                        tooltip: 'Quitar',
                        onPressed: () => setState(() => _points.remove(p)),
                        icon: const Icon(Icons.close_rounded),
                      ),
                  ],
                ),
              ],
            ),
          ),
        const SizedBox(height: 10),
        Row(children: [
          TextButton.icon(
            onPressed: _points.length >= 30 ? null : () => setState(() => _points.add(_Point())),
            icon: const Icon(Icons.add_rounded),
            label: const Text('Agregar punto'),
          ),
          const Spacer(),
          FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: _busy ? null : _savePoints, child: const Text('Guardar puntos')),
        ]),
      ],
    );
  }

  Widget _retentionCard() {
    return _section('Cuánto tiempo se guardan las fotos', [
      const Text(
        'Aplica a todas las fotos de este sitio: reportes de punto y documento de visitantes. '
        'Al vencer, el servidor las borra solo (como una cámara de vigilancia). El guarda no puede borrarlas. '
        'Las fotos ligadas a una novedad se conservan.',
        style: TextStyle(color: AppColors.muted, fontSize: 13),
      ),
      if (widget.asAdmin) ...[
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: TextField(
            controller: _retention,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Días (180 = 6 meses)'),
          ),
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: _busy ? null : _saveRetention, child: const Text('Guardar plazo')),
        ),
      ] else
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text('${_retention.text} días. Solo el administrador lo cambia.',
              style: const TextStyle(fontWeight: FontWeight.w600)),
        ),
    ]);
  }

  Widget _settingsCard() {
    Widget numField(String key) {
      final f = _numFields.firstWhere((x) => x.$1 == key);
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: TextField(
          controller: _num[key],
          keyboardType: TextInputType.number,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(labelText: f.$2),
        ),
      );
    }

    return _section('Ajustes', [
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Exigir reportes con foto en este sitio'),
        subtitle: Text(_enabled
            ? 'Opcional. El servidor sortea el momento dentro del intervalo; si el guarda no responde a tiempo, alerta naranja.'
            : 'Apagado: este sitio no exige reportes con foto y no aparece nada pendiente. Aun así puede usar "Pedir foto" cuando quiera.'),
        value: _enabled,
        onChanged: (v) => setState(() => _cfg['enabled'] = v),
      ),
      numField('min_gap_minutes'),
      numField('max_gap_minutes'),
      Builder(builder: (_) {
        final lo = int.tryParse(_num['min_gap_minutes']?.text.trim() ?? '') ?? 0;
        final hi = int.tryParse(_num['max_gap_minutes']?.text.trim() ?? '') ?? 0;
        final ok = lo > 0 && hi >= lo;
        return Text(
          ok
              ? 'Con $lo–$hi min salen unos ${(720 / ((lo + hi) / 2)).round()} avisos cada 12 h.'
              : 'El máximo debe ser igual o mayor que el mínimo.',
          style: TextStyle(color: ok ? AppColors.muted : AppColors.danger, fontSize: 12),
        );
      }),
      numField('response_minutes'),
      numField('postpones_per_12h'),
      numField('postpone_minutes'),
      const SizedBox(height: 12),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Horas de descanso del guarda'),
        subtitle: const Text('Los avisos no se apagan: se reducen. Útil en turnos 7×7 de un solo guarda.'),
        value: _restOn,
        onChanged: (v) => setState(() => _cfg['rest_enabled'] = v),
      ),
      if (_restOn) ...[
        Row(children: [
          const Text('Desde '),
          TextButton(onPressed: () => _pickTime('rest_from'), child: Text(_fmtTime(_time('rest_from')))),
          const Text(' hasta '),
          TextButton(onPressed: () => _pickTime('rest_to'), child: Text(_fmtTime(_time('rest_to')))),
        ]),
        numField('rest_gap_minutes'),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Una solicitud del cliente puede despertarlo'),
          subtitle: const Text('Si no, la solicitud se le muestra al terminar el descanso.'),
          value: _wake,
          onChanged: (v) => setState(() => _cfg['rest_wake_allowed'] = v),
        ),
      ],
      const SizedBox(height: 12),
      const Text('Solicitudes del cliente', style: TextStyle(fontWeight: FontWeight.w700)),
      numField('requests_per_day'),
      numField('request_minutes'),
      const SizedBox(height: 14),
      Align(
        alignment: Alignment.centerRight,
        child: FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: _busy ? null : _saveSettings, child: const Text('Guardar ajustes')),
      ),
    ]);
  }
}


/// Explicación corta de los reportes con foto (botón ⓘ).
void showPhotoReportsHelp(BuildContext context) {
  Widget p(String t, String d) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t, style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 2),
          Text(d),
        ]),
      );
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('¿Cómo funcionan los reportes con foto?',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 12),
          p('Para qué sirven',
              'Reemplazan el "sin novedad" con foto por WhatsApp: prueban que el guarda está despierto, en el sitio y revisando los puntos.'),
          p('1. Puntos', 'Agregue los lugares que el guarda debe fotografiar (entrada, parqueo, portón trasero…).'),
          p('2. Cada cuánto',
              'La app elige al azar un momento entre el mínimo y el máximo de minutos, así el guarda no sabe cuándo llega el siguiente aviso. Cada aviso pide un punto: el que lleva más tiempo sin foto.'),
          p('3. El guarda',
              'Le suena un aviso en el teléfono (aunque esté bloqueado). Tiene los "minutos para responder" para tomar la foto y marcar "Todo en orden" o "Hay una novedad". Puede posponer las veces que usted permita.'),
          p('4. Si no responde', 'Queda alerta naranja y les llega a usted y al supervisor. Si el sitio pasa mucho tiempo sin fotos, sube a roja.'),
          p('5. Solicitudes del cliente',
              'El supervisor o el administrador pueden pedir una foto en ese momento, de un punto de la lista o de cualquier lugar que escriban, aunque el sitio no tenga rondas con foto. Si la pide un contacto del cliente, se elige y queda anotado.'),
          p('Horas de descanso',
              'Para turnos de un solo guarda 24 h (7×7): en ese horario los avisos se espacian, no se apagan.'),
          p('Dónde se ve',
              'En esta pantalla, la línea de tiempo de cada punto con sus fotos, y en el tablero del supervisor: "Reportes con foto 24 h: X de Y".'),
        ]),
      ),
    ),
  );
}
