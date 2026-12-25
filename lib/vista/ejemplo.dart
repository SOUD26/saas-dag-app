import 'vista_datos.dart';

// Datos de ejemplo: respuestas inventadas, con la misma forma que las de staging. No tocan la red.
//
// Regla (la exige `test/vista/ejemplo_test.dart`): todo sitio, empresa y persona lleva la palabra "Ejemplo", los teléfonos son
// `0000 0000` y todo cae a menos de 5 km de [kCentroEjemplo]. Este repositorio es público: aquí nunca va un lugar real de un
// cliente.

/// Plaza pública del centro de Ciudad de Guatemala. No es de ningún cliente.
const kCentroEjemplo = (lat: 14.6418, lng: -90.5133);

class EjemploVista implements FuenteVista {
  EjemploVista({DateTime Function()? ahora}) : _ahora = ahora ?? DateTime.now;
  final DateTime Function() _ahora;

  static final _empresa = Respuesta.empresa('e1', 'Seguridad Ejemplo');

  DateTime _hace(int minutos) => _ahora().subtract(Duration(minutes: minutos));
  DateTime _en(int minutos) => _ahora().add(Duration(minutes: minutos));

  /// Un guarda que empezó su turno hace [desde] minutos, de 12 horas, con su relevo.
  Fila _guarda(String id, String nombre, String puesto, int desde, {String? relevo}) {
    final termina = _en(720 - desde);
    return Respuesta.guarda(id, nombre, puesto, _hace(desde),
        turno: (_hace(desde), termina), relevo: relevo == null ? null : (relevo, termina));
  }

  @override
  Future<Fila?> quien() async =>
      Respuesta.persona(nombre: 'Administrador Ejemplo', rol: 'company_admin', empresa: _empresa);

  @override
  Future<List<Fila>> empresas() async => [_empresa];

  @override
  Future<({List<Fila> sites, bool complete})> tablero() async => (
        complete: true,
        sites: [
          Respuesta.sitio('s1', 'Residencial Ejemplo Las Lomas',
              direccion: 'Dirección de ejemplo 1',
              puestos: 3,
              deTurno: [
                _guarda('g1', 'Ana Ejemplo', 'Garita principal', 190, relevo: 'Hugo Ejemplo'),
                _guarda('g2', 'Beto Ejemplo', 'Ronda norte', 185, relevo: 'Inés Ejemplo'),
                _guarda('g3', 'Carla Ejemplo', 'Garita de salida', 180),
              ],
              llegada: Respuesta.llegada('on_time', 'Ana Ejemplo', _hace(190), inicio: _hace(192)),
              proximo: ('Hugo Ejemplo', _en(530))),
          Respuesta.sitio('s2', 'Ofibodega Ejemplo Norte',
              direccion: 'Dirección de ejemplo 2',
              alertas: 1,
              rojas: 1,
              sinRespuesta: 1,
              minutos: 7,
              llegada: Respuesta.llegada('missing', 'Darío Ejemplo', _hace(22)),
              proximo: ('Elena Ejemplo', _en(700))),
          Respuesta.sitio('s3', 'Condominio Ejemplo El Parque',
              direccion: 'Dirección de ejemplo 3',
              puestos: 2,
              deTurno: [_guarda('g4', 'Fabio Ejemplo', 'Garita', 240, relevo: 'Gina Ejemplo')],
              alertas: 1,
              llegada: Respuesta.llegada('covered_way', 'Julio Ejemplo', _hace(35)),
              proximo: ('Gina Ejemplo', _en(480))),
          Respuesta.sitio('s4', 'Plaza Ejemplo Central',
              direccion: 'Dirección de ejemplo 4',
              deTurno: [
                Respuesta.guarda('g5', 'Karla Ejemplo', 'Entrada', _hace(95),
                    turno: (_hace(120), _en(600)), relevo: ('Luis Ejemplo', _en(600))),
              ],
              llegada: Respuesta.llegada('late', 'Karla Ejemplo', _hace(120), inicio: _hace(95), tarde: 25),
              proximo: ('Luis Ejemplo', _en(600))),
          Respuesta.sitio('s5', 'Torre Ejemplo Sur',
              direccion: 'Dirección de ejemplo 5',
              deTurno: [_guarda('g6', 'Mario Ejemplo', 'Recepción', 300, relevo: 'Nora Ejemplo')],
              faltaEmergencia: 'Bomberos',
              llegada: Respuesta.llegada('on_time', 'Mario Ejemplo', _hace(300), inicio: _hace(301)),
              proximo: ('Nora Ejemplo', _en(420))),
          Respuesta.sitio('s6', 'Colegio Ejemplo',
              direccion: 'Dirección de ejemplo 6',
              llegada: Respuesta.llegada('covered', 'Óscar Ejemplo', _hace(80),
                  cubre: 'Paola Ejemplo', cubreDesde: _hace(50)),
              deTurno: [
                Respuesta.guarda('g7', 'Paola Ejemplo', 'Entrada', _hace(50), cubre: ('Óscar Ejemplo', _hace(50))),
              ],
              proximo: ('Óscar Ejemplo', _en(1360))),
          Respuesta.sitio('s7', 'Oficinas Ejemplo sin ubicación',
              deTurno: [_guarda('g8', 'Quique Ejemplo', 'Recepción', 60)],
              llegada: Respuesta.llegada('on_time', 'Quique Ejemplo', _hace(60), inicio: _hace(61))),
        ],
      );

