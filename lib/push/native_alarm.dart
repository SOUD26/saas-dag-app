import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';

/// Puente con la alarma nativa de Android (sirena en bucle, pantalla completa).
class NativeAlarm {
  static const _ch = MethodChannel('saasdag/alarm');

  static bool get available => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<void> stopAll() async {
    if (!available) return;
    try {
      await _ch.invokeMethod<bool>('stopAll');
    } catch (_) {}
  }

  static Future<String> manufacturer() async {
    if (!available) return '';
    try {
      return await _ch.invokeMethod<String>('manufacturer') ?? '';
    } catch (_) {
      return '';
    }
  }

  static Future<bool> canFullScreen() async {
    if (!available) return true;
    try {
      return await _ch.invokeMethod<bool>('canFullScreen') ?? true;
    } catch (_) {
      return true;
    }
  }

  static Future<void> openFullScreenSettings() async {
    try {
      await _ch.invokeMethod<bool>('openFullScreenSettings');
    } catch (_) {}
  }

  static Future<void> openAutostart() async {
    try {
      await _ch.invokeMethod<bool>('openAutostart');
    } catch (_) {}
  }
}
