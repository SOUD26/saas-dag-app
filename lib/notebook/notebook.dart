import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../errors/error_reporter.dart';
import '../phone_clock.dart';
import '../screens/guard/files.dart' show deletePhoto, readPhoto;
import '../screens/guard/readers.dart' show newId;
import 'cartero_vacio.dart' show medirGuardado;
import 'note.dart';
import 'notebook_files.dart';

export 'note.dart';
export 'notebook_files.dart' show BadPhoto, NotSaved;

/// El único cuaderno de este teléfono: todo lo anotado que espera una respuesta final del servidor, en el orden en que se tocó, y lo que
/// contestó. Una anotación, un archivo. Cada quien ve solo lo suyo. Lo manda `NoteSender`.
class Notebook extends ChangeNotifier {
  Notebook._(this._files);

  static Future<Notebook>? _open;

  /// Siempre el mismo. Si los archivos no se pueden ni abrir, la app abre igual: el aviso sale al querer guardar.
  static Future<Notebook> open() => _current == null ? _open ??= _load(null) : Future.value(_current);

  /// El que ya está abierto. Vacío: la app todavía está abriendo.
  static Notebook? get current => _current;
  static Notebook? _current;

  /// Cambia cada vez que cambia algo del cuaderno, también al abrirlo: lo escucha quien se dibuja antes de que esté abierto.
  static final ValueNotifier<int> changed = ValueNotifier(0);

  @override
  void notifyListeners() {
    super.notifyListeners();
    changed.value++;
  }

  @visibleForTesting
  static Future<Notebook> openForTest(NotebookFiles files) => _load(files);

  static Future<Notebook> _load(NotebookFiles? files) async {
    try {
      final b = Notebook._(files ?? await NotebookFiles.open());
      await b._read();
      _current = b;
      changed.value++;
      return b;
    } catch (e, st) {
      ErrorReporter.report(e, st, area: 'cuaderno');
      return _current = Notebook._(const _NoFiles());
    }
  }

  final NotebookFiles _files;
  final List<Note> _notes = []; // lo pendiente y los renglones con su respuesta, por orden
  final Map<String, NoteEnd> _ends = {}; // lo contestado desde que se abrió la app, también lo aplicado
  final Map<String, _Duty> _duty = {}; // de cada quien, lo último que hizo con su turno
  final StreamController<Note> _answered = StreamController.broadcast(sync: true);
  int _seq = _firstSeq;

  /// Lo que venía de un cuaderno viejo se numera por debajo: se hizo antes que todo lo que se anote desde ahora.
  static const _firstSeq = 1000000;

  Future<void> _read() async {
    for (final name in await _files.names()) {
      if (name.startsWith('turno~')) {
        try {
          _duty[name.substring(6)] = _Duty.fromJson(jsonDecode(await _files.read(name)) as Map<String, dynamic>);
        } catch (e, st) {
          ErrorReporter.report(e, st, area: 'cuaderno'); // se vuelve a armar con lo que haya pendiente
        }
      }
      final n = Note.fromName(name);
      if (n != null) _notes.add(n.damaged ? n : await _readNote(name, n));
    }
    // Se cortó entre escribir la respuesta y quitar lo pendiente: vale la respuesta.
    final done = {for (final n in _notes) if (n.end != null) n.id};
    for (final n in _notes.where((n) => n.end == null && done.contains(n.id)).toList()) {
      await _forget(n);
    }
    _notes.sort((a, b) => a.seq.compareTo(b.seq));
    for (final n in _notes.where((n) => n.end == null && !n.damaged)) {
      _remember(n);
    }
    _seq = max(_firstSeq, _notes.lastOrNull?.seq ?? 0);
  }

  Future<Note> _readNote(String name, Note n) async {
    try {
      return n.withInside(jsonDecode(await _files.read(name)) as Map<String, dynamic>);
    } catch (e, st) {
      // Adentro no se lee. Se aparta sin borrarlo, y se manda lo que dice su nombre.
      ErrorReporter.report(StateError('un registro se dañó en el teléfono: ${n.kind}'), st, area: 'cuaderno');
      final aside = Note.fromName(name.replaceFirst(RegExp('^[nr]'), 'x'))!;
      await _files.rename(name, aside.name);
      return aside;
    }
  }

  /// Lo que falta por subir, en orden.
  List<Note> pendingOf(String person) => [for (final n in _notes) if (isPending(n.id) && n.person == person) n];

