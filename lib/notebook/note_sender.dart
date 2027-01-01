import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../errors/error_reporter.dart';
import '../models/profile.dart' show AppRole;
import 'note_door.dart';
import 'notebook.dart';
import 'old_notebooks.dart';

/// Por qué lo guardado no está saliendo.
enum SendTrouble { none, noSignal, noAnswer }

/// El único cartero: manda lo del cuaderno, de una en una y en orden, y hace lo que la base conteste. Cuándo insiste se decide solo aquí
/// (`docs/disenos/la-puerta-del-cuaderno.md`, "Cómo vuelve el teléfono"). El pánico, "Voy" y el latido no pasan por aquí.
class NoteSender extends ChangeNotifier {
  NoteSender({NoteDoor door = const SupabaseDoor(), DateTime Function()? now, Random? random})
      : _door = door,
        _now = now ?? DateTime.now,
        _random = random ?? Random();

  static final NoteSender instance = NoteSender();

  /// Lo guardado no sale todo junto: cada teléfono escoge un momento de estos segundos.
  static const _spread = 45;
  static const _longest = 300;
  static const _reads = 3; // cuántas veces se intenta leer una foto

  final NoteDoor _door;
  final DateTime Function() _now;
  final Random _random;

  Notebook? _book;
  String? _person;
  AppRole? _role;
  Timer? _timer;
  Future<void>? _running;
  bool _more = false; // se anotó algo mientras corría
  int _misses = 0; // seguidas sin respuesta
  DateTime? _pausedUntil;
  final Map<String, ({int times, DateTime until})> _apart = {}; // las que fallan o esperan solas
  final Map<String, int> _unread = {}; // cuántas veces dio error leer su foto
  Set<String> _known = const {};

  /// Cada arranque es uno nuevo, aunque sea la misma persona: el anterior ya no toca nada.
  int _shift = 0;

  SendTrouble get trouble => _trouble;
  SendTrouble _trouble = SendTrouble.none;
  bool get sending => _running != null;

  /// Lo de la app anterior que no cabe en el cuaderno: el teléfono está lleno. Mientras siga así no sale nada nuevo antes.
  int get stuckOld => _stuckOld;
  int _stuckOld = 0;

  /// Le toca lo de [person], que acaba de entrar. Lo de los demás espera a que ellos entren.
  Future<void> start(String person, {AppRole? role}) async {
    _role = role;
    if (_person == person) return;
    stop();
    _person = person;
    final shift = _shift;
    final book = await Notebook.open();
    if (shift != _shift) return;
    final stuck = await _bringOld(book, person);
    if (shift != _shift) return;
    _stuckOld = stuck;
    _book = book..addListener(_noted);
    _known = {for (final n in book.pendingOf(person)) n.id};
    if (_known.isNotEmpty || _stuckOld > 0) _pausedUntil = _in(_random.nextDouble() * _spread);
    _plan();
    notifyListeners();
  }

  void stop() {
    _shift++;
    _timer?.cancel();
    _book?.removeListener(_noted);
    _book = null;
    _person = null;
    _pausedUntil = null;
    _misses = 0;
    _apart.clear();
    _unread.clear();
    _stuckOld = 0;
    _known = const {};
    _trouble = SendTrouble.none;
  }

  /// Pase lo que pase con lo viejo, esta persona tiene su cartero.
  Future<int> _bringOld(Notebook book, String person) async {
    try {
      return await OldNotebooks.bring(book, person, savedNotice: _door.savedNotice);
    } catch (e, st) {
      ErrorReporter.report(e, st, area: 'cuaderno'); // lo viejo sigue donde estaba, y se intenta otra vez al mandar
      return 0;
    }
  }

  /// Algo nuevo en el cuaderno: con señal y sin nada pendiente, sale en el acto.
  void _noted() {
    final now = {for (final n in _book!.pendingOf(_person!)) n.id};
    final fresh = now.difference(_known);
    final waiting = now.intersection(_known).isNotEmpty;
    _known = now;
    if (fresh.isEmpty) return;
    if (!waiting && _running == null) _pausedUntil = null;
    _more = true;
    unawaited(_run());
  }

