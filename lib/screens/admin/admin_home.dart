import '../sites/alert_chat.dart' show openAlertChat;
import 'package:flutter/material.dart';

import '../../widgets/app_nav.dart';
import '../../widgets/line_icons.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../alerts/alert_live.dart';
import '../../alerts/unread_banner.dart';
import '../../push/push_status.dart';
import '../../widgets/company_code_line.dart';
import '../../models/profile.dart';
import '../../push/native_alarm.dart' show TestAlarmButton;
import '../../push/notice_router.dart';
import '../../theme.dart';
import 'admin_data.dart';
import 'admin_parts.dart';
import 'alert_catalog_card.dart';
import 'escalation_card.dart';
import 'phones_card.dart';
import 'push_people_card.dart';
import 'time_format_card.dart';
import 'profile_gaps_card.dart';
import 'supervisors_status_card.dart';
import '../../modules.dart';
import 'monitor_settings_card.dart';
import '../sites/site_data.dart' show kOrange, sevColor;
import '../sites/notes_review.dart' show NotesReviewRow;
import '../sites/photo_reports.dart' show PhotoOverviewCard;
import '../sites/post_state.dart';
import '../sites/site_detail.dart';
import '../supervisor/site_board.dart' show SiteLevels;
import 'admin_access.dart';
import 'alert_views.dart';
import 'admin_sheets.dart';
import 'admin_shifts.dart';
import '../supervisor/cover_active.dart' show CoverActiveBanner;
import '../../panic/panic.dart' show PanicButton, PanicHost;
import '../../panic/sos_nav_item.dart';
import '../../widgets/load_state.dart';
import '../monitor/monitor_home.dart';
import 'admin_ui.dart';
import 'admin_views.dart';
import 'sites_view.dart';
import 'staff_form.dart';
import '../../widgets/sign_out.dart';

/// Pantalla del administrador de empresa: centro de mando + secciones.
class AdminHome extends StatefulWidget {
  const AdminHome({super.key, required this.profile, this.preview = false, this.initialCompanyId});

  final Profile profile;
  final bool preview;

  /// Súper administrador: empresa con la que abre el panel.
  final String? initialCompanyId;

  @override
  State<AdminHome> createState() => _AdminHomeState();
}

class _AdminHomeState extends State<AdminHome> {
  int _tab = 0;
  String _flagFilter = 'pending';
  SiteGap? _siteGap; // viene de las tarjetas del panel
  late final _panel = AdminPanel(companyId: widget.initialCompanyId, live: true, painted: () => setState(() {}));

  @override
  void initState() {
    super.initState();
    NoticeRouter.instance.start();
    NoticeRouter.instance.pending.addListener(_onNotice);
    AlertLive.instance.start();
    AlertLive.instance.unread.addListener(_onUnread);
    _panel.refreshAll().then((_) => _onNotice());
  }

