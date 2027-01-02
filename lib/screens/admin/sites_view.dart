import 'dart:async';

import 'package:flutter/material.dart';

import '../../alerts/coalesced_loader.dart';
import '../../modules.dart';
import '../../supabase.dart';
import '../../theme.dart';
import '../../util/ritmo.dart' show Marks;
import '../../widgets/load_state.dart';
import '../sites/implement_catalog.dart';
import '../sites/site_data.dart' show kOrange, sevColor, siteStatusColor, siteStatusLabel;
import '../sites/site_detail.dart';
import '../sites/site_form.dart';
import '../sites/site_region.dart';
import '../sites/sites_board.dart';
import '../sites/visit_history.dart';
import '../sites/visitor_companies.dart';
import '../sites/visitor_photos.dart';
import '../sites/post_state.dart';
import '../supervisor/site_board.dart' show SiteLevel, SiteLevels, loadSiteBoard, markUnsure;
import 'admin_data.dart';
import 'admin_parts.dart' show asksAgain;
import 'admin_sheets.dart' show Reload;
import 'admin_ui.dart';

// ───────────────────────── Sitios ─────────────────────────

/// Lista de Sitios del administrador (diseño aprobado 2026-12-12): tarjetas por sitio, buscador,
/// botón Mapa y doble orden: arriba siempre "Con alertas", el resto por Mi orden, Supervisor o Provincia.
class SitesView extends StatefulWidget {
  const SitesView({super.key, required this.d, required this.reload, required this.refreshAll, this.gap, this.onGap});
  final AdminData d;
  final Reload reload, refreshAll;

  /// Solo los sitios con ese faltante (viene de las tarjetas del panel).
  final SiteGap? gap;
  final ValueChanged<SiteGap?>? onGap;

  @override
  State<SitesView> createState() => _SitesViewState();
}

class _SitesViewState extends State<SitesView> {
  Map<String, Map<String, dynamic>> _ov = {}; // resumen por sitio (supervisor_overview)
  Map<String, int>? _photos; // fotos pedidas sin respuesta por sitio (null = módulo apagado o sin dato)
  final LoadState _state = LoadState(); // resumen de los sitios y fotos pendientes
  Map<String, (String?, int?)> _extra = {}; // provincia y "Mi orden" por sitio
  String _q = '';
  SitesSort _sort = SitesSort.mine;
  bool _reorder = false;
  bool _saving = false;

  /// Sitios a los que ya se les buscó la provincia en esta sesión (para no insistir si falla).
  static final Set<String> _regionTried = {};

  AdminData get d => widget.d;

  /// Lo que la lista necesita además del panel: estado de cada sitio, fotos pendientes, y provincia y orden. Cuándo le toca a cada una
  /// lo dice `admin_parts.dart`.
  static const _extras = {AdminPart.board, AdminPart.photos, AdminPart.regions};
  final Marks<AdminPart> _marks = Marks();
  late final _loads = CoalescedLoader(_loadExtras);

  Future<void> _refreshExtras() {
    _marks.mark(_extras);
    return _marks.bring(_loads.load);
  }

  @override
  void initState() {
    super.initState();
    _refreshExtras();
  }

  @override
  void didUpdateWidget(SitesView old) {
    super.didUpdateWidget(old);
    final due = [
      for (final p in _extras)
        if (asksAgain(p, old.d, widget.d, failed: _marks.pending.contains(p))) p,
    ];
    if (due.isEmpty) return;
    _marks.mark(due);
    _marks.bring(_loads.load);
  }

  @override
  void dispose() {
    _loads.dispose();
    super.dispose();
  }