  /// El servidor ya contestó, pero en el teléfono no cabe la respuesta. Ya no frena a lo que iba detrás.
  List<Note> unwrittenOf(String person) => [for (final n in _notes) if (n.end == null && n.person == person && _ends.containsKey(n.id)) n];

  /// Lo que el servidor contestó y la persona todavía no lee: lo que quedó por revisar y lo que no se aceptó.
  List<Note> answeredOf(String person) => [for (final n in _notes) if (n.end != null && n.person == person) n];

  /// Una respuesta final acaba de llegar.
  Stream<Note> get answered => _answered.stream;

  bool isPending(String id) => !_ends.containsKey(id) && _notes.any((n) => n.id == id && n.end == null);

  NoteEnd? endOf(String id) => _ends[id];

  /// Cómo quedó lo que se tocó. Vacío: no es de este cuaderno.
  NoteState? stateOf(String id) => switch (_ends[id]?.answer) {
        NoteAnswer.applied => NoteState.applied,
        NoteAnswer.review => NoteState.review,
        NoteAnswer.refused => NoteState.refused,
        _ => isPending(id) ? NoteState.waiting : null,
      };

  /// Guarda y recién entonces vuelve. Lanza [NotSaved] si el teléfono está lleno: nada se da por guardado.
  /// [photo]: dónde está la foto que acaba de tomar. [attached]: lo que cuelga de este registro y tiene su propia clase, su foto; quedan
  /// los dos o ninguno. [goodAt]: la última vez que se supo la hora del servidor.
  Future<Note> add({
    required String person,
    required String kind,
    required String label,
    required Map<String, dynamic> data,
    String? id,
    DateTime? at,
    Object? site,
    String? photo,
    Attached? attached,
    DateTime? goodAt,
  }) async {
    final watch = Stopwatch()..start();
    final when = at ?? DateTime.now(), seq = ++_seq, after = _after(person, kind, data);
    if (attached != null) _seq++;
    final clock = await PhoneClock.stamp(goodAt: goodAt);
    Note one(int seq, String id, String kind, String label, Map<String, dynamic> data, String? after, String? photo) => Note(
        id: id, kind: kind, person: person, seq: seq, at: when, label: label, data: data, site: _text(site ?? data['p_site_id']), after: after,
        photo: photo != null, clock: clock);
    final n = one(seq, id ?? newId(), kind, label, data, after, photo);
    final all = [
      (note: n, photo: photo),
      if (attached != null) (note: one(seq + 1, newId(), attached.kind, attached.label, attached.data, n.id, attached.photo), photo: attached.photo),
    ];
    try {
      for (final x in all) {
        if (x.photo case final p?) await _files.putPhoto(x.note.id, p);
      }
      for (final x in all) {
        await _files.write(x.note.name, jsonEncode(x.note.toJson()));
      }
    } on NotSaved {
      for (final x in all) {
        await _files.delete(x.note.name);
        await _files.deletePhoto(x.note.id);
      }
      rethrow;
    }
    await _saved([for (final x in all) x.note]);
    medirGuardado('$kind${all.any((x) => x.photo != null) ? ' con foto' : ''}', watch.elapsedMilliseconds);
    for (final x in all) {
      if (x.photo case final p?) await deletePhoto(p);
    }
    return n;
  }

  /// Lo que estaba en un cuaderno viejo, con su identificador, su hora y su orden. Repetirlo no la duplica.
  Future<void> bring({
    required String id,
    required String person,
    required String kind,
    required String label,
    required Map<String, dynamic> data,
    required DateTime at,
    Object? site,
    String? photo,
    Map<String, dynamic>? clock,
    bool told = false,
    NoteEnd? end,
  }) async {
    if (_notes.any((n) => n.id == id) || !_keeping.add(id)) return;
    try {
      await _keep(id, person, kind, label, data, at, site, photo, clock, told, end);
    } finally {
      _keeping.remove(id);
    }
  }

  /// Las que se están pasando ahora: si entra otra persona a la mitad, la misma no se pasa dos veces.
  final _keeping = <String>{};

  Future<void> _keep(String id, String person, String kind, String label, Map<String, dynamic> data, DateTime at, Object? site, String? photo,
      Map<String, dynamic>? clock, bool told, NoteEnd? end) async {
    final has = photo != null && await readPhoto(photo) != null; // si ya no está, la anotación va sola y la base dice qué pasa
    if (has) await _files.putPhoto(id, photo);
    final n = Note(
      id: id,
      kind: kind,
      person: person,
      seq: _notes.map((n) => n.seq).where((s) => s < _firstSeq).fold(0, max) + 1,
      at: at,
      label: label,
      data: data,
      site: _text(site ?? data['p_site_id']),
      after: _after(person, kind, data),
      photo: has,
      clock: clock,
      told: told,
      end: end,
    );
    await _files.write(n.name, jsonEncode(n.toJson()));
    await _saved([n]);
  }

