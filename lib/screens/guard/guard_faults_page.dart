import 'package:flutter/material.dart';

import '../../alerts/alert_fault.dart';
import '../../notebook/note_ui.dart';
import '../../notebook/notebook.dart';
import 'guard_session.dart';
import 'guard_ui.dart';
import 'readers.dart' show newId;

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
/// respuesta), también antes de que la administración decida; lo que escribe queda fijo en el caso.
class GuardFaultsPage extends StatefulWidget {
  const GuardFaultsPage({super.key, required this.session, this.alertId});
  final GuardSession session;

  /// La alerta del aviso que tocó: sale de primera.
  final String? alertId;

  @override
  State<GuardFaultsPage> createState() => _GuardFaultsPageState();
}

class _GuardFaultsPageState extends State<GuardFaultsPage> {
  bool _busy = false;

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
    await _save(() => s.note(id: id, kind: 'fault_reply', label: 'Mi versión de una falta', data: {'p_id': id, 'p_alert_id': f['alert_id'], 'p_body': text}));
  }

  Future<void> _save(Future<Note> Function() save) async {
    final s = widget.session;
    final n = await saving(context, save);
    final state = n == null ? null : await s.sent(n);
    await s.refresh();
    if (!mounted) return;
    setState(() => _busy = false);
    if (state != null && state != NoteState.applied) await showSent(context, s.store.book, n!, state, title: 'Guardado en el teléfono');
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
    await _save(() => s.note(
        id: id,
        kind: 'consequence_answer',
        label: sign ? 'Firma de una consecuencia' : 'Desacuerdo con una consecuencia',
        data: {'p_id': id, 'p_alert_id': f['alert_id'], 'p_action': sign ? 'sign' : 'disagree', 'p_comment': comment}));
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

  /// Lo que le reportaron y falta decidir, sin decir quién (regla base 36): "Supervisión reportó a las 10:40 PM: foto no tomada".
  static List<(String, String)> _reported(Map<String, dynamic> f) {
    String line(String? role, String verb, String? at, String? fault) {
      final d = DateTime.tryParse(at ?? '')?.toLocal(), now = DateTime.now();
      final day = d == null || d.year == now.year && d.month == now.month && d.day == now.day ? '' : 'el ${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')} ';
      final who = role == 'system' ? 'El sistema' : role == 'supervisor' ? 'Supervisión' : _role(role);
      return '$who $verb ${d == null ? '' : '${day}a las ${hhmm(d)}'}: ${fault == null ? 'cree que no fue falta' : faultLabel(fault).toLowerCase()}';
    }

    final all = [for (final r in (f['reports'] as List? ?? const [])) Map<String, dynamic>.from(r as Map)];
    if (all.isEmpty) return [(line(f['recorded_role'] as String?, 'anotó', f['recorded_at'] as String?, f['fault_type'] as String?), f['note'] as String? ?? '')];
    return [for (final r in all) (line(r['role'] as String?, 'reportó', r['at'] as String?, r['fault'] as String?), r['note'] as String? ?? '')];
  }

  /// Máximo de versiones del guarda antes de decidir, y otra vez después (lo hace cumplir private.fault_replies_left).
  static const maxVersions = 3;

  /// Cuántas versiones le quedan: cada "Mi versión" y cada "No estoy de acuerdo" cuentan.
  static int _versionsLeft(Map<String, dynamic> f) => (f['replies_left'] as num?)?.toInt() ?? 0;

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
        final all = widget.session.faults;
        final list = [
          ...all.where((f) => f['alert_id'] == widget.alertId),
          ...all.where((f) => f['alert_id'] != widget.alertId),
        ];
        return GuardPage(
          title: 'Mis faltas',
          showPanic: false,
          children: [
            const Text(
              'Aquí ve lo que le reportaron y las faltas que le registraron. No las puede borrar, pero sí dar su versión de cada una.',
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
    final status = f['status'] as String? ?? 'review', pending = f['pending'] == true;
    final title = '${f['title'] ?? 'Alerta'}';
    final (String, Color) st = switch (status) {
      'active' => ('Falta registrada', gRed),
      'annulled' => ('Anulada', gSoft),
      _ when pending => ('Por decidir', gOrange),
      _ => ('En revisión de administración', gOrange),
    };
    final replies = [for (final r in (f['replies'] as List? ?? const [])) Map<String, dynamic>.from(r as Map)];
    return GuardCard(
      border: st.$2,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(st.$1, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: st.$2)),
        Text('${f['case_no'] != null ? 'Caso #${f['case_no']} · ' : ''}${pending ? title : faultTypes[f['fault_type']] ?? 'Falta'}',
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
        if (!pending || f['site'] != null)
          Text(pending ? '${f['site']}' : '$title${f['site'] != null ? ' · ${f['site']}' : ''}', style: const TextStyle(fontSize: 17, color: gSoft)),
        if (pending)
          for (final (line, note) in _reported(f)) ...[
            const SizedBox(height: 6),
            Text(line, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            if (note.isNotEmpty) Text('"$note"', style: const TextStyle(fontSize: 18)),
          ],
        if (pending)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('Todavía no es una falta. Cuente qué pasó: la administración lo lee antes de decidir.', style: TextStyle(fontSize: 17)),
          ),
        if (!pending) Text('Registrada por ${_role(f['recorded_role'] as String?)}${f['recorded_by'] != null ? ' ${f['recorded_by']}' : ''} · ${_when(f['recorded_at'] as String?)}',
            style: const TextStyle(fontSize: 16, color: gSoft)),
        if (!pending && (f['note'] as String?)?.isNotEmpty == true)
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
              pending
                  ? replies.isEmpty
                      ? 'Puede darla hasta $maxVersions veces antes de que decidan.'
                      : 'La administración ya tiene su versión. Aquí verá lo que decida.'
                  : _versionsLeft(f) > 0
                  ? 'Su versión le llega a administración y a quien registró la falta. Puede darla hasta $maxVersions veces.'
                  : 'Ya dio su versión $maxVersions veces (es el máximo). Administración ya la tiene.',
              style: const TextStyle(fontSize: 16, color: gSoft),
            ),
          ),
      ]),
    );
  }
}
