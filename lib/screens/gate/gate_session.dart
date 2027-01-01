import 'dart:async';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../notebook/note_sender.dart';
import '../../notebook/notebook.dart';
import '../../supabase.dart';
import '../guard/entry_backend.dart';
import '../guard/guard_store.dart';
import '../guard/plates.dart' show loadMyCountry;
import '../guard/readers.dart' show fmtPlate;
import 'webcam.dart';

/// Estado de la garita: sitio vinculado y portero de la jornada. Lo que anota va al cuaderno.
/// La garita es un usuario sin perfil: todo pasa por las funciones gate_* del servidor.
class GateSession extends ChangeNotifier {
  GateSession._(this.store, this._prefs) {
    _answers = store.book.answered.listen((n) {
      if (n.person == store.person) unawaited(store.followEntry(n).then((_) => notifyListeners()));
    });
  }

  final GuardStore store;
  final SharedPreferences _prefs;
  late final StreamSubscription<Note> _answers;
  Timer? _timer;
  bool online = true;
  bool revoked = false;

  static Future<GateSession> open() async {
    final uid = supabase.auth.currentUser!.id;
    final s = GateSession._(await GuardStore.open('gate:$uid'), await SharedPreferences.getInstance());
    return s;
  }

  Map<String, dynamic>? get ctx => store.context;
  Map<String, dynamic>? get site => ctx?['site'] == null
      ? null
      : {
          ...Map<String, dynamic>.from(ctx!['site'] as Map),
          'units': ctx?['units'] ?? const [],
          'plate_rules': (ctx?['country'] as Map?)?['plate_rules'],
        };
  String? get siteId => (ctx?['site'] as Map?)?['id'] as String?;
  String get siteName => ((ctx?['site'] as Map?)?['name'] as String?) ?? 'Garita';
  String? get companyId => (ctx?['company'] as Map?)?['id'] as String?;
  List<Map<String, dynamic>> get keepers => [
        for (final k in (ctx?['gatekeepers'] as List?) ?? const [])
          if (k is Map) Map<String, dynamic>.from(k),
      ];
  Map<String, dynamic>? get keeper {
    final s = ctx?['session'];
    return s is Map ? Map<String, dynamic>.from(s) : null;
  }

  // Cámara elegida para cada cosa ('' = la del dispositivo)
  String camFor(String purpose) => _prefs.getString('gate_cam_$purpose') ?? '';
  Future<void> setCam(String purpose, String id) => _prefs.setString('gate_cam_$purpose', id);

  void start() {
    _timer ??= Timer.periodic(const Duration(seconds: 30), (_) => refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _answers.cancel();
    super.dispose();
  }

  Future<void> refresh() async {
    try {
      final c = await supabase.rpc('gate_context').timeout(const Duration(seconds: 10));
      online = true;
      NoteSender.instance.signalBack();
      if (c == null) {
        revoked = true;
      } else {
        revoked = false;
        final fresh = Map<String, dynamic>.from(c as Map);
        fresh['country'] = await loadMyCountry() ?? ctx?['country'];
        await store.setContext(fresh);
      }
    } catch (_) {
      online = false;
    }
    notifyListeners();
  }

  /// Espera la respuesta de lo que se acaba de tocar, o a saber que por ahora no sale.
  Future<NoteState> sent(Note n) async {
    final state = await NoteSender.instance.settled(n.id);
    if (state == NoteState.waiting && NoteSender.instance.trouble == SendTrouble.noSignal) online = false;
    notifyListeners();
    return state;
  }

  Future<void> _setKeeper(Map<String, dynamic>? s) async {
    final c = Map<String, dynamic>.from(ctx ?? {});
    c['session'] = s;
    await store.setContext(c);
    notifyListeners();
  }

  /// null si entró; si no, el mensaje (PIN malo, bloqueado, sin señal).
  Future<String?> startKeeper(String id, String pin) async {
    try {
      final r = await supabase.rpc('gate_start', params: {'p_gatekeeper_id': id, 'p_pin': pin});
      final m = Map<String, dynamic>.from(r as Map);
      if (m['ok'] != true) return (m['error'] as String?) ?? 'No se pudo';
      await _setKeeper(Map<String, dynamic>.from(m['session'] as Map));
      return null;
    } catch (_) {
      return 'Sin señal: para cambiar de portero hace falta internet.';
    }
  }

  Future<void> endKeeper() async {
    try {
      await supabase.rpc('gate_end');
    } catch (_) {
      // Sin señal: la jornada se cierra cuando entre el siguiente.
    }
    await _setKeeper(null);
  }

  Future<List<InsideEntry>> refreshInside() async {
    final id = siteId;
    if (id == null) return const [];
    try {
      final rows = await supabase.rpc('gate_inside');
      final server = [
        for (final r in (rows as List<dynamic>))
          InsideEntry.fromJson({...Map<String, dynamic>.from(r as Map), 'synced': true}),
      ];
      online = true;
      return await store.mergeInside(id, server);
    } catch (_) {
      return store.inside(id);
    }
  }

  /// Vacío: no hay portero de turno. Lanza `NotSaved` si el aparato está lleno.
  Future<(Note, NoteState)?> exit(InsideEntry e, String label) async {
    final ses = keeper?['id'];
    final id = siteId;
    if (ses == null || id == null) return null;
    final n = await store.note(kind: 'gate_exit', label: 'Salida $label', site: id, data: {'p_id': e.id, 'p_session_id': ses});
    await store.removeInside(id, e.id);
    return (n, await sent(n));
  }
}

/// La pantalla de ingreso, usada desde la garita.
class GateEntryBackend implements EntryBackend {
  GateEntryBackend(this.g);
  final GateSession g;
  final _picker = ImagePicker();

