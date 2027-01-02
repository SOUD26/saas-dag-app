import 'package:flutter/material.dart';

import '../../alerts/alert_about.dart';
import '../../alerts/alert_card.dart';
import '../../alerts/alert_return.dart';
import '../../alerts/alert_live.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../push/native_alarm.dart' show NativeAlarm;
import '../../supabase.dart';
import '../../theme.dart';
import '../../util/time_text.dart';
import '../../widgets/app_sheet.dart';
import '../../widgets/load_state.dart';
import '../sites/alert_attend.dart' show TakePhase;
import '../sites/alert_chat.dart';
import '../sites/alert_history.dart';
import '../sites/case_panel.dart';
import '../sites/site_data.dart' show kOrange, sevColor, sevHint, sevLabel;
import '../../alerts/coalesced_loader.dart';
import 'admin_data.dart';
import 'admin_parts.dart' show asksAgain;
import 'admin_sheets.dart' show Reload;
import 'admin_ui.dart';
import 'cover_now.dart';
import 'justifications_view.dart';
import 'relief_contacts.dart';

IconData _sourceIcon(String s) {
  switch (s) {
    case 'handover':
      return Icons.inventory_2_rounded;
    case 'round':
      return Icons.qr_code_2_rounded;
    case 'panic':
      return Icons.warning_rounded;
    case 'verification':
      return Icons.how_to_reg_rounded;
    case 'photo':
    case 'photo_gap':
      return Icons.photo_camera_rounded;
  }
  return Icons.flag_rounded;
}

/// Fila de alerta (panel y bandeja). El color dice qué tan urgente es.
class AlertTile extends StatelessWidget {
  const AlertTile({super.key, required this.d, required this.a, required this.reload});
  final AdminData d;
  final AAlert a;
  final Reload reload;

  @override
  Widget build(BuildContext context) {
    // Se vuelve a pintar sola cuando llega o se lee un mensaje del guarda.
    return ValueListenableBuilder<List<UnreadChat>>(
      valueListenable: AlertLive.instance.unread,
      builder: (context, _, __) => _tile(context, AlertLive.instance.unreadOf(a.id)),
    );
  }

  Widget _tile(BuildContext context, int unread) {
    final say = _say(a, a.card, escalated: a.escalated);
    final color = say.color;
    // Reincidente solo se marca en casos abiertos: en uno ya cerrado no hay nada que accionar.
    final repeat = a.pending && a.guardId != null && d.repeatGuards.contains(a.guardId);
    final tag = _tagOf(a);
    final firstLine = (a.detail ?? '').split('\n').first;
    // Etiquetas del caso. En pantalla angosta van debajo del texto, no en una columna al lado (#46).
    final unreadBadge = unread > 0
        ? Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(color: AppColors.danger, borderRadius: BorderRadius.circular(12)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.chat_bubble_rounded, color: Colors.white, size: 14),
              const SizedBox(width: 4),
              Text(unread == 1 ? 'Mensaje nuevo' : '$unread nuevos',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12)),
            ]),
          )
        : null;
    final badges = <Widget>[
      if (unreadBadge != null) unreadBadge,
      if (a.pending) ...[
        Pill(say.label, color),
        if (tag != null && tag != say.label) Pill(tag, a.urgent ? AppColors.danger : color),
      ] else
        Pill(closedLabel(a.caseOutcome, a.closedRole),
            a.caseOutcome == 'fault' ? AppColors.danger : AppColors.muted),
      if (repeat) const Pill('Reincidente', AppColors.danger),
    ];
    final narrow = MediaQuery.sizeOf(context).width < 600;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Panel(
        breathing: a.pending && !a.backAlone && a.shownSeverity == 'red' && unread == 0,
        onTap: () => showAlertSheet(context, d, a, reload),
        padding: EdgeInsets.zero,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(width: 6, color: a.pending ? color : AppColors.line),
              const SizedBox(width: 10),
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Icon(_sourceIcon(a.source), color: a.pending ? color : AppColors.muted),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_titleOf(a), style: const TextStyle(fontWeight: FontWeight.w700)),
                      if (a.ret != null) ReturnVerdictLine(a.ret!),
                      const SizedBox(height: 2),
                      Text(
                        [
                          if (a.guardId != null || a.relatedGuardId != null) d.guardName(a.guardId ?? a.relatedGuardId),
                          if (a.siteId != null) d.siteName(a.siteId),
                          a.card.sinceText(a.createdAt),
                        ].join(' · '),
                        style: const TextStyle(color: AppColors.muted, fontSize: 13),
                      ),
                      if (a.pending && a.card.quiet != null) Text(a.card.quiet!, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                      if (a.take != null)
                        Text(a.take!.line, style: const TextStyle(color: AppColors.ink, fontSize: 13, fontWeight: FontWeight.w700)),
                      if (a.repeatCount > 0)
                        Text('Se repitió ${a.repeatCount} ${a.repeatCount == 1 ? 'vez' : 'veces'}',
                            style: const TextStyle(color: AppColors.danger, fontSize: 12, fontWeight: FontWeight.w700)),
                      if (a.ret == null && firstLine.isNotEmpty)
                        Text(firstLine, style: const TextStyle(fontSize: 13), maxLines: 2, overflow: TextOverflow.ellipsis),
                      if (narrow && badges.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Wrap(spacing: 6, runSpacing: 4, children: badges),
                      ],
                    ],
                  ),
                ),
              ),
              if (!narrow) ...[
                const SizedBox(width: 8),
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 12, 12, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (var i = 0; i < badges.length; i++) ...[
                        if (i > 0) const SizedBox(height: 6),
                        badges[i],
                      ],
                    ],
                  ),
                ),
              ] else
                const SizedBox(width: 12),
            ],
          ),
        ),
      ),
    );
  }
}

