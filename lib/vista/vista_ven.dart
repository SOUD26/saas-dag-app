import 'dart:math' as math;

import '../models/profile.dart' show AppRole;
import 'vista_datos.dart';
import 'vista_lugares.dart';
import 'vista_piezas.dart' show unidos;

/// Lo que alcanza a ver una cámara, contado por la escena: los puestos, por su nombre, y las entradas, por su id.
typedef LoQueVe = ({Set<String> puestos, Set<String> entradas});

/// Qué ven las cámaras de un sitio. La cuenta la hace la escena, con la misma geometría con que dibuja el abanico; aquí se dice con palabras, y lo
/// que no se sabe se dice: nunca se lee "ninguna" si no se pudo contar.
class Vigilancia {
  Vigilancia({required this.sitio, required this.marcas, required this.cuenta, required this.sinMapa, required this.leido, required this.puede, required this.rol})
      : _enMaqueta = {for (final m in marcasEnMaqueta(sitio, marcas).keys) m.id};
  final SitioVista sitio;

  /// Las guardadas, o las que se están editando.
  final List<MarcaEditada> marcas;

  /// Las que recibe la escena: solo de esas contesta, y solo por esas se pregunta.
  final Set<String> _enMaqueta;

  /// Por el id de cada cámara. Nulo mientras la escena no conteste.
  final Map<String, LoQueVe>? cuenta;
  final bool sinMapa;

  /// La ubicación del sitio se pudo leer.
  final bool leido;

  /// Quien mira: si puede poner y quitar marcas, y su rol.
  final bool puede;
  final AppRole? rol;

  bool get conCamaras => marcas.any((m) => m.esCamara);
  Iterable<MarcaEditada> get _miran => marcas.where((m) => m.esCamara && sale(m));

  /// Hay alguna cámara de la que la escena puede contestar.
  bool get cuentaAlguna => _miran.isNotEmpty;
  bool get _contadas => cuenta != null && _miran.every((m) => cuenta!.containsKey(m.id));

  bool sale(MarcaEditada m) => _enMaqueta.contains(m.id);

  /// Por qué una no sale en el mapa, y qué hacer. Nulo: sí sale.
  String? noSale(MarcaEditada m) {
    if (sale(m)) return null;
    final n = m.nombre.trim().isEmpty ? m.tipo.nombre : m.nombre, q = metrosDesde(sitio, m.lugar);
    if (q == null) return '${sinUbicacion(leida: leido)}, por eso $n no sale en el mapa.${leido ? ' ${ponerUbicacion(rol)}' : ''}';
    final lejos = '$n no sale en el mapa: está a ${largoDe(math.sqrt(q.$1 * q.$1 + q.$2 * q.$2))} del centro del sitio.';
    if (!puede) return '$lejos $kAvise';
    final corrija = corrigeUbicacion(rol) ? 'corríjala en $kAppDePruebas, en la ficha del sitio' : 'avise a la administración';
    return '$lejos Si la ubicación del sitio está mal, $corrija. Si está bien, quite $n y póngala en su lugar.';
  }

  List<String> _afuera({required bool camaras}) => [for (final m in marcas) if (m.esCamara == camaras && !sale(m)) m.nombre];

  /// Las cámaras que no entran en los porcentajes.
  String? get sinContar => switch (_afuera(camaras: true)) {
        [] => null,
        final l => 'No cuenta ${unidos(l)}: ${l.length == 1 ? 'no sale' : 'no salen'} en el mapa.',
      };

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

  /// Debajo del nombre de una entrada o una cámara en la lista.
  String enLista(MarcaEditada m) => !sale(m) ? 'No sale en el mapa' : m.esCamara ? _loQueVe(m) : m.tipo.nombre;

  String _loQueVe(MarcaEditada camara) => _veAlgo(camara) ? 'Ve: ${alcanza(camara)}' : alcanza(camara);

  bool _veAlgo(MarcaEditada camara) => falta == null && _nombres(cuenta![camara.id]!).isNotEmpty;

  String get _nada {
    final todas = _afuera(camaras: false).isEmpty;
    return switch (_sinLugar) {
      null => 'No alcanza ningún puesto ni entrada${todas ? '' : ' de los que salen en el mapa'}.',
      final falta => 'No alcanza ninguna entrada${todas ? '' : ' de las que salen en el mapa'}. $falta',
    };
  }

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
  String deCamara(MarcaEditada camara) => _veAlgo(camara) ? ['${_loQueVe(camara)}.', if (_sinLugar case final t?) t].join(' ') : alcanza(camara);

  /// Qué cámara ve esa entrada.
  String deEntrada(MarcaEditada entrada) {
    if (falta != null) return falta!;
    final n = _camaras((v) => v.entradas.contains(entrada.id));
    return n.isEmpty ? (sinContar == null ? 'Ninguna cámara la ve.' : 'Ninguna cámara de las que salen en el mapa la ve.') : 'La ve: ${n.join(', ')}.';
  }

  /// "Cámara que lo ve", en la ficha de un guarda.
  String dePuesto(String puesto) {
    if (!(sitio.modelo?.puestos.contains(puesto) ?? false)) return 'No se sabe: su puesto no está marcado en el mapa';
    if (!cuentaAlguna) return 'No se sabe: las cámaras no salen en el mapa';
    if (sinMapa) return 'No se pudo calcular';
    if (falta != null) return falta!;
    final n = _camaras((v) => v.puestos.contains(puesto));
    return n.isEmpty ? (sinContar == null ? 'Ninguna' : 'Ninguna de las que salen en el mapa') : n.join(', ');
  }

  List<String> _camaras(bool Function(LoQueVe) ve) => [for (final m in _miran) if (ve(cuenta![m.id]!)) m.nombre];

  /// Sin el modelo no hay edificios que tapen.
  String? get aviso => sitio.modelo == null && conCamaras ? 'Sin el modelo 3D del sitio no se cuenta lo que tapan los edificios.' : null;
}
