import 'dart:typed_data';
import 'dart:ui' show Color;

import 'muestra.dart';
import 'vista_datos.dart';
import 'vista_fotos.dart' show FotoNoEsta;

// Datos de ejemplo: respuestas inventadas, con la misma forma que las de staging, y lo que la base todavía no guarda
// ([EjemploVista.muestra]). No tocan la red. Son los sitios y las personas del diseño que aprobó Isaac.
//
// Regla (la exige `test/vista/ejemplo_test.dart`): los nombres de sitios y personas son solo los de la lista de esa prueba, y
// todo cae a menos de 5 km de [kCentroEjemplo]. Este repositorio es público: aquí nunca va un lugar real de un cliente.

/// Plaza pública del centro de Ciudad de Guatemala. No es de ningún cliente.
const kCentroEjemplo = (lat: 14.6418, lng: -90.5133);

/// Un guarda del ejemplo: puesto, horario (hora de entrada y salida), a qué hora entró y quién lo releva.
typedef _Turno = ({String id, String nombre, String puesto, (int, int) de, (int, int) a, (int, int) entro, String relevo});

class EjemploVista implements FuenteVista {
  EjemploVista({DateTime Function()? ahora}) : _ahora = ahora ?? DateTime.now;
  final DateTime Function() _ahora;

  static final _empresa = Respuesta.empresa('e1', 'Seguridad de ejemplo');

  /// El ejemplo es una foto de hoy a las 4:12 PM: sus horas cuadran entre sí a cualquier hora que se abra.
  DateTime _hoy(int h, [int m = 0]) {
    final d = _ahora();
    return DateTime(d.year, d.month, d.day, h, m);
  }

  static const Map<String, List<_Turno>> _turnos = {
    'encino': [
      (id: 'ivan', nombre: 'Iván', puesto: 'Garita', de: (7, 0), a: (19, 0), entro: (6, 52), relevo: 'Byron'),
      (id: 'sofia', nombre: 'Sofía', puesto: 'Fase 1', de: (7, 0), a: (19, 0), entro: (6, 55), relevo: 'Karla'),
      (id: 'marvin', nombre: 'Marvin', puesto: 'Fase 2', de: (7, 0), a: (19, 0), entro: (7, 0), relevo: 'Rudy'),
      (id: 'delmy', nombre: 'Delmy', puesto: 'Fase 3', de: (7, 0), a: (19, 0), entro: (6, 49), relevo: 'Aníbal'),
    ],
    'pinos': [
      (id: 'pedro', nombre: 'Pedro', puesto: 'Garita', de: (15, 0), a: (23, 0), entro: (15, 19), relevo: 'Óscar'),
      (id: 'juan', nombre: 'Juan', puesto: 'Fase 1', de: (7, 0), a: (19, 0), entro: (6, 54), relevo: 'Tomás'),
      (id: 'mario', nombre: 'Mario', puesto: 'Fase 2', de: (7, 0), a: (19, 0), entro: (6, 58), relevo: 'Fidel'),
    ],
    'bodega': [
      (id: 'carlos', nombre: 'Carlos', puesto: 'Portón', de: (6, 0), a: (18, 0), entro: (5, 51), relevo: 'Selvin'),
      (id: 'rosa', nombre: 'Rosa', puesto: 'Patio', de: (6, 0), a: (18, 0), entro: (5, 57), relevo: 'Glenda'),
    ],
    'torre': [
      (id: 'elena', nombre: 'Elena', puesto: 'Recepción', de: (7, 0), a: (19, 0), entro: (6, 49), relevo: 'Brenda'),
      (id: 'hugo', nombre: 'Hugo', puesto: 'Parqueo', de: (7, 0), a: (19, 0), entro: (7, 0), relevo: 'Josué'),
    ],
    'colegio': [
      (id: 'walter', nombre: 'Walter', puesto: 'Entrada', de: (5, 30), a: (17, 30), entro: (5, 26), relevo: 'Otto'),
      (id: 'nery', nombre: 'Nery', puesto: 'Patio', de: (5, 30), a: (17, 30), entro: (5, 28), relevo: 'Milton'),
    ],
    'plaza': [
      (id: 'wilson', nombre: 'Wilson', puesto: 'Parqueo', de: (6, 0), a: (18, 0), entro: (5, 52), relevo: 'Edwin'),
      (id: 'ingrid', nombre: 'Ingrid', puesto: 'Locales', de: (6, 0), a: (18, 0), entro: (5, 55), relevo: 'Paola'),
    ],
  };