  /// Si una parte falla, se queda lo último que se vio y la lista lo dice; nunca se pinta como en orden.
  Future<bool> _loadExtras(LoadTurn turn) async {
    final trip = _marks.leave();
    final failed = <AdminPart>{};
    Map<String, Map<String, dynamic>>? ov;
    if (trip.parts.contains(AdminPart.board)) {
      try {
        final b = await loadSiteBoard();
        if (!b.complete) failed.add(AdminPart.board);
        ov = {for (final m in b.sites) '${m['id']}': m};
      } catch (_) {
        failed.add(AdminPart.board);
      }
    }
    Map<String, int>? photos;
    if (trip.parts.contains(AdminPart.photos) && AppModules.on('fotos')) {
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
      } catch (_) {
        failed.add(AdminPart.photos);
      }
    }
    Map<String, (String?, int?)>? extra;
    if (trip.parts.contains(AdminPart.regions)) {
      try {
        final rows = await supabase.from('sites').select('id, region, list_order').limit(kMaxRows);
        extra = {for (final x in rows) '${x['id']}': (x['region'] as String?, (x['list_order'] as num?)?.toInt())};
      } catch (_) {
        // Provincia y orden no dicen nada del estado del sitio: se quedan los que había y se vuelven a pedir.
        failed.add(AdminPart.regions);
      }
    }
    if (!turn.current) return true;
    _marks.back(trip, failed: failed);
    final sure = !_marks.pending.contains(AdminPart.board) && !_marks.pending.contains(AdminPart.photos);
    setState(() {
      if (ov != null) {
        _ov = ov;
      } else if (failed.contains(AdminPart.board)) {
        markUnsure(_ov.values);
      }
      if (photos != null || !AppModules.on('fotos')) _photos = photos;
      _extra = extra ?? _extra;
      sure ? _state.ok() : _state.fail();
    });
    if (extra != null) unawaited(_fillMissingRegions());
    return sure;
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

  /// [good]: el panel y esta lista están al día. Sin eso un sitio nunca sale "En orden".
  SiteCardInfo _info(ASite s, {required bool good}) {
    final ov = _ov[s.id];
    final alerts = d.pendingAlertsAt(s.id);
    var level = ov == null ? SiteLevel.unknown : SiteLevels.of(ov);
    if (level == SiteLevel.ok && !good) level = SiteLevel.unknown;
    final byAlerts = _alertLevel(s.id);
    if (byAlerts.index > level.index) level = byAlerts;
    var reason = ov == null ? '' : SiteLevels.label(ov, level);
    if (level == SiteLevel.unknown) {
      reason = _state.waiting ? 'Cargando estado…' : 'No se pudo actualizar';
    } else if (reason.isEmpty || (level != SiteLevel.ok && reason == 'Todo en orden')) {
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
      supervisorKnown: d.fresh(AdminPart.supervisors),
      confirmed: good,
      manned: ov == null ? null : postsOf(ov)?.where((p) => p.status == PostStatus.occupied).length,
      posts: ov == null ? null : ((ov['posts'] as num?) ?? 0).toInt(),
      alerts: alerts,
      photos: AppModules.on('fotos') ? (_photos?[s.id] ?? 0) : null,
      problems: [
        if (d.guardsAt(s.id).isEmpty) 'Sin guardas asignados',
        if (d.sitesMissing(SiteGap.check).sites.contains(s))
          'Ningún guarda verificó en turnos de hoy',
      ],
      lat: s.lat,
      lng: s.lng,
      listOrder: ex?.$2,
    );
  }

