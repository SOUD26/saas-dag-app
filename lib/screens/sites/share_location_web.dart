import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Menú de compartir del navegador (teléfonos y algunos navegadores de escritorio).
/// Devuelve false si el navegador no lo tiene o la persona lo cerró sin compartir.
Future<bool> webShare({required String title, required String text}) async {
  final nav = web.window.navigator;
  final data = web.ShareData(title: title, text: text);
  try {
    if (!nav.canShare(data)) return false;
    await nav.share(data).toDart;
    return true;
  } catch (_) {
    return false;
  }
}
