import 'package:flutter/material.dart';

import '../../theme.dart';
import 'admin_data.dart';
import 'admin_sheets.dart';
import 'client_form.dart';
import 'admin_ui.dart';

// ───────────────────────── Clientes ─────────────────────────

class ClientsView extends StatelessWidget {
  const ClientsView({super.key, required this.d, required this.reload, required this.refreshAll});
  final AdminData d;
  final Reload reload, refreshAll;

  @override
  Widget build(BuildContext context) {
    return AdminPage(
      onRefresh: refreshAll,
      children: [
        SectionHead(
          'Clientes (${d.clients.length})',
          trailing: FilledButton.icon(
            style: smallBtn(),
            onPressed: () {
              final cid = d.companyId;
              if (cid == null) {
                toast(context, 'Esta cuenta no tiene empresa asignada.');
                return;
              }
              openClientForm(context, d: d, companyId: cid, reload: reload);
            },
            icon: const Icon(Icons.add_rounded),
            label: const Text('Nuevo cliente'),
          ),
        ),
        if (d.clients.isEmpty)
          const EmptyState(
            Icons.business_outlined,
            'Aún no hay clientes. Un cliente agrupa sus sitios.',
          )
        else
          for (final c in d.clients)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: InkWell(
               borderRadius: BorderRadius.circular(12),
               onTap: d.companyId == null
                   ? null
                   : () => openClientForm(context, d: d, companyId: d.companyId!, reload: reload, clientId: c.id),
               child: Panel(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: [
                    const Icon(Icons.business_rounded, color: AppColors.navy),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(c.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                          Text(
                            '${d.sites.where((s) => s.clientId == c.id).length} sitios',
                            style: const TextStyle(color: AppColors.muted, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                    if (!c.active) const Pill('Inactivo', AppColors.muted),
                    const Icon(Icons.chevron_right_rounded, color: AppColors.muted),
                  ],
                ),
               ),
              ),
            ),
      ],
    );
  }
}