/// Tipo de alerta para el filtro: el título sin la parte variable (nombre, hora).
String alertType(AAlert a) => alertTypeOfTitle(a.title);

/// "#331 · Sin señales del guarda · 19 min": con la duración si la señal ya volvió.
String _titleOf(AAlert a) =>
    '${a.caseNo != null ? '#${a.caseNo} · ' : ''}${a.card.title(a.title)}${a.ret == null ? '' : ' · ${a.ret!.duration}'}';

/// Subió sola porque nadie la atendió (y no porque el resultado lo tenga que decidir una persona).
bool _autoByNobody(AAlert a) => a.escalatedAuto && a.ret?.needsPerson != true;

/// Etiqueta, color y frase de una alerta abierta. Salen del grupo que contestó el servidor: fila, tarjeta y ficha dicen lo mismo.
({String label, Color color, String hint}) _say(AAlert a, AlertCard card, {required bool escalated}) {
  final level = card.level(a.severity);
  final color = sevColor(level);
  final take = a.take;
  if (a.motor == null && take != null) return (label: take.label, color: take.color, hint: take.line); // motor apagado: la regla de siempre
  switch (card.group(severity: a.severity, escalated: escalated)) {
    case AlertGroup.backAlone:
      return (label: 'Volvió sola', color: color, hint: 'La señal ya volvió. No sigue subiendo mientras el guarda contesta.');
    case AlertGroup.toDecide:
      return (label: 'Por decidir', color: color, hint: card.fault.hint);
    case AlertGroup.inProgress:
      return (label: take?.label ?? 'En curso', color: color, hint: take?.line ?? 'Alguien ya la atiende.');
    case AlertGroup.actNow:
      if (take != null && !take.valid && take.phase != TakePhase.covered) return (label: take.label, color: color, hint: take.line);
      if (escalated) return (label: 'Urgente', color: AppColors.danger, hint: 'Te la pasaron: actuar ya.');
      return (label: sevLabel(level), color: color, hint: sevHint(level));
    case AlertGroup.today:
    case AlertGroup.whenPossible:
      return (label: sevLabel(level), color: color, hint: sevHint(level));
  }
}

/// Marca corta al lado de la fila. "Sin responder" y "Pasada a ti" solo si de verdad está esperando al administrador.
String? _tagOf(AAlert a) => switch (a.group) {
      AlertGroup.toDecide => 'Por decidir',
      AlertGroup.inProgress => 'En curso',
      AlertGroup.backAlone => null,
      _ when a.escalated => _autoByNobody(a) ? 'Sin responder' : 'Pasada a ti',
      _ => a.reviewPending ? 'Por revisar' : null,
    };