  /// Cuántas de [ids] están en los archivos, leídos otra vez.
  Future<int> countSaved(Set<String> ids) async => {for (final name in await _files.names()) Note.fromName(name)?.id}.intersection(ids).length;

  static String? _text(Object? v) => v is String ? v : null;

  /// Ya está en los archivos.
  Future<void> _saved(List<Note> l) async {
    _notes
      ..addAll(l)
      ..sort((a, b) => a.seq.compareTo(b.seq));
    final n = l.first;
    // Lo viejo que entra después de algo nuevo no es lo último que hizo.
    final last = n.end == null && !_notes.any((o) => o.person == n.person && o.seq > n.seq && _dutyKinds.contains(o.kind)) && _remember(n);
    notifyListeners();
    if (!last) return;
    try {
      await _files.write('turno~${n.person}', jsonEncode(_duty[n.person]!.toJson()));
    } on NotSaved {
      // La anotación ya quedó, y mientras siga pendiente dice lo mismo.
    }
  }

  // ───── Detrás de cuál va ─────

  /// Lo que cuelga de otra o la necesita la nombra en sus datos.
  static const _refs = {
    'evidence': 'p_ref_id', 'photo': 'entry_id', 'gate_photo': 'entry_id', 'log_photo': 'p_log_id', 'verif_photo': 'p_verification_id',
    'cover_photo': '_arrival', 'exit': 'p_id', 'gate_exit': 'p_id',
  };

  /// Solo dice cuál es la de antes. Si por eso espera, o qué pasa si esa no entra, lo decide la base (`private.note_after`).
  String? _after(String person, String kind, Map<String, dynamic> data) {
    final duty = _duty[person];
    return switch (kind) {
      'handover' when data['p_kind'] == 'reception' => duty?.last,
      'handover' || 'rotate' => duty?.move ?? duty?.last,
      // `_post` lo pone la pantalla de rondas: va vacío donde la ronda no es de un puesto (regla 8 de rondas).
      'patrol_scan' || 'patrol_photo' => data['_post'] != null && duty?.post == data['_post'] ? duty!.move : null,
      // Salen en el orden en que se tocaron aunque una falle: un "Me atraso" después de un "No puedo llegar" dice otra cosa al revés.
      'cover_cant' || 'cover_delay' => pendingOf(person).where((n) => n.data['p_shift'] == data['p_shift']).lastOrNull?.id,
      _ => data[_refs[kind]] as String?,
    };
  }

  static const _dutyKinds = {'verification', 'handover', 'rotate'};

  bool _remember(Note n) {
    if (!_dutyKinds.contains(n.kind)) return false;
    final before = _duty[n.person];
    _duty[n.person] = n.kind == 'verification'
        ? _Duty(last: n.id, move: before?.move, post: before?.post)
        : _Duty(last: n.id, move: n.id, post: switch (n.kind) { 'rotate' => n.data['p_to_post'], _ when n.data['p_kind'] == 'reception' => n.data['p_post_id'], _ => null });
    return true;
  }

  // ───── Lo que contesta el servidor ─────

  Future<Uint8List?> photoOf(Note n) => _files.photo(n.id);

  /// Respuesta final. Primero queda escrita y después se borra lo pendiente. Su foto se borra antes: ya está en el servidor, y eso da
  /// espacio. Falso: no cabe la respuesta ([unwrittenOf]); se pide otra vez más tarde.
  Future<bool> finish(Note n, NoteEnd end) async {
    final first = !_ends.containsKey(n.id);
    _ends[n.id] = end;
    final done = n.withEnd(end);
    await _files.deletePhoto(n.id);
    final fits = await _write(n, done);
    if (first) _answered.add(done);
    notifyListeners();
    return fits;
  }

