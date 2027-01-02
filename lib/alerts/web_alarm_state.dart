/// Qué puede hacer ESTE navegador con una alarma (la web de administración, supervisor y monitoreo).
class WebAlarmState {
  const WebAlarmState({
    this.supported = false,
    this.sound = false,
    this.notif = 'unsupported',
    this.failing = false,
  });

  /// Es un navegador (en el teléfono con la app instalada los avisos van por el propio teléfono).
  final bool supported;

  /// El navegador ya deja sonar: hubo un toque o clic en la página desde que se cargó.
  final bool sound;

  /// Permiso de notificaciones del navegador: granted, denied, default (sin preguntar) o unsupported.
  final String notif;

  /// La página lleva [lostAfter] sin respuesta del servidor: no se entera de alarmas nuevas.
  final bool failing;

  /// Cuánto tiempo sin respuesta se le dice a la persona. Se mide por tiempo y no por preguntas fallidas: una base que
  /// contesta tarde, pero contesta, sí está avisando.
  static const lostAfter = Duration(seconds: 45);
  static bool lost(Duration silence) => silence >= lostAfter;

  bool get notifOn => notif == 'granted';

  /// Algo sonaría o se vería si llega una alarma ahora.
  bool get hears => supported && !failing && (sound || notifOn);

  WebAlarmState copyWith({bool? sound, String? notif, bool? failing}) => WebAlarmState(
        supported: supported,
        sound: sound ?? this.sound,
        notif: notif ?? this.notif,
        failing: failing ?? this.failing,
      );
}
