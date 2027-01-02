/// Una sola forma de decir "hace cuánto" en toda la app y la web (Isaac, 2026-12-11): nunca "hace 1298 min".
/// Menos de 1 min: "hace un momento"; menos de 1 h: minutos; menos de 1 día: horas; después: días.
String agoMinutes(num? minutes) {
  if (minutes == null) return '';
  final m = minutes.round();
  if (m < 1) return 'hace un momento';
  if (m < 60) return 'hace $m min';
  final h = m ~/ 60;
  if (m < 1440) return h == 1 ? 'hace 1 hora' : 'hace $h horas';
  final d = m ~/ 1440;
  return d == 1 ? 'hace 1 día' : 'hace $d días';
}

/// Lo mismo, desde una fecha. Una fecha del futuro (reloj del teléfono adelantado) cuenta como "ahora".
String agoFrom(DateTime? d) {
  if (d == null) return '';
  return agoMinutes(DateTime.now().difference(d).inMinutes);
}

/// "1 casa" / "3 casas".
String casasText(num n) => n == 1 ? '1 casa' : '$n casas';

/// "Fase Fase A" → "Fase A": quita la primera palabra si se repite (el servidor une tipo + nombre).
String dedupeFirstWord(String s) {
  final w = s.trim().split(RegExp(r'\s+'));
  if (w.length > 1 && w[0].toLowerCase() == w[1].toLowerCase()) return w.sublist(1).join(' ');
  return s.trim();
}

/// "Fase A" aunque el tipo y el nombre ya lo digan (evita "Fase Fase A").
String areaTitle(Object? kind, Object? name) {
  final k = '${kind ?? ''}'.trim();
  final n = '${name ?? ''}'.trim();
  if (k.isEmpty) return n;
  if (n.toLowerCase().startsWith(k.toLowerCase())) return n;
  return '$k $n';
}
