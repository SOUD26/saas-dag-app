import 'package:flutter/material.dart';

import '../../alerts/alert_live.dart';
import '../../theme.dart';
import '../sites/alert_chat.dart';
import '../sites/alert_history.dart';
import '../sites/case_panel.dart';
import '../sites/site_data.dart' show sevColor, sevHint, sevLabel;
import 'admin_data.dart';
import 'admin_sheets.dart' show Reload;
import 'admin_ui.dart';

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
    final color = sevColor(a.severity);
    final repeat = a.guardId != null && d.repeatGuards.contains(a.guardId);
    final firstLine = (a.detail ?? '').split('\n').first;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Panel(
        breathing: a.pending && a.severity == 'red' && unread == 0,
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
                      Text(a.title, style: const TextStyle(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(
                        '${d.guardName(a.guardId)} · ${d.siteName(a.siteId)} · ${fmtWhen(a.createdAt)}',
                        style: const TextStyle(color: AppColors.muted, fontSize: 13),
                      ),
                      if (firstLine.isNotEmpty)
                        Text(firstLine, style: const TextStyle(fontSize: 13), maxLines: 2, overflow: TextOverflow.ellipsis),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 12, 12, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (unread > 0)
                      Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(color: AppColors.danger, borderRadius: BorderRadius.circular(12)),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          const Icon(Icons.chat_bubble_rounded, color: Colors.white, size: 14),
                          const SizedBox(width: 4),
                          Text(unread == 1 ? 'Mensaje nuevo' : '$unread nuevos',
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 12)),
                        ]),
                      ),
                    if (a.pending) ...[
                      Pill(sevLabel(a.severity), color),
                      if (a.escalated) ...[
                        const SizedBox(height: 6),
                        Pill(a.escalatedAuto ? 'Escalada sola' : 'Pasada a ti', AppColors.danger),
                      ] else if (a.reviewPending) ...[
                        const SizedBox(height: 6),
                        Pill('Por revisar', AppColors.warn),
                      ],
                    ] else
                      Pill(a.caseOutcome == 'fault' ? 'Falta del guarda' : 'Justificada',
                          a.caseOutcome == 'fault' ? AppColors.danger : AppColors.muted),
                    if (repeat) ...[
                      const SizedBox(height: 6),
                      const Pill('Reincidente', AppColors.danger),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bandeja de alertas · últimos 7 días.
class AlertsView extends StatelessWidget {
  const AlertsView({
    super.key,
    required this.d,
    required this.filter,
    required this.onFilter,
    required this.reload,
  });

  final AdminData d;
  final String filter; // pending | escalated | review | red | orange | yellow | repeat | audit | reviewed | all
  final ValueChanged<String> onFilter;
  final Reload reload;

  @override
  Widget build(BuildContext context) {
    final repeat = d.repeatGuards;
    final pending = d.pendingAlerts;
    int count(String s) => pending.where((a) => a.severity == s).length;
    final List<AAlert> list;
    final escalated = pending.where((a) => a.escalated).toList();
    final review = pending.where((a) => a.reviewPending).toList();
    final audit = d.alerts.where((a) => !a.pending && a.closedRole != null && a.closedRole != 'admin' && a.closedRole != 'system').toList();
    switch (filter) {
      case 'pending':
        list = pending;
        break;
      case 'escalated':
        list = escalated;
        break;
      case 'review':
        list = review;
        break;
      case 'audit':
        list = audit;
        break;
      case 'red':
      case 'orange':
      case 'yellow':
        list = pending.where((a) => a.severity == filter).toList();
        break;
      case 'repeat':
        list = d.alerts.where((a) => a.guardId != null && repeat.contains(a.guardId)).toList();
        break;
      case 'reviewed':
        list = d.alerts.where((a) => !a.pending).toList();
        break;
      default:
        list = d.alerts;
    }

    final options = <String, String>{
      'pending': 'Pendientes (${pending.length})',
      'escalated': 'Pasados a ti (${escalated.length})',
      'review': 'Por revisar (${review.length})',
      'red': 'Rojas (${count('red')})',
      'orange': 'Naranjas (${count('orange')})',
      'yellow': 'Amarillas (${count('yellow')})',
      'repeat': 'Reincidentes',
      'audit': 'Cerrados por supervisor o monitoreo (${audit.length})',
      'reviewed': 'Cerradas',
      'all': 'Todas (${d.alerts.length})',
    };

    return AdminPage(
      onRefresh: reload,
      children: [
        const SectionHead('Alertas · últimos 7 días'),
        const Text(
          'Roja: actuar ya · Naranja: revisar hoy · Amarilla: revisar cuando se pueda.',
          style: TextStyle(color: AppColors.muted, fontSize: 13),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          style: smallOutline(),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AlertHistoryPage(title: 'Expedientes'))),
          icon: const Icon(Icons.folder_copy_rounded),
          label: const Text('Expedientes: todos los casos, con filtros'),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final e in options.entries)
              ChoiceChip(
                label: Text(e.value),
                selected: filter == e.key,
                onSelected: (_) => onFilter(e.key),
              ),
          ],
        ),
        const SizedBox(height: 14),
        if (list.isEmpty)
          EmptyState(
            filter == 'pending' ? Icons.verified_rounded : Icons.flag_outlined,
            filter == 'pending' ? 'Nada pendiente. Todo cerrado.' : 'No hay alertas con este filtro.',
          )
        else
          for (final a in list) AlertTile(d: d, a: a, reload: reload),
      ],
    );
  }
}

