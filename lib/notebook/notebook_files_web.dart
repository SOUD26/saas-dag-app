import 'dart:convert';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';

import '../screens/guard/files.dart' as kept;
import 'notebook_files.dart';

Future<NotebookFiles> openFiles() async => PageFiles(await SharedPreferences.getInstance());

/// El navegador no tiene carpeta: cada anotación es un renglón aparte en el almacenamiento de la página.
class PageFiles implements NotebookFiles {
  PageFiles(this._p);
  final SharedPreferences _p;

  static const _note = 'cuaderno:', _photo = 'cuaderno_foto:';

  Future<void> _put(String key, String text) async {
    try {
      if (await _p.setString(key, text)) return;
    } catch (e) {
      throw NotSaved(e); // el navegador no da más espacio
    }
    throw const NotSaved();
  }

  @override
  Future<List<String>> names() async => [for (final k in _p.getKeys()) if (k.startsWith(_note)) k.substring(_note.length)];

  @override
  Future<String> read(String name) async => _p.getString('$_note$name') ?? (throw StateError('no está'));

  @override
  Future<void> write(String name, String text) => _put('$_note$name', text);

  @override
  Future<void> rename(String from, String to) async {
    // Con el navegador lleno no caben los dos a la vez: se quita uno antes de escribir el otro, y si no cabe se devuelve.
    final text = await read(from);
    await delete(from);
    try {
      await write(to, text);
    } on NotSaved {
      await write(from, text);
      rethrow;
    }
  }

  @override
  Future<void> delete(String name) => _p.remove('$_note$name');

  @override
  Future<void> putPhoto(String id, String path) async {
    final bytes = await kept.readPhoto(path);
    if (bytes == null) throw const BadPhoto();
    await _put('$_photo$id', base64Encode(bytes));
  }

  @override
  Future<Uint8List?> photo(String id) async => switch (_p.getString('$_photo$id')) { final s? => base64Decode(s), _ => null };

  @override
  Future<void> deletePhoto(String id) => _p.remove('$_photo$id');
}
