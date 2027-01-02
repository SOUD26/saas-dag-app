import 'package:flutter/material.dart';

// Aviso a quien cambia el recorrido mientras alguien hace la ronda (docs/disenos/ronda-completa.md). La ronda en curso termina con los
// puntos que tenía: el cambio vale desde la siguiente. Qué rondas hay lo dice la base (`en_curso` de `patrol_status`); aquí se decide
// cuáles toca el cambio y con qué palabras se dice. Lo usan la ficha del sitio y la vista 3D: no importa nada de `lib/screens/`.

typedef AvisoRonda = ({String titulo, List<String> renglones});

/// Los puntos activos de un sitio: id del punto → id de su puesto (null = todo el sitio).
typedef Recorrido = Map<String, String?>;

/// Lo que se le dice a quien va a guardar, o null si el cambio no toca ninguna ronda en curso (o solo cambia nombres).
AvisoRonda? avisoRondaEnCurso(List<dynamic> enCurso, Recorrido antes, Recorrido despues) {
  final tocadas = [
    for (final r in enCurso.cast<Map<dynamic, dynamic>>())
      if (_cambia(_puntosDe(r, antes), _puntosDe(r, despues))) r,
  ];
  if (tocadas.isEmpty) return null;
  if (tocadas.length > 1) {
    return (
      titulo: 'Hay ${tocadas.length} rondas en curso',
      renglones: [
        for (final r in tocadas) '${r['post'] ?? 'Todo el sitio'}: ${r['guarda'] ?? 'sin guarda en este momento'}, ${_lleva(r)}',
        'Terminan con los puntos que tenían. Si a alguna le falta uno, se avisará. Su cambio vale desde la ronda siguiente.',
      ],
    );
  }
  final r = tocadas.single;
  final guarda = r['guarda'] as String?, puesto = r['post'] as String?;
  final donde = puesto == null ? '' : ' en $puesto';
  if (r['vencida'] == true) {
    return (
      titulo: guarda != null ? 'La ronda de $guarda aún no se cierra' : 'Hay una ronda$donde que aún no se cierra',
      renglones: ['Lleva ${_lleva(r)} y termina con los que tenía. Si le falta alguno, se avisará. Su cambio vale desde la ronda siguiente.'],
    );
  }
  if (guarda == null) {
    return (
      titulo: 'Hay una ronda en curso$donde, sin guarda en este momento',
      renglones: [
        'Lleva ${_lleva(r)}. Quien reciba el ${puesto == null ? 'turno' : 'puesto'} la termina con los que tenía. Su cambio vale desde la ronda siguiente.',
      ],
    );
  }
  return (
    titulo: '$guarda está haciendo una ronda',
    renglones: ['Lleva ${_lleva(r)} y la termina con los que tenía. Si le falta alguno, se avisará. Su cambio vale desde la ronda siguiente.'],
  );
}

String _lleva(Map<dynamic, dynamic> r) => '${r['leidos']} de ${r['total']} ${r['total'] == 1 ? 'punto' : 'puntos'}';

Set<String> _puntosDe(Map<dynamic, dynamic> ronda, Recorrido puntos) =>
    {for (final p in puntos.entries) if (ronda['zoned'] != true || p.value == ronda['post_id']) p.key};

bool _cambia(Set<String> a, Set<String> b) => a.length != b.length || !a.containsAll(b);

/// Muestra el aviso. true = guardar; false = volver sin guardar (también si se cierra tocando fuera).
Future<bool> confirmarRondaEnCurso(BuildContext context, AvisoRonda aviso) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(aviso.titulo),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final (i, t) in aviso.renglones.indexed) Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 8), child: Text(t)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Volver')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Guardar')),
        ],
      ),
    ) ??
    false;
