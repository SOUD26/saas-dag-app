import '../sites/alert_chat.dart' show openAlertChat;
import 'dart:async';

import 'package:flutter/material.dart';

import '../../app_version.dart';
import '../../alerts/alert_live.dart';
import '../../alerts/coalesced_loader.dart';
import '../../alerts/unread_banner.dart';
import '../../push/push_status.dart';
import '../../models/profile.dart';
import '../../push/native_alarm.dart' show TestAlarmButton;
import '../../push/notice_router.dart';
import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/app_nav.dart';
import '../../widgets/company_code_line.dart';
import '../../widgets/line_icons.dart';
import '../../widgets/load_state.dart';
import '../admin/admin_ui.dart' show EmptyState, Panel, Pill, toast;
import '../../panic/panic.dart' show PanicHost;
import '../../panic/sos_nav_item.dart';
import '../../modules.dart';
import '../monitor/monitor_home.dart';
import '../sites/site_alerts_card.dart';
import '../sites/site_data.dart';
import '../sites/site_detail.dart';
import '../sites/site_form.dart';
import '../sites/visit_history.dart';
import 'cover_active.dart' show CoverActiveBanner;
import 'site_board.dart';
import '../../widgets/sign_out.dart';

/// Pantalla del supervisor: lo que hay que atender y cómo está cada sitio ahora
/// (quién está de turno, próximo relevo, números de emergencia, visitas dentro).
/// Proponer un sitio nuevo queda en el menú: no es tarea diaria.
class SupervisorHome extends StatefulWidget {
  const SupervisorHome({super.key, required this.profile});
  final Profile profile;

  @override
  State<SupervisorHome> createState() => _SupervisorHomeState();
}

class _SupervisorHomeState extends State<SupervisorHome> {
  List<Map<String, dynamic>>? _sites;
  final LoadState _state = LoadState();
  int _tab = 0; // 0 Inicio (sitios), 1 Alertas, 2 Más
  final _alerts = GlobalKey<SiteAlertsCardState>();
  Map<String, String> _photos = const {}; // id del guarda → foto firmada
  // Última vez que el supervisor tocó la pantalla; cada minuto, si la usó hace poco, avisa al servidor.
  // Así el administrador y monitoreo ven si está activo (y no solo con la app abierta sobre la mesa).
  DateTime _touched = DateTime.now();
  Timer? _beat;
  // Los avisos de alertas no recargan el inicio más de una vez cada 8 s (ver CoalescedLoader).
  late final CoalescedLoader _liveLoad = CoalescedLoader(_load);

  @override
  void initState() {
    super.initState();
    NoticeRouter.instance.start();
    NoticeRouter.instance.pending.addListener(_onNotice);
    _onNotice();
    AlertLive.instance.start();
    AlertLive.instance.tick.addListener(_liveLoad.request);
    AlertLive.instance.unread.addListener(_onUnread);
    _sendBeat();
    _beat = Timer.periodic(const Duration(minutes: 1), (_) => _sendBeat());
    _load();
  }

  Future<void> _sendBeat() async {
    if (!mounted || DateTime.now().difference(_touched) > const Duration(minutes: 3)) return;
    try {
      await supabase.rpc('supervisor_beat');
    } catch (_) {}
  }

