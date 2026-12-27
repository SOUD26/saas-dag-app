import 'package:flutter/material.dart';

import '../supabase.dart';
import '../theme.dart';

/// De quién es la posible falta de un caso, cuál es y por qué. Lo decide la base (`private.case_faults`, que contesta
/// `public.case_fault_person`): la pantalla solo lo dice. Nunca se deduce de `alerts.guard_id`, que es la persona con quien
/// se conversa (docs/disenos/de-quien-es-la-falta.md).
class FaultPerson {
  const FaultPerson({
    this.guardId,
    this.name,
    this.fault,
    this.faultLabel,
    this.why,
    this.notes = const [],
    this.talkGuardId,
    this.talkName,
    this.recordedGuardId,
    this.recordedName,
    this.changed,
  });

  /// Quien faltó según los registros, y a qué. null = según los registros nadie faltó.
  final String? guardId, name, fault, faultLabel;

  /// La explicación completa, lista para mostrar.
  final String? why;

  /// Lo que además conviene saber antes de decidir (cambió de puesto, ya tiene su caso…).
  final List<String> notes;

  /// De quién habla el caso.
  final String? talkGuardId, talkName;

  /// A quién se le registró.
  final String? recordedGuardId, recordedName;

  /// Caso cerrado con falta y los registros ya no la dicen.
  final String? changed;

  static FaultPerson? parse(Object? v) {
    if (v is! Map) return null;
    String? s(String k) => v[k] as String?;
    return FaultPerson(
      guardId: s('guard_id'),
      name: s('name'),
      fault: s('fault'),
      faultLabel: s('fault_label'),
      why: s('why'),
      notes: [for (final n in (v['notes'] as List?) ?? const []) '$n'],
      talkGuardId: s('talk_guard_id'),
      talkName: s('talk_name'),
      recordedGuardId: s('recorded_guard_id'),
      recordedName: s('recorded_name'),
      changed: s('changed'),
    );
  }

  static Future<FaultPerson?> load(String alertId) async =>
      parse(await supabase.rpc('case_fault_person', params: {'p_alert': alertId}));

  /// A quién se le registraría la falta. Si según los registros nadie faltó, la administración puede no estar de acuerdo:
  /// al corregir un caso cerrado, quien ya la tenía; si no, la persona de quien habla el caso.
  ({String id, String name})? who({bool closed = false}) {
    final options = [(guardId, name), if (closed) (recordedGuardId, recordedName), (talkGuardId, talkName)];
    for (final (id, n) in options) {
      if (id != null) return (id: id, name: n ?? 'el guarda');
    }
    return null;
  }

  /// La explicación. En una alerta que no es de un puesto (foto, ronda…) la base da la persona y la falta, y aquí se dicen.
  String? get line => why ?? (guardId != null && faultLabel != null ? 'Posible falta de $name: ${faultLabel!.toLowerCase()}. Usted decide.' : null);
}

/// La explicación y lo que conviene saber, en un recuadro. No dibuja nada si no hay qué decir.
class FaultWhy extends StatelessWidget {
  const FaultWhy(this.person, {super.key});
  final FaultPerson person;

  @override
  Widget build(BuildContext context) {
    final lines = [if (person.line != null) person.line!, ...person.notes];
    if (lines.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: const Color(0xFFFFF3E0), borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final (i, l) in lines.indexed)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 6),
            child: Text(l, style: TextStyle(fontWeight: i == 0 ? FontWeight.w700 : FontWeight.w500)),
          ),
      ]),
    );
  }
}

/// "Justificada" o "Falta de Juan": las dos opciones de quien decide, en el caso y en "Cerrar ausencia" de Turnos.
/// Ninguna sale marcada: la falta nunca es automática (contrato de turnos, R15).
class FaultChoice extends StatelessWidget {
  const FaultChoice({super.key, required this.outcome, required this.onChanged, required this.name, this.blocked, this.justifiedHint = 'Había una razón válida o fue una falsa alarma.'});
  final String? outcome; // justified | fault
  final ValueChanged<String> onChanged;

  /// De quién sería la falta. null = de nadie: no se puede elegir, y [blocked] dice por qué.
  final String? name;
  final String? blocked;
  final String justifiedHint;

  @override
  Widget build(BuildContext context) {
    const bold = TextStyle(fontWeight: FontWeight.w700);
    void pick(String? v) {
      if (v != null) onChanged(v);
    }

    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      RadioListTile<String>(
        contentPadding: EdgeInsets.zero,
        value: 'justified',
        groupValue: outcome,
        onChanged: pick,
        title: const Text('Justificada', style: bold),
        subtitle: Text(justifiedHint),
      ),
      RadioListTile<String>(
        contentPadding: EdgeInsets.zero,
        value: 'fault',
        groupValue: outcome,
        onChanged: name == null ? null : pick,
        title: Text(name == null ? 'Falta del guarda' : 'Falta de $name', style: bold),
        subtitle: Text(name == null ? (blocked ?? 'No disponible: esta alerta no es de un guarda.') : 'Se registra y se le avisa.',
            style: const TextStyle(color: AppColors.muted)),
      ),
    ]);
  }
}