  // Todos chicos: así una casa de la maqueta (`vista_web/maquetas.js`) mide unos 12 m y un guarda sale a su escala.
  static const _lugares = {
    's1': (0.0062, 0.0049, 45.0),
    's2': (-0.0062, -0.0058, 45.0),
    's3': (-0.0091, 0.0112, 40.0),
    's4': (0.0004, -0.0031, 40.0),
    's5': (-0.0198, -0.0102, 40.0),
    's6': (0.0112, 0.0198, 45.0),
  };

  static (double, double) _en2(String sitio, double norte, double este) {
    final (la, lo, _) = _lugares[sitio]!;
    return (kCentroEjemplo.lat + la + norte / 111320, kCentroEjemplo.lng + lo + este / 107700);
  }

  @override
  Future<List<Fila>> lugares(String? empresa) async => [
        for (final MapEntry(key: id, value: (la, lo, radio)) in _lugares.entries)
          Respuesta.lugar(id, 'e1', kCentroEjemplo.lat + la, kCentroEjemplo.lng + lo, radio: radio),
        Respuesta.lugar('s7', 'e1', null, null),
      ];

  @override
  Future<List<Fila>> reportes(String sitio) async => switch (sitio) {
        's1' => [
            Respuesta.reporte('g1', _hace(1), dentro: true, metros: 33),
            Respuesta.reporte('g2', _hace(2), dentro: true, metros: 28),
            Respuesta.reporte('g3', _hace(1), dentro: true, metros: 42),
          ],
        's3' => [Respuesta.reporte('g4', _hace(2), dentro: true, metros: 31)],
        's4' => [Respuesta.reporte('g5', _hace(14), dentro: false, metros: 230)],
        's5' => [Respuesta.reporte('g6', _hace(3))],
        's6' => [Respuesta.reporte('g7', _hace(1), dentro: true, metros: 41)],
        _ => [],
      };

  @override
  Future<List<Fila>> relevos(String sitio) async => [
        if (sitio == 's3')
          Respuesta.relevos('Ronda', [
            Respuesta.va('Raúl Ejemplo', _hace(4), tarde: true),
            Respuesta.va('Sonia Ejemplo', _en(9)),
          ]),
      ];

  // En metros desde el centro (norte, este), sobre las calles de la maqueta.
  static const _puntos = [
    ('p1', 'Garita', -41.0, 11.0),
    ('p2', 'Portón norte', 31.0, 0.0),
    ('p3', 'Rotonda', -5.0, 0.0),
    ('p4', 'Bomba de agua', 31.0, 36.0),
    ('p5', 'Muro este', -5.0, 29.0),
  ];

  @override
  Future<List<Fila>> puntos(String sitio) async => [
        if (sitio == 's1')
          for (final (id, nombre, norte, este) in _puntos)
            Respuesta.punto(id, nombre, _en2(sitio, norte, este).$1, _en2(sitio, norte, este).$2),
      ];

  @override
  Future<List<Fila>> lecturas(String sitio) async => [
        if (sitio == 's1') ...[
          for (final (punto, minutos, norte, este) in [('p3', 6, -4.0, 1.0), ('p2', 13, 30.0, 1.0), ('p4', 19, 31.0, 34.0)])
            Respuesta.lectura('g2', punto, _hace(minutos), _en2(sitio, norte, este).$1, _en2(sitio, norte, este).$2),
          Respuesta.lectura('g1', 'p1', _hace(41), _en2(sitio, -40, 10).$1, _en2(sitio, -40, 10).$2),
        ],
      ];
}
