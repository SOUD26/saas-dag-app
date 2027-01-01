import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import 'notebook_files.dart';

// Fuera de la copia de Google: backup_rules.xml y data_extraction_rules.xml.
Future<NotebookFiles> openFiles() async => FolderFiles(Directory('${(await getApplicationSupportDirectory()).path}/cuaderno'));

class FolderFiles implements NotebookFiles {
  FolderFiles(this.dir);
  final Directory dir;

  static const _half = '.tmp'; // lo que se quedó a medio escribir
  File _file(String name) => File('${dir.path}/$name');
  File _photo(String id) => _file('$id.jpg');

  @override
  Future<List<String>> names() async {
    if (!await dir.exists()) return [];
    final out = <String>[];
    await for (final f in dir.list()) {
      final name = f.uri.pathSegments.last;
      if (name.endsWith(_half)) {
        await f.delete();
      } else if (!name.endsWith('.jpg')) {
        out.add(name);
      }
    }
    return out;
  }

  @override
  Future<String> read(String name) => _file(name).readAsString();

  /// Se escribe aparte, se asegura en el disco y recién ahí toma su nombre.
  Future<void> _whole(File to, List<int> bytes) async {
    final half = File('${to.path}$_half');
    try {
      await dir.create(recursive: true);
      await half.writeAsBytes(bytes, flush: true);
      await half.rename(to.path);
    } on FileSystemException catch (e) {
      try {
        await half.delete();
      } on FileSystemException {
        // No alcanzó a crearse.
      }
      throw NotSaved(e);
    }
  }

  @override
  Future<void> write(String name, String text) => _whole(_file(name), utf8.encode(text));

  @override
  Future<void> rename(String from, String to) => _file(from).rename(_file(to).path);

  @override
  Future<void> delete(String name) async {
    final f = _file(name);
    if (await f.exists()) await f.delete();
  }

  @override
  Future<void> putPhoto(String id, String path) async {
    final Uint8List bytes;
    try {
      bytes = await File(path).readAsBytes();
    } on FileSystemException catch (e) {
      throw NotSaved(e);
    }
    await _whole(_photo(id), bytes);
  }

  @override
  Future<Uint8List?> photo(String id) async => await _photo(id).exists() ? await _photo(id).readAsBytes() : null;

  @override
  Future<void> deletePhoto(String id) => delete('$id.jpg');
}
