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
