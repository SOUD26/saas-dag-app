import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../supabase.dart';
import '../widgets/load_state.dart';
import 'alert_live.dart';
import 'coalesced_loader.dart';

// ¿Cuándo se pregunta por un caso abierto en pantalla y cuándo se vuelve a cargar? Dueño único de la respuesta
// (docs/disenos/el-caso-abierto-no-se-pide-solo.md).
//
// Mientras un caso está en pantalla se hace UNA pregunta chica cada 10 segundos: la huella (`alert_case_stamp`), que cambia
// si cambia cualquier cosa que el caso enseña. Si es la misma, no se pide nada más. Si cambió, cada pieza que lo mira vuelve
// a cargar lo suyo. No depende de la conexión en vivo: esa solo hace que la pregunta salga antes.
//
// Antes, la conversación se cargaba entera cada 10 segundos y con cada carga hacía recargar todo lo demás.

/// Cada cuánto se pregunta si algo cambió.
const kCaseBeat = Duration(seconds: 10);

/// Cuánto puede ocupar el turno la carga de una pieza antes de contar como fallo.
const kCaseLoadCap = Duration(seconds: 90);

/// Lo que se hace para pintar lo que llegó. Corre dentro del `setState` de la pieza.
typedef Paint = void Function();

/// Lo que contestó una parte: qué pintar y si ya no hay que volver a preguntar.
class PartAnswer {
  const PartAnswer(this.paint) : settled = true;

  /// Contestó, pero todavía no es la respuesta final (la foto que aún no sube): se vuelve a preguntar en la vuelta siguiente.
  const PartAnswer.notYet(this.paint) : settled = false;
  final Paint paint;
  final bool settled;
}

/// Algo que una pieza pide aparte y que puede fallar sin tumbar a lo demás. Está contestada o pendiente: la que falla se
/// repite sola en la vuelta siguiente, sin pedir ninguna otra.
class CasePart {
  CasePart({required this.about, required this.ask, this.stamped = false, this.renew, this.onDone});

  /// De qué se pregunta (la ruta de la foto, el guarda…). Si cambia, hay que preguntar otra vez.
  /// null = a esta alerta o a esta persona no le toca, o todavía no se sabe.
  final Object? Function() about;

  /// Pregunta. Si falla, lanza; si a la persona no le toca verlo (42501), cuenta como contestada.
  final Future<PartAnswer> Function() ask;

  /// La huella mira este dato: con una huella nueva hay que preguntar otra vez.
  final bool stamped;

  /// La respuesta deja de servir a este tiempo (un enlace que vence).
  final Duration? renew;

  /// Quedó contestada (después de pintar).
  final void Function()? onDone;

  /// ¿Es buena, y de cuándo?
  final LoadState state = LoadState();

  Object? _done; // para qué se contestó
  Object? _failed; // para qué falló: espera a la vuelta siguiente
  DateTime? _doneAt;
  Future<void>? _flying;

  /// Ya contestó o falló alguna vez (o no toca): se sabe qué decir de ella.
  bool get known => state.at != null || state.failed || about() == null;
}

/// Una pieza de la pantalla que mira un caso: la conversación, el expediente o la vista corta.
class CaseView {
  CaseView(this.alertId, {required this.load, required this.setState, this.parts = const []});

  /// La hora, para saber si un enlace ya venció. Las pruebas la adelantan.
  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  final String alertId;

  /// Trae lo principal (la alerta con sus mensajes o su historia) y devuelve cómo pintarlo.
  final Future<Paint> Function() load;

  /// El `setState` de la pieza, que no hace nada si ya se cerró.
  final void Function(Paint paint) setState;
  final List<CasePart> parts;

  /// Lo principal: ¿es bueno, y de cuándo?
  final LoadState state = LoadState();

  late final CoalescedLoader _loader = CoalescedLoader.capped(_run, cap: kCaseLoadCap, onCap: () => _paint(state.fail));
  _CaseWatch? _watch;
  Object? _seen; // para qué marca es lo que se ve
  Object? _loading; // para qué marca es lo que viene en camino
  int _forced = 0;
  bool _open = false;

  /// Lo que se ve vale para una marca: la última huella, y cuántas veces se pidió cargar sí o sí.
  Object get _mark => (_forced, _watch?.stamp);

  void open() {
    _open = true;
    _watch = _CaseWatch.of(alertId);
    _loader.request();
    _watch!.join(this);
  }

  void close() {
    _open = false;
    _loader.dispose();
    _watch?.leave(this);
  }

  /// Carga ya, sin preguntar si algo cambió: "Reintentar" y lo que hizo la propia persona. Termina cuando se pintó.
  /// Lo que venía en camino se pidió antes, así que no alcanza: al terminar sale otra.
  Future<void> reload() {
    _forced++;
    final done = _loader.load();
    _pump(retry: true);
    return done;
  }

  /// "Reintentar" de unas partes: las pide ya. Si una venía en camino, sale otra al terminar.
  Future<void> retry(Iterable<CasePart> which) => Future.wait([
        for (final p in which)
          (p._flying ?? Future<void>.value()).then((_) => p._flying ?? (_open && _pending(p) ? _ask(p) : null)),
      ]);

  /// La persona hizo algo en este caso y el servidor lo aceptó: todo lo que lo enseña se pone al día ya.
  static Future<void> acted(String alertId) {
    AlertLive.instance.acted();
    return Future.wait([for (final v in [...?_CaseWatch._open[alertId]?._views]) v.reload()]);
  }

  void _paint(Paint p) {
    if (_open) setState(p);
  }

