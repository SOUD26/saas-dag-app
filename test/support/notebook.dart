import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart' show SizedBox;
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/models/profile.dart' show AppRole;
import 'package:saas_dag_app/notebook/note_door.dart';
import 'package:saas_dag_app/notebook/note_sender.dart';
import 'package:saas_dag_app/notebook/notebook.dart';
import 'package:saas_dag_app/notebook/notebook_files.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_supabase.dart';

/// Los archivos del cuaderno en memoria. Lo que hay aquí es lo que quedaría en el teléfono si la app muere en ese momento.
class MemoryFiles implements NotebookFiles {
  MemoryFiles([Map<String, String>? notes, Map<String, String>? photos]) : notes = {...?notes}, photos = {...?photos};
  final Map<String, String> notes;
  final Map<String, String> photos;

  /// Cuántas escrituras más caben. Vacío: todas.
  int? room;
  void _fits() {
    if (room case final n?) {
      if (n <= 0) throw const NotSaved('lleno');
      room = n - 1;
    }
  }

  @override
  Future<List<String>> names() async => notes.keys.toList();
  @override
  Future<String> read(String name) async => notes[name]!;
  @override
  Future<void> write(String name, String text) async => [_fits(), notes[name] = text];
  @override
  Future<void> rename(String from, String to) async => notes[to] = notes.remove(from)!;
  @override
  Future<void> delete(String name) async => notes.remove(name);
  @override
  Future<void> putPhoto(String id, String path) async => [_fits(), photos[id] = path];
  @override
  Future<Uint8List?> photo(String id) async => photos.containsKey(id) ? Uint8List.fromList([1, 2, 3]) : null;
  @override
  Future<void> deletePhoto(String id) async => photos.remove(id);
}

DoorAnswer says(NoteAnswer a, {String? reason, int? wait, bool told = false, Object? result}) => (answer: a, reason: reason, wait: wait, told: told, result: result);
final applied = says(NoteAnswer.applied);

/// La puerta de mentira: contesta lo que diga [answer] y anota todo lo que le llegó, en orden.
class FakeDoor extends NoteDoor {
  FakeDoor([this.answer]);

  /// Puede lanzar: un error cualquiera es que no hubo respuesta.
  FutureOr<DoorAnswer> Function(Note n)? answer;
  DoorAnswer? Function(Note n)? onPhoto;
  bool session = true, panicStuck = false;
  Object? renewFails;
  final List<Note> sent = [];
  final List<String> photos = [], log = [];
  final List<Map<String, dynamic>> notices = [];
  List<String> get ids => [for (final n in sent) n.id];

  @override
  Future<bool> ready(String person) async => session;
  @override
  Future<void> renew() async {
    log.add('renovar sesión');
    if (renewFails case final e?) throw NoAnswer(e, StackTrace.current);
  }

  @override
  Future<void> ask(AppRole? role) async => log.add('preguntar por la cuenta');
  @override
  Future<DoorAnswer?> photo(Note n, Uint8List bytes) async {
    photos.add(n.id);
    return onPhoto?.call(n);
  }

  @override
  Future<DoorAnswer> send(Note n) async {
    sent.add(n);
    return _said(() async => await answer?.call(n) ?? applied);
  }

  /// Como la de verdad: lo que falla hablando con el servidor es que no contestó.
  static Future<T> _said<T>(Future<T> Function() f) async {
    try {
      return await f();
    } on DoorClosed {
      rethrow;
    } catch (e, st) {
      throw NoAnswer(e, st);
    }
  }

  @override
  Future<void> renewKey(String person) async => log.add('renovar llave');
  @override
  Future<void> savedNotice(Map<String, dynamic> params) async => notices.add(params);
  @override
  Future<bool> panicWaiting(String person, String panicId) async => panicStuck;
}

const beto = '00000000-0000-0000-0000-00000000000b', ana = '00000000-0000-0000-0000-00000000000a';

/// El teléfono de la prueba no da su contador interno (si nadie contesta, la prueba se queda esperando).
void quietPhone() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
    .setMockMethodCallHandler(const MethodChannel('saasdag/alarm'), (_) async => null);

/// Un teléfono con su cuaderno y su cartero, con el reloj de la prueba.
class Phone {
  Phone._(this.t, this.files, this.door, this.book, this.sender);
  final WidgetTester t;
  final MemoryFiles files;
  final FakeDoor door;
  final Notebook book;
  final NoteSender sender;

  static Future<Phone> on(WidgetTester t, {MemoryFiles? files, FakeDoor? door, Map<String, Object>? old}) async {
    quietPhone();
    if (old != null) SharedPreferences.setMockInitialValues(old);
    final f = files ?? MemoryFiles(), d = door ?? FakeDoor();
    final p = Phone._(t, f, d, await Notebook.openForTest(f), NoteSender(door: d, now: t.binding.clock.now));
    addTearDown(p.sender.stop);
    return p;
  }

  Future<void> start([String person = beto]) async {
    unawaited(sender.start(person));
    await wait(0);
  }

  Future<void> wait(num seconds) async {
    await t.pump(Duration(milliseconds: (seconds * 1000).round()));
    for (var i = 0; i < 12; i++) {
      await t.pump();
    }
  }

  Future<Note> add(String kind, {String? id, Map<String, dynamic> data = const {}, String person = beto, String? photo, Attached? attached, DateTime? at}) =>
      book.add(person: person, kind: kind, id: id, label: noteKindName(kind), data: data, photo: photo, attached: attached, at: at);

  Future<void> off() async {
    sender.stop();
    await t.pumpWidget(const SizedBox());
  }
}

/// La puerta del servidor de mentira, para probar con el cartero de verdad: contesta lo que diga [says] con cada anotación (vacío:
/// aplicada) y deja en la lista que devuelve lo que fue llegando. Si [says] lanza, se cortó la red.
List<Map<String, dynamic>> serverDoor([Object? Function(Map<String, dynamic> n)? says]) {
  final got = <Map<String, dynamic>>[];
  FakeSupabase.answers['rpc/note_send'] = (Uri _) {
    final n = Map<String, dynamic>.from(FakeSupabase.sent['rpc/note_send'] as Map);
    got.add(n);
    return says?.call(n) ?? const {'answer': 'aplicada'};
  };
  return got;
}

/// El cuaderno de la app, vacío y en memoria, para las pruebas que no lo miran.
Future<void> freshNotebook() => Notebook.openForTest(MemoryFiles());

/// El cuaderno y el cartero de la app, vacíos y con la persona que entró.
Future<MemoryFiles> openApp([AppRole? role = AppRole.guard]) async {
  quietPhone();
  final files = MemoryFiles();
  await Notebook.openForTest(files);
  NoteSender.instance.stop();
  await NoteSender.instance.start(FakeSupabase.uid, role: role);
  return files;
}

/// Lo que espera en el cuaderno de quien entró.
List<String> get waitingKinds => [for (final n in Notebook.current!.pendingOf(FakeSupabase.uid)) n.kind];