  /// Esta espera sola: el servidor contesta, pero todavía no la puede guardar.
  bool heldAlone(String id) => _trouble == SendTrouble.none && _apart.containsKey(id);

  /// "Intentar ahora".
  Future<void> tryNow() {
    _pausedUntil = null;
    _apart.clear();
    return _run();
  }

  /// Otra parte de la app acaba de hablar con el servidor: la señal volvió.
  void signalBack() {
    if (_trouble != SendTrouble.noSignal) return;
    _trouble = SendTrouble.none;
    final soon = _in(_random.nextDouble() * _spread);
    if (_pausedUntil?.isAfter(soon) ?? false) _pausedUntil = soon;
    _plan();
    notifyListeners();
  }

  /// Espera la respuesta de lo que se acaba de tocar, o a saber que por ahora no sale. Cómo quedó lo dice el cuaderno.
  Future<NoteState> settled(String id) async {
    final book = await Notebook.open();
    final done = Completer<void>();
    final sub = book.answered.listen((n) {
      if (n.id == id && !done.isCompleted) done.complete();
    });
    try {
      if (book.isPending(id)) await Future.any([done.future, _run()]).timeout(const Duration(seconds: 25), onTimeout: () {});
    } finally {
      unawaited(sub.cancel());
    }
    return book.stateOf(id) ?? NoteState.waiting;
  }

  DateTime _in(num seconds) => _now().add(Duration(milliseconds: (seconds * 1000).round()));

  /// 45, 90, 180 y hasta 300 segundos; de cada espera, la segunda mitad es al azar.
  double _wait(int times) {
    final full = min(_spread * pow(2, min(times, 10) - 1), _longest);
    return full / 2 + _random.nextDouble() * full / 2;
  }

  bool get _paused => _pausedUntil?.isAfter(_now()) ?? false;

  Future<void> _run() {
    if (_running case final r?) return r;
    final shift = _shift;
    return _running = _pass(shift).whenComplete(() {
      _running = null;
      // Entró otra persona mientras tanto: lo suyo no espera a que anote algo más.
      _shift == shift ? _plan() : unawaited(_run());
      notifyListeners();
    });
  }

  Future<void> _pass(int shift) async {
    final book = _book, person = _person;
    if (book == null || person == null || _paused) return;
    notifyListeners();
    final stuck = await _bringOld(book, person);
    if (shift != _shift) return;
    _stuckOld = stuck;
    if (_stuckOld > 0) {
      _pausedUntil = _in(_wait(1));
      return;
    }
    do {
      _more = false;
      while (shift == _shift && !_paused) {
        final n = _next(book, person);
        if (n == null) break;
        try {
          if (await _panicFirst(n)) {
            if (shift == _shift) _apart[n.id] = (times: 1, until: _in(_wait(1)));
            continue;
          }
          final r = await _deliver(book, n);
          // Salió mientras se mandaba: lo contestado vale, y las esperas ya son del arranque nuevo.
          shift == _shift ? await _took(book, n, r) : r.answer.isFinal ? await book.finish(n, _end(r)) : null;
        } catch (e, st) {
          if (shift != _shift) return;
          await _failed(n, e, st);
        }
      }
    } while (_more && shift == _shift && !_paused);
  }

  /// Único lugar que dice qué detiene a todo el cuaderno y qué aparta solo una. Se separa por quién falló: lo que no es del servidor ni de
  /// la sesión es del teléfono, con esa anotación, y las demás siguen saliendo.
  Future<void> _failed(Note n, Object e, StackTrace st) async {
    switch (e) {
      case _NotHere():
        _pausedUntil = _in(_wait(1)); // sin su sesión nada sale
      case DoorClosed():
        _missed(SendTrouble.noAnswer);
        try {
          await _door.ask(_role);
        } catch (e, st) {
          ErrorReporter.reportUnlessOffline(e, st, area: 'cartero:cuenta'); // se vuelve a preguntar en el próximo intento
        }
      case NoAnswer(:final why, :final at):
        ErrorReporter.reportUnlessOffline(why, at, area: 'cartero:${n.kind}');
        _missed(ErrorReporter.isOffline(why) ? SendTrouble.noSignal : SendTrouble.noAnswer);
      default:
        ErrorReporter.report(e, st, area: 'cuaderno:${n.kind}');
        _later(n);
    }
  }

