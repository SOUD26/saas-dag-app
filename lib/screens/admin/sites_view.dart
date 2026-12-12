import 'package:flutter/material.dart';

import '../../modules.dart';
import '../../supabase.dart';
import '../../theme.dart';
import '../sites/implement_catalog.dart';
import '../sites/site_data.dart' show kOrange, sevColor, siteStatusColor, siteStatusLabel;
import '../sites/site_detail.dart';
import '../sites/site_form.dart';
import '../sites/site_region.dart';
import '../sites/sites_board.dart';
import '../sites/visit_history.dart';
import '../sites/visitor_companies.dart';
import '../sites/visitor_photos.dart';
import '../supervisor/site_board.dart' show SiteLevel, SiteLevels, attachAttention;
import 'admin_data.dart';
import 'admin_sheets.dart' show Reload;
import 'admin_ui.dart';

// ───────────────────────── Sitios ─────────────────────────

/// Lista de Sitios del administrador (diseño aprobado 2026-12-12): tarjetas por sitio, buscador,
/// botón Mapa y doble orden: arriba siempre "Con alertas", el resto por Mi orden, Supervisor o Provincia.
class SitesView extends StatefulWidget {
  const SitesView({super.key, required this.d, required this.reload, this.filter, this.onFilter});
  final AdminData d;
  final Reload reload;

  /// nosup | noverif | noguards: solo los sitios con ese problema (viene de las tarjetas del panel).
  final String? filter;
  final ValueChanged<String?>? onFilter;

  @override
  State<SitesView> createState() => _SitesViewState();
}

class _SitesViewState extends State<SitesView> {
  Map<String, Map<String, dynamic>> _ov = {}; // resumen por sitio (supervisor_overview)
  Map<String, int>? _photos; // fotos pedidas sin respuesta por sitio (null = módulo apagado)
  Map<String, (String?, int?)> _extra = {}; // provincia y "Mi orden" por sitio
  String _q = '';
  SitesSort _sort = SitesSort.mine;
  bool _reorder = false;
  bool _saving = false;

  /// Sitios a los que ya se les buscó la provincia en esta sesión (para no insistir si falla).
  static final Set<String> _regionTried = {};

  AdminData get d => widget.d;

  @override
  void initState() {
    super.initState();
    _loadExtras();
  }

  @override
  void didUpdateWidget(SitesView old) {
    super.didUpdateWidget(old);
    if (!identical(old.d, widget.d)) _loadExtras();
  }

  /// Lo que la lista necesita además del panel: estado de cada sitio, fotos pendientes,
  /// provincia y orden. Cada parte es opcional: si falla, la lista se ve igual con menos datos.
  Future<void> _loadExtras() async {
    final ov = <String, Map<String, dynamic>>{};
    try {
      final r = await supabase.rpc('supervisor_overview');
      final l = [for (final x in (r as List<dynamic>)) Map<String, dynamic>.from(x as Map)];
      await attachAttention(l);
      for (final m in l) {
        ov['${m['id']}'] = m;
      }
    } catch (_) {}
    Map<String, int>? photos;
    if (AppModules.on('fotos')) {
      try {
        final rows = await supabase
            .from('photo_tasks')
            .select('site_id')
            .eq('status', 'pending')
            .lte('notify_at', DateTime.now().toUtc().toIso8601String())
            .limit(kMaxRows);
        photos = {};
        for (final x in rows) {
          final id = '${x['site_id']}';
          photos[id] = (photos[id] ?? 0) + 1;
        }
      } catch (_) {}
    }
    final extra = <String, (String?, int?)>{};
    try {
      final rows = await supabase.from('sites').select('id, region, list_order').limit(kMaxRows);
      for (final x in rows) {
        extra['${x['id']}'] = (x['region'] as String?, (x['list_order'] as num?)?.toInt());
      }
    } catch (_) {
      // La base aún no tiene las columnas: sin provincia ni orden propio.
    }
    if (!mounted) return;
    setState(() {
      _ov = ov;
      _photos = photos;
      _extra = extra;
    });
    _fillMissingRegions();
  }