  void _onUnread() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _panel.dispose();
    AlertLive.instance.unread.removeListener(_onUnread);
    AlertLive.instance.stop();
    NoticeRouter.instance.pending.removeListener(_onNotice);
    super.dispose();
  }

  /// Se tocó el aviso "El relevo no llegó": abre la ficha del sitio para decidir.
  void _onNotice() {
    final d = _panel.data;
    if (!mounted || d == null) return;
    final c = NoticeRouter.instance.take(NoticeRouter.isCase);
    if (c != null) {
      openAlertChat(context, c['alert_id']!, onChanged: _panel.reload);
      return;
    }
    if (NoticeRouter.instance.take(NoticeRouter.isPhoneRequest) != null) {
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PhonesPage(companyId: d.companyId)));
      return;
    }
    final m = NoticeRouter.instance.take(NoticeRouter.isRelief);
    if (m == null) return;
    openSiteDetail(context, siteId: m['site_id']!, asAdmin: true, d: d);
  }

  void _go(int tab, {String? filter, SiteGap? gap}) => setState(() {
        _tab = tab;
        if (tab == 2) {
          _siteGap = gap; // desde el panel: solo los sitios con ese faltante
        } else if (filter != null) {
          _flagFilter = filter;
        }
      });

  static const _lineIcons = [
    LineIcons.panel,
    LineIcons.flag,
    LineIcons.pin,
    LineIcons.inside,
    LineIcons.calendar,
    LineIcons.building,
  ];

  @override
  Widget build(BuildContext context) {
    final d = _panel.data;
    final companies = _panel.companies;
    final pendingCount = d?.alertBadge ?? 0;

    final dests = <(IconData, String)>[
      (Icons.dashboard_rounded, 'Panel'),
      (Icons.flag_rounded, 'Alertas'),
      (Icons.place_rounded, 'Sitios'),
      (Icons.groups_rounded, 'Personal'),
      (Icons.event_note_rounded, 'Turnos'),
      (Icons.business_rounded, 'Clientes'),
    ];

    Widget icon(int i) {
      final base = Icon(dests[i].$1);
      if (i == 1 && pendingCount > 0) {
        final n = AlertLive.instance.total;
        return Badge(label: Text(n > 0 ? '$pendingCount · $n💬' : '$pendingCount'), child: base);
      }
      return base;
    }

    return LayoutBuilder(
      builder: (context, c) {
        final wide = c.maxWidth >= 820;
        return Scaffold(
          // Detrás de la barra flotante de abajo, el mismo gris en que termina el fondo de las pantallas.
          backgroundColor: wide ? null : AppColors.bgBottom,
          appBar: AppBar(
            title: companies.isNotEmpty
                ? DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _panel.companyId,
                      dropdownColor: Colors.white,
                      iconEnabledColor: AppColors.ink,
                      style: const TextStyle(
                        color: AppColors.ink,
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                      selectedItemBuilder: (_) => [
                        for (final c in companies)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Text(c.$2, style: const TextStyle(color: AppColors.ink, fontSize: 18, fontWeight: FontWeight.w600)),
                          ),
                      ],
                      items: [
                        for (final c in companies)
                          DropdownMenuItem(
                              value: c.$1,
                              child: Text(c.$2, style: const TextStyle(color: AppColors.ink, fontSize: 18, fontWeight: FontWeight.w600)),
                            ),
                      ],
                      onChanged: _panel.choose,
                    ),
                  )
                : Text(widget.profile.companyName ?? 'Administración',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16, height: 1.15)),
            actions: [
              if (!widget.preview && AppModules.on('monitoreo'))
                IconButton(
                  tooltip: 'Cubrir monitoreo',
                  icon: const Icon(Icons.support_agent_rounded),
                  onPressed: () => Navigator.of(context).push<void>(MaterialPageRoute(
                    builder: (_) => PanicHost(
                      profile: widget.profile,
                      showButton: false,
                      child: MonitorHome(profile: widget.profile, asAdmin: true),
                    ),
                  )),
                ),
              const TestAlarmButton(),
              IconButton(
                tooltip: 'Actualizar',
                icon: const Icon(Icons.refresh_rounded),
                onPressed: _panel.refreshAll,
              ),
              if (!widget.preview)
                IconButton(
                  tooltip: 'Cerrar sesión',
                  icon: const Icon(Icons.logout_rounded),
                  onPressed: () => confirmSignOut(context),
                ),
            ],
          ),
          // Teléfono: la misma barra de abajo del guarda y del supervisor (Isaac, 2026-12-12).
          bottomNavigationBar: wide
              ? null
              : AppNavBar(
                  selected: _tab,
                  onSelect: (i) => _go(i),
                  // El administrador también puede pedir auxilio: su SOS va donde el del guarda y el del supervisor.
                  // En la vista previa del súper admin no se muestra: ese rol no envía pánicos.
                  leading: widget.preview ? null : const SosNavItem(role: AppRole.companyAdmin),
                  items: [
                    for (var i = 0; i < dests.length; i++)
                      AppNavItem(id: i, icon: _lineIcons[i], label: dests[i].$2, badge: i == 1 ? pendingCount : 0),
                  ],
                ),
          body: Column(
            children: [
              if (!widget.preview) const CoverActiveBanner(),
              if (widget.preview)
                // Aviso de seguridad, en una sola línea delgada (Isaac, 2026-12-12: ocupaba mucho).
                Container(
                  width: double.infinity,
                  color: AppColors.amber,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                  child: const Text(
                    'Súper admin · lo que haga queda a su nombre',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.navy),
                  ),
                ),
              if (d != null) ...[
                if (_panel.state.failed) StaleStrip(since: _panel.state.at, onRetry: _panel.refreshAll),
                for (final (what, at) in d.staleNotes) StaleStrip(since: at, what: what, onRetry: _panel.refreshAll),
              ],
              Expanded(
                child: Row(
                  children: [
                    if (wide) ...[
                      NavigationRail(
                        selectedIndex: _tab,
                        labelType: NavigationRailLabelType.all,
                        leading: widget.preview
                            ? null
                            : const Padding(
                                padding: EdgeInsets.only(bottom: 8),
                                child: PanicButton(role: AppRole.companyAdmin, size: 56),
                              ),
                        onDestinationSelected: (i) => _go(i),
                        destinations: [
                          for (var i = 0; i < dests.length; i++)
                            NavigationRailDestination(
                              icon: icon(i),
                              label: Text(dests[i].$2),
                            ),
                        ],
                      ),
                      const VerticalDivider(width: 1),
                    ],
                    Expanded(child: LoadScope(good: _panel.good, child: _body(d))),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _body(AdminData? d) {
    final reload = _panel.reload, refreshAll = _panel.refreshAll;
    if (d == null) return FirstLoad(load: _panel.state, onRetry: _panel.refreshAll);
    switch (_tab) {
      case 1:
        return AlertsView(
          d: d,
          filter: _flagFilter,
          onFilter: (f) => setState(() => _flagFilter = f),
          reload: reload, refreshAll: refreshAll,
        );
      case 2:
        return SitesView(
            d: d,
            reload: reload, refreshAll: refreshAll,
            gap: _siteGap,
            onGap: (g) => setState(() => _siteGap = g));
      case 3:
        return PersonnelView(d: d, reload: reload, refreshAll: refreshAll);
      case 4:
        return ShiftsView(d: d, reload: reload, refreshAll: refreshAll);
      case 5:
        return ClientsView(d: d, reload: reload, refreshAll: refreshAll);
      default:
        return _Dashboard(
          d: d,
          profile: widget.profile,
          reload: reload,
          refreshAll: refreshAll,
          repaint: () => setState(() {}),
          go: _go,
        );
    }
  }
}

// ───────────────────────── Panel (centro de mando) ─────────────────────────

class _Dashboard extends StatelessWidget {
  const _Dashboard({
    required this.d,
    required this.profile,
    required this.reload,
    required this.refreshAll,
    required this.repaint,
    required this.go,
  });

  final AdminData d;
  final Profile profile;
  final Reload reload, refreshAll;
  final VoidCallback repaint;
  final void Function(int tab, {String? filter, SiteGap? gap}) go;

  @override
  Widget build(BuildContext context) {
    final pending = d.pendingAlerts;
    final worst = pending.isEmpty ? null : pending.first.shownSeverity;
    final toApprove = d.sitesToApprove;
    final repeat = d.repeatGuards;
    final activeGuards = d.guards.where((g) => g.active).length;
    final verified = d.verifiedTodayGuards.length;
    final uncovered = d.sitesMissing(SiteGap.check);
    final docUrgent = d.docAlerts.where((a) => a.urgent).length;
    final docSoon = d.docAlerts.length - docUrgent;
    // Sitios aprobados y activos que no tienen guardas o supervisor asignados: nadie los cubre.
    final noGuards = d.sitesMissing(SiteGap.guards).sites.length;
    final noSup = d.sitesMissing(SiteGap.supervisor);
    final alone = d.alonePosts;

    final reds = pending.where((a) => a.counts && a.shownSeverity == 'red').length;
    final kpis = [
      Kpi(
        label: reds > 0 ? 'Alertas pendientes ($reds rojas)' : 'Alertas pendientes',
        value: '${d.alertBadge}',
        icon: Icons.flag_rounded,
        color: d.alertBadge == 0 ? kOk : sevColor(worst),
        onTap: () => go(1, filter: reds > 0 ? 'red' : 'pending'),
      ),
      if (alone.isNotEmpty || !d.postsKnown)
        Kpi(
          label: 'Puestos sin guarda',
          value: '${alone.length}',
          known: alone.isNotEmpty,
          icon: Icons.gpp_maybe_rounded,
          color: alone.isEmpty ? kOrange : SiteLevels.colors(alone.first.level).$1,
          onTap: () => go(2, gap: SiteGap.alone),
        ),
      if (toApprove.isNotEmpty)
        Kpi(
          label: 'Sitios por aprobar',
          value: '${toApprove.length}',
          icon: Icons.approval_rounded,
          color: kOrange,
          onTap: () => go(2),
        ),
      if (noGuards > 0)
        Kpi(
          label: 'Sitios sin guardas asignados',
          value: '$noGuards',
          icon: Icons.person_off_rounded,
          color: AppColors.danger,
          onTap: () => go(2, gap: SiteGap.guards),
        ),
      if (noSup.sites.isNotEmpty || !noSup.known)
        Kpi(
          label: 'Sitios sin supervisor',
          value: '${noSup.sites.length}',
          known: noSup.known,
          icon: Icons.supervisor_account_rounded,
          color: kOrange,
          onTap: () => go(2, gap: SiteGap.supervisor),
        ),
      Kpi(
        label: 'Guardas reincidentes',
        value: '${repeat.length}',
        known: repeat.isNotEmpty || d.fresh(AdminPart.repeats),
        icon: Icons.repeat_rounded,
        color: repeat.isEmpty ? kOk : AppColors.danger,
        onTap: () => go(1, filter: 'repeat'),
      ),
      Kpi(
        label: 'Guardas verificados en turnos de hoy',
        value: '$verified de $activeGuards',
        known: d.checksKnown,
        icon: Icons.how_to_reg_rounded,
        color: AppColors.navy,
        onTap: () => go(3),
      ),
      Kpi(
        label: 'Sitios donde ningún guarda verificó en turnos de hoy',
        value: '${uncovered.sites.length}',
        known: uncovered.known,
        icon: Icons.location_off_rounded,
        color: uncovered.sites.isEmpty ? kOk : kWarn,
        onTap: () => go(2, gap: SiteGap.check),
      ),
      Kpi(
        label: docSoon > 0
            ? 'Documentos vencidos o faltantes (+$docSoon por vencer)'
            : 'Documentos vencidos o faltantes',
        value: '$docUrgent',
        known: docUrgent > 0 || d.fresh(AdminPart.docs),
        icon: Icons.assignment_late_rounded,
        color: docUrgent > 0 ? AppColors.danger : (docSoon > 0 ? kWarn : kOk),
        onTap: () {
          final cid = d.companyId;
          if (cid == null) return;
          openDocAlerts(context, d: d, companyId: cid, reload: reload);
        },
      ),
    ];

    return AdminPage(
      onRefresh: refreshAll,
      children: [
        Text(
          'Hola, ${profile.firstName}',
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 4),
        const Text(
          'Toque cualquier tarjeta, alerta o sitio para ir directo al detalle.',
          style: TextStyle(color: AppColors.muted),
        ),
        const SizedBox(height: 12),
        // El código que el guarda escribe para entrar. El súper admin mirando una empresa lo lee por su id.
        CompanyCodeLine(
          key: ValueKey('code-${d.companyId}'),
          code: d.isSuper ? null : profile.companyCode,
          companyId: d.companyId,
        ),
        const UnreadAlertsBanner(),
        // Si a quien mira este panel le suenan las alarmas aquí (el súper administrador no está en la cadena de avisos).
        if (!d.isSuper) const PushStatusBanner(),
        PhonesRequestBanner(key: cardKey('aviso-telefonos', d.companyId), companyId: d.companyId),
        NotesReviewRow(key: cardKey('por-revisar', d.companyId), companyId: d.companyId),
        LayoutBuilder(
          builder: (context, c) {
            const gap = 12.0;
            final cols = c.maxWidth >= 900 ? 4 : (c.maxWidth >= 520 ? 2 : 1);
            final w = (c.maxWidth - gap * (cols - 1)) / cols;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [for (final k in kpis) SizedBox(width: w, child: k)],
            );
          },
        ),
        const SizedBox(height: 24),
        LayoutBuilder(
          builder: (context, c) {
            final flagsCol = _FlagsCard(d: d, reload: reload, go: go);
            final mapCol = _MapCard(d: d, reload: reload, go: go);
            if (c.maxWidth >= 900) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: flagsCol),
                  const SizedBox(width: 16),
                  Expanded(child: mapCol),
                ],
              );
            }
            return Column(
              children: [flagsCol, const SizedBox(height: 24), mapCol],
            );
          },
        ),
        const SizedBox(height: 24),
        const SectionHead('Estado y ajustes'),
        if (d.companyId != null)
          ProfileGapsCard(d: d, companyId: d.companyId!, reload: reload),
        SupervisorsStatusCard(companyId: d.companyId),
        PushPeopleCard(key: cardKey('quien-recibe-avisos', d.companyId), companyId: d.companyId),
        if (AppModules.on('monitoreo')) MonitorSettingsCard(key: cardKey('monitoreo', d.companyId), companyId: d.companyId),
        EscalationCard(key: cardKey('escalado', d.companyId), companyId: d.companyId),
        AlertCatalogCard(key: cardKey('catalogo', d.companyId)),
        TimeFormatCard(key: cardKey('formato-hora', d.companyId), companyId: d.companyId, onChanged: repaint),
        PhonesCard(key: cardKey('telefonos', d.companyId), companyId: d.companyId),
        PhotoOverviewCard(
          key: cardKey('fotos', d.companyId),
          round: d.came[AdminPart.photos],
          companyId: d.companyId,
          onOpenSite: (id) => openSiteDetail(context, siteId: id, asAdmin: true, d: d),
        ),
      ],
    );
  }
}

