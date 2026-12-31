import 'dart:async';

import 'package:flutter/material.dart';

import '../../util/clock.dart';
import 'guard_ui.dart';

/// Lo que contestó el servidor sobre un puesto de este guarda (`private.post_entry`): desde cuándo y hasta cuándo puede recibirlo,
/// y qué decirle si no. Quién entra lo decide él; el teléfono solo compara la hora con esa respuesta, también sin señal.
class PostEntry {
  PostEntry._(this.postId, this.postName, this.from, this.until, this._ok, this._say, this._saidAt);

  final String? postId;
  final String postName;
  final DateTime? from, until;
  final bool _ok;
  final String? _say;
  final DateTime? _saidAt;

  /// Las de un sitio (`guard_context.sites[].entries`). Vacío si el servidor todavía no ha contestado eso.
  static List<PostEntry>? listOf(Map<String, dynamic>? site, {DateTime? saidAt}) {
    final raw = site?['entries'];
    if (raw is! List) return null;
    final names = {for (final p in (site?['posts'] as List? ?? const [])) (p as Map)['id']: '${p['name'] ?? 'Puesto'}'};
    DateTime? at(Object? v) => DateTime.tryParse('$v')?.toLocal(); // "infinity": sin fin
    return [
      for (final e in raw.cast<Map>())
        PostEntry._(e['post_id'] as String?, names[e['post_id']] ?? 'su puesto', at(e['from_at']), at(e['until_at']), e['ok'] == true,
            e['say'] as String?, saidAt),
    ];
  }

  bool _over(DateTime now) => until != null && !now.isBefore(until!);
  bool canReceive(DateTime now) => postId != null && !_over(now) && (_ok || (from != null && !now.isBefore(from!)));

  /// La que se le muestra: la que ya puede recibir; si no, la que abre primero.
  static PostEntry? pick(List<PostEntry> all, DateTime now) {
    int rank(PostEntry e) => e.canReceive(now) ? 0 : (e._over(now) ? 3 : (e.from != null ? 1 : 2));
    PostEntry? best;
    for (final e in all) {
      final d = best == null ? -1 : rank(e) - rank(best);
      if (d < 0 || (d == 0 && rank(e) == 1 && e.from!.isBefore(best!.from!))) best = e;
    }
    return best;
  }

  /// Por qué todavía no, y qué hacer. Es el texto del servidor; si ya no es del mismo día ("de mañana") o el turno terminó sin
  /// señal, se dice con la hora que él mandó.
  String? whyNot(DateTime now) {
    if (canReceive(now)) return null;
    if (postId != null && _over(now)) return 'Su turno en $postName terminó a ${_when(until!, now)}. Por favor llame a su supervisor.';
    final said = _saidAt;
    final today = said == null || (said.year == now.year && said.month == now.month && said.day == now.day);
    if (from != null && (!today || _say == null)) {
      return 'Puede recibir $postName desde ${_when(from!, now)}. Si lo necesitan antes, llame a su supervisor.';
    }
    return _say ?? 'Por favor llame a su supervisor.';
  }

  static String _when(DateTime t, DateTime now) {
    final time = '${t.hour % 12 == 1 ? 'la' : 'las'} ${timeOf(t)}';
    final days = DateTime.utc(t.year, t.month, t.day).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
    String two(int n) => '$n'.padLeft(2, '0');
    // Con las mismas palabras que el servidor (private.when_text).
    return time +
        switch (days) { 0 => '', 1 => ' de mañana', -1 => ' de ayer', _ => ' del ${two(t.day)}/${two(t.month)}' };
  }
}

/// A quién llamar si no puede recibir: su supervisor primero; si no hay o no contesta, monitoreo y administración (regla base 4).
class CallPerson {
  const CallPerson(this.role, this.name, this.phone);
  final String role, name, phone;

  static List<CallPerson> of(Map<String, dynamic>? site) {
    final out = <CallPerson>[];
    void add(String role, Object? raw) {
      final m = raw as Map;
      final phone = '${m['phone'] ?? ''}'.trim();
      if (phone.isNotEmpty && !out.any((c) => c.phone == phone)) out.add(CallPerson(role, '${m['name'] ?? ''}', phone));
    }

    for (final s in (site?['supervisors'] as List? ?? const [])) {
      add('Supervisor', s);
    }
    // En esta lista, los que no son supervisores del sitio son monitoreo (1) o administración (2).
    for (final c in (site?['sms_contacts'] as List? ?? const [])) {
      add((c as Map)['wave'] == 2 ? 'Administración' : 'Monitoreo', c);
    }
    return out;
  }
}

