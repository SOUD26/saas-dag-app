import 'package:flutter/foundation.dart' show TargetPlatform, debugPrint, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';

/// Puente con la alarma nativa de Android (sirena en bucle, pantalla completa).
class NativeAlarm {
  static const _ch = MethodChannel('saasdag/alarm');

  static bool get available => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Deja en el teléfono la dirección del servidor, con cualquier rol: la pantalla roja contesta un pánico sin abrir la app.
  static Future<void> setServer(String url, String key) => _tell('panicServer', {'url': url, 'key': key});

  /// La pantalla grande de la app enseña ese pánico: el aviso de Android no asoma encima. Nulo, ninguno.
  static Future<void> panicShown(String? id) => _tell('panicShown', {'id': id ?? ''});

  static Future<void> stopAll() async {
    if (!available) return;
    try {
      await _ch.invokeMethod<bool>('stopAll');
    } catch (_) {}
  }

  /// Nombre legible del teléfono ("Xiaomi Redmi Note 12"). Vacío si Android no lo da.
  static Future<String> deviceLabel() async {
    if (!available) return '';
    try {
      return await _ch.invokeMethod<String>('deviceLabel') ?? '';
    } on PlatformException catch (e) {
      debugPrint('NativeAlarm: Android no dio el nombre del teléfono ($e)');
      return '';
    } on MissingPluginException {
      return ''; // APK anterior o pruebas sin Android
    }
  }

