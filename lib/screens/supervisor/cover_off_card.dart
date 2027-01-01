import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../errors/error_reporter.dart';
import '../../notebook/notebook.dart';
import '../../supabase.dart';
import '../../theme.dart';
import 'cover_arrive.dart' show coverChanged;
import 'cover_cant_arrive.dart';
import 'cover_notes.dart';

/// "Ya no vaya": queda donde estaba "Va a cubrir" para quien iba y ya no va, con el mismo texto de la notificación. El texto, a
/// quién llamar y hasta cuándo sale los decide el servidor (`my_cover_off`). Se va al cerrarla, también sin señal.
class CoverOffCard extends StatefulWidget {
  const CoverOffCard({super.key, this.tick, this.supervisorPhone, this.onCall, this.padding = const EdgeInsets.fromLTRB(12, 8, 12, 0)});

  /// Al cambiar, se vuelve a preguntar.
  final Object? tick;

  /// El teléfono del supervisor del guarda, de la lista que su teléfono guarda (sirve sin internet).
  final String? supervisorPhone;
  final void Function(String phone)? onCall;
  final EdgeInsets padding;

  @override
  State<CoverOffCard> createState() => _CoverOffCardState();
}

class _CoverOffCardState extends State<CoverOffCard> {
  Map<String, dynamic>? _off;
  Timer? _t;

  static String get _key => 'cover_off_${supabase.auth.currentUser?.id}';

  @override
  void initState() {
    super.initState();
    coverChanged.addListener(_load);
    _t = Timer.periodic(const Duration(seconds: 45), (_) => _load());
    unawaited(_start());
  }

  @override
  void didUpdateWidget(CoverOffCard old) {
    super.didUpdateWidget(old);
    if (old.tick != widget.tick) unawaited(_load());
  }

  @override
  void dispose() {
    _t?.cancel();
    coverChanged.removeListener(_load);
    super.dispose();
  }

  /// Lo último que se supo sale de una vez: abrir la app sin señal no puede esconder que ya no vaya.
  Future<void> _start() async {
    final saved = (await SharedPreferences.getInstance()).getString(_key);
    if (mounted && saved != null) setState(() => _off = Map<String, dynamic>.from(jsonDecode(saved) as Map));
    await _load();
  }

  Future<void> _load() async {
    try {
      final r = await supabase.rpc('my_cover_off');
      final off = r is Map ? Map<String, dynamic>.from(r) : null;
      await _save(off);
      if (mounted) setState(() => _off = off);
    } catch (e, st) {
      // Sin señal se queda lo último que se supo; cualquier otro error se reporta.
      ErrorReporter.reportUnlessOffline(e, st, area: 'ya-no-vaya');
    }
  }

  static Future<void> _save(Map<String, dynamic>? off) async {
    final p = await SharedPreferences.getInstance();
    off == null ? await p.remove(_key) : await p.setString(_key, jsonEncode(off));
  }

  Future<void> _close(String event) async {
    final said = await CoverNotes.say(context, CoverNotice.off, {'p_event': event});
    if (said == null) return;
    final no = said.state == NoteState.refused || said.state == NoteState.review;
    if (!no) await _save(null);
    if (!mounted) return;
    if (no) return tellCover(context, '${CoverNotice.off.label} no se registró', said.message ?? 'El servidor no lo aceptó.');
    if (said.state == NoteState.applied) setState(() => _off = null);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: CoverNotes.changes,
        builder: (context, _) {
          final off = _off;
          // Cerrada sin señal: se va de una vez y el dato sale después.
          if (off == null || CoverNotes.waiting(CoverNotice.off, '${off['event_id']}') != null) return const SizedBox.shrink();
          final phone = widget.supervisorPhone ?? '';
          final canCall = off['call'] == 'su supervisor' && phone.isNotEmpty && widget.onCall != null;
          return Padding(
            padding: widget.padding,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFDECEA),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.danger),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Icon(Icons.do_not_disturb_on_rounded, color: AppColors.danger),
                  const SizedBox(width: 10),
                  Expanded(child: Text('${off['body']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15))),
                ]),
                const SizedBox(height: 10),
                if (canCall) ...[
                  FilledButton.icon(
                    onPressed: () => widget.onCall!(phone),
                    icon: const Icon(Icons.phone_rounded, size: 19),
                    label: const Text('Llamar a mi supervisor'),
                  ),
                  const SizedBox(height: 8),
                ],
                OutlinedButton(onPressed: () => _close('${off['event_id']}'), child: const Text('Entendido, cerrar')),
              ]),
            ),
          );
        },
      );
}
