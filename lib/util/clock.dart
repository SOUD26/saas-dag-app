/// Un solo punto para escribir horas en toda la app (Isaac, 2026-12-13).
/// Cada empresa elige 12 h ("3:05 PM") o 24 h ("15:05"); por defecto 12 h.
/// El valor viene de `companies.time_format` y llega con la ficha de quien entró (también sin señal).
/// Nadie debe armar una hora a mano con `padLeft`: se usa una de estas funciones.
class Clock {
  Clock._();

  /// true = 24 h. Hasta saber la empresa se usa 12 h (el valor de fábrica).
  static bool use24h = false;

  /// Interpreta el valor guardado en la base: '24h' = 24 horas, cualquier otra cosa = 12 horas.
  static void setFromDb(Object? value) => use24h = value == '24h';

  static String _two(int n) => n.toString().padLeft(2, '0');

  /// Para GUARDAR (siempre 24 h, "07:05"): lo guardado no cambia cuando la empresa cambia de formato.
  static String store(int hour, int minute) => '${_two(hour)}:${_two(minute)}';

  /// Hora y minuto sueltos (0-23, 0-59).
  static String hm(int hour, int minute) {
    if (use24h) return '${_two(hour)}:${_two(minute)}';
    final h12 = hour % 12 == 0 ? 12 : hour % 12;
    return '$h12:${_two(minute)} ${hour < 12 ? 'AM' : 'PM'}';
  }
}

/// Hora de una fecha, tal como viene (quien llama ya la pasó a hora local si hace falta).
String timeOf(DateTime d) => Clock.hm(d.hour, d.minute);

/// "13/12 3:05 PM".
String fmtDayTime(DateTime d) => '${_dm(d)} ${timeOf(d)}';

/// Solo la hora si es de hoy ("3:05 PM"); si no, con día y mes ("13/12 3:05 PM"). Para mensajes y avisos que pueden
/// ser de otro día: una hora sola de un mensaje viejo se lee como si fuera de hoy. De hace más de medio año, también el año
/// (igual que `private.hora` en la base).
String fmtWhen(DateTime d, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final today = d.year == n.year && d.month == n.month && d.day == n.day;
  if (today) return timeOf(d);
  return n.difference(d).inDays.abs() < 180 ? fmtDayTime(d) : fmtFullDateTime(d);
}

/// "hoy 3:05 PM", "ayer 3:05 PM" o "13/12 3:05 PM".
String fmtNear(DateTime d, {DateTime? now}) {
  final n = now ?? DateTime.now();
  bool on(DateTime x) => d.year == x.year && d.month == x.month && d.day == x.day;
  if (on(n)) return 'hoy ${timeOf(d)}';
  if (on(DateTime(n.year, n.month, n.day - 1))) return 'ayer ${timeOf(d)}';
  return '${d.day}/${d.month} ${timeOf(d)}';
}

/// "desde las 3:05 PM" si es de hoy; si no, "desde el 13/12 a las 3:05 PM".
String fmtSince(DateTime d, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final today = d.year == n.year && d.month == n.month && d.day == n.day;
  return today ? 'desde las ${timeOf(d)}' : 'desde el ${_dm(d)} a las ${timeOf(d)}';
}

const _days = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];
const _months = [
  'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre',
];

/// El día de una hora que no es de hoy, para decirlo en una frase: "miércoles 23", o "miércoles 23 de noviembre" si no es de este
/// mes. Nulo si es de hoy.
String? fmtDayName(DateTime d, {DateTime? now}) {
  final n = now ?? DateTime.now();
  if (d.year == n.year && d.month == n.month && d.day == n.day) return null;
  return '${_days[d.weekday - 1]} ${d.day}${d.month == n.month && d.year == n.year ? '' : ' de ${_months[d.month - 1]}'}';
}

const _weekdays = ['lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'];

/// "mié 06/01".
String fmtDayShort(DateTime d) => '${_weekdays[d.weekday - 1]} ${_dm(d)}';

/// De una hora a otra: "6:00 AM a 6:00 PM" si es el mismo día; si no, cada una con el suyo ("mié 06/01 12:00 PM a mié 13/01 12:00 PM").
/// Con [day] dice el día también cuando es el mismo. Las dos horas vienen ya en hora local.
String fmtSpan(DateTime from, DateTime to, {bool day = false, String join = ' a '}) {
  final same = from.year == to.year && from.month == to.month && from.day == to.day;
  final first = same && !day ? timeOf(from) : '${fmtDayShort(from)} ${timeOf(from)}';
  return '$first$join${same ? timeOf(to) : '${fmtDayShort(to)} ${timeOf(to)}'}';
}

/// "a las 3:05 PM" si es de hoy; si no, "el mié 06/01 a las 3:05 PM".
String fmtAt(DateTime d, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final today = d.year == n.year && d.month == n.month && d.day == n.day;
  return today ? 'a las ${timeOf(d)}' : 'el ${fmtDayShort(d)} a las ${timeOf(d)}';
}

/// "13/12/2026 3:05 PM".
String fmtFullDateTime(DateTime d) => '${_dm(d)}/${d.year} ${timeOf(d)}';

String _dm(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';

/// Hora guardada como texto "HH:mm" o "HH:mm:ss" (horarios de turno, ventanas de la empresa). Si no se entiende, se devuelve igual.
String fmtTimeText(String? v) {
  if (v == null) return '';
  final m = RegExp(r'^\s*(\d{1,2}):(\d{2})').firstMatch(v);
  if (m == null) return v;
  final h = int.parse(m.group(1)!), mi = int.parse(m.group(2)!);
  if (h > 23 || mi > 59) return v;
  return Clock.hm(h, mi);
}