  static const _sitios = {
    'encino': ('Villas del Encino', 'Antigua Guatemala'),
    'pinos': ('Residencial Los Pinos', 'Carretera a El Salvador, km 14'),
    'bodega': ('Bodega Norte', 'Zona 12, Ciudad de Guatemala'),
    'torre': ('Torre Sol', 'Zona 10, Ciudad de Guatemala'),
    'colegio': ('Colegio Monte Alto', 'Mixco, Guatemala'),
    'plaza': ('Plaza La Ceiba', 'Zona 11, Ciudad de Guatemala'),
  };

  @override
  Future<Fila?> quien() async => Respuesta.persona(nombre: 'Ana', rol: 'company_admin', empresa: _empresa);

  @override
  Future<List<Fila>> empresas() async => [_empresa];

  @override
  Future<({List<Fila> sites, bool complete})> tablero() async => (
        complete: true,
        sites: [
          for (final MapEntry(key: id, value: (nombre, direccion)) in _sitios.entries)
            Respuesta.sitio(
              id,
              nombre,
              direccion: direccion,
              puestos: _turnos[id]!.length,
              alertas: id == 'encino' ? 1 : 0,
              sinRespuesta: id == 'encino' ? 1 : 0,
              minutos: 7,
              deTurno: [
                for (final t in _turnos[id]!)
                  Respuesta.guarda(t.id, t.nombre, t.puesto, _hoy(t.entro.$1, t.entro.$2),
                      turno: (_hoy(t.de.$1, t.de.$2), _hoy(t.a.$1, t.a.$2)), relevo: (t.relevo, _hoy(t.a.$1, t.a.$2))),
              ],
            ),
        ],
      );

  /// Cada maqueta dice dónde va; la coordenada solo existe para que la vista trate igual al ejemplo y a staging.
  @override
  Future<List<Fila>> lugares(String? empresa) async =>
      [for (final id in _sitios.keys) Respuesta.lugar(id, 'e1', kCentroEjemplo.lat, kCentroEjemplo.lng)];

  @override
  Future<List<Fila>> reportes(String sitio) async =>
      [for (final t in _turnos[sitio] ?? const <_Turno>[]) Respuesta.reporte(t.id, _hoy(16, 11), dentro: true)];

  @override
  Future<List<Fila>> relevos(String sitio) async => const [];
  @override
  Future<List<Fila>> puntos(String sitio) async => const [];
  @override
  Future<List<Fila>> lecturas(String sitio) async => const [];

  // Los incidentes y los retratos del ejemplo son dibujos y textos de [muestra].
  @override
  Future<List<Fila>> incidentes(String sitio) async => const [];
  @override
  Future<List<Fila>> personas(Set<String> ids) async => const [];
  @override
  Future<Uint8List> foto(String ruta) async => throw FotoNoEsta(ruta);

  @override
  MuestraVista? get muestra => _muestra;

  static const _morado = Color(0xFF7C5CFC), _turquesa = Color(0xFF0F9DB8), _rosado = Color(0xFFD6409F), _cafe = Color(0xFFA0714F);
  static const _tez1 = Color(0xFFB9794F), _tez2 = Color(0xFF8F5A3A), _tez3 = Color(0xFFC98F66), _tez4 = Color(0xFFA56A45), _tez5 = Color(0xFFD2A07A);

