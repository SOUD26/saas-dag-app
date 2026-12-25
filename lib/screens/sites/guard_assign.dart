import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../../util/orden.dart';
import '../../widgets/load_state.dart';
import '../admin/admin_ui.dart' show Panel, kWarn, toast;

// Guardas ↔ sitio (tabla guard_sites). Los asigna solo el administrador:
// desde la ficha del guarda (set_guard_sites) o desde la ficha del sitio (set_site_guards).
// Un guarda puede estar en varios sitios (el descansero); en cada sitio, un puesto o "sin puesto fijo".

const _noPost = '';

class _Row {
  _Row(this.id, this.label, {this.sub});
  final String id; // sitio o guarda
  final String label;
  final String? sub;
  bool on = false;
  String post = _noPost;
}

/// Diálogo común: una fila por sitio (o por guarda) con casilla y, si está marcada, el puesto.
Future<List<_Row>?> _pick(
  BuildContext context, {
  required String title,
  required String help,
  required List<_Row> rows,
  required List<(String, String)> Function(_Row r) postsOf,
}) {
  return showDialog<List<_Row>>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        title: Text(title),
        content: SizedBox(
          width: 500,
          child: ListView(shrinkWrap: true, children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(help, style: const TextStyle(color: AppColors.muted, fontSize: 13)),
            ),
            for (final r in rows) ...[
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: r.on,
                title: Text(r.label),
                subtitle: r.sub == null ? null : Text(r.sub!),
                onChanged: (v) => set(() => r.on = v == true),
              ),
              if (r.on)
                Padding(
                  padding: const EdgeInsets.only(left: 16, bottom: 8),
                  child: DropdownButtonFormField<String>(
                    // ignore: deprecated_member_use
                    value: postsOf(r).any((p) => p.$1 == r.post) ? r.post : _noPost,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Puesto', isDense: true),
                    items: [
                      const DropdownMenuItem(value: _noPost, child: Text('Sin puesto fijo (descansero)')),
                      for (final p in postsOf(r)) DropdownMenuItem(value: p.$1, child: Text(p.$2)),
                    ],
                    onChanged: (v) => set(() => r.post = v ?? _noPost),
                  ),
                ),
            ],
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, rows), child: const Text('Guardar')),
        ],
      ),
    ),
  );
}

String _err(Object e) {
  if (e is PostgrestException) return e.code == '42501' ? 'No tienes permiso para hacer esto.' : e.message;
  return 'No se guardó. Revisa tu conexión.';
}

/// Desde la ficha del guarda: en qué sitios trabaja y en qué puesto. Devuelve los sitios guardados (null si no guardó).
Future<Set<String>?> editGuardSites(
  BuildContext context, {
  required String guardId,
  required List<(String, String)> sites, // sitios activos y aprobados (id, nombre)
}) async {
  if (sites.isEmpty) {
    toast(context, 'La empresa aún no tiene sitios aprobados.');
    return null;
  }
  final List<(String, String)> all;
  final List<dynamic> posts;
  final List<dynamic> current;
  try {
    current = await supabase.from('guard_sites').select('site_id, post_id, sites(name)').eq('guard_id', guardId).eq('active', true).limit(kMaxRows);
    // Guardar reemplaza la lista entera: un sitio suyo que la pantalla todavía no conoce también va, o se le quitaría.
    all = [
      ...sites,
      for (final c in current)
        if (!sites.any((s) => s.$1 == c['site_id']))
          (c['site_id'] as String, ((c['sites'] as Map?)?['name'] as String?) ?? 'Sitio'),
    ];
    posts = await supabase.from('site_posts').select('id, site_id, name').inFilter('site_id', [for (final s in all) s.$1]).eq('active', true).ordenDeLaEmpresa(desempate: 'name').limit(kMaxRows);
  } catch (_) {
    if (context.mounted) toast(context, 'No se pudo cargar la lista. Revisa tu conexión.');
    return null;
  }
  if (!context.mounted) return null;
  final rows = [for (final s in all) _Row(s.$1, s.$2)];
  for (final c in current) {
    for (final r in rows) {
      if (r.id == c['site_id']) {
        r.on = true;
        r.post = (c['post_id'] as String?) ?? _noPost;
      }
    }
  }
  final res = await _pick(
    context,
    title: 'Sitios y puesto',
    help: 'Marque dónde trabaja este guarda. En cada sitio elija su puesto; el descansero va "sin puesto fijo" '
        'y puede estar en varios sitios.',
    rows: rows,
    postsOf: (r) => [
      for (final p in posts)
        if (p['site_id'] == r.id) (p['id'] as String, p['name'] as String),
    ],
  );
  if (res == null || !context.mounted) return null;
  try {
    await supabase.rpc('set_guard_sites', params: {
      'p_guard': guardId,
      'p_items': [
        for (final r in res)
          if (r.on) {'site_id': r.id, 'post_id': r.post == _noPost ? null : r.post},
      ],
    });
    if (context.mounted) toast(context, 'Sitios del guarda guardados.');
    return {for (final r in res) if (r.on) r.id};
  } catch (e) {
    if (context.mounted) toast(context, _err(e));
    return null;
  }
}

