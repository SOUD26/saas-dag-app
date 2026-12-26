import 'package:flutter/material.dart';

import 'guard_ui.dart';

/// Avance del turno (idea de Isaac): hechas / (hechas + pendientes). Solo en el teléfono, sin base de datos.
/// Si llega una tarea nueva, la barra baja: así debe ser. Se pone en cero al iniciar turno.
class GuardProgress {
  static final Set<String> _doneIds = {};
  static final ValueNotifier<int> done = ValueNotifier(0);
  static final ValueNotifier<int> pending = ValueNotifier(0);

  static void markDone(String id) {
    if (_doneIds.add(id)) done.value = _doneIds.length;
  }

  static void setPending(int n) => pending.value = n;

  static void reset() {
    _doneIds.clear();
    done.value = 0;
    pending.value = 0;
  }
}

class ShiftProgressBar extends StatefulWidget {
  const ShiftProgressBar({super.key, this.reports = const [], this.docs = 0, this.unsent = 0});
  /// Registros en cola, retenidos o rechazados: con alguno nunca dice "Al día" (#8/M12).
  final int unsent;
  /// Pánicos sin informe del guarda (cada uno cuenta como un pendiente).
  final List<String> reports;
  /// Documentos que le faltan o vencen al guarda (lo que debe entregar a su supervisor).
  final int docs;

  @override
  State<ShiftProgressBar> createState() => _ShiftProgressBarState();
}

class _ShiftProgressBarState extends State<ShiftProgressBar> {
  @override
  void didUpdateWidget(covariant ShiftProgressBar old) {
    super.didUpdateWidget(old);
    // El informe que estaba pendiente ya no lo está: se llenó.
    for (final id in old.reports) {
      if (!widget.reports.contains(id)) GuardProgress.markDone('report:$id');
    }
    // Entregó un documento: uno menos pendiente y uno más hecho.
    for (var i = widget.docs; i < old.docs; i++) {
      GuardProgress.markDone('doc:${DateTime.now().microsecondsSinceEpoch}:$i');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([GuardProgress.done, GuardProgress.pending]),
      builder: (context, _) {
        final done = GuardProgress.done.value;
        final open = GuardProgress.pending.value + widget.reports.length + widget.docs;
        final total = done + open;
        final f = total == 0 ? 1.0 : done / total;
        final full = open == 0 && widget.unsent == 0;
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: gLine),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        full
                            ? 'Al día, sin pendientes'
                            : open == 0
                                ? 'Tareas hechas · falta enviar ${widget.unsent == 1 ? '1 registro' : '${widget.unsent} registros'}'
                                : 'Tareas del turno: $done de $total',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: gInk),
                      ),
                    ),
                    if (open > 0 || full) Text('${(f * 100).round()}%', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: gInk)),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    height: 7,
                    color: gLine,
                    alignment: Alignment.centerLeft,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(end: f),
                      duration: const Duration(milliseconds: 500),
                      curve: Curves.easeOutCubic,
                      builder: (_, v, __) => FractionallySizedBox(
                        widthFactor: v.clamp(0.0, 1.0),
                        child: const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(colors: [gBlue, gInk]),
                          ),
                          child: SizedBox.expand(),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