  void _open(String id) => openSiteDetail(context, siteId: id, asAdmin: true, d: d);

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
        if (s.approved && s.active) _info(s, good: true),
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
            if (pend > 0) ...[const SizedBox(height: 4), Pill('$pend alerta${pend == 1 ? '' : 's'}', sevColor(worst))],
          ]),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final good = _state.good && LoadScope.of(context);
    final toApprove = d.sites.where((s) => s.status == 'pending').toList();
    final gap = widget.gap;
    final missing = gap == null ? null : d.sitesMissing(gap);
    final approved = missing?.sites ?? d.sites.where((s) => s.approved).toList();
    final activeCards = [
      for (final s in approved)
        if (s.active) _info(s, good: good)
    ];
    final inactive = approved.where((s) => !s.active).toList();
    final others = d.sites.where((s) => s.status == 'returned' || s.status == 'draft').toList();
    final shown = activeCards.where((s) => matchesQuery(s, _q)).toList();
    final groups = groupSites(shown, _sort);
    final canReorder = _sort == SitesSort.mine && d.companyId != null && _extra.isNotEmpty;

    return AdminPage(
      onRefresh: widget.refreshAll,
      children: [
        // Si falló el panel entero ya lo dice la franja de arriba.
        if (_state.failed && LoadScope.of(context)) ...[
          StaleStrip.card(since: _state.at, what: 'estado de los sitios', onRetry: _refreshExtras),
          const SizedBox(height: 10),
        ],
        // Sin título ni resumen (Isaac, 2026-12-12): lo importante son las tarjetas.
        _searchRow(activeCards),
        const SizedBox(height: 10),
        _sortRow(canReorder),
        if (gap != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(children: [
              Flexible(
                child: Pill('Mostrando: ${gap.label}', AppColors.navy),
              ),
              const SizedBox(width: 8),
              TextButton(onPressed: () => widget.onGap?.call(null), child: const Text('Ver todos')),
            ]),
          ),
        if (toApprove.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('Por aprobar (${toApprove.length})',
              style: const TextStyle(fontWeight: FontWeight.w800, color: kOrange)),
          const SizedBox(height: 8),
          for (final s in toApprove) _tile(s),
        ],
        // Una lista vacía dice por qué: no hay sitios, a ninguno le falta eso, o no se pudo saber (AllGood lo dice, y la
        // franja de arriba dice qué parte no cargó y deja Reintentar).
        if (!d.sites.any((s) => s.approved))
          const EmptyState(
            Icons.place_outlined,
            'Aún no hay sitios aprobados. Cree uno o apruebe la propuesta de un supervisor.',
          )
        else if (gap != null && approved.isEmpty)
          LoadScope(
            good: missing!.known && LoadScope.of(context),
            child: switch (gap) {
              SiteGap.guards => const AllGood('Todos los sitios activos tienen guardas asignados.'),
              SiteGap.alone => const AllGood('Ningún puesto está sin guarda ahora.'),
              SiteGap.supervisor => const AllGood('Todos los sitios activos tienen supervisor.'),
              SiteGap.check => const AllGood('En todos los sitios activos ya verificó un guarda en turnos de hoy.'),
            },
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
                onUp:
                    _reorder && canReorder && title != 'Requieren atención' && i > 0 ? () => _move(list, i, -1) : null,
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

  Widget _searchRow(List<SiteCardInfo> cards) => SitesSearchBar(
        onQuery: (v) => setState(() => _q = v),
        onMap: () => openSitesMap(context, sites: cards, onOpen: _open),
        menu: _menu(),
        onNew: _new,
      );

  Widget _sortRow(bool canReorder) => SitesSortBar(
        sort: _sort,
        onSort: (v) => setState(() {
          _sort = v;
          if (v != SitesSort.mine) _reorder = false;
        }),
        canReorder: canReorder,
        reordering: _reorder,
        onReorder: () => setState(() => _reorder = !_reorder),
      );

  /// Accesos que antes ocupaban una fila arriba de la lista (Isaac, 2026-12-12): ahora en "Más".
  List<SitesMenuItem> _menu() {
    final cid = d.companyId;
    if (cid == null) return const [];
    return [
      SitesMenuItem(Icons.inventory_2_outlined, 'Catálogo de implementos y nivel de alerta',
          () => openImplementCatalog(context, companyId: cid)),
      SitesMenuItem(
          Icons.manage_search_rounded,
          'Historial de visitas',
          () => openVisitHistory(
                context,
                companyId: cid,
                canSeePhotos: true,
                sites: [
                  for (final s in d.sites)
                    if (s.approved) (s.id, s.name)
                ],
              )),
      SitesMenuItem(
          Icons.business_outlined, 'Empresas que visitan', () => openVisitorCompanies(context, companyId: cid)),
      SitesMenuItem(
          Icons.photo_library_outlined, 'Fotos de documentos', () => openVisitorPhotos(context, companyId: cid)),
    ];
  }
}