  @override
  Map<String, dynamic>? get site => g.site;

  @override
  List<Map<String, dynamic>> get visitorCompanies => [
        for (final c in (g.ctx?['visitor_companies'] as List?) ?? const [])
          if (c is Map) Map<String, dynamic>.from(c),
      ];

  @override
  bool get showPanic => false;

  @override
  Future<Map<String, dynamic>?> recognizePlate(String plate) async {
    try {
      final res = await supabase.rpc('gate_recognize_plate', params: {'p_plate': plate}).timeout(const Duration(seconds: 6));
      if (res is Map) return Map<String, dynamic>.from(res);
    } catch (_) {
      // Sin señal: flujo normal.
    }
    return null;
  }

  @override
  Future<List<Map<String, dynamic>>> passesNow() async {
    try {
      final res = await supabase.rpc('gate_passes_now').timeout(const Duration(seconds: 6));
      return [for (final x in (res as List? ?? const [])) if (x is Map) Map<String, dynamic>.from(x)];
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<XFile?> capture(BuildContext context, String purpose, {int quality = 85, double maxWidth = 1600}) async {
    final cam = g.camFor(purpose);
    if (webcamSupported && cam.isNotEmpty) {
      return captureWebcam(context, cam, purpose == 'plate' ? 'Foto de la placa' : 'Foto del documento',
          maxWidth: maxWidth, quality: quality);
    }
    return _picker.pickImage(source: ImageSource.camera, maxWidth: maxWidth, imageQuality: quality);
  }

  @override
  Future<SavedEntry> saveEntry({
    required String id,
    required DateTime at,
    required Map<String, dynamic> data,
    required InsideEntry inside,
    String? photoPath,
  }) async {
    final siteId = g.siteId;
    final ses = g.keeper?['id'];
    if (siteId == null || ses == null) throw StateError('sin portero');
    final n = await g.store.note(
      id: id,
      kind: 'gate_entry',
      label: 'Ingreso ${inside.plate != null ? fmtPlate(inside.plate) : (inside.personName ?? '')}',
      at: at,
      site: siteId,
      data: {'p_id': id, 'p_data': data, 'p_session_id': ses},
      attached: photoPath == null
          ? null
          : (kind: 'gate_photo', label: 'Foto del documento', data: {'entry_id': id, 'path': '${g.companyId}/$siteId/$id.jpg'}, photo: photoPath),
    );
    await g.store.addInside(siteId, inside);
    return (note: n, state: await g.sent(n), book: g.store.book);
  }
}