String _ago(DateTime t) => agoFrom(t);

/// Fila compacta de la lista "Por atender": tipo, sitio y hace cuánto.
class _AlertRow extends StatelessWidget {
  const _AlertRow({required this.d, required this.a, required this.reload});
  final AdminData d;
  final AAlert a;
  final Reload reload;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<UnreadChat>>(
      valueListenable: AlertLive.instance.unread,
      builder: (context, _, __) {
        final unread = AlertLive.instance.unreadOf(a.id);
        final color = a.pending ? sevColor(a.shownSeverity) : AppColors.muted;
        final who = a.guardId != null || a.relatedGuardId != null ? d.guardName(a.guardId ?? a.relatedGuardId) : null;
        final tag = !a.pending
            ? (a.caseOutcome == 'fault' ? 'Falta' : 'Cerrada')
            : _tagOf(a);
        return Card(
          margin: const EdgeInsets.only(bottom: 6),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => showAlertSheet(context, d, a, reload),
            child: IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Container(width: 5, color: color),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Icon(_sourceIcon(a.source), color: color, size: 22),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(_titleOf(a),
                          maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                      if (a.ret != null) ReturnVerdictLine(a.ret!),
                      Text(
                        [_ago(a.since), if (a.siteId != null) d.siteName(a.siteId), if (who != null) who].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: AppColors.muted, fontSize: 12.5),
                      ),
                      if (a.card.quiet != null)
                        Text(a.card.quiet!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: AppColors.ink, fontSize: 12.5, fontWeight: FontWeight.w700)),
                      if (a.take != null)
                        Text(a.take!.line,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: AppColors.ink, fontSize: 12.5, fontWeight: FontWeight.w700)),
                    ]),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 8, 10, 8),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                    if (unread > 0)
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.chat_bubble_rounded, color: AppColors.danger, size: 14),
                        const SizedBox(width: 3),
                        Text('$unread', style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.w700, fontSize: 12)),
                      ]),
                    if (a.repeatCount > 0)
                      Text('×${a.repeatCount + 1}', style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.w800, fontSize: 12)),
                    if (tag != null) Text(tag, style: TextStyle(color: a.pending ? (a.urgent ? AppColors.danger : color) : AppColors.muted, fontSize: 12, fontWeight: FontWeight.w700)),
                  ]),
                ),
              ]),
            ),
          ),
        );
      },
    );
  }
}

/// Alertas: solo lo que hay que atender, en lista. Fechas y casos cerrados viven en Expedientes.
class AlertsView extends StatefulWidget {
  const AlertsView({
    super.key,
    required this.d,
    required this.filter,
    required this.onFilter,
    required this.reload,
    required this.refreshAll,
  });

  final AdminData d;
  final String filter; // pending | escalated | review | red | orange | yellow | repeat | audit
  final ValueChanged<String> onFilter;
  final Reload reload, refreshAll;

  @override
  State<AlertsView> createState() => _AlertsViewState();
}

class _AlertsViewState extends State<AlertsView> {
  final _q = TextEditingController();
  String? _type;
  // Pestaña elegida a mano: 0 Por atender, 1 Pasadas a ti, 2 Justificaciones. Sin elegir, la manda el filtro.
  int? _forced;
  List<Justification>? _just;
  final LoadState _justState = LoadState();

  @override
  void initState() {
    super.initState();
    _loadJust();
  }

  @override
  void didUpdateWidget(covariant AlertsView old) {
    super.didUpdateWidget(old);
    if (old.filter != widget.filter) _forced = null;
    if (asksAgain(AdminPart.justifications, old.d, widget.d, failed: _justState.failed)) _loadJust();
  }

  /// Una a la vez: si le toca otra mientras espera, sale al contestar.
  late final _justLoads = CoalescedLoader((turn) async {
    final r = await loadPart(loadJustifications());
    if (!turn.current) return true;
    setState(() {
      _just = r.ok ? r.or(const []) : _just;
      r.mark(_justState);
    });
    return r.ok;
  });

