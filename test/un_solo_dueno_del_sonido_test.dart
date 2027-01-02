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
  'PanicNotice.kt': 'el aviso de la sirena: cuándo asoma y cuándo se queda en la barra',
  'RoundAlarm.kt': 'el despertador de la ronda',
};

/// Los servicios que Android obliga a mostrar: su canal es mudo (importancia baja).
const _silent = {'DutyService.kt', 'PanicLaneService.kt', 'PanicTrackService.kt'};

final _sound = RegExp(r'setSound|vibrationPattern|enableVibration|RingtoneManager|VibrationEffect|setDefaults|setVibrate|\.vibrate\(');
/// C14: quien mueve el volumen o le pone a un aviso la categoría de alarma o de recordatorio.
final _volume = RegExp(r'setStreamVolume|adjust\w*Volume|setRingerMode|ringerMode\s*=[^=]|CATEGORY_(?:ALARM|REMINDER)');
/// C16 de la-roja-suena-despues-de-un-panico.md: deducir por su cuenta si suena la sirena, por su canal, su marca, su
/// servicio o su aviso. La respuesta es PanicAlarm.sounding.
final _siren = RegExp(r'PanicAlarmService|panic_alarm|saasdag\.siren|EXTRA_SIREN|FALLBACK_CHANNEL|PanicAlarm\.(?:CHANNEL|isAlarm|buildNotification)');
final _channel = RegExp(r'(?<![A-Za-z])NotificationChannel\([^)]*\)');

/// Qué hace mal un archivo que no es dueño del sonido.
List<String> chooses(String name, String code) => [
      for (final m in _sound.allMatches(code)) '$name elige ${m[0]}',
      for (final m in _volume.allMatches(code)) '$name mueve ${m[0]}',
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

  test('C14: el volumen solo lo mueve la dueña del sonido, y la categoría la pone la dueña', () {
    final files = Directory(_dir).listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.kt'));
    final move = [
      for (final f in files)
        if (RegExp(r'setStreamVolume|adjust\w*Volume').hasMatch(f.readAsStringSync())) f.uri.pathSegments.last,
    ]..sort();
    expect(move, ['AlertSound.kt'], reason: 'el volumen de la roja y el de la sirena los mueve la misma');
    expect(chooses('GuardNotice.kt', 'am.setStreamVolume(AudioManager.STREAM_ALARM, 7, 0)'), isNotEmpty);
    expect(chooses('GuardNotice.kt', 'b.setCategory(Notification.CATEGORY_REMINDER)'), isNotEmpty);
    expect(chooses('PanicTrackService.kt', 'b.setCategory(Notification.CATEGORY_SERVICE)'), isEmpty);
  });

  test('C16: si suena la sirena lo contesta solo PanicAlarm.sounding', () {
    final files = Directory(_dir).listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.kt'));
    final code = {for (final f in files) f.uri.pathSegments.last: f.readAsStringSync()};
    final guess = [
      for (final e in code.entries)
        if (!e.key.startsWith('PanicAlarm') && e.key != 'PanicNotice.kt') // el aviso es parte de la sirena
          for (final m in _siren.allMatches(e.value)) '${e.key} mira ${m[0]}',
    ];
    expect(guess, isEmpty, reason: '${guess.join('\n')}\nPregúntele a PanicAlarm.sounding.');
    expect([for (final e in code.entries) if (e.value.contains('PanicAlarm.sounding(')) e.key]..sort(), ['AlertSound.kt', 'PanicAlarmActivity.kt']);
    expect(_siren.hasMatch('sbn.notification.channelId == PanicAlarm.CHANNEL'), isTrue);
    expect(_siren.hasMatch('PanicAlarmService.sounding'), isTrue);
  });

  test('C17: la sirena y la ronda no deciden por su cuenta (la-sirena-nunca-falla-callada.md)', () {
    final code = {
      for (final f in Directory(_dir).listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.kt')))
        f.uri.pathSegments.last: f.readAsStringSync(),
    };
    List<String> having(RegExp what) => [for (final e in code.entries) if (what.hasMatch(e.value)) e.key]..sort();

    // El respaldo: lo pone cannotRing, y a los dos que arman el aviso solo los llama ella.
    expect(having(RegExp(r'PanicNotice\.alone\(|PanicAlarmService\.byNotice\(')), ['PanicAlarm.kt']);
    final cannot = code['PanicAlarm.kt']!.split('fun cannotRing(').last.split('\n    }\n').first;
    expect(RegExp(r'PanicNotice\.alone\(|PanicAlarmService\.byNotice\(').allMatches(code['PanicAlarm.kt']!).length, 2);
    expect(RegExp(r'PanicNotice\.alone\(|PanicAlarmService\.byNotice\(').allMatches(cannot).length, 2, reason: 'las dos dentro de cannotRing');

    // Una falla de la sirena siempre queda en el registro del teléfono.
    for (final name in ['PanicAlarmService.kt', 'PanicAlarm.kt', 'PanicNotice.kt']) {
      for (final m in RegExp(r'catch \((\w+): \w+\) \{([^}]*)').allMatches(code[name]!)) {
        expect(m[1], isNot('_'), reason: '$name se traga un error');
        expect(m[2], contains('Log.w('), reason: '$name se traga un error');
      }
    }

    // La ronda: solo arma su aviso.
    final round = code['RoundAlarm.kt']!;
    expect(RegExp(r'PanicAlarm|playing\(|Handler|postDelayed|Wait\.|\.notify\(').allMatches(round).map((m) => m[0]), isEmpty);
    expect(round, contains('AlertSound.post('));
    expect(RegExp(r'RoundAlarm\.(\w+)').allMatches(code['GuardNotice.kt']!).map((m) => m[1]), ['show']);

    // C34: vibrar se pide en un solo lugar.
    expect(having(RegExp(r'VIBRATOR_SERVICE|VibratorManager|Vibrator::class|VibrationEffect|\bv\.vibrate\(')), ['AlertSound.kt']);
  });

  test('la guardiana ve lo que se había escapado', () {
    expect(chooses('GuardNotice.kt', 'NotificationChannel(CHANNEL, "Avisos", NotificationManager.IMPORTANCE_HIGH)'), isNotEmpty);
    expect(chooses('PanicTrackService.kt', 'NotificationChannel(LOUD, "SOS", NotificationManager.IMPORTANCE_HIGH)'), isNotEmpty);
    expect(chooses('GuardNotice.kt', 'b.setSound(uri)'), isNotEmpty);
    expect(chooses('DutyService.kt', 'NotificationChannel(CHANNEL, "Turno", NotificationManager.IMPORTANCE_LOW)'), isEmpty);
  });
}