  /// La primera que puede salir. No sale la que va detrás de otra sin respuesta.
  Note? _next(Notebook book, String person) {
    final now = _now();
    for (final n in [...book.unwrittenOf(person), ...book.pendingOf(person)]) {
      if (_apart[n.id]?.until.isAfter(now) ?? false) continue;
      if (n.after != null && book.isPending(n.after!)) continue;
      return n;
    }
    return null;
  }

  /// El parte no sale antes que su pánico.
  Future<bool> _panicFirst(Note n) async {
    final panic = n.kind == 'incident' ? n.data['p_panic_id'] : n.data['p_kind'] == 'panic' ? n.data['p_ref_id'] : null;
    return panic is String && await _door.panicWaiting(n.person, panic);
  }

  Future<DoorAnswer> _deliver(Notebook book, Note n) async {
    try {
      return await _once(book, n);
    } on DoorClosed catch (e) {
      if (!e.expired) rethrow;
      await _here(n);
      await _door.renew();
      return _once(book, n);
    }
  }

  /// Una foto tarda, y en ese rato puede entrar otra persona en el teléfono: se mira antes de cada envío.
  Future<void> _here(Note n) async {
    if (!await _door.ready(n.person)) throw const _NotHere();
  }

  Future<DoorAnswer> _once(Notebook book, Note n) async {
    await _here(n);
    if (n.photo && !n.damaged) {
      final bytes = await _photo(book, n);
      final r = bytes == null ? null : await _door.photo(n, bytes);
      if (r != null) return r;
      await _here(n);
    }
    final r = await _door.send(n);
    if (n.kind != 'cover_arrive' || r.answer != NoteAnswer.wait || n.damaged) return r;
    await _door.renewKey(n.person);
    await _here(n);
    return _door.send(n);
  }

  /// Vacío: ya no está, o a la tercera sigue sin poder leerse. Se manda sin ella y la base contesta por las dos.
  Future<Uint8List?> _photo(Notebook book, Note n) async {
    try {
      return await book.photoOf(n);
    } catch (e, st) {
      final times = _unread[n.id] = (_unread[n.id] ?? 0) + 1;
      if (times < _reads) rethrow;
      ErrorReporter.report(e, st, area: 'cuaderno:${n.kind}');
      return null;
    }
  }

  Future<void> _took(Notebook book, Note n, DoorAnswer r) async {
    _misses = 0;
    _pausedUntil = null;
    _trouble = SendTrouble.none;
    if (r.answer.isFinal) {
      await book.finish(n, _end(r)) ? _apart.remove(n.id) : _later(n); // no cabe la respuesta: solo ella espera
      return;
    }
    if (r.answer == NoteAnswer.again && r.wait != null) {
      _pausedUntil = _in(r.wait!); // no hay lugar: espera todo
      return;
    }
    _later(n);
    if (r.answer == NoteAnswer.again) await book.failing(n, told: r.told);
  }

  static NoteEnd _end(DoorAnswer r) => (answer: r.answer, reason: r.reason, told: r.told, result: r.result);

  void _later(Note n) {
    final times = (_apart[n.id]?.times ?? 0) + 1;
    _apart[n.id] = (times: times, until: _in(_wait(times)));
  }

  void _missed(SendTrouble why) {
    _trouble = why;
    _pausedUntil = _in(_wait(++_misses));
  }

  /// Cuándo vuelve a mirar.
  void _plan() {
    _timer?.cancel();
    final book = _book, person = _person;
    if (book == null || person == null || _running != null) return;
    final left = [...book.unwrittenOf(person), ...book.pendingOf(person)];
    if (left.isEmpty && _stuckOld == 0) return;
    final apart = [for (final n in left) if (_apart[n.id] case final a?) a.until]..sort();
    final when = _paused ? _pausedUntil! : apart.firstOrNull ?? _in(_wait(1)); // mientras quede algo, siempre hay una hora
    final gap = when.difference(_now());
    _timer = Timer(gap.isNegative ? Duration.zero : gap + const Duration(milliseconds: 1), () => unawaited(_run()));
  }
}

/// Ya no está la sesión de quien la anotó.
class _NotHere implements Exception {
  const _NotHere();
}
