import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../admin/admin_ui.dart' show toast;
import 'share_location_stub.dart' if (dart.library.js_interop) 'share_location_web.dart';

/// Enlace genérico de un punto: lo abre cualquier teléfono (Google Maps, el navegador u otra app de mapas).
String mapsLink(double lat, double lng) =>
    'https://www.google.com/maps?q=${lat.toStringAsFixed(6)},${lng.toStringAsFixed(6)}';

/// "Compartir ubicación": abre el menú de compartir del teléfono (WhatsApp, correo, SMS...).
/// Sin complementos nuevos: en Android usa el canal nativo de la app; en la web, el menú del
/// navegador. Si nada de eso existe, copia el enlace y lo avisa.
Future<void> shareLocation(BuildContext context,
    {required String name, required double lat, required double lng}) async {
  final link = mapsLink(lat, lng);
  final text = '$name\n$link';
  var shared = false;
  try {
    if (kIsWeb) {
      shared = await webShare(title: name, text: text);
    } else if (defaultTargetPlatform == TargetPlatform.android) {
      shared = await const MethodChannel('saasdag/alarm')
              .invokeMethod<bool>('shareText', {'text': text, 'title': 'Compartir ubicación'}) ??
          false;
    }
  } catch (_) {
    shared = false;
  }
  if (shared) return;
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) toast(context, 'Enlace de la ubicación copiado. Péguelo en WhatsApp o en un correo.');
}
