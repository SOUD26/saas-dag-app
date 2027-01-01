import 'dart:convert';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

// En la web no hay carpeta privada: la foto del documento espera en el almacenamiento del navegador
// hasta que sube (normalmente al instante) y después se borra.

const _prefix = 'web:';
String _key(String id) => 'foto_pendiente_$id';

Future<String?> keepPhoto(String tempPath, String id) async {
  try {
    final bytes = await XFile(tempPath).readAsBytes();
    final p = await SharedPreferences.getInstance();
    await p.setString(_key(id), base64Encode(bytes));
    return '$_prefix$id';
  } catch (_) {
    return null;
  }
}

Future<Uint8List?> readPhoto(String path) async {
  try {
    if (!path.startsWith(_prefix)) return await XFile(path).readAsBytes(); // recién tomada
    final p = await SharedPreferences.getInstance();
    final s = p.getString(_key(path.substring(_prefix.length)));
    return s == null ? null : base64Decode(s);
  } catch (_) {
    return null;
  }
}

Future<void> deletePhoto(String path) async {
  if (!path.startsWith(_prefix)) return;
  try {
    final p = await SharedPreferences.getInstance();
    await p.remove(_key(path.substring(_prefix.length)));
  } catch (_) {
    // Nada más que hacer.
  }
}