/// Tarjeta "Guardas" en la ficha del sitio (solo la ve el administrador).
class SiteGuardsCard extends StatefulWidget {
  const SiteGuardsCard({super.key, required this.siteId, required this.companyId, this.onSaved});
  final String siteId;
  final String companyId;
  final VoidCallback? onSaved; // la ficha vuelve a contar quién falta

  @override
  State<SiteGuardsCard> createState() => _SiteGuardsCardState();
}

class _SiteGuardsCardState extends State<SiteGuardsCard> {
  List<Map<String, dynamic>>? _guards; // todos los guardas de la empresa
  List<Map<String, dynamic>> _posts = const [];
  Map<String, String> _assigned = const {}; // guarda -> puesto ('' = sin puesto)
  final LoadState _state = LoadState();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final g = await supabase
          .from('profiles')
          .select('id, full_name, active, phone')
          .eq('company_id', widget.companyId)
          .eq('role', 'guard')
          .alfabetico('full_name').limit(kMaxRows);
      final p = await supabase.from('site_posts').select('id, name').eq('site_id', widget.siteId).eq('active', true).ordenDeLaEmpresa(desempate: 'name').limit(kMaxRows);
      final a = await supabase.from('guard_sites').select('guard_id, post_id').eq('site_id', widget.siteId).eq('active', true).limit(kMaxRows);
      if (!mounted) return;
      setState(() {
        _guards = [for (final x in g) Map<String, dynamic>.from(x)];
        _posts = [for (final x in p) Map<String, dynamic>.from(x)];
        _assigned = {for (final x in a) x['guard_id'] as String: (x['post_id'] as String?) ?? _noPost};
        _state.ok();
      });
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  String _postName(String id) {
    for (final p in _posts) {
      if (p['id'] == id) return p['name'] as String;
    }
    return 'Sin puesto fijo';
  }

  Future<void> _edit() async {
    final all = _guards ?? const [];
    final options = all.where((g) => g['active'] == true || _assigned.containsKey(g['id'])).toList();
    if (options.isEmpty) {
      toast(context, 'La empresa no tiene guardas. Créelos en Personal → Nuevo usuario.');
      return;
    }
    final rows = [
      for (final g in options)
        _Row(g['id'] as String, (g['full_name'] as String?) ?? 'Guarda',
            sub: g['active'] == true ? null : 'Cuenta inactiva')
          ..on = _assigned.containsKey(g['id'])
          ..post = _assigned[g['id']] ?? _noPost,
    ];
    final res = await _pick(
      context,
      title: 'Guardas del sitio',
      help: 'Marque los guardas de este sitio y el puesto de cada uno. Solo ellos pueden iniciar turno aquí '
          'y aparecen en Turnos.',
      rows: rows,
      postsOf: (_) => [for (final p in _posts) (p['id'] as String, p['name'] as String)],
    );
    if (res == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await supabase.rpc('set_site_guards', params: {
        'p_site': widget.siteId,
        'p_items': [
          for (final r in res)
            if (r.on) {'guard_id': r.id, 'post_id': r.post == _noPost ? null : r.post},
        ],
      });
      if (mounted) toast(context, 'Guardas guardados');
      widget.onSaved?.call();
      await _load();
    } catch (e) {
      if (mounted) toast(context, _err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final guards = _guards;
    final mine = (guards ?? const <Map<String, dynamic>>[]).where((g) => _assigned.containsKey(g['id'])).toList();
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              const Expanded(child: Text('Guardas', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
              TextButton.icon(
                // Sin saber quién está asignado hoy no se edita: guardar quitaría a los que ya están.
                onPressed: (_busy || !_state.good) ? null : _edit,
                icon: const Icon(Icons.group_add_rounded),
                label: const Text('Asignar'),
              ),
            ]),
            if (_state.failed) StaleStrip.card(since: _state.at, onRetry: _load),
            if (_state.waiting)
              const LinearProgressIndicator()
            else if (_state.good && mine.isEmpty)
              const Text(
                'Sin guardas: nadie puede iniciar turno en este sitio.',
                style: TextStyle(color: kWarn, fontWeight: FontWeight.w600),
              )
            else
              for (final g in mine)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.badge_rounded, color: AppColors.navy),
                  title: Text((g['full_name'] as String?) ?? 'Guarda'),
                  subtitle: Text([
                    _postName(_assigned[g['id']]!),
                    if (g['active'] != true) 'Cuenta inactiva',
                  ].join(' · ')),
                ),
          ],
        ),
      ),
    );
  }
}
