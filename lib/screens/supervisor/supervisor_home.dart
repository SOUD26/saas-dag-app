import 'package:flutter/material.dart';

import '../../models/profile.dart';
import '../../push/native_alarm.dart' show TestAlarmButton;
import '../../push/notice_router.dart';
import '../../supabase.dart';
import '../../theme.dart';
import '../admin/admin_ui.dart' show EmptyState, Panel, Pill, toast;
import '../../panic/panic.dart' show PanicHost;
import '../monitor/monitor_home.dart';
import '../sites/site_alerts_card.dart';
import '../sites/site_data.dart';
import '../sites/site_detail.dart';
import '../sites/site_form.dart';
import '../sites/visit_history.dart';
import 'site_board.dart';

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
  String? _error;
  final _alerts = GlobalKey<SiteAlertsCardState>();

  @override
  void initState() {
    super.initState();
    NoticeRouter.instance.start();
    NoticeRouter.instance.pending.addListener(_onNotice);
    _onNotice();
    _load();
  }

  @override
  void dispose() {
    NoticeRouter.instance.pending.removeListener(_onNotice);
    super.dispose();
  }

  /// Se tocó el aviso "El relevo no llegó": abre la ficha del sitio para responder.
  void _onNotice() {
    if (!mounted) return;
    final m = NoticeRouter.instance.take(NoticeRouter.isRelief);
    if (m == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) openSiteDetail(context, siteId: m['site_id']!, asAdmin: false, reload: _load);
    });
  }

  Future<void> _load() async {
    _alerts.currentState?.reload();
    try {
      final r = await supabase.rpc('supervisor_overview');
      if (!mounted) return;
      setState(() {
        _sites = [for (final x in (r as List)) Map<String, dynamic>.from(x as Map)];
        _error = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'No se pudieron cargar tus sitios. Revisa tu conexión.');
    }
  }

  void _openSite(String id) => openSiteDetail(context, siteId: id, asAdmin: false, reload: _load);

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
          decoration: const InputDecoration(labelText: 'Código de 8 caracteres'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Entrar')),
        ],
      ),
    );
    if (code == null || code.isEmpty || !mounted) return;
    try {
      final r = await supabase.rpc('monitor_code_redeem', params: {'p_code': code});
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
        toast(context, blocked ? 'Demasiados intentos. Espera 15 minutos.' : 'Código inválido o vencido.');
      }
    } catch (_) {
      if (mounted) toast(context, 'No se pudo usar el código. Revisa tu conexión.');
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
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text((s['name'] as String?) ?? 'Sitio', style: const TextStyle(fontWeight: FontWeight.w700)),
              if (status == 'returned' && (note ?? '').isNotEmpty)
                Text('Devuelto: $note',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: AppColors.danger, fontSize: 13)),
            ]),
          ),
          Pill(siteStatusLabel(status), siteStatusColor(status)),
        ]),
      ),
    );
  }

  /// Puntualidad del último turno programado (24 h): llegó a tiempo, tarde o no ha iniciado.
  @override
  Widget build(BuildContext context) {
    final sites = _sites;
    final proposals = (sites ?? const []).where((s) => s['status'] != 'approved').toList();
    final mine = (sites ?? const []).where((s) => s['status'] == 'approved').toList()
      ..sort((a, b) => SiteBoardTile.trouble(b).compareTo(SiteBoardTile.trouble(a)));
    final withVisits = [
      for (final s in mine)
        if (s['visitor_control'] == true) (s['id'] as String, (s['name'] as String?) ?? 'Sitio'),
    ];
    final onDuty = mine.where((s) => (s['on_duty'] as List? ?? const []).isNotEmpty).length;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppColors.navy,
        foregroundColor: Colors.white,
        title: const Text('Supervisión'),
        actions: [
          IconButton(
            tooltip: 'Cubrir monitoreo',
            icon: const Icon(Icons.support_agent_rounded),
            onPressed: _cover,
          ),
          const TestAlarmButton(),
          PopupMenuButton<String>(
            tooltip: 'Más',
            onSelected: (v) {
              switch (v) {
                case 'propose':
                  _propose();
                case 'visits':
                  openVisitHistory(context, sites: withVisits);
                case 'logout':
                  supabase.auth.signOut();
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'propose',
                child: ListTile(leading: Icon(Icons.add_location_alt_rounded), title: Text('Proponer sitio nuevo')),
              ),
              if (withVisits.isNotEmpty)
                const PopupMenuItem(
                  value: 'visits',
                  child: ListTile(leading: Icon(Icons.manage_search_rounded), title: Text('Historial de visitas')),
                ),
              const PopupMenuItem(
                value: 'logout',
                child: ListTile(leading: Icon(Icons.logout_rounded), title: Text('Cerrar sesión')),
              ),
            ],
          ),
        ],
      ),
      body: sites == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator(color: AppColors.navy)
                  : Padding(padding: const EdgeInsets.all(24), child: Text(_error!, textAlign: TextAlign.center)),
            )
          : LayoutBuilder(
              builder: (context, c) {
                final side = ((c.maxWidth - 760) / 2).clamp(16.0, double.infinity);
                return RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(side, 16, side, 32),
                    children: [
                      Text('Hola, ${widget.profile.firstName}',
                          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 2),
                      Text(
                        mine.isEmpty
                            ? 'Sin sitios asignados.'
                            : '${mine.length} sitio${mine.length == 1 ? '' : 's'} · $onDuty con guarda de turno',
                        style: const TextStyle(color: AppColors.muted),
                      ),
                      const SizedBox(height: 14),
                      SiteAlertsCard(
                        key: _alerts,
                        title: 'Por atender',
                        onOpenSite: _openSite,
                        onChanged: _load,
                      ),
                      Text('Mis sitios (${mine.length})',
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                      const SizedBox(height: 8),
                      if (mine.isEmpty)
                        const Panel(
                          child: EmptyState(
                            Icons.place_outlined,
                            'Aún no tienes sitios asignados. Pídele al administrador que te los asigne.',
                          ),
                        )
                      else
                        for (final s in mine) SiteBoardTile(site: s, onOpen: _openSite),
                      if (proposals.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text('Mis propuestas (${proposals.length})',
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                        const SizedBox(height: 8),
                        for (final s in proposals) _proposalTile(s),
                      ],
                    ],
                  ),
                );
              },
            ),
    );
  }
}
