import 'package:flutter/material.dart';

import '../../models/profile.dart';
import '../../push/native_alarm.dart' show TestAlarmButton;
import '../../push/notice_router.dart';
import '../../supabase.dart';
import '../../theme.dart';
import '../admin/admin_ui.dart' show EmptyState, Panel, Pill, toast, kOk;
import '../../panic/emergency_calls.dart' show callNumber;
import '../../panic/panic.dart' show PanicHost;
import '../monitor/monitor_home.dart';
import '../sites/site_alerts_card.dart';
import '../sites/site_data.dart';
import '../sites/site_detail.dart';
import '../sites/site_form.dart';
import '../sites/visit_history.dart';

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

  static String _hm(String? iso) {
    final d = DateTime.tryParse(iso ?? '')?.toLocal();
    if (d == null) return '';
    final t = '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    final now = DateTime.now();
    if (d.year == now.year && d.month == now.month && d.day == now.day) return t;
    return '${d.day}/${d.month} $t';
  }

  /// Algo que el supervisor debe mirar: alertas, sin guarda o sin números de emergencia.
  static int _trouble(Map<String, dynamic> s) {
    var n = 0;
    if (((s['pending_red'] as num?) ?? 0) > 0) n += 100;
    if (((s['pending_alerts'] as num?) ?? 0) > 0) n += 10;
    if ((s['on_duty'] as List? ?? const []).isEmpty && ((s['posts'] as num?) ?? 0) > 0) n += 5;
    final ps = (s['punctuality'] as Map?)?['status'];
    if (ps == 'missing') n += 50;
    if (ps == 'late') n += 3;
    if (s['missing_emergency'] != null) n += 1;
    return n;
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
  Widget _punctLine(Map p) {
    final who = (p['name'] as String?) ?? 'Guarda';
    final at = _hm(p['scheduled'] as String?);
    final late = (p['late_min'] as num?)?.toInt() ?? 0;
    final (IconData icon, Color color, String text) = switch (p['status']) {
      'on_time' => (Icons.schedule_rounded, kOk, '$who llegó a tiempo (turno de las $at)'),
      'late' => (Icons.running_with_errors_rounded, kOrange, '$who llegó $late min tarde (turno de las $at)'),
      'missing' => (Icons.error_rounded, AppColors.danger, '$who no ha iniciado su turno de las $at'),
      _ => (Icons.hourglass_top_rounded, AppColors.muted, 'Turno de $who a las $at: en tolerancia'),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(children: [
        Icon(icon, color: color, size: 18),
        const SizedBox(width: 6),
        Expanded(
          child: Text(text,
              style: TextStyle(color: color, fontSize: 13, fontWeight: FontWeight.w600),
              maxLines: 2,
              overflow: TextOverflow.ellipsis),
        ),
      ]),
    );
  }

  static String _dayHm(String? iso) {
    final d = DateTime.tryParse(iso ?? '')?.toLocal();
    if (d == null) return '';
    const days = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];
    final now = DateTime.now();
    final t = '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    final diff = DateTime(d.year, d.month, d.day).difference(DateTime(now.year, now.month, now.day)).inDays;
    if (diff == 0) return 'hoy a las $t';
    if (diff == 1) return 'mañana a las $t';
    if (diff == -1) return 'ayer a las $t';
    return '${days[d.weekday - 1]} ${d.day}/${d.month} a las $t';
  }

  static String _dur(Duration d) {
    if (d.isNegative) return '0 min';
    final h = d.inHours, m = d.inMinutes % 60;
    if (h >= 24) return '${h ~/ 24} d ${h % 24} h';
    return h > 0 ? '$h h $m min' : '$m min';
  }

  /// Detalle del guarda de turno: llegada, horas en el puesto, fin del turno y del bloque, relevo.
  void _guardSheet(Map<String, dynamic> g, String siteName) {
    final duty = (g['duty'] as Map?) ?? const {};
    final shift = duty['shift'] as Map?;
    final relief = duty['relief'] as Map?;
    final since = DateTime.tryParse((g['since'] as String?) ?? '')?.toLocal();
    Widget row(IconData i, String label, String value, {Color? color}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(i, color: color ?? AppColors.navy, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label, style: const TextStyle(color: AppColors.muted, fontSize: 13)),
                Text(value, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: color)),
              ]),
            ),
          ]),
        );
    String? arrival;
    Color? arrivalColor;
    if (shift != null) {
      final diff = (shift['diff_min'] as num?)?.toInt();
      final grace = (shift['grace'] as num?)?.toInt() ?? 0;
      if (shift['started_at'] == null) {
        arrival = 'No ha iniciado turno en la app (le tocaba ${_dayHm(shift['starts_at'] as String?)})';
        arrivalColor = AppColors.danger;
      } else if (diff! <= 0) {
        arrival = diff == 0 ? 'Llegó puntual' : 'Llegó ${-diff} min antes';
        arrivalColor = kOk;
      } else if (diff <= grace) {
        arrival = 'Llegó $diff min después (dentro de la tolerancia de $grace min)';
        arrivalColor = kOk;
      } else {
        arrival = 'Llegó $diff min tarde';
        arrivalColor = kOrange;
      }
    }
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text((g['name'] as String?) ?? 'Guarda', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            Text('$siteName · ${g['post'] ?? ''}', style: const TextStyle(color: AppColors.muted)),
            const SizedBox(height: 8),
            if (since != null)
              row(Icons.timer_outlined, 'En el puesto desde', '${_dayHm(g['since'] as String?)} · lleva ${_dur(DateTime.now().difference(since))}'),
            if (shift == null)
              row(Icons.event_busy_rounded, 'Turno programado',
                  'Sin turno cargado. Cárguelo en Turnos para saber si llegó a tiempo, cuándo termina y quién lo releva.',
                  color: kOrange)
            else ...[
              row(Icons.schedule_rounded, 'Llegada', arrival!, color: arrivalColor),
              row(Icons.event_rounded, 'Turno de hoy',
                  '${_dayHm(shift['starts_at'] as String?)} → ${_dayHm(shift['ends_at'] as String?)}'),
              if (((shift['block_days'] as num?) ?? 1) > 1)
                row(Icons.date_range_rounded, 'Termina su semana (${shift['block_days']} turnos seguidos)',
                    _dayHm(shift['block_end'] as String?)),
              if (relief != null)
                row(Icons.swap_horiz_rounded, 'Lo releva',
                    '${relief['name'] ?? 'Guarda'} · ${_dayHm(relief['starts_at'] as String?)}')
              else
                row(Icons.swap_horiz_rounded, 'Lo releva', 'Nadie programado todavía en Turnos', color: kOrange),
            ],
            const SizedBox(height: 12),
            Row(children: [
              if (g['phone'] != null)
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => callNumber(g['phone'] as String),
                    icon: const Icon(Icons.call_rounded),
                    label: const Text('Llamar al guarda'),
                  ),
                ),
              if (g['phone'] != null && relief?['phone'] != null) const SizedBox(width: 8),
              if (relief?['phone'] != null)
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => callNumber(relief!['phone'] as String),
                    icon: const Icon(Icons.call_rounded),
                    label: const Text('Llamar al relevo'),
                  ),
                ),
            ]),
            if (g['phone'] == null)
              const Text('Este guarda no tiene teléfono registrado.', style: TextStyle(color: AppColors.muted)),
          ]),
        ),
      ),
    );
  }

  Widget _siteTile(Map<String, dynamic> s) {
    final duty = [for (final x in (s['on_duty'] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];
    final posts = (s['posts'] as num?)?.toInt() ?? 0;
    final pend = (s['pending_alerts'] as num?)?.toInt() ?? 0;
    final red = (s['pending_red'] as num?)?.toInt() ?? 0;
    final missing = s['missing_emergency'] as String?;
    final inside = (s['inside'] as num?)?.toInt();
    final next = s['next_shift'] as Map?;
    final active = (s['active'] as bool?) ?? true;
    final punct = s['punctuality'] as Map?;
    final photos = s['photo_24h'] as Map?;
    final pDone = (photos?['done'] as num?)?.toInt() ?? 0;
    final pMiss = (photos?['missed'] as num?)?.toInt() ?? 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Panel(
        onTap: () => _openSite(s['id'] as String),
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(Icons.place_rounded, color: red > 0 ? AppColors.danger : AppColors.navy),
            const SizedBox(width: 10),
            Expanded(
              child: Text((s['name'] as String?) ?? 'Sitio',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            ),
            if (!active) const Pill('Inactivo', AppColors.muted),
            const Icon(Icons.chevron_right_rounded, color: AppColors.muted),
          ]),
          const SizedBox(height: 6),
          // Quién está de turno ahora, con llamada directa.
          if (posts == 0)
            const Text('Sin puestos configurados.', style: TextStyle(color: AppColors.muted))
          else if (duty.isEmpty)
            const Row(children: [
              Icon(Icons.person_off_rounded, color: kOrange, size: 20),
              SizedBox(width: 6),
              Expanded(
                child: Text('Sin guarda de turno registrado',
                    style: TextStyle(color: kOrange, fontWeight: FontWeight.w700)),
              ),
            ])
          else
            for (final g in duty)
              InkWell(
               borderRadius: BorderRadius.circular(8),
               onTap: () => _guardSheet(g, (s['name'] as String?) ?? 'Sitio'),
               child: Row(children: [
                const Icon(Icons.shield_rounded, color: kOk, size: 20),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${g['name'] ?? 'Guarda'}${posts > 1 ? ' · ${g['post'] ?? ''}' : ''} · desde ${_hm(g['since'] as String?)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (g['phone'] != null)
                  IconButton(
                    tooltip: 'Llamar al guarda',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.call_rounded, color: kOk),
                    onPressed: () => callNumber(g['phone'] as String),
                  ),
                const Icon(Icons.info_outline_rounded, color: AppColors.muted, size: 18),
              ]),
              ),
          if (punct != null) _punctLine(punct),
          if (next != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text('Próximo turno: ${next['name'] ?? 'Guarda'} a las ${_hm(next['starts_at'] as String?)}',
                  style: const TextStyle(color: AppColors.muted, fontSize: 13)),
            ),
          if (pend > 0 || missing != null || (inside ?? 0) > 0 || pDone + pMiss > 0) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              if (pend > 0) Pill('$pend alerta${pend == 1 ? '' : 's'} por atender', red > 0 ? AppColors.danger : kOrange),
              if (missing != null) Pill('Falta $missing', AppColors.danger),
              if (pDone + pMiss > 0)
                Pill('Reportes con foto 24 h: $pDone de ${pDone + pMiss}', pMiss > 0 ? kOrange : kOk),
              if ((inside ?? 0) > 0) Pill('$inside visita${inside == 1 ? '' : 's'} dentro', AppColors.navy),
            ]),
          ],
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sites = _sites;
    final proposals = (sites ?? const []).where((s) => s['status'] != 'approved').toList();
    final mine = (sites ?? const []).where((s) => s['status'] == 'approved').toList()
      ..sort((a, b) => _trouble(b).compareTo(_trouble(a)));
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
                        for (final s in mine) _siteTile(s),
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