  /// El contador de Android desde que encendió (`up_ms`) y en qué encendido va (`boot`). Null fuera de Android o si no lo dio.
  static Future<Map<String, int>?> upClock() async {
    if (!available) return null;
    try {
      return await _ch.invokeMapMethod<String, int>('upClock');
    } on PlatformException catch (e) {
      debugPrint('NativeAlarm: Android no dio su contador ($e)');
      return null;
    } on MissingPluginException {
      return null; // pruebas sin Android
    }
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

  static Future<bool> canOverlay() async {
    if (!available) return true;
    try {
      return await _ch.invokeMethod<bool>('canOverlay') ?? true;
    } catch (_) {
      return true;
    }
  }

  /// La pantalla de notificaciones de esta app; en un Android sin ella, la información de la app.
  static Future<void> openNotificationSettings() async {
    if (available) await _ch.invokeMethod('openNotificationSettings');
  }

  static Future<void> openOverlaySettings() async {
    try {
      await _ch.invokeMethod<bool>('openOverlaySettings');
    } catch (_) {}
  }

  /// "Otros permisos" de Xiaomi/Redmi/Poco: pantalla de bloqueo y ventanas en segundo plano.
  /// true = permitido, false = negado, null = el teléfono no lo dice (se confirma a mano y con la prueba).
  static Future<({bool? lock, bool? bg})> miuiPerms() async {
    if (!available) return (lock: null, bg: null);
    try {
      final m = await _ch.invokeMethod<Map<Object?, Object?>>('miuiPerms');
      bool? v(Object? x) => x == 1 ? true : (x == 0 ? false : null);
      return (lock: v(m?['lock']), bg: v(m?['bg']));
    } catch (_) {
      return (lock: null, bg: null);
    }
  }

  static Future<void> openMiuiPerms() async {
    try {
      await _ch.invokeMethod<bool>('openMiuiPerms');
    } catch (_) {}
  }

  /// Aviso de trabajo que se tocó para abrir la app (foto, relevo). Se entrega una sola vez.
  static Future<Map<String, String>?> takeNotice() async {
    if (!available) return null;
    try {
      final m = await _ch.invokeMethod<Map<dynamic, dynamic>>('takeNotice');
      if (m == null) return null;
      return {for (final e in m.entries) '${e.key}': '${e.value ?? ''}'};
    } catch (_) {
      return null;
    }
  }

  /// Quita de la barra los avisos de trabajo (foto, relevo) ya entregados; sus tarjetas están dentro de la app.
  static Future<void> clearNotices() async {
    if (!available) return;
    try {
      await _ch.invokeMethod<bool>('clearNotices');
    } catch (_) {}
  }

  /// Se abrió esa alerta en la app: su aviso sale de la barra y deja de sonar en este teléfono. La alerta sigue como está.
  static Future<void> seen(String alertId) => _tell('alertSeen', {'id': alertId});

  /// Hace sonar en este teléfono el sonido de un color (`sev` = red, orange o vacío), por el mismo camino de una alerta real.
  static Future<void> testSound(String title, String sev) => _tell('testSound', {'title': title, 'sev': sev});

  static Future<void> _tell(String method, Map<String, String> args) async {
    if (!available) return;
    try {
      await _ch.invokeMethod<bool>(method, args);
    } on MissingPluginException {
      // pruebas sin Android
    } on PlatformException catch (e) {
      debugPrint('NativeAlarm: Android no hizo $method ($e)');
    }
  }

  /// Calla la alarma de ronda (la ronda ya está a la vista en la pantalla del guarda).
  static Future<void> stopRoundAlarm() async {
    if (!available) return;
    try {
      await _ch.invokeMethod<bool>('stopRoundAlarm');
    } catch (_) {}
  }

  /// Turno activo: notificación fija "Turno activo en Sitio X" que evita que Android duerma la app (solo APK).
  static Future<void> dutyStart(String site) async {
    if (!available) return;
    try {
      await _ch.invokeMethod<bool>('startDuty', {'site': site});
    } catch (_) {}
  }

  static Future<void> dutyStop() async {
    if (!available) return;
    try {
      await _ch.invokeMethod<bool>('stopDuty');
    } catch (_) {}
  }

  /// El servicio de turno manda el latido él solo (sin la app y sin sesión) con la llave del teléfono.
  /// Sin llave ([ticket] null) se le quita: entonces el latido lo manda la app, como en la web.
  /// Devuelve si el servicio quedó en condiciones de mandarlo.
  static Future<bool> beatConfig({String? ticket, String? url, String? key, String? phone, String? build, String? guard}) async {
    if (!available) return false;
    try {
      return await _ch.invokeMethod<bool>(
              'beatConfig', {'ticket': ticket, 'url': url, 'key': key, 'phone': phone, 'build': build, 'guard': guard}) ??
          false;
    } on MissingPluginException {
      return false; // pruebas sin Android
    } on PlatformException catch (e) {
      debugPrint('NativeAlarm: no se pudo configurar el latido del servicio ($e)');
      return false;
    }
  }

  /// El guarda [guard] tocó "Entendido" en la versión [version] del aviso de ubicación.
  static Future<bool> trackAccept(String guard, int version) async {
    if (!available) return false;
    try {
      return await _ch.invokeMethod<bool>('trackAccept', {'guard': guard, 'version': version}) ?? false;
    } on MissingPluginException {
      return false; // pruebas sin Android
    }
  }

  /// Leyó un punto o abrió su ronda: el recorrido pregunta ya qué hacer, sin esperar al siguiente latido.
  static Future<void> trackNow() async {
    if (!available) return;
    try {
      await _ch.invokeMethod<bool>('trackNow');
    } on MissingPluginException {
      return; // pruebas sin Android
    }
  }

  /// Pide al servicio de turno un latido ya (cambió el GPS, se abrió la app).
  static Future<void> beatNow() async {
    if (!available) return;
    try {
      await _ch.invokeMethod<bool>('beatNow');
    } on MissingPluginException {
      // pruebas sin Android
    } on PlatformException catch (e) {
      debugPrint('NativeAlarm: no se pudo pedir el latido ($e)');
    }
  }

  /// Cómo va el latido del servicio: {configured, running, authBad, lastOkAt, lastResult}. Null sin Android.
  static Future<Map<String, Object?>?> beatStatus() async {
    if (!available) return null;
    try {
      final m = await _ch.invokeMethod<Map<Object?, Object?>>('beatStatus');
      return m == null ? null : {for (final e in m.entries) '${e.key}': e.value};
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      debugPrint('NativeAlarm: no se pudo leer el estado del latido ($e)');
      return null;
    }
  }

  /// La lista "¿este teléfono está preparado?", leída por Android: la misma que viaja en cada latido.
  /// Qué cuenta como falta lo decide el servidor. Null sin Android.
  static Future<Map<String, Object?>?> phoneReady() async {
    if (!available) return null;
    try {
      final m = await _ch.invokeMethod<Map<Object?, Object?>>('phoneReady');
      return m == null ? null : {for (final e in m.entries) '${e.key}': e.value};
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      debugPrint('NativeAlarm: no se pudo leer la preparación del teléfono ($e)');
      return null;
    }
  }

  /// ¿La app ya está exenta de la optimización de batería? (sin web: siempre sí)
  static Future<bool> batteryOk() async {
    if (!available) return true;
    try {
      return await _ch.invokeMethod<bool>('batteryOk') ?? true;
    } catch (_) {
      return true;
    }
  }

  /// Carga de la batería: {pct, charging}. Sin APK (web) o si el teléfono no la da: null.
  static Future<({int pct, bool charging})?> batteryLevel() async {
    if (!available) return null;
    try {
      final m = await _ch.invokeMethod<Map<Object?, Object?>>('batteryLevel');
      final pct = (m?['pct'] as num?)?.toInt() ?? -1;
      if (pct < 0 || pct > 100) return null;
      return (pct: pct, charging: m?['charging'] == true);
    } catch (_) {
      return null;
    }
  }

  static Future<void> requestBattery() async {
    try {
      await _ch.invokeMethod<bool>('requestBattery');
    } catch (_) {}
  }

  /// Hace sonar la alarma en este mismo teléfono (pantalla roja + sirena), para comprobar que funciona.
  static Future<void> test() async {
    try {
      await _ch.invokeMethod<bool>('testAlarm');
    } catch (_) {}
  }
}

/// Los sonidos que se pueden probar. Cómo suena cada uno y cuánto dura lo decide el teléfono (`AlertSoundRule`): aquí solo se pide.
enum TestSound {
  short('Aviso corto', 'Avisos de trabajo: una foto pedida, un relevo, un mensaje.', Icons.notifications_rounded, AppColors.navy),
  orange('Naranja', 'Hay que revisarla hoy. Con el teléfono en silencio no suena.', Icons.warning_rounded, AppColors.warn),
  red('Roja', 'Hay que actuar ya. Timbra como una llamada, también en silencio.', Icons.error_rounded, AppColors.danger),
  panic('Pánico', 'Sirena y pantalla roja. Se calla con "SOLO CALLAR ESTE TELÉFONO".', Icons.sos_rounded, AppColors.danger);

