import '../../notebook/note_ui.dart';
import '../../notebook/notebook.dart';
import 'package:flutter/material.dart';

import 'guard_session.dart';
import 'guard_ui.dart';
import 'readers.dart' show newId;

/// Informe del guarda (antes "parte"): lo llena el guarda cuando ya está a salvo (normalmente después del pánico).
/// Reemplaza el mensaje de WhatsApp: queda en la bitácora, avisa al supervisor y sirve de evidencia.
class GuardIncidentPage extends StatefulWidget {
  const GuardIncidentPage({super.key, required this.session, this.panicId});
  final GuardSession session;
  final String? panicId;

  @override
  State<GuardIncidentPage> createState() => _GuardIncidentPageState();
}

class _GuardIncidentPageState extends State<GuardIncidentPage> {
  final _what = TextEditingController();
  final _who = TextEditingController();
  final _case = TextEditingController();
  bool? _injured;
  bool? _shots;
  bool? _police;
  bool _busy = false;

  @override
  void dispose() {
    _what.dispose();
    _who.dispose();
    _case.dispose();
    super.dispose();
  }

  Widget _yesNo(String q, bool? v, ValueChanged<bool> set) {
    Widget b(String label, bool val, Color c) {
      final sel = v == val;
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Material(
            color: sel ? c : Colors.white,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => setState(() => set(val)),
              child: Container(
                height: 58,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: sel ? c : const Color(0xFFD0D5DD), width: 2),
                ),
                child: Text(label,
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: sel ? Colors.white : gInk)),
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(q, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Row(children: [b('Sí', true, gRed), b('No', false, gNavy)]),
        ],
      ),
    );
  }

  Future<void> _send({bool test = false}) async {
    final s = widget.session;
    final site = s.siteId;
    if (site == null) return;
    setState(() => _busy = true);
    final id = newId();
    final n = await saving(
        context,
        () => s.note(id: id, kind: 'incident', label: test ? 'Pánico de prueba' : 'Informe del guarda', data: {
        'p_id': id,
        'p_site_id': site,
        'p_panic_id': widget.panicId,
        'p_data': test
            ? {'what': 'Fue una prueba o se presionó sin querer (falsa alarma).', 'injured': false, 'shots': false}
            : {
                'what': _what.text.trim(),
                'injured': _injured,
                'shots': _shots,
                'who': _who.text.trim().isEmpty ? null : _who.text.trim(),
                'police_came': _police,
                'case_number': _case.text.trim().isEmpty ? null : _case.text.trim(),
              },
      }));
    if (!mounted) return;
    if (n == null) return setState(() => _busy = false);
    final p = widget.panicId;
    if (p != null) await s.store.addDoneReport(p);
    final state = await s.sent(n);
    if (!mounted) return;
    final sent = state == NoteState.applied;
    await showSent(context, s.store.book, n, state,
        title: test ? 'Anotado como prueba' : sent ? 'Informe enviado' : 'Informe guardado',
        sub: test ? 'Queda en la bitácora.' : sent ? 'Su supervisor ya lo tiene.' : null);
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final ok = _what.text.trim().length >= 3;
    return GuardPage(
      title: 'Informe del guarda',
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GuardMainButton(label: 'Enviar informe', color: gRed, busy: _busy, onTap: ok && !_busy ? _send : null),
          if (widget.panicId != null)
            TextButton(
              onPressed: _busy ? null : () => _send(test: true),
              child: const Text('Fue una prueba / falsa alarma', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
        ],
      ),
      children: [
        const GuardTitle('¿Qué pasó?', sub: 'Llénelo cuando ya esté a salvo. Cuente lo que vio, sin adornar.'),
        TextField(
          controller: _what,
          maxLines: 4,
          textCapitalization: TextCapitalization.sentences,
          style: const TextStyle(fontSize: 20),
          decoration: const InputDecoration(hintText: 'Ej. un vehículo desconocido estuvo parado frente al portón'),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 16),
        _yesNo('¿Hay heridos?', _injured, (v) => _injured = v),
        _yesNo('¿Hubo disparos o armas?', _shots, (v) => _shots = v),
        TextField(
          controller: _who,
          textCapitalization: TextCapitalization.sentences,
          style: const TextStyle(fontSize: 20),
          decoration: const InputDecoration(labelText: '¿Quién? (si lo sabe)', hintText: 'Empresa, bodega, descripción'),
        ),
        const SizedBox(height: 16),
        _yesNo('¿Llegó la PNC?', _police, (v) => _police = v),
        TextField(
          controller: _case,
          style: const TextStyle(fontSize: 20),
          decoration: const InputDecoration(labelText: 'Número de denuncia o caso (si hay)'),
        ),
      ],
    );
  }
}
