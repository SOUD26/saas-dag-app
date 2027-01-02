import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/profile.dart' show AppRole;

/// Lo que se le pide a un teléfono para que la alarma suene, del más grave para oír un pánico al que menos. Ese orden decide de qué
/// habla la franja cuando faltan varios.
enum SetupItem {
  notifications('Notificaciones apagadas: no le llegan avisos ni el pánico con la app cerrada.'),
  battery('Batería restringida: con la app cerrada la alarma puede no sonar.'),
  fullScreen('Pantalla completa apagada: con el teléfono bloqueado no se enciende la pantalla roja.'),
  overlay('"Mostrar sobre otras apps" apagado: la pantalla roja no se abre sola.'),
  autostart('"Inicio automático" apagado: el teléfono puede cerrar la app y dejar de avisar.'),

  /// Sin texto: la ubicación la avisan la pantalla del guarda y la franja del administrador, con sus propias palabras.
  location(''),
  dnd(''),
  sms(''),
  alwaysLocation(''),
  xiaomi('Falta «Otros permisos» de Xiaomi: la pantalla roja puede no abrirse.');

  const SetupItem(this.lost);

  /// Qué pierde quien ya lo tenía y Android se lo quitó.
  final String lost;
}

enum SetupView {
  /// La app, sin nada encima.
  ready,

  /// La app completa, con una franja fija arriba.
  notice,

  /// "Preparar este teléfono", encima de la app: debajo siguen vivos el turno, el latido y el SOS.
  prepare,
}

/// Qué se ve según los permisos del teléfono. Única dueña de esa regla (docs/disenos/el-sos-nunca-queda-tapado.md): contesta la primera
/// fila que se cumpla y la última recoge lo demás, así que no hay estado sin respuesta.
@immutable
class PhoneSetup {
  const PhoneSetup({required this.role, required this.missing, required this.prepared, this.skipped = false, this.asked = false});

  final AppRole role;
  final Set<SetupItem> missing;

  /// Lo obligatorio ya estuvo completo alguna vez en este teléfono con esta persona ([PreparedMark]).
  final bool prepared;

  /// Tocó "Continuar de todos modos" desde que abrió la app.
  final bool skipped;

  /// La persona pidió abrir la preparación.
  final bool asked;

  static const _alarm = {
    SetupItem.notifications, SetupItem.battery, SetupItem.fullScreen, SetupItem.overlay, SetupItem.autostart, //
  };

  /// Quien tiene SOS: para que salga con ubicación y con SMS de respaldo.
  static bool hasSos(AppRole role) => const {AppRole.guard, AppRole.supervisor, AppRole.companyAdmin}.contains(role);

  /// Lo que se le pide a cada rol.
  static Set<SetupItem> asks(AppRole role) => {
        ..._alarm,
        SetupItem.dnd,
        SetupItem.xiaomi,
        if (hasSos(role)) ...{SetupItem.location, SetupItem.sms, SetupItem.alwaysLocation},
      };

  /// Sin esto no se pasa. El administrador entra aunque niegue la ubicación: si no entra, no oye el pánico de sus guardas.
  static Set<SetupItem> requires(AppRole role) =>
      {..._alarm, if (role == AppRole.guard || role == AppRole.supervisor) SetupItem.location};

  /// Lo obligatorio que falta, primero lo más grave.
  List<SetupItem> get blocking => [for (final i in SetupItem.values) if (missing.contains(i) && requires(role).contains(i)) i];

  bool get requiredDone => blocking.isEmpty;

  /// El guarda sigue en su turno: lo que le falta viaja en cada latido y se entera su supervisor. De los demás roles no se enteraría
  /// nadie, así que ellos lo arreglan antes de seguir.
  bool get _carriesOn => role == AppRole.guard && prepared;

  SetupView get view {
    if (asked) return SetupView.prepare;
    if (!requiredDone) return _carriesOn ? SetupView.notice : SetupView.prepare;
    if (missing.isNotEmpty && !skipped) return SetupView.prepare;
    // "Otros permisos" no impide entrar, pero sin él la pantalla roja puede no abrirse: al guarda se le dice siempre.
    if (role == AppRole.guard && missing.contains(SetupItem.xiaomi)) return SetupView.notice;
    return SetupView.ready;
  }

  /// De qué habla la franja del guarda. null = no hay franja.
  SetupItem? get warns {
    if (view != SetupView.notice) return null;
    for (final i in [...blocking, if (missing.contains(SetupItem.xiaomi)) SetupItem.xiaomi]) {
      if (i.lost.isNotEmpty) return i;
    }
    return null;
  }

  /// El administrador entró sin dar la ubicación: lo ve siempre.
  bool get warnsNoLocation => view == SetupView.ready && role == AppRole.companyAdmin && missing.contains(SetupItem.location);

  /// "Continuar de todos modos".
  bool get canContinue => !asked && requiredDone && missing.isNotEmpty;

  /// "Volver": abrió la preparación por su cuenta y sin ella estaría en la app.
  bool get canGoBack =>
      asked && PhoneSetup(role: role, missing: missing, prepared: prepared, skipped: true).view != SetupView.prepare;

  /// ¿Se registra este teléfono para recibir avisos? Con la batería restringida la alarma todavía puede sonar; sin notificaciones, no.
  bool get registers => requiredDone || (_carriesOn && !missing.contains(SetupItem.notifications));
}

/// "En este teléfono, esta persona ya lo tuvo todo listo". Sobrevive a cerrar la app, no a desinstalarla.
abstract final class PreparedMark {
  static String _key(String uid) => 'phone_prepared:$uid';
  static bool read(SharedPreferences p, String uid) => p.getBool(_key(uid)) ?? false;
  static Future<void> set(SharedPreferences p, String uid) => p.setBool(_key(uid), true);
}

/// ¿La preparación está encima de la app? Lo que la app abre sola al arrancar espera a que se quite. Lo que la persona toca, y un
/// pánico que entra, no esperan.
abstract final class SetupCover {
  static final ValueNotifier<bool> _on = ValueNotifier(false);
  static Object? _owner;

  static bool get on => _on.value;

  /// La puerta nueva se arma antes de que la vieja se vaya: la vieja ya no manda.
  static void set(Object owner, bool covered) {
    _owner = owner;
    _on.value = covered;
  }

  static void leave(Object owner) {
    if (identical(_owner, owner)) _on.value = false;
  }

  /// Termina cuando no hay nada encima.
  static Future<void> clear() async {
    if (!on) return;
    final done = Completer<void>();
    void look() {
      if (!on && !done.isCompleted) done.complete();
    }

    _on.addListener(look);
    await done.future;
    _on.removeListener(look);
  }
}
