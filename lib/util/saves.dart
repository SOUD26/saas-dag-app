import 'dart:async';

import 'package:flutter/foundation.dart' show FlutterError, FlutterErrorDetails;

/// ¿Qué guardó esta persona? Dueño único de la respuesta (docs/disenos/el-panel-pide-solo-lo-que-cambio.md).
///
/// Lo dice el único lugar por donde pasan todos los envíos, `timed_http.dart`, y no cada botón, porque un botón se olvida.
/// Aquí solo viajan nombres: el de la función (`save_site`), el de la tabla (`sites`) y, si se cambiaron columnas de una fila,
/// el de cada una (`sites.active`). Nunca un dato. Qué hacer con cada nombre lo decide quien escucha.
abstract final class Saves {
  static final Set<void Function(Set<String> names)> _listeners = {};
  static const _key = #savesGroup;

  static void listen(void Function(Set<String> names) heard) => _listeners.add(heard);
  static void unlisten(void Function(Set<String> names) heard) => _listeners.remove(heard);

  /// Un envío quedó hecho, o pudo quedar hecho. Dentro de un [group] espera a que el grupo termine.
  static void sent(Set<String> Function() what) => _safely(() {
        final names = what();
        final group = Zone.current[_key] as _Group?;
        if (group != null && group.open) {
          group.names.addAll(names);
        } else {
          _tell(names);
        }
      });

  /// Un guardado de varios envíos: se avisa una sola vez, al terminar, de los que salieron, también si uno falla a la mitad.
  /// No retiene nada más: lo que se envíe fuera de [body], o después de que termine, avisa por su cuenta.
  static Future<T> group<T>(Future<T> Function() body) async {
    final outer = Zone.current[_key] as _Group?;
    if (outer != null && outer.open) return body();
    final group = _Group();
    try {
      return await runZoned(body, zoneValues: {_key: group});
    } finally {
      group.open = false;
      _tell(group.names);
    }
  }

  static void _tell(Set<String> names) {
    if (names.isEmpty) return;
    for (final heard in [..._listeners]) {
      _safely(() => heard(names));
    }
  }

  /// Lo que se envió ya salió y su respuesta sigue su camino: una falla de aquí es de quien escuchaba, y se reporta como suya.
  static void _safely(void Function() tell) {
    try {
      tell();
    } catch (e, st) {
      FlutterError.reportError(FlutterErrorDetails(exception: e, stack: st, library: 'saves'));
    }
  }
}

class _Group {
  final Set<String> names = {};
  bool open = true;
}