class _FlagsCard extends StatelessWidget {
  const _FlagsCard({required this.d, required this.reload, required this.go});
  final AdminData d;
  final Reload reload;
  final void Function(int tab, {String? filter, SiteGap? gap}) go;

  /// Sin alertas por revisar: "Todo revisado" solo si además ningún puesto está solo.
  Widget _noAlerts(BuildContext context) {
    final alone = d.alonePosts;
    if (alone.isEmpty) {
      return Panel(
        child: d.postsKnown
            ? const AllGood('Nada pendiente. Todo revisado.')
            : const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: PostsUnread()),
      );
    }
    final only = alone.length == 1 ? alone.single.siteId : null;
    return Panel(
      onTap: () => only == null ? go(2, gap: SiteGap.alone) : openSiteDetail(context, siteId: only, asAdmin: true, d: d),
      child: Row(children: [
        Icon(Icons.gpp_maybe_rounded, color: SiteLevels.colors(alone.first.level).$1),
        const SizedBox(width: 10),
        Expanded(child: Text(panelAlone(alone), style: const TextStyle(fontWeight: FontWeight.w700, height: 1.3))),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pending = d.pendingAlerts;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHead(
          'Por revisar',
          trailing: pending.length > 5
              ? TextButton(
                  onPressed: () => go(1, filter: 'pending'),
                  child: Text('Ver las ${pending.length}'),
                )
              : null,
        ),
        if (pending.isEmpty)
          _noAlerts(context)
        else
          for (final a in pending.take(5)) AlertTile(d: d, a: a, reload: reload),
      ],
    );
  }
}

