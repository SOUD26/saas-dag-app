import 'dart:async';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../supabase.dart';
import '../guard/entry_backend.dart';
import '../guard/files.dart';
import '../guard/guard_store.dart';
import '../guard/plates.dart' show loadMyCountry;
import '../guard/readers.dart' show fmtPlate, newId;
import 'webcam.dart';

/// Estado de la garita: sitio vinculado, portero de la jornada y cola sin señal.
/// La garita es un usuario sin perfil: todo pasa por las funciones gate_* del servidor.
class GateSession extends ChangeNotifier {
  GateSession._(this.store, this._prefs);

  final GuardStore store;
  final SharedPreferences _prefs;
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

  int get pending => store.outbox.length;

  // Cámara elegida para cada cosa ('' = la del dispositivo)
  String camFor(String purpose) => _prefs.getString('gate_cam_$purpose') ?? '';
  Future<void> setCam(String purpose, String id) => _prefs.setString('gate_cam_$purpose', id);

  void start() {
    _timer ??= Timer.periodic(const Duration(seconds: 30), (_) => refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> refresh() async {
    try {
      final c = await supabase.rpc('gate_context').timeout(const Duration(seconds: 10));
      online = true;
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
    await sync();
    notifyListeners();
  }

  Future<void> sync() async {
    final r = await store.sync();
    if (r.online != null) online = r.online!;
    notifyListeners();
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

  Future<void> exit(InsideEntry e, String label) async {
    final ses = keeper?['id'];
    final id = siteId;
    if (ses == null || id == null) return;
    final now = DateTime.now();
    await store.enqueue(GuardOp(
      id: newId(),
      kind: 'gate_exit',
      label: 'Salida $label',
      at: now,
      params: {'p_id': e.id, 'p_session_id': ses, 'p_happened_at': now.toUtc().toIso8601String()},
    ));
    await store.removeInside(id, e.id);
    await sync();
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
  Future<int> saveEntry({
    required String id,
    required DateTime at,
    required Map<String, dynamic> data,
    required InsideEntry inside,
    String? photoPath,
  }) async {
    final siteId = g.siteId;
    final ses = g.keeper?['id'];
    if (siteId == null || ses == null) throw StateError('sin portero');
    await g.store.addInside(siteId, inside);
    await g.store.enqueue(GuardOp(
      id: id,
      kind: 'gate_entry',
      label: 'Ingreso ${inside.plate != null ? fmtPlate(inside.plate) : (inside.personName ?? '')}',
      at: at,
      params: {
        'p_id': id,
        'p_data': data,
        'p_session_id': ses,
        'p_happened_at': at.toUtc().toIso8601String(),
        '_site': siteId,
      },
    ));
    final companyId = g.companyId;
    if (photoPath != null && companyId != null) {
      final kept = await keepPhoto(photoPath, id);
      if (kept != null) {
        await g.store.enqueue(GuardOp(
          id: newId(),
          kind: 'photo',
          label: 'Foto del documento',
          at: at,
          params: {
            'entry_id': id,
            'local_path': kept,
            'path': '$companyId/$siteId/$id.jpg',
            'rpc': 'gate_set_entry_photo',
          },
        ));
      }
    }
    await g.sync();
    return g.pending;
  }
}
