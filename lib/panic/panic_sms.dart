import '../place.dart';
import '../util/clock.dart';

/// Texto del SMS de respaldo del pánico: cabe en un solo mensaje (160 caracteres) y sin tildes,
/// que obligarían a partirlo. La ubicación nunca se recorta; si falta espacio se acortan los nombres.
/// Sin [site] es un SOS en ruta (supervisor o administrador): dice "en ruta" en vez del sitio.
String panicSmsText({
  required String name,
  String? site,
  required DateTime start,
  required bool queued,
  required Place pos,
  required DateTime now,
  String? phone,
}) {
  final l = start.toLocal();
  // El SMS de pánico siempre va en 24 h: más corto y sin AM/PM que se preste a confusión (lo leen personas fuera de la app).
  final hm = Clock.store(l.hour, l.minute);
  final age = pos.at == null ? null : now.difference(pos.at!);
  // Una posición de más de 12 horas puede ser de otro puesto: se dice que no hay.
  final where = !pos.hasFix || (age != null && age.inHours >= 12)
      ? 'Ubic: sin GPS'
      : 'maps.google.com/?q=${pos.lat!.toStringAsFixed(5)},${pos.lng!.toStringAsFixed(5)}'
          '${age == null ? '' : ' (hace ${age.inMinutes < 60 ? '${age.isNegative ? 0 : age.inMinutes} min' : '${age.inHours} h'})'}';
  final call = _plain(phone ?? '');
  final tail = ', $hm. ${queued ? 'No llego al sistema' : 'Sin atender'}. $where${call.isEmpty ? '' : ' Llame: $call'}';
  const head = 'PANICO: ';
  var who = _plain(name);
  var place = site == null ? 'ruta' : _plain(site);
  final room = 160 - head.length - tail.length - ' en '.length;
  if (who.length + place.length > room) {
    final half = room ~/ 2;
    if (who.length <= half) {
      place = _cut(place, room - who.length);
    } else if (place.length <= half) {
      who = _cut(who, room - place.length);
    } else {
      who = _cut(who, room - half);
      place = _cut(place, half);
    }
  }
  return '$head$who en $place$tail';
}

/// Dónde dice el SMS del guarda que está: el sitio que tiene elegido, o lo último que el servidor le guardó al teléfono
/// (`panic_lane_info`). Si el servidor dijo que no tiene ningún sitio (`off_duty`), se dice eso y no "su sitio".
String panicGuardPlace({String? chosen, required Map<String, dynamic> info}) =>
    chosen ??
    (info['site_name'] as String?) ??
    (info['off_duty'] == true ? 'ningun sitio (no esta de turno)' : 'su sitio');

String _cut(String s, int max) => max <= 0 ? '' : (s.length <= max ? s : s.substring(0, max).trimRight());

String _plain(String s) {
  const from = 'áàâäãéèêëíìîïóòôöõúùûüñçÁÀÂÄÃÉÈÊËÍÌÎÏÓÒÔÖÕÚÙÛÜÑÇ';
  const to = 'aaaaaeeeeiiiiooooouuuuncAAAAAEEEEIIIIOOOOOUUUUNC';
  final out = StringBuffer();
  for (final c in s.split('')) {
    final i = from.indexOf(c);
    out.write(i >= 0 ? to[i] : c);
  }
  return out.toString().replaceAll(RegExp(r'[^\x20-\x7E]|[\[\]{}\\^~|`]'), '').trim();
}