  /// Sitios viejos sin provincia: se buscan una sola vez, de a uno por segundo (regla de
  /// OpenStreetMap). Después ya quedan guardados y no se vuelve a preguntar.
  Future<void> _fillMissingRegions() async {
    final todo = [
      for (final s in d.sites)
        if (s.hasCoords && _extra.containsKey(s.id) && _extra[s.id]!.$1 == null && !_regionTried.contains(s.id)) s,
    ];
    for (final s in todo) {
      _regionTried.add(s.id);
      final r = await lookupRegion(s.lat!, s.lng!);
      if (r == null || !mounted) continue;
      try {
        await saveSiteRegion(s.id, r);
        if (!mounted) return;
        setState(() => _extra[s.id] = (r, _extra[s.id]?.$2));
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 1100));
    }
  }

  bool _matches(ASite s) {
    switch (widget.filter) {
      case 'noguards':
        return s.approved && s.active && d.guardsAt(s.id).isEmpty;
      case 'nosup':
        return s.approved && s.active && !d.supAssign.values.any((v) => v.contains(s.id));
      case 'noverif':
        return d.sitesWithoutCheckToday.any((x) => x.id == s.id);
      default:
        return true;
    }
  }

  String _supervisors(String siteId) {
    final names = <String>[
      for (final e in d.supAssign.entries)
        if (e.value.contains(siteId)) d.staffById(e.key)?.name ?? '',
    ]..removeWhere((n) => n.isEmpty);
    names.sort();
    return names.join(' y ');
  }

  /// Nivel según las alertas del panel, por si el resumen del sitio no cargó (nunca menos grave).
  SiteLevel _alertLevel(String siteId) => switch (d.worstAt(siteId)) {
        'red' => SiteLevel.red,
        'orange' => SiteLevel.orange,
        'yellow' => SiteLevel.yellow,
        _ => SiteLevel.ok,
      };

  SiteCardInfo _info(ASite s) {
    final ov = _ov[s.id];
    final alerts = d.pendingAlertsAt(s.id);
    var level = ov == null ? SiteLevel.ok : SiteLevels.of(ov);
    final byAlerts = _alertLevel(s.id);
    if (byAlerts.index > level.index) level = byAlerts;
    var reason = ov == null ? '' : SiteLevels.label(ov, level);
    if (reason.isEmpty || (level != SiteLevel.ok && reason == 'Todo en orden')) {
      reason = alerts > 0 ? '$alerts alerta${alerts == 1 ? '' : 's'} por atender' : '';
    }
    final ex = _extra[s.id];
    return SiteCardInfo(
      id: s.id,
      name: s.name,
      level: level,
      reason: reason,
      client: s.clientId == null ? '' : d.clientName(s.clientId),
      region: ex?.$1 ?? '',
      supervisor: _supervisors(s.id),
      onDuty: ov == null ? null : (ov['on_duty'] as List? ?? const []).length,
      posts: ov == null ? null : ((ov['posts'] as num?) ?? 0).toInt(),
      alerts: alerts,
      photos: _photos == null ? null : (_photos![s.id] ?? 0),
      problems: [
        if (d.guardsAt(s.id).isEmpty) 'Sin guardas asignados',
        if (d.sitesWithoutCheckToday.any((x) => x.id == s.id)) 'Sin verificación hoy',
      ],
      lat: s.lat,
      lng: s.lng,
      listOrder: ex?.$2,
    );
  }

  void _open(String id) => openSiteDetail(context, siteId: id, asAdmin: true, d: d, reload: widget.reload);

  Future<void> _new() async {
    final cid = d.companyId;
    if (cid == null) {
      toast(context, 'Esta cuenta no tiene empresa asignada.');
      return;
    }
    final saved = await openSiteForm(context, asAdmin: true, companyId: cid, guards: d.guards);
    if (saved == true) await widget.reload();
  }

  /// Mueve un sitio un lugar arriba o abajo entre los "demás sitios" y guarda el orden completo.
  Future<void> _move(List<SiteCardInfo> shown, int i, int delta) async {
    final cid = d.companyId;
    final j = i + delta;
    if (cid == null || j < 0 || j >= shown.length || _saving) return;
    final all = sortMine([
      for (final s in d.sites)
        if (s.approved && s.active) _info(s),
    ]).map((s) => s.id).toList();
    final a = all.indexOf(shown[i].id), b = all.indexOf(shown[j].id);
    if (a < 0 || b < 0) return;
    all[a] = shown[j].id;
    all[b] = shown[i].id;
    final before = Map.of(_extra);
    setState(() {
      _saving = true;
      for (var k = 0; k < all.length; k++) {
        _extra[all[k]] = (_extra[all[k]]?.$1, k + 1);
      }
    });
    try {
      await saveSitesOrder(cid, all);
    } catch (_) {
      if (mounted) {
        setState(() => _extra = before);
        toast(context, 'No se pudo guardar el orden. Revise su conexión.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _tile(ASite s) {
    final pend = d.pendingAlertsAt(s.id);
    final worst = d.worstAt(s.id);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Panel(
        onTap: () => _open(s.id),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(children: [
          Icon(Icons.place_rounded, color: s.approved ? AppColors.navy : siteStatusColor(s.status)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.name, style: const TextStyle(fontWeight: FontWeight.w700)),
              Text(
                s.approved
                    ? '${d.clientName(s.clientId)} · ${s.radius} m'
                    : (s.status == 'returned' && (s.reviewNote ?? '').isNotEmpty
                        ? 'Devuelto: ${s.reviewNote}'
                        : 'Propuesta del supervisor'),
                style: const TextStyle(color: AppColors.muted, fontSize: 13),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ]),
          ),
          const SizedBox(width: 8),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            if (!s.approved) Pill(siteStatusLabel(s.status), siteStatusColor(s.status)),
            if (s.approved && !s.active) const Pill('Inactivo', AppColors.muted),
            if (pend > 0) ...[const SizedBox(height: 4), Pill('$pend alertas', sevColor(worst))],
          ]),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final toApprove = d.sites.where((s) => s.status == 'pending').toList();
    final approved = d.sites.where((s) => s.approved && _matches(s)).toList();
    final activeCards = [
      for (final s in approved)
        if (s.active) _info(s)
    ];
    final inactive = approved.where((s) => !s.active).toList();
    final others = d.sites.where((s) => s.status == 'returned' || s.status == 'draft').toList();
    final shown = activeCards.where((s) => matchesQuery(s, _q)).toList();
    final groups = groupSites(shown, _sort);
    final onDuty = activeCards.fold<int>(0, (n, s) => n + (s.onDuty ?? 0));
    final open = activeCards.fold<int>(0, (n, s) => n + s.alerts);
    final canReorder = _sort == SitesSort.mine && d.companyId != null && _extra.isNotEmpty;

    return AdminPage(
      onRefresh: widget.reload,
      children: [
        SectionHead(
          'Sitios (${approved.length})',
          trailing: FilledButton.icon(
            style: smallBtn(),
            onPressed: _new,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Nuevo sitio'),
          ),
        ),
        Text(
          '${activeCards.length} activos · $onDuty guarda${onDuty == 1 ? '' : 's'} en turno · '
          '$open alerta${open == 1 ? '' : 's'} por atender',
          style: const TextStyle(color: AppColors.muted, fontSize: 13.5),
        ),
        const SizedBox(height: 6),
        _tools(),
        const SizedBox(height: 10),
        _searchRow(activeCards),
        const SizedBox(height: 10),
        _sortRow(canReorder),
        if (widget.filter != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(children: [
              Flexible(
                child: Pill(
                    switch (widget.filter) {
                      'noguards' => 'Mostrando: sin guardas',
                      'nosup' => 'Mostrando: sin supervisor',
                      _ => 'Mostrando: sin verificación hoy',
                    },
                    AppColors.navy),
              ),
              const SizedBox(width: 8),
              TextButton(onPressed: () => widget.onFilter?.call(null), child: const Text('Ver todos')),
            ]),
          ),
        if (toApprove.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('Por aprobar (${toApprove.length})',
              style: const TextStyle(fontWeight: FontWeight.w800, color: kOrange)),
          const SizedBox(height: 8),
          for (final s in toApprove) _tile(s),
        ],
        if (approved.isEmpty)
          const EmptyState(
            Icons.place_outlined,
            'Aún no hay sitios aprobados. Crea uno o aprueba la propuesta de un supervisor.',
          )
        else if (shown.isEmpty && activeCards.isNotEmpty)
          EmptyState(Icons.search_off_rounded, 'Ningún sitio coincide con «$_q».'),
        for (final (title, list) in groups) ...[
          SiteGroupHead(title, list.length, urgent: title == 'Requieren atención'),
          SiteCardGrid(children: [
            for (var i = 0; i < list.length; i++)
              SiteCard(
                s: list[i],
                onOpen: () => _open(list[i].id),
                onUp: _reorder && canReorder && title != 'Requieren atención' && i > 0 ? () => _move(list, i, -1) : null,
                onDown: _reorder && canReorder && title != 'Requieren atención' && i < list.length - 1
                    ? () => _move(list, i, 1)
                    : null,
              ),
          ]),
        ],
        if (inactive.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('Inactivos (${inactive.length})',
              style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.muted)),
          const SizedBox(height: 8),
          for (final s in inactive) _tile(s),
        ],
        if (others.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('Con el supervisor: devueltos o en borrador (${others.length})',
              style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.muted)),
          const SizedBox(height: 8),
          for (final s in others) _tile(s),
        ],
      ],
    );
  }

  Widget _searchRow(List<SiteCardInfo> cards) {
    return Row(children: [
      Expanded(
        child: TextField(
          onChanged: (v) => setState(() => _q = v),
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search_rounded),
            hintText: 'Buscar sitio, cliente o supervisor',
            isDense: true,
          ),
        ),
      ),
      const SizedBox(width: 10),
      OutlinedButton.icon(
        style: smallOutline(),
        onPressed: () => openSitesMap(context, sites: cards, onOpen: _open),
        icon: const Icon(Icons.map_outlined),
        label: const Text('Mapa'),
      ),
    ]);
  }

  Widget _sortRow(bool canReorder) {
    Widget chip(SitesSort v, String label) => ChoiceChip(
          label: Text(label),
          selected: _sort == v,
          onSelected: (_) => setState(() {
            _sort = v;
            if (v != SitesSort.mine) _reorder = false;
          }),
        );
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        const Text('Ordenar el resto por:', style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.muted)),
        chip(SitesSort.mine, 'Mi orden'),
        chip(SitesSort.supervisor, 'Supervisor'),
        chip(SitesSort.region, 'Provincia'),
        if (canReorder)
          TextButton.icon(
            onPressed: () => setState(() => _reorder = !_reorder),
            icon: Icon(_reorder ? Icons.check_rounded : Icons.swap_vert_rounded),
            label: Text(_reorder ? 'Listo' : 'Cambiar orden'),
          ),
      ],
    );
  }

  Widget _tools() {
    final cid = d.companyId;
    return Wrap(spacing: 4, children: [
      TextButton.icon(
        onPressed: () {
          if (cid != null) openImplementCatalog(context, companyId: cid);
        },
        icon: const Icon(Icons.inventory_2_outlined),
        label: const Text('Catálogo de implementos y nivel de alerta'),
      ),
      TextButton.icon(
        onPressed: () {
          if (cid == null) return;
          openVisitHistory(
            context,
            companyId: cid,
            canSeePhotos: true,
            sites: [
              for (final s in d.sites)
                if (s.approved) (s.id, s.name)
            ],
          );
        },
        icon: const Icon(Icons.manage_search_rounded),
        label: const Text('Historial de visitas'),
      ),
      TextButton.icon(
        onPressed: () {
          if (cid != null) openVisitorCompanies(context, companyId: cid);
        },
        icon: const Icon(Icons.business_outlined),
        label: const Text('Empresas que visitan'),
      ),
      TextButton.icon(
        onPressed: () {
          if (cid != null) openVisitorPhotos(context, companyId: cid);
        },
        icon: const Icon(Icons.photo_library_outlined),
        label: const Text('Fotos de documentos'),
      ),
    ]);
  }
}
