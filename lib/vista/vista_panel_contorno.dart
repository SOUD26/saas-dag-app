import 'package:flutter/material.dart';

import 'vista_contorno.dart';
import 'vista_datos.dart';
import 'vista_edicion_contorno.dart';
import 'vista_lugares.dart';
import 'vista_panel.dart';
import 'vista_piezas.dart';

// Dibujar el contorno de un sitio: qué se lee y qué se toca (docs/disenos/vista-contorno.md, "Cómo se ve" y "Mensajes").

class PartesContorno extends PartesPanel {
  const PartesContorno(super.estado, this.x);
  @override
  final EdicionContorno x;

  @override
  String get titulo => 'Contorno del sitio';
  @override
  String get lo => 'el contorno';
  @override
  String get losDelSitio => 'el contorno';
  @override
  String get loQueCambio => 'el contorno';
  @override
  ({String dice, String mio, String suyo}) get conflicto =>
      (dice: 'Otra persona cambió el contorno mientras usted editaba. No se guardó nada.', mio: 'Usar el mío', suyo: 'Usar el nuevo');

  @override
  List<Widget> alQuitar(SitioVista s) => const [];

  /// Dibujando, al lado va Cerrar.
  @override
  Widget get deshacer => x.poniendo && x.borrador.aMedias ? dosBotones(super.deshacer, BotonPanel('Cerrar', x.sePuedeCerrar ? x.cerrarForma : null, fuerte: true)) : super.deshacer;
  @override
  List<Widget> get alPoner => [deshacer];

  static Widget _soloSeVe(SitioVista s) =>
      Text('Por ahora solo se ve. La llegada y las alertas siguen usando el círculo de ${conComas(s.radio)} m.', style: kNota.copyWith(color: kTinta));

  static const _alto = SizedBox(height: 10);

  @override
  List<Widget> poniendo(SitioVista s) => [
        Text(
          switch (x.esquinas.length) {
            0 => 'Toque en el mapa la primera esquina del terreno.',
            < 3 => 'Toque la siguiente esquina.',
            _ => kSiga,
          },
          style: kFuerte.copyWith(fontSize: 18),
        ),
        ..._volverAPonerlo,
        _alto,
        _soloSeVe(s),
      ];

  /// Lo quitaron antes, o lo acaba de quitar.
  List<Widget> get _volverAPonerlo => [
        if (x.borrador.quitados.isNotEmpty) ...[
          _alto,
          const Text('Este sitio tuvo un contorno.', style: kFuerte),
          const SizedBox(height: 8),
          BotonPanel('Volver a ponerlo', x.editable ? x.volverAPonerlo : null),
        ],
      ];

  @override
  List<Widget> lista(SitioVista s) {
    final i = x.esquina, puede = x.editable;
    if (!x.cerrado) {
      return [
        if (!s.enMapa) Text(noSePuedePoner('el contorno', leida: estado.conLugares, rol: estado.quien?.rol), style: kApagadoEstilo),
        ..._volverAPonerlo,
        _alto,
        _soloSeVe(s),
      ];
    }
    return [
      if (i != null) ...[
        Semantics(header: true, child: Text('Esquina ${i + 1} de ${x.esquinas.length}', style: kFuerte.copyWith(fontSize: 18))),
        _alto,
        const Text('Arrástrela a su lugar, o muévala 1 metro con cada toque:', style: kApagadoEstilo),
        _alto,
        dosBotones(_correr('Al norte', 0, -1), _correr('Al sur', 0, 1)),
        const SizedBox(height: 8),
        dosBotones(_correr('Al oeste', -1, 0), _correr('Al este', 1, 0)),
        const SizedBox(height: 8),
        BotonPanel('Quitar esquina', puede ? x.quitarEsquina : null),
      ] else
        const Text('Arrastre una esquina para moverla. Arrastre el punto de en medio para agregar otra.', style: kFuerte),
      _alto,
      if (s.enMapa) Text(medidasDe([for (final p in x.esquinas) metrosDesde(s, p)!]), style: kApagadoEstilo),
      _alto,
      _soloSeVe(s),
      if (i == null) ...[_alto, BotonPanel('Quitar el contorno', puede ? x.quitar : null)],
    ];
  }

  Widget _correr(String texto, double este, double sur) => BotonPanel(texto, x.editable ? () => x.correr(este, sur) : null);
}