  Future<bool> _write(Note n, Note done) async {
    final end = done.end!;
    // Dónde va la foto de una llegada lo contesta la base al recibirla. Va antes: después de borrar la llegada ya nadie lo diría.
    var fits = true;
    if (end.result case {'photo_path': final String path}) {
      for (final p in _notes.where((p) => p.end == null && p.after == n.id && p.kind == 'cover_photo').toList()) {
        fits = await _rewrite(p, p.withData({...p.data, 'path': path})) && fits;
      }
    }
    if (!fits) return false;
    try {
      if (done.toTell) await _files.write(done.name, jsonEncode(done.toJson()));
      await _forget(n);
    } on NotSaved {
      return false;
    }
    if (done.toTell) {
      _notes..add(done)..sort((a, b) => a.seq.compareTo(b.seq));
    }
    // Un inicio o una recepción que entró deja atrás a los de la misma clase que antes no entraron.
    if (end.answer == NoteAnswer.applied && (n.kind == 'verification' || n.kind == 'handover')) {
      await _drop((o) => o.person == n.person && o.kind == n.kind && o.data['p_kind'] == n.data['p_kind'] && o.seq < n.seq && o.end != null);
    }
    return true;
  }

  /// Vale desde ya. Falso: no cupo en los archivos, y al abrir la app otra vez dirá lo de antes.
  Future<bool> _rewrite(Note old, Note now) async {
    _notes[_notes.indexOf(old)] = now;
    if (old.damaged) return true;
    try {
      await _files.write(now.name, jsonEncode(now.toJson()));
      return true;
    } on NotSaved {
      return false;
    }
  }

  Future<void> _forget(Note n) async {
    // Lo dañado se aparta y no se borra.
    if (n.damaged) {
      await _files.rename(n.name, 'apartado~${n.name}');
    } else {
      await _files.delete(n.name);
    }
    await _files.deletePhoto(n.id);
    _notes.remove(n);
  }

  /// La base contestó que falla solo esta ([told]: y que ya avisó).
  Future<void> failing(Note n, {required bool told}) async {
    if (!_notes.contains(n) || n.failing?.told == told) return;
    await _rewrite(n, n.withFailing((since: n.failing?.since ?? DateTime.now(), told: told)));
    notifyListeners();
  }

  /// Ya no hace falta.
  Future<void> dismiss(bool Function(Note n) which) => _drop((n) => n.end != null && which(n));

  /// La persona leyó el renglón. El de su turno por revisar se guarda sin mostrarlo: si se lo aplican, con él se sabe qué pasó.
  Future<void> read(Iterable<Note> which) async {
    final ids = {for (final n in which) n.id};
    bool keep(Note n) => _dutyKinds.contains(n.kind) && n.end?.answer == NoteAnswer.review;
    for (final n in _notes.where((n) => ids.contains(n.id) && keep(n)).toList()) {
      await _rewrite(n, n.asRead());
    }
    await _drop((n) => n.end != null && ids.contains(n.id) && !keep(n));
    notifyListeners();
  }

  Future<void> _drop(bool Function(Note n) which) async {
    final out = _notes.where(which).toList();
    for (final n in out) {
      await _files.delete(n.name);
      _notes.remove(n);
    }
    if (out.isNotEmpty) notifyListeners();
  }
}

/// La foto de un registro, que viaja aparte con su propia clase. [data] dice de cuál es.
typedef Attached = ({String kind, String label, Map<String, dynamic> data, String photo});

/// Lo último que alguien hizo con su turno: iniciarlo o moverse de puesto ([last]), y el último movimiento, con el puesto al que fue. Se
/// guarda aparte: lo que venga después va detrás aunque ese ya haya tenido respuesta.
class _Duty {
  const _Duty({required this.last, this.move, this.post});
  final String last;
  final String? move;
  final Object? post;

  Map<String, dynamic> toJson() => {'last': last, 'move': move, 'post': post};
  static _Duty fromJson(Map<String, dynamic> j) => _Duty(last: j['last'] as String, move: j['move'] as String?, post: j['post']);
}

/// Los archivos no se pudieron ni abrir: la app abre igual, y al querer guardar dice que no se guardó.
class _NoFiles implements NotebookFiles {
  const _NoFiles();
  @override
  Future<List<String>> names() async => const [];
  @override
  Future<String> read(String name) => throw const NotSaved();
  @override
  Future<void> write(String name, String text) => throw const NotSaved();
  @override
  Future<void> rename(String from, String to) => throw const NotSaved();
  @override
  Future<void> delete(String name) async {}
  @override
  Future<void> putPhoto(String id, String path) => throw const NotSaved();
  @override
  Future<Uint8List?> photo(String id) async => null;
  @override
  Future<void> deletePhoto(String id) async {}
}