  Future<void> _loadJust() => _justLoads.load();

  @override
  void dispose() {
    _justLoads.dispose();
    _q.dispose();
    super.dispose();
  }

  Future<void> _pickType(List<AAlert> base) async {
    final counts = <String, int>{};
    for (final a in base) {
      counts[alertType(a)] = (counts[alertType(a)] ?? 0) + 1;
    }
    final names = counts.keys.toList()..sort((x, y) => counts[y]!.compareTo(counts[x]!));
    final good = LoadScope.of(context);
    final r = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.white,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 640),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.7),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(8), children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 6),
              child: Text('Tipo de alerta', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
            ),
            if (names.isEmpty)
              LoadScope(good: good, child: const Padding(padding: EdgeInsets.all(16), child: NoneText('No hay alertas por atender.'))),
            ListTile(
              title: const Text('Todos los tipos'),
              trailing: Text(countText(base.length, good: good), style: const TextStyle(fontWeight: FontWeight.w800)),
              selected: _type == null,
              onTap: () => Navigator.pop(context, ''),
            ),
            for (final n in names)
              ListTile(
                title: Text(n),
                trailing: Text('${counts[n]}', style: const TextStyle(fontWeight: FontWeight.w800)),
                selected: _type == n,
                onTap: () => Navigator.pop(context, n),
              ),
          ]),
        ),
      ),
    );
    if (r != null) setState(() => _type = r.isEmpty ? null : r);
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.d;
    final filter = widget.filter;
    final good = LoadScope.of(context);
    final repeat = d.repeatGuards;
    final pending = d.pendingAlerts;
    int count(String s) => pending.where((a) => a.shownSeverity == s && !a.backAlone).length;
    final escalated = pending.where((a) => a.escalated).toList();
    final review = pending.where((a) => a.reviewPending).toList();
    final audit = d.alerts.where((a) => !a.pending && a.closedRole != null && a.closedRole != 'admin' && a.closedRole != 'system').toList();
    final urgent = pending.where((a) => a.counts && a.urgent).length;
    final tab = _forced ?? (filter == 'escalated' ? 1 : 0);
    final justPending = (_just ?? const <Justification>[]).where((j) => j.toReview).length;

    void goTab(int t) {
      setState(() => _forced = t);
      if (t == 0 && filter == 'escalated') widget.onFilter('pending');
      if (t == 1) widget.onFilter('escalated');
    }

    final tabs = Row(children: [
      Expanded(child: _TabBtn(value: countText(d.alertBadge, good: good), label: 'Por atender', selected: tab == 0, alert: urgent > 0, onTap: () => goTab(0))),
      const SizedBox(width: 6),
      Expanded(child: _TabBtn(value: countText(escalated.length, good: good), label: 'Pasadas a ti', selected: tab == 1, alert: escalated.any((a) => a.urgent), onTap: () => goTab(1))),
      const SizedBox(width: 6),
      Expanded(child: _TabBtn(value: _just == null ? (_justState.failed ? kNoData : '·') : countText(justPending, good: _justState.good), label: 'Justificaciones', selected: tab == 2, alert: false, onTap: () => goTab(2))),
      const SizedBox(width: 6),
      Expanded(
        child: _TabBtn(
          icon: Icons.folder_copy_rounded,
          label: 'Expedientes',
          selected: false,
          alert: false,
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AlertHistoryPage(title: 'Expedientes'))),
        ),
      ),
    ]);

    if (tab == 2) {
      return AdminPage(
        onRefresh: widget.refreshAll,
        children: [
          tabs,
          const SizedBox(height: 12),
          JustificationsView(items: _just, load: _justState, onRetry: _loadJust, onChanged: widget.reload),
        ],
      );
    }

    List<AAlert> base;
    switch (filter) {
      case 'escalated':
        base = escalated;
        break;
      case 'review':
        base = review;
        break;
      case 'audit':
        base = audit;
        break;
      case 'red':
      case 'orange':
      case 'yellow':
        base = pending.where((a) => a.shownSeverity == filter && !a.backAlone).toList();
        break;
      case 'repeat':
        base = d.alerts
            .where((a) => a.guardId != null && (repeat.contains(a.guardId) || d.repeatInFollowUp.contains(a.guardId)))
            .toList();
        break;
      default:
        base = List.of(pending);
    }
    // Lo que urge ahora primero; dentro, lo que le pasaron al admin, luego rojas, naranjas, amarillas y, a igual nivel, la más vieja primero.
    if (filter != 'repeat' && filter != 'audit') {
      base.sort((a, b) {
        if (a.urgent != b.urgent) return a.urgent ? -1 : 1;
        if (a.escalated != b.escalated) return a.escalated ? -1 : 1;
        final r = b.rank.compareTo(a.rank);
        return r != 0 ? r : a.createdAt.compareTo(b.createdAt);
      });
    }
    final q = _q.text.trim().toLowerCase();
    bool matches(AAlert a) {
      if (_type != null && alertType(a) != _type) return false;
      if (q.isEmpty) return true;
      final hay = [
        a.card.title(a.title),
        a.caseNo != null ? '#${a.caseNo}' : '',
        if (a.siteId != null) d.siteName(a.siteId),
        if (a.guardId != null || a.relatedGuardId != null) d.guardName(a.guardId ?? a.relatedGuardId),
      ].join(' ').toLowerCase();
      return hay.contains(q);
    }

    final list = base.where(matches).toList();
    final chips = <String, String>{
      'pending': 'Todas',
      'red': 'Rojas (${countText(count('red'), good: good)})',
      'orange': 'Naranjas (${countText(count('orange'), good: good)})',
      'yellow': 'Amarillas (${countText(count('yellow'), good: good)})',
      'review': 'Por revisar (${countText(review.length, good: good)})',
      'repeat': 'Reincidentes',
      'audit': 'Cerradas por supervisor o monitoreo (${audit.length})',
    };
    // Con urgencia a la vista: cada alerta cae en un solo grupo, el que dice el servidor, con su encabezado.
    final grouped = filter != 'repeat' && filter != 'audit';
    List<AAlert> inGroup(AlertGroup g) => [for (final a in list) if (a.group == g) a];
    final groups = <(String, String, Color, List<AAlert>)>[
      ('Urgente · actuar ya', 'Rojas y las que te pasaron', AppColors.danger, inGroup(AlertGroup.actNow)),
      ('Para hoy', 'Naranjas: revisar hoy', kOrange, inGroup(AlertGroup.today)),
      (kDecideTitle, inGroup(AlertGroup.toDecide).firstOrNull?.card.fault.hint ?? '', kOrange, inGroup(AlertGroup.toDecide)),
      (kInProgressTitle, kInProgressHint, AppColors.muted, inGroup(AlertGroup.inProgress)),
      (kBackAloneTitle, 'No suman hasta que venza su plazo', AppColors.muted, inGroup(AlertGroup.backAlone)),
      ('Cuando puedas', 'Amarillas: sin prisa', AppColors.muted, inGroup(AlertGroup.whenPossible)),
    ];

    return AdminPage(
      onRefresh: widget.refreshAll,
      children: [
        tabs,
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: TextField(
              controller: _q,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                isDense: true,
                hintText: 'Buscar',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _q.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Borrar búsqueda',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => setState(_q.clear),
                      ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: () => _pickType(base),
            icon: const Icon(Icons.filter_list_rounded, size: 18),
            label: Text(_type ?? 'Tipo', overflow: TextOverflow.ellipsis),
          ),
          if (_type != null)
            IconButton(tooltip: 'Quitar el tipo', onPressed: () => setState(() => _type = null), icon: const Icon(Icons.close_rounded)),
        ]),
        if (tab == 0) ...[
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final e in chips.entries)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(e.value),
                    selected: filter == e.key || (e.key == 'pending' && filter == 'escalated'),
                    onSelected: (_) => widget.onFilter(e.key),
                  ),
                ),
            ]),
          ),
        ],
        const SizedBox(height: 10),
        if (filter == 'repeat') _RepeatGuardsCard(d: d, reload: widget.reload),
        if (base.isEmpty && (filter == 'pending' || !good))
          const AllGood('Nada por atender. Todo cerrado.')
        else if (base.isEmpty && filter == 'escalated')
          const AllGood('Nada te han pasado. Todo en orden.')
        else if (list.isEmpty)
          const EmptyState(
            Icons.flag_outlined,
            'No hay alertas con este filtro.',
          )
        else if (grouped)
          for (final g in groups)
            if (g.$4.isNotEmpty) ...[
              _GroupHead(title: g.$1, hint: g.$2, color: g.$3, n: g.$4.length),
              for (final a in g.$4) _AlertRow(d: d, a: a, reload: widget.reload),
              const SizedBox(height: 8),
            ]
          else
            const SizedBox.shrink()
        else
          for (final a in list) _AlertRow(d: d, a: a, reload: widget.reload),
      ],
    );
  }
}

