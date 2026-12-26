import 'vista_datos.dart';

/// Lo que alcanza a ver una cámara, contado por la escena: los puestos, por su nombre, y las entradas, por su id.
typedef LoQueVe = ({Set<String> puestos, Set<String> entradas});

/// Qué ven las cámaras de un sitio. La cuenta la hace la escena, con la misma geometría con que dibuja el abanico; aquí se dice con palabras, y lo
/// que no se sabe se dice: nunca se lee "ninguna" si no se pudo contar.
class Vigilancia {
  const Vigilancia({required this.sitio, required this.marcas, required this.cuenta, required this.sinMapa});
  final SitioVista sitio;

  /// Las que se ven en el mapa: las guardadas, o las que se están editando.
  final List<MarcaEditada> marcas;

  /// Por el id de cada cámara. Nulo mientras la escena no conteste.
  final Map<String, LoQueVe>? cuenta;
  final bool sinMapa;

  bool get conCamaras => marcas.any((m) => m.esCamara);
  bool get _contadas => cuenta != null && marcas.every((m) => !m.esCamara || cuenta!.containsKey(m.id));

  /// Por qué no se puede decir todavía. Nulo: ya se sabe.
  String? get falta => sinMapa
      ? 'No se pudo calcular qué ven las cámaras: este equipo no abrió el mapa.'
      : _contadas
          ? null
          : 'Calculando qué ven las cámaras…';

  /// Los puestos sin lugar en el modelo: de ellos no se sabe quién los ve. Nulo: no falta ninguno.
  String? get _sinLugar {
    final marcados = sitio.modelo?.puestos ?? const <String>{};
    if (marcados.isEmpty) return 'El lugar de los puestos no está marcado: no se sabe si los ve.';
    final faltan = {for (final g in sitio.guardas) if (!marcados.contains(g.puesto)) g.puesto}.toList();
    if (faltan.isEmpty && sitio.puestos <= marcados.length) return null;
    return switch (faltan) {
      [] => 'El lugar de algunos puestos no está marcado: no se sabe si los ve.',
      [final uno] => 'El lugar de $uno no está marcado: no se sabe si lo ve.',
      [...final otros, final ultimo] => 'El lugar de ${otros.join(', ')} y $ultimo no está marcado: no se sabe si los ve.',
    };
  }

  /// Debajo del nombre de una cámara en la lista.
  String enLista(MarcaEditada camara) => _veAlgo(camara) ? 'Ve: ${alcanza(camara)}' : alcanza(camara);

  bool _veAlgo(MarcaEditada camara) => falta == null && _nombres(cuenta![camara.id]!).isNotEmpty;

  String get _nada => _sinLugar == null ? 'No alcanza ningún puesto ni entrada.' : 'No alcanza ninguna entrada. $_sinLugar';

  List<String> _nombres(LoQueVe v) => [...v.puestos, for (final m in marcas) if (v.entradas.contains(m.id)) m.nombre];

  /// Los nombres de lo que alcanza a ver una cámara, o por qué no se dice ninguno.
  String alcanza(MarcaEditada camara) {
    if (falta != null) return falta!;
    final nombres = _nombres(cuenta![camara.id]!);
    return nombres.isEmpty ? _nada : nombres.join(', ');
  }

  /// Los puestos de los que no se sabe, si algo sí alcanza a ver.
  String? salvo(MarcaEditada camara) => _veAlgo(camara) ? _sinLugar : null;

  /// En una sola frase, todo lo que se sabe y lo que no.
  String deCamara(MarcaEditada camara) => _veAlgo(camara) ? ['${enLista(camara)}.', if (_sinLugar case final t?) t].join(' ') : alcanza(camara);

  /// Qué cámara ve esa entrada.
  String deEntrada(MarcaEditada entrada) {
    if (falta != null) return falta!;
    final n = _camaras((v) => v.entradas.contains(entrada.id));
    return n.isEmpty ? 'Ninguna cámara la ve.' : 'La ve: ${n.join(', ')}.';
  }

  /// "Cámara que lo ve", en la ficha de un guarda.
  String dePuesto(String puesto) {
    if (!(sitio.modelo?.puestos.contains(puesto) ?? false)) return 'No se sabe: su puesto no está marcado en el mapa';
    if (sinMapa) return 'No se pudo calcular';
    if (falta != null) return falta!;
    final n = _camaras((v) => v.puestos.contains(puesto));
    return n.isEmpty ? 'Ninguna' : n.join(', ');
  }

  List<String> _camaras(bool Function(LoQueVe) ve) => [for (final m in marcas) if (m.esCamara && ve(cuenta![m.id]!)) m.nombre];

  /// Sin el modelo no hay edificios que tapen.
  String? get aviso => sitio.modelo == null && conCamaras ? 'Sin el modelo 3D del sitio no se cuenta lo que tapan los edificios.' : null;
}