  static const _muestra = MuestraVista(
    supervisor: 'Luis',
    sitios: {
      'encino': MuestraSitio(
        corto: 'Villas del Encino',
        cubiertos: 3,
        puestos: 4,
        alertas: '1 abierta',
        rondas: '3 en curso',
        ingresos: '38 visitas, 11 adentro',
        vigila: (4, 12, 84),
        marcas: [
          MuestraMarca(TipoMarca.ambas, 'Entrada principal', 'Cámara garita'),
          MuestraMarca(TipoMarca.ambas, 'Puente a Fase 3', 'Ninguna'),
          MuestraMarca(TipoMarca.camara, 'Cámara garita', 'Garita, Entrada principal'),
          MuestraMarca(TipoMarca.camara, 'Cámara parque', 'Fase 1'),
          MuestraMarca(TipoMarca.camara, 'Cámara Fase 2', 'Fase 2'),
          MuestraMarca(TipoMarca.camara, 'Cámara Fase 3', 'Fase 3'),
        ],
      ),
      'pinos': MuestraSitio(
        corto: 'Los Pinos',
        cubiertos: 3,
        puestos: 3,
        alertas: '1, resuelta',
        rondas: '1 en curso, 1 completa, 1 con falta',
        ingresos: '14 visitas, 2 adentro',
        vigila: (25, 66, 9),
        marcas: [
          MuestraMarca(TipoMarca.ambas, 'Entrada principal', 'Ninguna'),
          MuestraMarca(TipoMarca.salida, 'Portón de servicio', 'Ninguna'),
          MuestraMarca(TipoMarca.camara, 'Cámara 1', 'Garita'),
          MuestraMarca(TipoMarca.camara, 'Cámara 2', 'Fase 2'),
        ],
        sinCamara: 'Fase 1',
      ),
      'bodega': MuestraSitio(
        corto: 'Bodega Norte',
        cubiertos: 2,
        puestos: 2,
        ingresos: '9 camiones',
        vigila: (26, 0, 74),
        marcas: [
          MuestraMarca(TipoMarca.entrada, 'Entrada de camiones', 'Ninguna'),
          MuestraMarca(TipoMarca.salida, 'Salida de camiones', 'Ninguna'),
          MuestraMarca(TipoMarca.camara, 'Cámara 1', 'Portón'),
        ],
        sinCamara: 'Patio',
      ),
      'torre': MuestraSitio(
        corto: 'Torre Sol',
        cubiertos: 2,
        puestos: 2,
        rondas: '1 en curso',
        ingresos: '31 visitas, 6 adentro',
        vigila: (10, 41, 49),
        marcas: [
          MuestraMarca(TipoMarca.entrada, 'Entrada peatonal', 'Ninguna'),
          MuestraMarca(TipoMarca.ambas, 'Rampa del parqueo', 'Ninguna'),
          MuestraMarca(TipoMarca.camara, 'Cámara 1', 'Recepción'),
        ],
        sinCamara: 'Parqueo',
      ),
      'colegio': MuestraSitio(
        corto: 'Colegio Monte Alto',
        cubiertos: 2,
        puestos: 2,
        ingresos: '5 visitas',
        vigila: (0, 0, 100),
        marcas: [
          MuestraMarca(TipoMarca.entrada, 'Entrada de alumnos', 'Ninguna'),
          MuestraMarca(TipoMarca.salida, 'Salida de buses', 'Ninguna'),
        ],
        sinCamara: 'Entrada, Patio',
      ),
      'plaza': MuestraSitio(
        corto: 'Plaza La Ceiba',
        cubiertos: 2,
        puestos: 2,
        ingresos: '46 carros en el parqueo',
        vigila: (65, 0, 35),
        marcas: [
          MuestraMarca(TipoMarca.ambas, 'Entrada de carros', 'Ninguna'),
          MuestraMarca(TipoMarca.entrada, 'Entrada peatonal', 'Ninguna'),
          MuestraMarca(TipoMarca.salida, 'Salida de carga', 'Ninguna'),
          MuestraMarca(TipoMarca.camara, 'Cámara 1', 'Parqueo'),
          MuestraMarca(TipoMarca.camara, 'Cámara 2', 'Parqueo'),
        ],
        sinCamara: 'Locales',
      ),
    },
    personas: {
      'ivan': MuestraPersona(
        color: _cafe,
        tez: _tez4,
        desde: 'En su puesto desde 6:52 AM',
        senal: 'hace 20 s',
        bateria: 77,
        camara: 'Cámara garita',
        incidentes: [MuestraIncidente('2:10 PM', 'Visita sin documento, no se le dio paso')],
      ),
      'sofia': MuestraPersona(
        color: _turquesa,
        tez: _tez3,
        desde: 'En su puesto desde 6:55 AM',
        senal: 'hace 40 s',
        bateria: 64,
        camara: 'Cámara parque',
        recorrido: '7 puntos, 800 m, unos 12 min caminando',
        puntos: [
          ('Entrada', '14.64238, -90.51306'),
          ('Esquina sur', '14.64262, -90.51158'),
          ('Calle este', '14.64355, -90.51173'),
          ('Parque', '14.64335, -90.51300'),
          ('Fondo norte', '14.64426, -90.51337'),
          ('Muro oeste', '14.64402, -90.51486'),
          ('Calle oeste', '14.64309, -90.51470'),
        ],
        incidentes: [MuestraIncidente('11:35 AM', 'Portón de una casa abierto, se avisó al dueño')],
      ),
      'marvin': MuestraPersona(
        color: _rosado,
        tez: _tez2,
        desde: 'En turno desde 7:00 AM',
        donde: 'A 78 m de su puesto',
        senal: 'hace 1 min',
        bateria: 58,
        faltas: 1,
        aviso: MuestraAviso('Fuera del puesto, 7 min', 'Fuera del puesto', 'Desde las 4:05 PM. Está a 78 m de su puesto.',
            'Falta que alguien diga que va o que lo llame.'),
        recorrido: '7 puntos, 580 m, unos 9 min caminando',
        puntos: [
          ('Entrada', '14.64158, -90.51603'),
          ('Esquina sur', '14.64143, -90.51532'),
          ('Calle este', '14.64273, -90.51502'),
          ('Parque', '14.64284, -90.51551'),
          ('Fondo norte', '14.64375, -90.51553'),
          ('Muro oeste', '14.64391, -90.51624'),
          ('Calle oeste', '14.64304, -90.51644'),
        ],
        incidentes: [MuestraIncidente('1:20 PM', 'Lámpara apagada en la calle alta')],
      ),
      'delmy': MuestraPersona(
        color: _morado,
        tez: _tez1,
        desde: 'En su puesto desde 6:49 AM',
        senal: 'hace 30 s',
        bateria: 83,
        camara: 'Cámara Fase 3',
        documentos: 'Licencia vence en 20 días',
        recorrido: '7 puntos, 640 m, unos 10 min caminando',
        puntos: [
          ('Entrada', '14.63890, -90.51360'),
          ('Esquina sur', '14.63901, -90.51232'),
          ('Calle este', '14.63969, -90.51239'),
          ('Parque', '14.63959, -90.51344'),
          ('Fondo norte', '14.64025, -90.51372'),
          ('Muro oeste', '14.64014, -90.51500'),
          ('Calle oeste', '14.63946, -90.51494'),
        ],
      ),
      'pedro': MuestraPersona(
        color: _morado,
        tez: _tez1,
        desde: 'Llegó 3:19 PM a cubrir',
        senal: 'hace 40 s',
        bateria: 71,
        camara: 'Cámara 1',
        incidentes: [MuestraIncidente('3:32 PM', 'Lámpara de la barrera quemada')],
      ),
      'juan': MuestraPersona(
        color: _turquesa,
        tez: _tez2,
        desde: 'En su puesto desde 6:54 AM',
        senal: 'hace 20 s',
        bateria: 62,
        faltas: 1,
        documentos: 'Licencia vence en 12 días',
        recorrido: '6 puntos, 190 m, unos 3 min caminando',
        puntos: [
          ('Muro oeste', '14.64177, -90.51355'),
          ('Esquina norte', '14.64196, -90.51355'),
          ('Parque', '14.64196, -90.51330'),
          ('Cisterna', '14.64196, -90.51305'),
          ('Portón de servicio', '14.64177, -90.51305'),
          ('Garita', '14.64164, -90.51333'),
        ],
        incidentes: [
          MuestraIncidente('4:06 PM', 'Perro suelto junto a la Esquina norte'),
          MuestraIncidente('11:20 AM', 'Contratista sin chaleco, se le pidió retirarse', cliente: false),
        ],
      ),
      'mario': MuestraPersona(
        color: _rosado,
        tez: _tez3,
        desde: 'En turno desde 6:58 AM',
        donde: 'A 18 m de su puesto',
        senal: 'hace 1 min',
        bateria: 55,
        nota: 'Anda sin ronda dentro del sitio, no es alerta. La app lo ubica cada 3 min. Entre dos señales no se sabe por dónde '
            'caminó. El círculo claro es el error normal del GPS.',
      ),
      'carlos': MuestraPersona(
        color: _morado,
        tez: _tez4,
        desde: 'En su puesto desde 5:51 AM',
        senal: 'hace 30 s',
        bateria: 80,
        camara: 'Cámara 1',
        incidentes: [MuestraIncidente('1:15 PM', 'Camión golpeó el tope del andén')],
      ),
      'rosa': MuestraPersona(
          color: _turquesa, tez: _tez5, trenzas: true, desde: 'En su puesto desde 5:57 AM', senal: 'hace 2 min', bateria: 44),
      'elena': MuestraPersona(
          color: _rosado, tez: _tez3, trenzas: true, desde: 'En su puesto desde 6:49 AM', senal: 'hace 50 s', bateria: 90, camara: 'Cámara 1'),
      'hugo': MuestraPersona(
        color: _turquesa,
        tez: _tez2,
        desde: 'En su puesto desde 7:00 AM',
        senal: 'hace 10 s',
        bateria: 48,
        faltas: 2,
        recorrido: '5 puntos',
        puntos: [('Fondo del parqueo', 'Parqueo'), ('Recepción', 'Piso 1'), ('Piso 3', 'Piso 3'), ('Piso 6', 'Piso 6'), ('Azotea', 'Azotea')],
        incidentes: [MuestraIncidente('9:40 AM', 'Carro mal parqueado, espacio 14')],
      ),
      'walter': MuestraPersona(
          color: _cafe, tez: _tez4, desde: 'En su puesto desde 5:26 AM', senal: 'hace 1 min', bateria: 66, documentos: 'Falta copia del DPI'),
      'nery': MuestraPersona(color: _morado, tez: _tez1, desde: 'En su puesto desde 5:28 AM', senal: 'hace 30 s', bateria: 73),
      'wilson': MuestraPersona(
        color: _turquesa,
        tez: _tez4,
        desde: 'En su puesto desde 5:52 AM',
        senal: 'hace 30 s',
        bateria: 69,
        camara: 'Cámara 1 y Cámara 2',
        incidentes: [MuestraIncidente('12:40 PM', 'Dos carros se rozaron al salir')],
      ),
      'ingrid': MuestraPersona(
        color: _rosado,
        tez: _tez3,
        desde: 'En su puesto desde 5:55 AM',
        senal: 'hace 50 s',
        bateria: 74,
        recorrido: '4 puntos, 100 m, unos 2 min caminando',
        puntos: [('Farmacia', '14.64191, -90.51344'), ('Banco', '14.64191, -90.51309'), ('Carga y descarga', '14.64172, -90.51304'), ('Baños', '14.64165, -90.51344')],
      ),
    },
  );
}
