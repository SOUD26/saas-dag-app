import 'dart:async';

import 'package:flutter/widgets.dart';

import '../util/ritmo.dart';
import 'alert_live.dart';

/// Una página que se vuelve a pedir con los avisos de [AlertLive] mientras está a la vista. Con otra encima no pide: anota, y al
/// volver pide una sola vez (docs/disenos/avisos-y-botones-de-las-pantallas.md).
mixin LivePage<W extends StatefulWidget> on State<W> {
  /// Lo mínimo entre dos pedidos por avisos.
  Duration get liveGap;

  /// Anota lo que este aviso obliga a pedir. `false`: nada.
  bool liveMark(LiveWhy why);

  /// Trae lo anotado y contesta si se pudo.
  Future<bool> liveLoad();

  late final Ritmo<bool> live = Ritmo(liveLoad, every: liveGap, gap: liveGap, clock: false, got: (ok) => ok);
  bool _visible = true, _pending = false, _urgent = false;

  @override
  void initState() {
    super.initState();
    AlertLive.instance.listen(this, _heardLive);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = ModalRoute.isCurrentOf(context) ?? true;
    final back = visible && !_visible;
    _visible = visible;
    if (back && _pending) _go(now: _urgent);
  }

  void _heardLive(LiveWhy why) {
    if (!liveMark(why)) return;
    final now = why == LiveWhy.own || why == LiveWhy.back;
    if (_visible) {
      _go(now: now);
    } else {
      _pending = true;
      _urgent |= now;
    }
  }

  void _go({required bool now}) {
    _pending = _urgent = false;
    if (now) {
      unawaited(live.now());
    } else {
      live.notice();
    }
  }

  /// Pide ya: al abrir, "Reintentar", deslizar o volver de un caso. Cubre lo que estaba anotado.
  Future<bool> liveNow() {
    _pending = _urgent = false;
    return live.now();
  }

  @override
  void dispose() {
    AlertLive.instance.unlisten(this);
    live.dispose();
    super.dispose();
  }
}
