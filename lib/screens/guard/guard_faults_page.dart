import 'package:flutter/material.dart';

import 'guard_session.dart';
import 'guard_store.dart';
import 'guard_ui.dart';
import 'readers.dart' show newId;

const _faultNames = {
  'late': 'Llegada tarde',
  'unauthorized_break': 'Descanso no autorizado',
  'photo_missing': 'Foto no tomada',
  'round_missed': 'Ronda no hecha',
  'off_site': 'Fuera del sitio',
  'other': 'Otro',
};

String _role(String? r) {
  switch (r) {
    case 'supervisor':
      return 'Supervisor';
    case 'monitor':
      return 'Monitoreo';
    case 'admin':
      return 'Administración';
    case 'system':
      return 'Sistema';
    default:
      return 'Supervisión';
  }
}

/// Historial de faltas del guarda: solo lectura. Puede dar su versión de cada una (derecho a
/// respuesta); lo que escribe queda fijo y le llega a su supervisor y a la administración.
class GuardFaultsPage extends StatefulWidget {
  const GuardFaultsPage({super.key, required this.session});
  final GuardSession session;

  @override
  State<GuardFaultsPage> createState() => _GuardFaultsPageState();
}

class _GuardFaultsPageState extends State<GuardFaultsPage> {
  bool _busy = false;

  Future<void> _reply(Map<String, dynamic> f) async {
    final c = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Mi versión'),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLines: 4,
          maxLength: 600,
          style: const TextStyle(fontSize: 19),
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'Cuente qué pasó. Quedará guardado junto a la falta.'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Enviar')),
        ],
      ),
    );
    c.dispose();
    if (text == null || text.length < 3 || !mounted) return;
    setState(() => _busy = true);
    final s = widget.session;
    final id = newId();
    await s.enqueue(GuardOp(
      id: id,
      kind: 'fault_reply',
      label: 'Mi versión de una falta',
      at: DateTime.now(),
      params: {'p_id': id, 'p_alert_id': f['alert_id'], 'p_body': text},
    ));
    await s.sync();
    await s.refresh();
    if (mounted) setState(() => _busy = false);
  }

  String _when(String? iso) {
    final d = DateTime.tryParse(iso ?? '')?.toLocal();
    if (d == null) return '';
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')} ${hhmm(d)}';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.session,
      builder: (context, _) {
        final list = widget.session.faults;
        return GuardPage(
          title: 'Mis faltas',
          showPanic: false,
          children: [
            const Text(
              'Aquí se ven las faltas que le registraron. Usted no las puede borrar, pero sí dar su versión de cada una.',
              style: TextStyle(fontSize: 17, color: gSoft),
            ),
            const SizedBox(height: 8),
            if (list.isEmpty) const Text('No tiene faltas registradas.', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            for (final f in list) _card(f),
          ],
        );
      },
    );
  }

  Widget _card(Map<String, dynamic> f) {
    final status = f['status'] as String? ?? 'review';
    final (String, Color) st = switch (status) {
      'active' => ('Falta registrada', gRed),
      'annulled' => ('Anulada', gSoft),
      _ => ('En revisión de administración', gOrange),
    };
    final replies = [for (final r in (f['replies'] as List? ?? const [])) Map<String, dynamic>.from(r as Map)];
    return GuardCard(
      border: st.$2,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(st.$1, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: st.$2)),
        Text(_faultNames[f['fault_type']] ?? 'Falta', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
        Text('${f['title'] ?? 'Alerta'}${f['site'] != null ? ' · ${f['site']}' : ''}', style: const TextStyle(fontSize: 17, color: gSoft)),
        Text('Registrada por ${_role(f['recorded_role'] as String?)}${f['recorded_by'] != null ? ' ${f['recorded_by']}' : ''} · ${_when(f['recorded_at'] as String?)}',
            style: const TextStyle(fontSize: 16, color: gSoft)),
        if ((f['note'] as String?)?.isNotEmpty == true)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('"${f['note']}"', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          ),
        if (f['changed_at'] != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Revisada por ${f['changed_by'] ?? 'Administración'} · ${_when(f['changed_at'] as String?)}\nMotivo: ${f['change_reason'] ?? ''}',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: gAmber)),
          ),
        for (final r in replies)
          Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: const Color(0xFFFFF3E0), borderRadius: BorderRadius.circular(12)),
            child: Text('Mi versión (${_when(r['at'] as String?)}):\n${r['body']}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          ),
        if (status != 'annulled')
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 54)),
              onPressed: _busy ? null : () => _reply(f),
              icon: const Icon(Icons.edit_note_rounded),
              label: Text(replies.isEmpty ? 'Dar mi versión' : 'Agregar a mi versión', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
          ),
      ]),
    );
  }
}