/// Botón de pestaña de la pantalla de alertas: número grande y nombre. El número va en color solo si hay urgencia.
class _TabBtn extends StatelessWidget {
  const _TabBtn({this.value, this.icon, required this.label, required this.selected, required this.alert, required this.onTap});
  final String? value;
  final IconData? icon;
  final String label;
  final bool selected;
  final bool alert;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Colors.white : AppColors.ink;
    return Material(
      color: selected ? AppColors.navy : Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 64),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: selected ? AppColors.navy : AppColors.line),
          ),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            if (icon != null)
              Icon(icon, size: 22, color: fg)
            else
              Text(value ?? '',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 22, color: alert && !selected ? AppColors.danger : fg)),
            // Una sola línea que se encoge si falta ancho: nunca se parte a media palabra.
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(label,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 11.5, color: fg)),
            ),
          ]),
        ),
      ),
    );
  }
}

class _GroupHead extends StatelessWidget {
  const _GroupHead({required this.title, required this.hint, required this.color, required this.n});
  final String title;
  final String hint;
  final Color color;
  final int n;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 8, 2, 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 8),
        Expanded(
          child: Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text('$title ($n)', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: color == AppColors.muted ? AppColors.ink : color)),
            Text(hint, style: const TextStyle(color: AppColors.muted, fontSize: 12.5)),
          ]),
        ),
      ]),
    );
  }
}