/// Detalle de una alerta y su revisión (solo el administrador revisa).
Future<void> showAlertSheet(BuildContext context, AdminData d, AAlert a, Reload reload) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    constraints: const BoxConstraints(maxWidth: 640),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (_) => SafeArea(child: _AlertSheet(d: d, a: a, reload: reload)),
  );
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
    final color = sevColor(a.severity);
    AVerif? verif;
    if (a.source == 'verification') {
      for (final v in d.verifs) {
        if (v.id == a.sourceId) verif = v;
      }
    }
    final lines = (a.detail ?? '').split('\n').where((x) => x.trim().isNotEmpty).toList();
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
                child: Text(a.title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              ),
              Pill(sevLabel(a.severity), color),
            ],
          ),
          const SizedBox(height: 4),
          Text(sevHint(a.severity), style: TextStyle(color: color, fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
          _row(a.source == 'handover' ? 'Lo reportó' : 'Guarda', d.guardName(a.guardId)),
          if (a.relatedGuardId != null)
            _row(a.source == 'handover' ? 'Turno anterior' : 'Relacionado', d.guardName(a.relatedGuardId)),
          _row('Sitio', d.siteName(a.siteId)),
          _row('Cuándo', fmtWhen(a.createdAt)),
          if (verif?.distance != null) _row('Distancia', '${verif!.distance!.round()} m del sitio'),
          if (verif?.score != null) _row('Parecido', '${(verif!.score! * 100).round()} %'),
          if (lines.isNotEmpty) ...[
            const SizedBox(height: 10),
            const Text('Detalle', style: TextStyle(color: AppColors.muted, fontSize: 13)),
            const SizedBox(height: 4),
            for (final l in lines)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text('• $l'),
              ),
          ],
          if (a.guardId != null) ...[
            const SizedBox(height: 14),
            Builder(builder: (ctx) {
              final unread = AlertLive.instance.unreadOf(a.id);
              return FilledButton.icon(
                style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 52), backgroundColor: unread > 0 ? AppColors.danger : null),
                onPressed: () => openAlertChat(ctx, a.id,
                    title: a.title, site: d.siteName(a.siteId), onChanged: () => widget.reload()),
                icon: const Icon(Icons.forum_rounded),
                label: Text(unread > 0
                    ? 'Abrir la conversación ($unread nuevo${unread == 1 ? '' : 's'})'
                    : 'Abrir la conversación con el guarda'),
              );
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
          CasePanel(alertId: a.id, onChanged: () => widget.reload()),
        ],
      ),
    );
  }
}
