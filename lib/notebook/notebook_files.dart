import 'dart:typed_data';

import 'notebook_files_web.dart' if (dart.library.io) 'notebook_files_io.dart' as here;

/// No se pudo guardar en el teléfono: no hay espacio. Lo que la persona escribió sigue en su pantalla.
class NotSaved implements Exception {
  const NotSaved([this.why]);
  final Object? why;

  @override
  String toString() => 'no se guardó en el teléfono: $why';
}

/// La foto recién tomada no se puede leer. No es falta de espacio: hay que tomarla otra vez.
class BadPhoto extends NotSaved {
  const BadPhoto([super.why]);
}

/// Dónde están los archivos del cuaderno. En el teléfono, una carpeta privada que no viaja en la copia de Google; en el navegador, el
/// almacenamiento de la página. Escribir y guardar una foto lanzan [NotSaved] si no quedó.
abstract interface class NotebookFiles {
  static Future<NotebookFiles> open() => here.openFiles();

  /// Los nombres de las anotaciones, sin las fotos.
  Future<List<String>> names();
  Future<String> read(String name);

  /// Entero o nada: si el teléfono se apaga en medio, no queda a medias.
  Future<void> write(String name, String text);
  Future<void> rename(String from, String to);
  Future<void> delete(String name);

  /// Guarda una copia de la foto de [path] para la anotación [id]. La de [path] la borra quien llama cuando ya no haga falta.
  Future<void> putPhoto(String id, String path);
  Future<Uint8List?> photo(String id);
  Future<void> deletePhoto(String id);
}