/// Detalle de una alerta y su revisión (solo el administrador revisa).
Future<void> showAlertSheet(BuildContext context, AdminData d, AAlert a, Reload reload) {
  return showAppSheet<void>(context, builder: (_) => _AlertSheet(d: d, a: a, reload: reload));
}

class _AlertSheet extends StatefulWidget {
  const _AlertSheet({required this.d, required this.a, required this.reload});
  final AdminData d;
  final AAlert a;
  final Reload reload;

  @override
  State<_AlertSheet> createState() => _AlertSheetState();
}

class _AlertSheetState extends State<_AlertSheet> {
  // La hoja se abre con lo que tenía la lista y se pone al día con lo que lee el expediente: si no, seguía
  // naranja ("Revisar hoy") mientras el supervisor ya la veía en pausa.
  late AlertReturn? _ret = widget.a.ret;
  late String _state = widget.a.caseState;
  late AlertCard _card = widget.a.card;

  @override
  void initState() {
    super.initState();
    NativeAlarm.seen(widget.a.id);
  }

  Widget _row(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 110, child: Text(k, style: const TextStyle(color: AppColors.muted, fontSize: 13))),
            Expanded(child: Text(v, style: const TextStyle(fontWeight: FontWeight.w600))),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final a = widget.a;
    final d = widget.d;
    // La ficha dice lo mismo que la lista: cerrado = solo "Cerrado" (#15); pasada al admin = urgente (#14).
    final closed = _state == 'closed' || a.reviewedAt != null;
    final say = _say(a, _card, escalated: _state == 'escalated');
    final color = closed ? AppColors.muted : say.color;
    final label = closed ? 'Cerrado' : say.label;
    final hint = closed
        ? (a.reviewPending
            ? 'Caso cerrado. Solo falta que revises la consecuencia.'
            : 'Caso cerrado. Queda en el historial.')
        : say.hint;
    final title = _card.title(a.title);
    // Qué pasó lo dice el servidor; hasta que el expediente lo traiga, no se supone nada.
    final postEmpty = a.source == 'relief' && _card.kind == 'puesto_sin_guarda';
    final isIdle = _card.kind == 'supervisor_sin_actividad';
    final isCoverLate = _card.kind == 'quien_cubria_no_llego';
    AAlert? related;
    if (a.relatedAlertId != null) {
      for (final x in d.alerts) {
        if (x.id == a.relatedAlertId) related = x;
      }
    }
    AVerif? verif;
    if (a.source == 'verification') {
      for (final v in d.verifs) {
        if (v.id == a.sourceId) verif = v;
      }
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(_sourceIcon(a.source), color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Text(_ret == null ? title : '$title · ${_ret!.duration}',
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
              ),
              Pill(label, color),
            ],
          ),
          const SizedBox(height: 4),
          if (_ret == null) Text(hint, style: TextStyle(color: color, fontWeight: FontWeight.w600)) else AlertReturnCard(info: _ret!),
          const SizedBox(height: 12),
          if (a.take != null && !closed)
            CoverNowBlock(alertId: a.id, take: a.take!, sender: a.sentBy, shiftId: a.coverShift, onChanged: () => widget.reload()),
          if (isIdle) ...[
            _row('Supervisor', d.guardName(a.relatedGuardId)),
          ] else ...[
            if (a.guardId != null)
              _row(a.source == 'handover' ? 'Lo reportó' : (isCoverLate ? 'Dijo que cubría' : 'Guarda'), d.guardName(a.guardId)),
            if (a.relatedGuardId != null)
              _row(a.source == 'handover' ? 'Turno anterior' : (isCoverLate ? 'Turno de' : 'Relacionado'), d.guardName(a.relatedGuardId)),
          ],
          if (a.siteId != null) _row('Sitio', d.siteName(a.siteId)),
          _row('Cuándo', _card.sinceText(a.createdAt)),
          if (a.repeatCount > 0)
            _row('Repeticiones', 'Se repitió ${a.repeatCount} ${a.repeatCount == 1 ? 'vez' : 'veces'} (no se abrió otro número de caso)'),
          if (related != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, 36)),
                  onPressed: () {
                    final nav = Navigator.of(context);
                    nav.pop();
                    showAlertSheet(nav.context, d, related!, widget.reload);
                  },
                  icon: const Icon(Icons.link_rounded, size: 18),
                  label: Text('Ver el caso${related.caseNo != null ? ' #${related.caseNo}' : ''}: ${related.card.title(related.title)}'),
                ),
              ),
            ),
          if (verif?.distance != null) _row('Distancia', '${verif!.distance!.round()} m del sitio'),
          if (verif?.score != null) _row('Parecido', '${(verif!.score! * 100).round()} %'),
          if (postEmpty && a.reviewedAt == null) ...[
            const SizedBox(height: 14),
            ReliefContacts(
                covering: a.take != null && a.take!.covered,
                alertId: a.id, title: title, site: d.siteName(a.siteId), onChanged: () => widget.reload()),
          ],
          if (alertAboutPerson(guardId: a.guardId, source: a.source)) ...[
            const SizedBox(height: 14),
            Builder(builder: (ctx) {
              final unread = AlertLive.instance.unreadOf(a.id);
              final leaving = postEmpty && a.relatedGuardId == null;
              final who = d.guardName(a.guardId);
              final label = unread > 0
                  ? 'Abrir la conversación ($unread nuevo${unread == 1 ? '' : 's'})'
                  : (leaving
                      ? 'Conversación con el guarda que entregó ($who)'
                      : a.guardId == null
                          ? 'Abrir la conversación del caso'
                          : 'Abrir la conversación con el guarda');
              void open() => openAlertChat(ctx, a.id,
                  title: title, site: a.siteId == null ? null : d.siteName(a.siteId), onChanged: () => widget.reload());
              final danger = unread > 0 ? AppColors.danger : null;
              // Si el guarda ya entregó y se fue, la conversación con él es secundaria.
              return leaving
                  ? OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 48), foregroundColor: danger),
                      onPressed: open,
                      icon: const Icon(Icons.forum_outlined),
                      label: Text(label))
                  : FilledButton.icon(
                      style: FilledButton.styleFrom(minimumSize: const Size(0, 52), backgroundColor: danger),
                      onPressed: open,
                      icon: const Icon(Icons.forum_rounded),
                      label: Text(label));
            }),
          ],
          if (a.source == 'handover') ...[
            const SizedBox(height: 10),
            const Text(
              'En un relevo que no cuadra, el que recibió sin reclamar queda como responsable. '
              'Decide con el supervisor quién responde.',
              style: TextStyle(color: AppColors.muted, fontSize: 13),
            ),
          ],
          const SizedBox(height: 14),
          CasePanel(
              alertId: a.id,
              onReturn: (r, state, card) {
                if (!mounted) return;
                setState(() {
                  _ret = r;
                  _state = state;
                  _card = card;
                });
              },
              onChanged: () => widget.reload()),
        ],
      ),
    );
  }
}


