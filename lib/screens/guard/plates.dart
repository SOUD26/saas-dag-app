import '../../supabase.dart';

/// Tipo de vehículo deducido del prefijo de la placa, según las reglas del país de la empresa
/// (tabla `countries`, columna `plate_rules`). Sin reglas o con prefijo desconocido: null (queda sin marcar).
class PlateGuess {
  const PlateGuess(this.kind, this.label);

  /// 'vehicle' (carro o camión) o 'motorcycle' (moto).
  final String kind;

  /// Cómo se llama ese prefijo en el país ("Particular", "Moto"…).
  final String label;
}

/// Letras con que empieza la placa, solo si ya viene un dígito detrás (así "M" no se confunde con "MI" mientras se escribe).
String? plateLetters(String plate) {
  final s = plate.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  final m = RegExp(r'^([A-Z]{1,3})[0-9]').firstMatch(s);
  return m?.group(1);
}

PlateGuess? guessPlateKind(Map<String, dynamic>? rules, String plate) {
  final prefixes = rules?['prefixes'];
  final letters = plateLetters(plate);
  if (prefixes is! Map || letters == null) return null;
  final r = prefixes[letters];
  if (r is! Map) return null;
  final kind = r['kind'];
  if (kind != 'vehicle' && kind != 'motorcycle') return null;
  return PlateGuess(kind as String, (r['label'] as String?) ?? letters);
}

/// País y reglas de la empresa de quien llama (función `my_country`). null si no hay señal o no hay reglas.
Future<Map<String, dynamic>?> loadMyCountry() async {
  try {
    final r = await supabase.rpc('my_country').timeout(const Duration(seconds: 6));
    return r is Map ? Map<String, dynamic>.from(r) : null;
  } catch (_) {
    return null;
  }
}
