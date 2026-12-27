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
  'absent': 'Ausencia (no llegó al puesto)',
  'not_received': 'No recibió el puesto',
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
  const GuardFaultsPage({super.key, required this.session, this.alertId});
  final GuardSession session;

  /// La falta del aviso que tocó: se busca al abrir y sale primero.
  final String? alertId;

  @override
  State<GuardFaultsPage> createState() => _GuardFaultsPageState();
}

class _GuardFaultsPageState extends State<GuardFaultsPage> {
  bool _busy = false;
  late bool _asking = widget.alertId != null;

  @override
  void initState() {
    super.initState();
    if (_asking) _ask();
  }

  Future<void> _ask() async {
    if (!_asking) setState(() => _asking = true);
    await widget.session.refreshFaults();
    if (mounted) setState(() => _asking = false);
  }

  /// La falta del aviso, mientras se busca o si no se pudo traer. Lo que ya estaba guardado se sigue viendo abajo.
  Widget _missing() => GuardCard(
        border: _asking ? gSoft : gOrange,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(
              _asking
                  ? 'Buscando su falta…'
                  : 'No se pudo abrir su falta. Revise la señal y toque Reintentar. Sigue guardada en Mis faltas.',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          if (!_asking) ...[
            const SizedBox(height: 10),
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 54)),
              onPressed: _ask,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Reintentar', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
          ],
        ]),
      );

  /// Pide un texto de al menos 3 letras. Si el guarda toca "Enviar" con la caja vacía, la ventana NO se cierra:
  /// le dice que falta escribir (antes se cerraba sin decir nada y parecía que se había enviado).
  Future<String?> _askText({required String title, required String hint}) async {
    final c = TextEditingController();
    String? error;
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(title),
          content: TextField(
            controller: c,
            autofocus: true,
            maxLines: 4,
            maxLength: 600,
            style: const TextStyle(fontSize: 19),
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(hintText: hint, errorText: error),
            onChanged: (_) {
              if (error != null) set(() => error = null);
            },
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
            FilledButton(
              onPressed: () {
                final t = c.text.trim();
                if (t.length < 3) {
                  set(() => error = 'Escriba qué pasó antes de enviar.');
                  return;
                }
                Navigator.pop(ctx, t);
              },
              child: const Text('Enviar'),
            ),
          ],
        ),
      ),
    );
    c.dispose();
    return text;
  }

  Future<void> _reply(Map<String, dynamic> f) async {
    final text = await _askText(
      title: 'Mi versión',
      hint: 'Cuente qué pasó. Quedará guardado junto a la falta.',
    );
    if (text == null || !mounted) return;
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

  static const _consNames = {
    'none': 'Ninguna',
    'verbal': 'Llamada de atención verbal',
    'written': 'Amonestación escrita',
    'damage': 'Daño a equipo registrado',
    'other': 'Otra',
  };

  Future<void> _answer(Map<String, dynamic> f, {required bool sign}) async {
    String? comment;
    if (sign) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Firmar'),
          content: const Text('Al firmar usted confirma que vio esta consecuencia. Firmar no significa que acepta que la falta es justa: si no está de acuerdo, deje su versión.',
              style: TextStyle(fontSize: 17)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Firmar')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    } else {
      comment = await _askText(
        title: 'No estoy de acuerdo',
        hint: 'Cuente su versión. Quedará guardada junto a la consecuencia.',
      );
      if (comment == null || !mounted) return;
    }
    setState(() => _busy = true);
    final s = widget.session;
    final id = newId();
    await s.enqueue(GuardOp(
      id: id,
      kind: 'consequence_answer',
      label: sign ? 'Firma de una consecuencia' : 'Desacuerdo con una consecuencia',
      at: DateTime.now(),
      params: {'p_id': id, 'p_alert_id': f['alert_id'], 'p_action': sign ? 'sign' : 'disagree', 'p_comment': comment},
    ));
    await s.sync();
    await s.refresh();
    if (mounted) setState(() => _busy = false);
  }

  Widget _consequence(Map<String, dynamic> f, Map<String, dynamic> c) {
    final st = c['state'] as String? ?? 'notified';
    final (String, Color) lbl = switch (st) {
      'signed' => ('Consecuencia firmada', gSoft),
      'disagreed' => ('Dejó su desacuerdo', gOrange),
      'no_action' => ('Sin consecuencia', gSoft),
      _ => ('Consecuencia por firmar', gRed),
    };
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: const Color(0xFFF3F4F6), borderRadius: BorderRadius.circular(12), border: Border.all(color: lbl.$2, width: 2)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(lbl.$1, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: lbl.$2)),
        Text(_consNames[c['kind']] ?? '', style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700)),
        if ((c['damage_description'] as String?)?.isNotEmpty == true)
          Text('Equipo: ${c['damage_description']} · monto estimado ${c['damage_amount']}', style: const TextStyle(fontSize: 17)),
        Text('"${c['note']}"', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
        Text('${_role(c['decided_role'] as String?)} ${c['decided_name'] ?? ''} · ${_when(c['decided_at'] as String?)}',
            style: const TextStyle(fontSize: 16, color: gSoft)),
        if (st == 'disagreed' && (c['guard_comment'] as String?)?.isNotEmpty == true)
          Text('Mi versión: ${c['guard_comment']}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        if (st == 'notified' || st == 'disagreed') ...[
          const SizedBox(height: 10),
          if (st == 'notified')
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 56)),
              onPressed: _busy ? null : () => _answer(f, sign: true),
              icon: const Icon(Icons.draw_rounded),
              label: const Text('Firmar / Aceptar', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
            ),
          if (st == 'notified' && _versionsLeft(f) > 0) const SizedBox(height: 8),
          if (_versionsLeft(f) > 0)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 54)),
              onPressed: _busy ? null : () => _answer(f, sign: false),
              icon: const Icon(Icons.report_gmailerrorred_rounded),
              label: Text(st == 'disagreed' ? 'Cambiar mi versión' : 'No estoy de acuerdo',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
        ],
      ]),
    );
  }

  /// Máximo de versiones del guarda por falta (lo hace cumplir el servidor: fault_reply y case_consequence_answer).
  static const maxVersions = 3;

  /// Cuántas versiones le quedan: cada "Mi versión" y cada "No estoy de acuerdo" cuentan.
  static int _versionsLeft(Map<String, dynamic> f) {
    final n = (f['replies'] as List? ?? const []).length;
    return n >= maxVersions ? 0 : maxVersions - n;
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
        final id = widget.alertId;
        final all = widget.session.faults;
        // La del aviso se da por buena cuando se acaba de traer: antes podía decir "vigente" una que ya se anuló.
        final found = id == null || !_asking && !widget.session.faultsState.failed && all.any((f) => f['alert_id'] == id);
        final list = [
          for (final f in all)
            if (f['alert_id'] == id) f,
          for (final f in all)
            if (f['alert_id'] != id) f,
        ];
        return GuardPage(
          title: 'Mis faltas',
          showPanic: false,
          children: [
            const Text(
              'Aquí se ven las faltas que le registraron. Usted no las puede borrar, pero sí dar su versión de cada una.',
              style: TextStyle(fontSize: 17, color: gSoft),
            ),
            const SizedBox(height: 8),
            if (!found) _missing(),
            if (list.isEmpty && found) const Text('No tiene faltas registradas.', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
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
        Text(st.$1, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: st.$2)),
        Text('${f['case_no'] != null ? 'Caso #${f['case_no']} · ' : ''}${_faultNames[f['fault_type']] ?? 'Falta'}',
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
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
        if (f['consequence'] is Map) _consequence(f, Map<String, dynamic>.from(f['consequence'] as Map)),
        for (final r in replies)
          Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: const Color(0xFFFFF3E0), borderRadius: BorderRadius.circular(12)),
            child: Text('Mi versión (${_when(r['at'] as String?)}):\n${r['body']}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          ),
        if (status != 'annulled' && _versionsLeft(f) > 0)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 54)),
              onPressed: _busy ? null : () => _reply(f),
              icon: const Icon(Icons.edit_note_rounded),
              label: Text(replies.isEmpty ? 'Dar mi versión' : 'Agregar a mi versión (quedan ${_versionsLeft(f)})',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
          ),
        if (status != 'annulled')
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _versionsLeft(f) > 0
                  ? 'Su versión le llega a administración y a quien registró la falta. Puede darla hasta $maxVersions veces.'
                  : 'Ya dio su versión $maxVersions veces (es el máximo). Administración ya la tiene.',
              style: const TextStyle(fontSize: 16, color: gSoft),
            ),
          ),
      ]),
    );
  }
}