/// Guardas reincidentes con la acción que los cierra: "Revisado / plan de acción" (nota y fecha).
/// Dejan de estar en rojo hasta que haya una falta nueva.
class _RepeatGuardsCard extends StatelessWidget {
  const _RepeatGuardsCard({required this.d, required this.reload});
  final AdminData d;
  final Reload reload;

  Future<void> _review(BuildContext context, String guardId) async {
    final ctl = TextEditingController();
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Revisado · ${d.guardName(guardId)}'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Anote el plan de acción (llamado de atención, capacitación, cambio de puesto…). '
              'Queda con su nombre y fecha. Vuelve a aparecer en rojo solo si hay una falta nueva.'),
          const SizedBox(height: 10),
          TextField(
            controller: ctl,
            autofocus: true,
            minLines: 2,
            maxLines: 5,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(hintText: 'Plan de acción'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Guardar')),
        ],
      ),
    );
    final note = ctl.text.trim();
    ctl.dispose();
    if (go != true || !context.mounted) return;
    if (note.length < 3) {
      toast(context, 'Escriba el plan de acción (mínimo 3 letras).');
      return;
    }
    try {
      await supabase.rpc('review_repeat_guard', params: {'p_guard': guardId, 'p_note': note});
      if (context.mounted) toast(context, 'Revisado. Queda en seguimiento.');
      await reload();
    } on PostgrestException catch (e) {
      if (context.mounted) toast(context, e.message);
    } catch (_) {
      if (context.mounted) toast(context, 'No se guardó. Revise su conexión.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final open = d.repeatGuards.toList();
    final follow = d.repeatInFollowUp.toList();
    if (open.isEmpty && follow.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Guardas reincidentes', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          const SizedBox(height: 4),
          const Text('Revise las alertas de abajo y anote qué se hará. Con eso deja de estar en rojo.',
              style: TextStyle(color: AppColors.muted, fontSize: 13)),
          for (final g in open) ...[
            const Divider(height: 22),
            Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(d.guardName(g), style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(
                      d.repeatReviews.containsKey(g)
                          ? '${d.flagsSinceReview(g)} falta(s) nueva(s) después de su revisión'
                          : '${d.flagsSinceReview(g)} faltas en 7 días',
                      style: const TextStyle(color: AppColors.danger, fontSize: 13)),
                ]),
              ),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: () => _review(context, g),
                child: const Text('Revisado / plan'),
              ),
            ]),
          ],
          for (final g in follow) ...[
            const Divider(height: 22),
            Text('${d.guardName(g)} · en seguimiento', style: const TextStyle(fontWeight: FontWeight.w700)),
            Text(
                'Revisado ${fmtWhen(d.repeatReviews[g]!.at)}${d.repeatReviews[g]!.by == null ? '' : ' por ${d.repeatReviews[g]!.by}'}: ${d.repeatReviews[g]!.note}',
                style: const TextStyle(color: AppColors.muted, fontSize: 13)),
          ],
        ]),
      ),
    );
  }
}
