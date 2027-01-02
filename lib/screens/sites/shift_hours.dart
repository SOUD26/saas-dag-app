import '../../util/clock.dart';

/// Dueña de si las horas por turno cuadran con el horario del puesto (docs/disenos/un-puesto-un-guarda-en-la-ficha.md).
/// Avisa, no bloquea: ese número decide a qué hora sale el aviso de que falta el relevo cuando no hay turno cargado.

/// Un turno partido (varios al día en el mismo puesto) no se sugiere de menos de estas horas.
const kMinSplitShiftHours = 6;

final _timeRe = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');

bool validPostTime(String v) => _timeRe.hasMatch(v);
bool validShiftHours(int h) => h >= 1 && h <= 24;

/// Minutos que cubre el puesto. "Desde" igual a "Hasta" son 24 horas; si "Hasta" es menor, cruza la medianoche.
int coverMinutes(String from, String to) {
  int at(String v) => int.parse(v.substring(0, 2)) * 60 + int.parse(v.substring(3));
  final m = (at(to) - at(from)) % (24 * 60);
  return m == 0 ? 24 * 60 : m;
}

/// Horas por turno que sirven para un puesto que cubre [cover] horas: la más cercana por debajo y por encima de [written].
/// Sirve un turno que cubra todo, o varios iguales de [kMinSplitShiftHours] o más que quepan exactos.
List<int> suggestShiftHours(int cover, int written) {
  final fit = [
    for (var h = 1; h <= cover; h++)
      if (h == cover || (h >= kMinSplitShiftHours && cover % h == 0)) h,
  ];
  final below = fit.where((h) => h < written);
  final above = fit.where((h) => h > written);
  return [if (below.isNotEmpty) below.last, if (above.isNotEmpty) above.first];
}

String _hours(int h) => h == 1 ? '1 hora' : '$h horas';

/// Qué no cuadra y cómo corregirlo, o null si cuadra o falta un dato (de eso se ocupa el botón Guardar).
String? shiftHoursWarning(String from, String to, int shiftHours) {
  if (!validPostTime(from) || !validPostTime(to) || !validShiftHours(shiftHours)) return null;
  final minutes = coverMinutes(from, to);
  final cover = minutes ~/ 60;
  final range = '(${fmtTimeText(from)} a ${fmtTimeText(to)})';
  const tail = 'Puede guardarlo así, pero el aviso de que falta el relevo podría salir a una hora equivocada.';
  if (minutes % 60 != 0) {
    final covers = [if (cover > 0) _hours(cover), minutes % 60 == 1 ? '1 minuto' : '${minutes % 60} minutos'].join(' y ');
    return 'El puesto cubre $covers $range y los turnos se cuentan en horas completas. '
        'Cambie «Desde» o «Hasta». $tail';
  }
  final left = cover % shiftHours;
  if (left == 0) return null;
  final put = 'Ponga ${suggestShiftHours(cover, shiftHours).join(' o ')} en «Horas/turno»';
  if (shiftHours > cover) {
    return 'El puesto cubre ${_hours(cover)} $range y cada turno dura $shiftHours. $put o alargue el horario. $tail';
  }
  return 'El puesto cubre ${_hours(cover)} $range y con turnos de $shiftHours ${left == 1 ? 'queda' : 'quedan'} '
      '${_hours(left)} sin turno. $put, o cambie el horario. $tail';
}