  const TestSound(this.label, this.hint, this.icon, this.color);
  final String label, hint;
  final IconData icon;
  final Color color;

  Future<void> play() => switch (this) {
        panic => NativeAlarm.test(),
        red => NativeAlarm.testSound(label, 'red'),
        orange => NativeAlarm.testSound(label, 'orange'),
        short => NativeAlarm.testSound(label, ''),
      };
}

/// Botón de la barra (administrador y supervisor): hace sonar en este teléfono el sonido que se elija. No crea ninguna alerta.
class TestAlarmButton extends StatelessWidget {
  const TestAlarmButton({super.key});

  static const wait = Duration(seconds: 10);

  @override
  Widget build(BuildContext context) {
    if (!NativeAlarm.available) return const SizedBox.shrink();
    return IconButton(
      tooltip: 'Probar los sonidos',
      icon: const Icon(Icons.campaign_rounded),
      onPressed: () async {
        final messenger = ScaffoldMessenger.of(context);
        final sound = await showDialog<TestSound>(
          context: context,
          builder: (ctx) => AlertDialog(
            scrollable: true,
            title: const Text('Probar los sonidos'),
            content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                'Toque uno y sonará en este teléfono a los ${wait.inSeconds} segundos: alcanza para bloquearlo y oírlo así. '
                'Dirá "PRUEBA" y no le llega a nadie más.',
                style: const TextStyle(fontSize: 15),
              ),
              const SizedBox(height: 8),
              for (final s in TestSound.values)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(s.icon, color: s.color),
                  title: Text(s.label, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(s.hint),
                  onTap: () => Navigator.of(ctx).pop(s),
                ),
              const SizedBox(height: 8),
              const Text(
                'Una roja sube sola el volumen de «Alarma» mientras timbra y después lo deja como estaba. Solo se calla si «No molestar» está en silencio total o '
                'bloquea las alarmas, o si usted apagó «Alerta roja» en los ajustes de la app. En una llamada vibra y suena al colgar.',
                style: TextStyle(fontSize: 13, color: AppColors.muted),
              ),
            ]),
            actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancelar'))],
          ),
        );
        if (sound == null) return;
        messenger.removeCurrentSnackBar();
        messenger.showSnackBar(SnackBar(
            duration: wait, content: Text('${sound.label}: sonará en ${wait.inSeconds} segundos. Si quiere, bloquee el teléfono ahora.')));
        await Future<void>.delayed(wait);
        await sound.play();
      },
    );
  }
}
