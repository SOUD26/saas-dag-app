import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// C30: qué sonido, qué vibración y qué canal lleva un aviso lo decide `AlertSoundRule`. Otro archivo que lo elija por su cuenta
/// vuelve a dejar una alerta roja con el tono de un mensaje.
const _dir = 'android/app/src/main/kotlin/com/saasdag/saas_dag_app';

/// Los que sí tocan sonido, y por qué.
const _owners = <String, String>{
  'AlertSound.kt': 'la dueña',
  'PanicAlarm.kt': 'la sirena',
  'PanicAlarmService.kt': 'la sirena',
  'RoundAlarm.kt': 'el despertador de la ronda',
};

/// Los servicios que Android obliga a mostrar: su canal es mudo (importancia baja).
const _silent = {'DutyService.kt', 'PanicLaneService.kt', 'PanicTrackService.kt'};

final _sound = RegExp(r'setSound|vibrationPattern|enableVibration|RingtoneManager|VibrationEffect|setDefaults|setVibrate|\.vibrate\(');
final _channel = RegExp(r'(?<![A-Za-z])NotificationChannel\([^)]*\)');

/// Qué hace mal un archivo que no es dueño del sonido.
List<String> chooses(String name, String code) => [
      for (final m in _sound.allMatches(code)) '$name elige ${m[0]}',
      for (final m in _channel.allMatches(code))
        if (!_silent.contains(name) || !m[0]!.contains('IMPORTANCE_LOW')) '$name crea un canal: ${m[0]}',
    ];

void main() {
  test('C30: solo la dueña elige sonido, vibración o canal', () {
    final files = {
      for (final f in Directory(_dir).listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.kt')))
        f.uri.pathSegments.last: f.readAsStringSync(),
    };
    expect(files.keys, containsAll([..._owners.keys, ..._silent]), reason: 'un archivo cambió de nombre: ajuste la lista');
    final bad = [
      for (final e in files.entries)
        if (!_owners.containsKey(e.key)) ...chooses(e.key, e.value),
    ];
    expect(bad, isEmpty, reason: '${bad.join('\n')}\nPregúntele el sonido a AlertSoundRule.');
  });

  test('la guardiana ve lo que se había escapado', () {
    expect(chooses('GuardNotice.kt', 'NotificationChannel(CHANNEL, "Avisos", NotificationManager.IMPORTANCE_HIGH)'), isNotEmpty);
    expect(chooses('PanicTrackService.kt', 'NotificationChannel(LOUD, "SOS", NotificationManager.IMPORTANCE_HIGH)'), isNotEmpty);
    expect(chooses('GuardNotice.kt', 'b.setSound(uri)'), isNotEmpty);
    expect(chooses('DutyService.kt', 'NotificationChannel(CHANNEL, "Turno", NotificationManager.IMPORTANCE_LOW)'), isEmpty);
  });
}
