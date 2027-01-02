import 'dart:io';
import 'dart:typed_data';

Future<Uint8List?> readPhoto(String path) async {
  try {
    final f = File(path);
    if (!await f.exists()) return null;
    return await f.readAsBytes();
  } catch (_) {
    return null;
  }
}

Future<void> deletePhoto(String path) async {
  try {
    final f = File(path);
    if (await f.exists()) await f.delete();
  } catch (_) {
    // Nada más que hacer.
  }
}
