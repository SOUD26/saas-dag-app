import 'dart:async';

import 'package:web/web.dart' as web;

web.AudioContext? _ctx;
web.OscillatorNode? _osc;
Timer? _swap;
bool _high = false;

/// Debe llamarse dentro de un toque o clic: el navegador no deja sonar antes de eso.
void sirenUnlock() {
  try {
    _ctx ??= web.AudioContext();
    _ctx!.resume();
  } catch (_) {}
}

/// El navegador ya deja sonar (hubo un toque o clic en esta página y el audio no está en pausa).
bool sirenReady() {
  try {
    return _ctx?.state == 'running';
  } catch (_) {
    return false;
  }
}

/// Alarma corta para una alerta roja: tres pitidos, [rounds] veces. No toca la sirena del pánico.
/// Devuelve falso si el navegador todavía no deja sonar.
bool alarmTone({int rounds = 4}) {
  final c = _ctx;
  if (c == null || !sirenReady()) return false;
  try {
    final gain = c.createGain();
    gain.gain.value = 0;
    gain.connect(c.destination);
    final osc = c.createOscillator();
    osc.type = 'square';
    osc.frequency.value = 880;
    osc.connect(gain);
    final t0 = c.currentTime;
    var t = t0;
    for (var r = 0; r < rounds; r++) {
      for (var i = 0; i < 3; i++) {
        gain.gain.setValueAtTime(0.3, t);
        gain.gain.setValueAtTime(0, t + 0.18);
        t += 0.3;
      }
      t += 0.6;
    }
    osc.start(t0);
    osc.stop(t);
    return true;
  } catch (_) {
    return false;
  }
}

/// Sirena de dos tonos que no se detiene hasta llamar [sirenStop].
void sirenStart() {
  if (_osc != null) return;
  final c = _ctx;
  if (c == null) return;
  try {
    c.resume();
    final osc = c.createOscillator();
    final gain = c.createGain();
    gain.gain.value = 0.35;
    osc.type = 'square';
    osc.frequency.value = 760;
    osc.connect(gain);
    gain.connect(c.destination);
    osc.start();
    _osc = osc;
    _swap = Timer.periodic(const Duration(milliseconds: 450), (_) {
      _high = !_high;
      try {
        osc.frequency.value = _high ? 1000 : 700;
      } catch (_) {}
    });
  } catch (_) {}
}

void sirenStop() {
  _swap?.cancel();
  _swap = null;
  final o = _osc;
  _osc = null;
  try {
    o?.stop();
  } catch (_) {}
}