  void _onUnread() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _beat?.cancel();
    AlertLive.instance.tick.removeListener(_liveLoad.request);
    _liveLoad.dispose();
    AlertLive.instance.unread.removeListener(_onUnread);
    AlertLive.instance.stop();
    NoticeRouter.instance.pending.removeListener(_onNotice);
    super.dispose();
  }

  /// Se tocó el aviso "El relevo no llegó": abre la ficha del sitio para responder.
  void _onNotice() {
    if (!mounted) return;
    final c = NoticeRouter.instance.take(NoticeRouter.isCase);
    if (c != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) openAlertChat(context, c['alert_id']!, onChanged: _load);
      });
      return;
    }
    final m = NoticeRouter.instance.take(NoticeRouter.isRelief);
    if (m == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted)
        openSiteDetail(context,
            siteId: m['site_id']!, asAdmin: false, reload: _load);
    });
  }

  Future<void> _load() async {
    try {
      final b = await loadSiteBoard();
      if (!mounted) return;
      setState(() {
        _sites = b.sites;
        b.complete ? _state.ok() : _state.fail();
      });
      _loadPhotos(b.sites);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _state.fail();
        markUnsure(_sites ?? const []);
      });
    }
  }

  /// Fotos de los guardas de turno (perfil con foto; si falla, se ven las iniciales).
  Future<void> _loadPhotos(List<Map<String, dynamic>> sites) async {
    final ids = <String>{
      for (final s in sites)
        for (final g in (s['on_duty'] as List? ?? const []))
          if ((g as Map)['guard_id'] != null) '${g['guard_id']}',
    };
    if (ids.isEmpty) return;
    try {
      final rows = await supabase
          .from('profiles')
          .select('id, avatar_path')
          .inFilter('id', ids.toList()).limit(kMaxRows);
      // Los enlaces de las fotos se piden todos a la vez; la que falle se queda con las iniciales.
      final out = <String, String>{};
      await Future.wait<void>([
        for (final r in rows)
          if (r['avatar_path'] != null)
            supabase.storage
                .from('avatars')
                .createSignedUrl(r['avatar_path'] as String, 3600)
                .then<void>((url) => out['${r['id']}'] = url, onError: (_) {}),
      ]);
      if (mounted) setState(() => _photos = out);
    } catch (_) {}
  }

  void _openSite(String id) =>
      openSiteDetail(context, siteId: id, asAdmin: false, reload: _load);

  /// Cubrir monitoreo con el código que genera el administrador o el operador de turno.
  Future<void> _cover() async {
    final c = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cubrir monitoreo'),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLength: 8,
          textCapitalization: TextCapitalization.characters,
          decoration:
              const InputDecoration(labelText: 'Código de 8 caracteres'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text.trim()),
              child: const Text('Entrar')),
        ],
      ),
    );
    if (code == null || code.isEmpty || !mounted) return;
    try {
      final r =
          await supabase.rpc('monitor_code_redeem', params: {'p_code': code});
      if (!mounted) return;
      if (r is Map && r['ok'] == true) {
        await Navigator.of(context).push<void>(MaterialPageRoute(
          builder: (_) => PanicHost(
            profile: widget.profile,
            showButton: false,
            child: MonitorHome(profile: widget.profile, covering: true),
          ),
        ));
      } else {
        final blocked = r is Map && r['reason'] == 'bloqueado';
        toast(
            context,
            blocked
                ? 'Demasiados intentos. Espere 15 minutos.'
                : 'Código inválido o vencido.');
      }
    } catch (_) {
      if (mounted)
        toast(context, 'No se pudo usar el código. Revise su conexión.');
    }
  }

  Future<void> _propose() async {
    final saved = await openSiteForm(context, asAdmin: false);
    if (saved == true) await _load();
  }

  Widget _proposalTile(Map<String, dynamic> s) {
    final status = (s['status'] as String?) ?? 'draft';
    final note = s['review_note'] as String?;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Panel(
        onTap: () => _openSite(s['id'] as String),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(children: [
          Icon(Icons.edit_location_alt_rounded, color: siteStatusColor(status)),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text((s['name'] as String?) ?? 'Sitio',
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              if (status == 'returned' && (note ?? '').isNotEmpty)
                Text('Devuelto: $note',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style:
                        const TextStyle(color: AppColors.danger, fontSize: 13)),
            ]),
          ),
          Pill(siteStatusLabel(status), siteStatusColor(status)),
        ]),
      ),
    );
  }

  Widget _header(String small, String big, [String? sub, Widget? trailing]) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(small,
                  style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: AppColors.muted)),
              Text(big,
                  style: const TextStyle(
                      fontSize: 26, fontWeight: FontWeight.w700, height: 1.1)),
              if (sub != null) ...[
                const SizedBox(height: 4),
                Text(sub,
                    style:
                        const TextStyle(fontSize: 15, color: AppColors.muted))
              ],
            ]),
          ),
          if (trailing != null) trailing,
        ]),
      );

  Widget _moreRow(IconData icon, String label, VoidCallback onTap,
          {String? sub}) =>
      InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                    color: AppColors.tile,
                    borderRadius: BorderRadius.circular(12)),
                child: Icon(icon, size: 22, color: AppColors.ink),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label,
                          style: const TextStyle(
                              fontSize: 17, fontWeight: FontWeight.w600)),
                      if (sub != null)
                        Text(sub,
                            style: const TextStyle(
                                fontSize: 14, color: AppColors.muted)),
                    ]),
              ),
              const Icon(Icons.chevron_right_rounded, color: AppColors.muted),
            ]),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final sites = _sites;
    final proposals =
        (sites ?? const []).where((s) => s['status'] != 'approved').toList();
    final mine = (sites ?? const [])
        .where((s) => s['status'] == 'approved')
        .toList()
      ..sort(SiteLevels.compare);
    final withVisits = [
      for (final s in mine)
        if (s['visitor_control'] == true)
          (s['id'] as String, (s['name'] as String?) ?? 'Sitio'),
    ];
    final onDuty = mine
        .where((s) => (s['on_duty'] as List? ?? const []).isNotEmpty)
        .length;
    final returned = proposals.where((s) => s['status'] == 'returned').length;
    final pendingAlerts = mine.fold<int>(0, (a, s) => a + (((s['pending_alerts'] as num?) ?? 0).toInt()));

    Widget page(List<Widget> children) => LayoutBuilder(builder: (context, c) {
          final side = ((c.maxWidth - 640) / 2).clamp(16.0, double.infinity);
          return RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(side, 16, side, 150),
              children: children,
            ),
          );
        });

    final Widget body;
    // Sin sitios solo se queda sin contenido Inicio: Alertas y Más (Cerrar sesión) siguen a mano. El fallo lo dice la
    // franja de arriba, en las tres pestañas.
    if (sites == null && _tab == 0) {
      body = Center(
        child: _state.waiting ? const CircularProgressIndicator(color: AppColors.navy) : null,
      );
    } else if (_tab == 0) {
      body = page([
        _header(
            'Hola,',
            widget.profile.firstName,
            mine.isEmpty
                ? (_state.good ? 'Sin sitios asignados.' : 'Sitios: $kNoData')
                : '${mine.length} sitio${mine.length == 1 ? '' : 's'} · $onDuty con guarda de turno'),
        CompanyCodeLine(code: widget.profile.companyCode, companyId: widget.profile.companyId),
        const UnreadAlertsBanner(),
        const PushStatusBanner(),
        LoadScope(
          good: _state.good,
          child: mine.isEmpty
              ? const Panel(
                  child: EmptyState(Icons.place_outlined,
                      'Aún no tiene sitios asignados. Pida al administrador que se los asigne.'),
                )
              : SiteGrid(
                  sites: mine,
                  onOpen: _openSite,
                  photos: _photos,
                  canMarkSeen: true,
                  canMarkArrival: true,
                  onChanged: _load),
        ),
      ]);
    } else if (_tab == 1) {
      body = page([
        _header('Supervisión', 'Alertas', 'Se actualizan solas. Toque una para ver la conversación.'),
        const UnreadAlertsBanner(),
        SiteAlertsCard(
          key: _alerts,
          title: 'Alertas de mis sitios',
          onOpenSite: _openSite,
          onChanged: _load,
        ),
      ]);
    } else {
      body = page([
        _header('Supervisión', 'Más', null, const TestAlarmButton()),
        Panel(
          padding: EdgeInsets.zero,
          child: Column(children: [
            _moreRow(Icons.add_location_alt_rounded, 'Proponer sitio nuevo',
                _propose),
            if (withVisits.isNotEmpty) ...[
              const Divider(height: 1),
              _moreRow(Icons.manage_search_rounded, 'Historial de visitas',
                  () => openVisitHistory(context, sites: withVisits)),
            ],
            if (AppModules.on('monitoreo')) ...[
              const Divider(height: 1),
              _moreRow(Icons.support_agent_rounded, 'Cubrir monitoreo', _cover,
                  sub: 'Pida el código a la central de monitoreo o al administrador'),
            ],
          ]),
        ),
        if (proposals.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('Mis propuestas (${proposals.length})',
              style:
                  const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
          const SizedBox(height: 8),
          for (final s in proposals) _proposalTile(s),
        ],
        const SizedBox(height: 16),
        Panel(
          padding: EdgeInsets.zero,
          child: _moreRow(Icons.logout_rounded, 'Cerrar sesión',
              () => confirmSignOut(context)),
        ),
        const AppVersionText(),
      ]);
    }

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _touched = DateTime.now(),
      child: Scaffold(
      extendBody: true, // la barra de abajo flota sobre el contenido
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [AppColors.bg, AppColors.bgBottom]),
        ),
        child: SafeArea(
          bottom: false,
          child: Column(children: [
            const CoverActiveBanner(),
            if (_state.failed) StaleStrip(since: _state.at, onRetry: _load),
            Expanded(child: body),
          ]),
        ),
      ),
      bottomNavigationBar: AppNavBar(
        selected: _tab,
        onSelect: (i) => setState(() => _tab = i),
        // El supervisor también está en la calle: su SOS va donde el del guarda, a la izquierda de la barra.
        leading: const SosNavItem(role: AppRole.supervisor),
        items: [
          const AppNavItem(id: 0, icon: LineIcons.home, label: 'Inicio'),
          AppNavItem(
              id: 1,
              icon: LineIcons.bell,
              label: 'Alertas',
              badge: pendingAlerts),
          AppNavItem(
              id: 2, icon: LineIcons.more, label: 'Más', badge: returned),
        ],
      ),
    ));
  }
}
