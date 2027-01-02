/// Una alerta con alguien comprometido, como la manda el servidor (`alert_card.who` y `attend_state`).
/// [como]: `va` (va a cubrir y se le espera), `tarde` (no llegó), `cubierto` (ya está en el puesto) o null (nadie).
Map<String, dynamic> conQuienVa(Map<String, dynamic> fila, String? como, {String name = 'Persona A', Map<String, dynamic> who = const {}, Map<String, dynamic> card = const {}}) {
  if (como == null) return fila;
  final now = DateTime.now().toUtc();
  final until = como == 'tarde' ? now.subtract(const Duration(minutes: 2)) : now.add(const Duration(minutes: 20));
  return {
    ...fila,
    'attend_state': switch (como) { 'cubierto' => 'cumplido', 'tarde' => 'tarde', _ => 'en_camino' },
    'attend_name': name,
    'cover_shift': 't1',
    'alert_card': {
      ...?(fila['alert_card'] as Map?)?.cast<String, dynamic>(),
      ...tarjetaDeQuienVa(como, name: name, until: until, who: who),
      ...card,
    },
  };
}

Map<String, dynamic> tarjetaDeQuienVa(String como, {String name = 'Persona A', DateTime? until, Map<String, dynamic> who = const {}}) => {
      'unattended': como == 'tarde',
      'step': como == 'tarde' ? 2 : 1,
      'next': como == 'tarde' ? 'la administración' : 'monitoreo',
      if (como != 'cubierto') ...{
        'who': {
          'id': 'u9', 'name': name, 'how': 'cubre', 'until': until?.toUtc().toIso8601String(), 'note': null, 'moved': false,
          'valid': como != 'tarde', 'asked': null, 'asked_note': null, 'mine': false, ...who,
        },
        'wait': true,
        'decides': 'Decide el supervisor del sitio.',
      },
    };
