import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show visibleForTesting;

/// El servidor contestó que ese archivo no está.
class FotoNoEsta implements Exception {
  FotoNoEsta(this.ruta);
  final String ruta;
  @override
  String toString() => 'FotoNoEsta: $ruta';
}

/// En qué quedó la foto de una persona.
enum EstadoFoto {
  llego,

  /// El servidor contestó que el archivo no está. No se vuelve a pedir.
  noEsta,

  /// Llegó algo que no es una imagen. No se vuelve a pedir.
  danada,

  /// Nadie contestó, o contestó otra cosa. Se vuelve a pedir.
  sinRespuesta,
}

class FotoVista {
  FotoVista._(this.ruta, this.estado, [this.imagen]);
  final String ruta;
  final EstadoFoto estado;

  /// Con [EstadoFoto.sinRespuesta] puede ser la que ya se veía.
  final ui.Image? imagen;
}

/// Las fotos de los guardas de turno, solo en la memoria de la página: dos a la vez, y una sola vez por archivo si hubo respuesta.
class FotosVista {
  FotosVista(this._alCambiar);
  final void Function() _alCambiar;

  static const _aLaVez = 2, _lado = 256; // el retrato más grande mide 84 puntos

  final Map<String, FotoVista> _fotos = {};
  final Map<String, String> _quiero = {}; // persona → archivo que falta pedir
  final Map<String, String> _pidiendo = {};
  Future<Uint8List> Function(String ruta)? _pedir;
  int _vuelta = 0;

  FotoVista? de(String persona) => _fotos[persona];
  bool sinRespuesta(String persona) => _fotos[persona]?.estado == EstadoFoto.sinRespuesta;

  /// Pide lo que falte de [rutas] (persona → archivo; nulo si no tiene). Lo que quedaba por pedir de antes se olvida.
  void traer(Map<String, String?> rutas, Future<Uint8List> Function(String ruta) pedir) {
    _pedir = pedir;
    _quiero.clear();
    for (final MapEntry(key: persona, value: ruta) in rutas.entries) {
      if (ruta == null) {
        _soltar(persona);
      } else if (_pidiendo[persona] != ruta && (_fotos[persona]?.ruta != ruta || sinRespuesta(persona))) {
        _quiero[persona] = ruta;
      }
    }
    _seguir();
  }

  /// Se queda solo con las de estas personas.
  void conservar(Set<String> personas) {
    for (final p in {..._fotos.keys, ..._quiero.keys, ..._pidiendo.keys}.difference(personas)) {
      _soltar(p);
    }
    _avisarFin();
  }

  Completer<void>? _fin;

  /// Cuando ya no quede ninguna por llegar, con respuesta o sin ella.
  Future<void> terminar() => _nadaPendiente ? Future.value() : (_fin ??= Completer<void>()).future;
  bool get _nadaPendiente => _quiero.isEmpty && _pidiendo.isEmpty;
  void _avisarFin() {
    if (!_nadaPendiente) return;
    _fin?.complete();
    _fin = null;
  }

  void limpiar() {
    _vuelta++;
    _pidiendo.clear();
    conservar(const {});
  }

  void _soltar(String persona) {
    _quiero.remove(persona);
    _pidiendo.remove(persona);
    _fotos.remove(persona)?.imagen?.dispose();
  }

  int _enCurso = 0;
  void _seguir() {
    while (_enCurso < _aLaVez && _quiero.isNotEmpty) {
      final persona = _quiero.keys.first;
      unawaited(_una(persona, _quiero.remove(persona)!));
    }
    _avisarFin();
  }

  Future<void> _una(String persona, String ruta) async {
    final v = _vuelta;
    _enCurso++;
    _pidiendo[persona] = ruta;
    final (estado, imagen) = await _leer(_pedir!, ruta);
    _enCurso--;
    if (v == _vuelta && _pidiendo[persona] == ruta) {
      _pidiendo.remove(persona);
      final antes = _fotos[persona]?.imagen;
      _fotos[persona] = FotoVista._(ruta, estado, estado == EstadoFoto.sinRespuesta ? antes : imagen);
      if (estado != EstadoFoto.sinRespuesta) antes?.dispose();
      _alCambiar();
    } else {
      imagen?.dispose(); // ya no es de nadie que se esté mirando
    }
    _seguir();
  }

  /// Cuántas se están abriendo. Lo hace el motor fuera del reloj de las pruebas: así saben cuándo terminó.
  @visibleForTesting
  static int abriendo = 0;

  static Future<(EstadoFoto, ui.Image?)> _leer(Future<Uint8List> Function(String) pedir, String ruta) async {
    final Uint8List bytes;
    try {
      bytes = await pedir(ruta);
    } on FotoNoEsta {
      return (EstadoFoto.noEsta, null);
    } catch (_) {
      return (EstadoFoto.sinRespuesta, null); // se le dice a la persona, con Reintentar
    }
    abriendo++;
    try {
      final codec = await ui.instantiateImageCodecWithSize(await ui.ImmutableBuffer.fromUint8List(bytes),
          getTargetSize: (ancho, alto) => ancho <= _lado || alto <= _lado
              ? const ui.TargetImageSize()
              : ancho < alto
                  ? const ui.TargetImageSize(width: _lado)
                  : const ui.TargetImageSize(height: _lado));
      try {
        return (EstadoFoto.llego, (await codec.getNextFrame()).image);
      } finally {
        codec.dispose();
      }
    } catch (_) {
      return (EstadoFoto.danada, null); // el archivo no es una imagen: también se le dice
    } finally {
      abriendo--;
    }
  }
}