  Future<void> _run(bool Function() current) async {
    final mark = _loading = _mark;
    try {
      final paint = await load();
      if (!current()) return;
      _seen = mark;
      _paint(() {
        paint();
        state.ok();
      });
    } catch (_) {
      if (!current()) return;
      _paint(state.fail);
    } finally {
      if (current()) _loading = null;
    }
    _pump(retry: false); // ya se sabe de qué alerta se trata: salen las partes que le tocan
  }

  /// Contestó la huella.
  void _heard() {
    if (_seen == _mark) {
      // Nada cambió: lo que se ve es bueno a esta hora.
      _paint(() {
        state.ok();
        for (final p in parts) {
          if (p.stamped && p.about() != null && p._done == _key(p)) p.state.ok();
        }
      });
    } else if (!(_loader.running && _loading == _mark)) {
      _loader.request();
    }
    _pump(retry: false);
  }

  /// La huella no contestó: no se sabe si lo que se ve sigue siendo cierto.
  void _deaf() => _paint(state.fail);

  // ─── Las partes ───

  Object _key(CasePart p) => p.stamped ? (_mark, p.about()) : (0, p.about());

  bool _pending(CasePart p) {
    if (state.at == null || p.about() == null) return false;
    if (p._done != _key(p)) return true;
    final life = p.renew;
    return life != null && now().difference(p._doneAt!) >= life;
  }

  /// Pide las partes pendientes. Lo que ya falló espera a la vuelta siguiente ([retry]), para no insistir con cada aviso.
  void _pump({required bool retry}) {
    if (!_open) return;
    for (final p in parts) {
      if (p._flying == null && _pending(p) && (retry || p._failed != _key(p))) _ask(p);
    }
  }

  Future<void> _ask(CasePart p) => p._flying = _askNow(p);

  Future<void> _askNow(CasePart p) async {
    // Para qué se pregunta se fija al salir: si mientras tanto entra otra huella, esta respuesta no la da por contestada.
    final key = _key(p);
    PartAnswer? answer;
    try {
      answer = await Future.sync(p.ask);
    } on PostgrestException catch (e) {
      if (e.code == '42501') answer = PartAnswer(() {}); // a esta persona no le toca verlo: no le falta nada
    } catch (_) {
      // Sin respuesta: queda pendiente.
    }
    p._flying = null;
    if (!_open) return;
    if (answer == null) {
      p._failed = key;
      _paint(p.state.fail);
    } else {
      if (answer.settled) {
        p._done = key;
        p._doneAt = now();
      }
      p._failed = answer.settled ? null : key;
      _paint(() {
        answer!.paint();
        p.state.ok();
      });
      if (answer.settled) p.onDone?.call();
    }
    _pump(retry: false); // la huella cambió mientras contestaba: se pide otra vez
  }
}

/// El vigilante de un caso: uno solo, aunque lo miren varias piezas.
class _CaseWatch with WidgetsBindingObserver {
  _CaseWatch._(this.alertId);

  static final Map<String, _CaseWatch> _open = {};
  static _CaseWatch of(String alertId) => _open.putIfAbsent(alertId, () => _CaseWatch._(alertId));

  /// A la vez, por si una se quedó colgada.
  static const _atOnce = 2;

  final String alertId;
  final List<CaseView> _views = [];

  /// La última huella que contestó. '' = no hay nada que ver.
  String? stamp;
  Timer? _beat;
  int _asked = 0;
  int _heard = 0; // la pregunta más nueva que ya contestó
  int _flying = 0;
  bool _again = false;

  void join(CaseView v) {
    _views.add(v);
    if (_views.length > 1) return;
    WidgetsBinding.instance.addObserver(this);
    AlertLive.instance.start();
    AlertLive.instance.tick.addListener(_ask);
    _wake();
  }

  void leave(CaseView v) {
    if (!_views.remove(v) || _views.isNotEmpty) return;
    _open.remove(alertId);
    WidgetsBinding.instance.removeObserver(this);
    AlertLive.instance.tick.removeListener(_ask);
    AlertLive.instance.stop();
    _beat?.cancel();
  }

  void _wake() {
    if (_beat != null) return;
    _beat = Timer.periodic(kCaseBeat, (_) => _round());
    _ask();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // `inactive` es una ventana a la vista sin el foco (dos lado a lado): esa sigue preguntando.
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      _beat?.cancel();
      _beat = null;
    } else {
      _wake();
    }
  }

  void _round() {
    if (_flying < _atOnce) _ask(); // si las dos siguen sin contestar, esta vuelta no suma otra
    for (final v in [..._views]) {
      v._pump(retry: true);
    }
  }

  Future<void> _ask() async {
    if (_beat == null) return; // nadie está mirando
    if (_flying >= _atOnce) {
      _again = true;
      return;
    }
    final n = ++_asked;
    _flying++;
    String? got;
    try {
      got = (await supabase.rpc('alert_case_stamp', params: {'p_alert': alertId}) as String?) ?? '';
    } catch (_) {
      // Se dice en pantalla y se vuelve a preguntar en la vuelta siguiente.
    }
    _flying--;
    if (_views.isEmpty) return;
    // Vale la pregunta que salió más tarde: una respuesta vieja no pisa a una nueva.
    if (n > _heard) {
      if (got != null) {
        _heard = n;
        stamp = got;
      }
      for (final v in [..._views]) {
        got != null ? v._heard() : v._deaf();
      }
    }
    if (_again) {
      _again = false;
      unawaited(_ask());
    }
  }
}
