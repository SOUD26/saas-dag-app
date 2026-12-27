import 'dart:math' as math;

import 'vista_lleva.dart';
import 'vista_modelo.dart' show Lugar;

/// El contorno de un sitio: sus esquinas en orden. La última se une con la primera cuando está cerrado.
class FormaEditada extends Puesta<FormaEditada> {
  const FormaEditada(this.esquinas, {this.cerrada = true, super.activo, super.nuevo}) : super(id: kId, nombre: 'el contorno');

  /// Un sitio tiene uno solo.
  static const kId = 'contorno';

  /// Latitud y longitud de cada una.
  final List<(double, double)> esquinas;
  final bool cerrada;

  @override
  Map<String, Object?> get datos => {'forma': '$cerrada ${esquinas.join(' ')}'};

  @override
  FormaEditada tomar(String dato, FormaEditada otra) => _copia(esquinas: otra.esquinas, cerrada: otra.cerrada);

  @override
  FormaEditada con({String? nombre, bool? activo, (double, double)? lugar, bool? nuevo}) => _copia(activo: activo, nuevo: nuevo);

  FormaEditada _copia({List<(double, double)>? esquinas, bool? cerrada, bool? activo, bool? nuevo}) =>
      FormaEditada(esquinas ?? this.esquinas, cerrada: cerrada ?? this.cerrada, activo: activo ?? this.activo, nuevo: nuevo ?? this.nuevo);
}

/// Cuántas esquinas acepta la base (`private.outline_check`).
const kEsquinas = 100;

/// El contorno de un sitio mientras se dibuja. Si la forma sirve, y qué deja fuera, lo contesta la base.
class BorradorContorno extends LoQueLleva<FormaEditada, BorradorContorno> {
  /// [guardada]: la que hay en la base, puesta o quitada. Nulo: nunca tuvo.
  BorradorContorno(this._guardada) : super([if (_guardada != null) _guardada]);

  final FormaEditada? _guardada;

  /// Cómo estaba antes de cada cambio, hasta el principio.
  final List<FormaEditada?> _antes = [];

  FormaEditada? get _forma => punto(FormaEditada.kId);
  List<(double, double)> get esquinas => activos.firstOrNull?.esquinas ?? const [];
  bool get cerrado => activos.firstOrNull?.cerrada ?? false;

  /// Se está dibujando y falta cerrarlo.
  bool get aMedias => esquinas.isNotEmpty && !cerrado;
  @override
  bool get lleno => esquinas.length >= kEsquinas;

  void _dejar(FormaEditada? f) => dejar([
        if (f != null) f.con(nuevo: _guardada == null) else if (_guardada case final g?) g.con(activo: false),
      ]);
  void _cambiar(FormaEditada? f) {
    _antes.add(_forma);
    _dejar(f);
  }

  void _poner(List<(double, double)> l, {required bool cerrada}) => _cambiar(l.isEmpty ? null : FormaEditada(List.unmodifiable(l), cerrada: cerrada));

  /// La esquina que sigue. Falso: ya no cabe.
  bool agregar((double, double) lugar) {
    if (lleno) return false;
    _poner([...esquinas, _exacto(lugar)], cerrada: false);
    return true;
  }

  void cerrar() => _poner(esquinas, cerrada: true);
  void moverEsquina(int i, (double, double) lugar) => _poner([...esquinas]..[i] = _exacto(lugar), cerrada: true);

  /// Una nueva en el lado que sale de la esquina [i]. Falso: ya no cabe.
  bool partirLado(int i, (double, double) lugar) {
    if (lleno) return false;
    _poner([...esquinas]..insert(i + 1, _exacto(lugar)), cerrada: true);
    return true;
  }

  /// Con dos no hay forma: se vuelve a dibujar desde ahí.
  void quitarEsquina(int i) {
    final l = [...esquinas]..removeAt(i);
    _poner(l, cerrada: l.length > 2);
  }

  /// La mitad del lado que sale de la esquina [i].
  (double, double) mitad(int i) {
    final a = esquinas[i], b = esquinas[(i + 1) % esquinas.length];
    return ((a.$1 + b.$1) / 2, (a.$2 + b.$2) / 2);
  }

  /// Siete decimales: un centímetro. Así lo que vuelve de la base es igual a lo que se mandó.
  static (double, double) _exacto((double, double) p) => (_siete(p.$1), _siete(p.$2));
  static double _siete(double v) => (v * 1e7).roundToDouble() / 1e7;

  @override
  void quitar(String id) => _cambiar(null);
  @override
  bool volverAPoner(String id) {
    _cambiar(_forma!.con(activo: true));
    return true;
  }

  @override
  bool get puedeDeshacer => _antes.isNotEmpty;
  @override
  void deshacer() => _dejar(_antes.removeLast());

  @override
  FormaEditada? get incompleta => aMedias ? activos.first : null;

  /// Un contorno no se junta con otro: vale entero el que la persona tiene en pantalla.
  @override
  ({BorradorContorno borrador, List<String> perdidos}) juntar(BorradorContorno hoy) {
    hoy._antes.addAll(_antes);
    hoy._dejar(activos.firstOrNull);
    return (borrador: hoy, perdidos: const []);
  }
}

/// "23.4 hectáreas, 1.9 km de orilla": cuánto encierra, y el largo de su línea. [en]: las esquinas en metros.
String medidasDe(List<Lugar> en) {
  var doble = 0.0, orilla = 0.0;
  for (final (i, a) in en.indexed) {
    final b = en[(i + 1) % en.length];
    doble += a.$1 * b.$2 - b.$1 * a.$2;
    orilla += math.sqrt(math.pow(b.$1 - a.$1, 2) + math.pow(b.$2 - a.$2, 2));
  }
  final m2 = doble.abs() / 2;
  final area = m2 < 9995 ? '${conComas(m2)} m²' : '${(m2 / 1e4).toStringAsFixed(1)} hectáreas';
  return 'Encierra $area. Su orilla mide ${orilla < 9995 ? '${conComas(orilla)} m' : '${(orilla / 1000).toStringAsFixed(1)} km'}.';
}

/// 1,200: como los escribe la base en sus mensajes.
String conComas(double v) => v.round().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',');