class _MapCard extends StatelessWidget {
  const _MapCard({required this.d, required this.reload, required this.go});
  final AdminData d;
  final Reload reload;
  final void Function(int tab, {String? filter}) go;

  @override
  Widget build(BuildContext context) {
    final sites = d.sites.where((s) => s.hasCoords && s.approved).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHead('Mapa de sitios'),
        if (sites.isEmpty)
          Panel(
            child: EmptyState(
              Icons.map_outlined,
              'Aún no hay sitios con ubicación.',
              action: FilledButton(
                style: smallBtn(),
                onPressed: () => go(2),
                child: const Text('Ir a Sitios'),
              ),
            ),
          )
        else
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: SizedBox(
              height: 340,
              child: FlutterMap(
                key: const ValueKey('admin-sites-map'),
                options: MapOptions(
                  initialCenter: LatLng(
                    sites.map((s) => s.lat!).reduce((a, b) => a + b) / sites.length,
                    sites.map((s) => s.lng!).reduce((a, b) => a + b) / sites.length,
                  ),
                  initialZoom: sites.length == 1 ? 15 : 12,
                ),
                children: [
                  TileLayer(
                    urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                    userAgentPackageName: 'app.saasdag',
                  ),
                  MarkerLayer(
                    markers: [
                      for (final s in sites)
                        Marker(
                          point: LatLng(s.lat!, s.lng!),
                          width: 44,
                          height: 44,
                          child: GestureDetector(
                            onTap: () => openSiteDetail(context, siteId: s.id, asAdmin: true, d: d),
                            child: Icon(
                              Icons.location_on,
                              size: 44,
                              color: d.pendingAt(s.id) > 0 ? sevColor(d.worstAt(s.id)) : AppColors.navy,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