/// Recibir el puesto que le toca, uno solo y sin escoger. Antes de su hora el botón está apagado y dice por qué; se enciende solo.
class ReceivePost extends StatefulWidget {
  const ReceivePost({super.key, required this.entries, required this.people, required this.onReceive, required this.onCall, required this.onAgain, this.notice, this.now = DateTime.now});

  /// Vacío (`null`): el servidor aún no ha dicho qué puesto le toca; al tocar, contesta él.
  final List<PostEntry>? entries;
  final List<CallPerson> people;
  final VoidCallback onReceive;
  final void Function(String phone) onCall;

  /// Vuelve a preguntarle al servidor: su supervisor acaba de cargarle el turno o de cambiarlo.
  final Future<void> Function() onAgain;

  /// Debajo del motivo, mientras no puede recibir: si ya se avisó que está aquí.
  final Widget? notice;
  final DateTime Function() now;

  @override
  State<ReceivePost> createState() => _ReceivePostState();
}

class _ReceivePostState extends State<ReceivePost> {
  Timer? _turn;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    _arm();
  }

  @override
  void didUpdateWidget(ReceivePost old) {
    super.didUpdateWidget(old);
    _arm();
  }

  @override
  void dispose() {
    _turn?.cancel();
    super.dispose();
  }

  /// Se vuelve a dibujar justo a la hora en que algo cambia: cuando ya puede recibir o cuando su turno termina. Lo que falta más de
  /// un día no se espera: la pantalla vuelve a preguntar mucho antes.
  void _arm() {
    _turn?.cancel();
    final now = widget.now();
    DateTime? next;
    for (final e in widget.entries ?? const <PostEntry>[]) {
      for (final t in [e.from, e.until]) {
        if (t != null && t.isAfter(now) && (next == null || t.isBefore(next))) next = t;
      }
    }
    if (next == null || next.difference(now) > const Duration(days: 1)) return;
    _turn = Timer(next.difference(now), () {
      if (!mounted) return;
      setState(() {});
      _arm();
    });
  }

  Future<void> _again() async {
    setState(() => _asking = true);
    try {
      await widget.onAgain();
    } finally {
      if (mounted) setState(() => _asking = false);
    }
  }

  Future<void> _call() async {
    if (widget.people.length == 1) return widget.onCall(widget.people.first.phone);
    final phone = await showDialog<String>(
      context: context,
      builder: (ctx) => guardFrame(
        ctx,
        Dialog(
          insetPadding: const EdgeInsets.all(18),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(18),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const GuardTitle('¿A quién llama?'),
              const Text('Si el primero no contesta, llame al siguiente.', style: TextStyle(fontSize: 16, color: gSoft)),
              const SizedBox(height: 12),
              for (final p in widget.people)
                GuardButton(icon: Icons.phone_rounded, label: p.name.isEmpty ? p.role : p.name, sub: p.role, color: gNavy, height: 76, onTap: () => Navigator.of(ctx).pop(p.phone)),
            ]),
          ),
        ),
      ),
    );
    if (phone != null) widget.onCall(phone);
  }

  @override
  Widget build(BuildContext context) {
    final now = widget.now();
    final all = widget.entries;
    final e = all == null ? null : PostEntry.pick(all, now);
    final why = e?.whyNot(now);
    final canTake = all == null || (e?.canReceive(now) ?? false);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (canTake || e?.postId != null)
        GuardMainButton(label: e?.postId == null ? 'Iniciar turno' : 'Recibir ${e!.postName}', onTap: canTake ? widget.onReceive : null),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 12),
        child: Text(why ?? 'Recibir el puesto y revisar el equipo',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: why == null ? 16 : 18, color: why == null ? gSoft : null, fontWeight: why == null ? null : FontWeight.w700)),
      ),
      if (!canTake) ...[
        if (widget.notice != null) widget.notice!,
        if (widget.people.isNotEmpty) GuardButton(
            icon: Icons.phone_rounded,
            label: widget.people.first.role == 'Supervisor' ? 'Llamar a mi supervisor' : 'Llamar a ${widget.people.first.role.toLowerCase()}',
            color: gNavy,
            onTap: _call),
        GuardButton(icon: Icons.refresh_rounded, label: _asking ? 'Revisando…' : 'Revisar otra vez', color: gSoft, onTap: _asking ? null : _again),
        const SizedBox(height: 12),
      ],
    ]);
  }
}
