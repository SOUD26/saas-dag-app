import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart' show Geolocator;
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../place.dart';
import '../../push/native_alarm.dart';
import '../../supabase.dart';
import 'files.dart';
import 'guard_session.dart';
import 'guard_store.dart';
import 'guard_ui.dart';
import 'patrol_code.dart';
import 'readers.dart' show newId;

/// Ronda en la pantalla de inicio del guarda. Diseño: `plan-rondas-qr-y-sin-senal` y contrato de rondas v1.2.
/// El servidor decide cuándo toca la ronda (fija o al azar, con plazo). Según el sitio, el guarda escanea el QR de
/// cada punto o le toma una foto con la cámara. Funciona sin señal: el QR se valida con el md5 que bajó, la foto se
/// guarda en el teléfono, y todo sale por la cola con su hora y su ubicación.
/// Con "Validar GPS" y el lugar del punto marcado, el teléfono avisa ANTES de enviar si el guarda está lejos.
/// Ronda no hecha: la tarjeta roja sigue a la vista mientras la alerta que ve el admin esté abierta (misma fuente:
/// patrol_guard_state → 'missed'). Al tener la app abierta se calla la alarma de ronda y la alerta anota "vio el aviso".
class PatrolPanel extends StatefulWidget {
  const PatrolPanel({super.key, required this.session, required this.siteId});
  final GuardSession session;
  final String siteId;

  @override
  State<PatrolPanel> createState() => _PatrolPanelState();
}

class _PatrolPanelState extends State<PatrolPanel> with WidgetsBindingObserver {
  Map<String, dynamic>? _round;
  List<Map<String, dynamic>> _missed = const [];
  final Set<String> _seenSent = {};
  String _method = 'qr';
  bool _validate = true;
  String? _prefix; // carpeta de las fotos de ronda: <empresa>/<sitio>
  Duration _skew = Duration.zero; // hora del servidor − hora del teléfono
  bool _busy = false;
  bool _rang = false;
  Timer? _poll;
  Timer? _clock;

  GuardStore get _store => widget.session.store;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _fromCache();
    _load();
    _poll = Timer.periodic(const Duration(seconds: 60), (_) => _load());
    _clock = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(PatrolPanel old) {
    super.didUpdateWidget(old);
    if (old.siteId != widget.siteId) {
      _round = null;
      _missed = const [];
      _rang = false;
      _fromCache();
      _load();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(NativeAlarm.stopRoundAlarm()); // el guarda ya está mirando su pantalla
      _load();
    }
  }

  bool get _onScreen => WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  static List<Map<String, dynamic>> _missedOf(Map<String, dynamic> m) => [
        for (final x in (m['missed'] as List<dynamic>? ?? const []))
          if (x is Map) Map<String, dynamic>.from(x),
      ];

  /// Con la app a la vista: calla la alarma y anota en la alerta que el guarda vio la ronda no hecha
  /// (no cuenta como respuesta: la escalera al supervisor sigue igual).
  Future<void> _ack() async {
    if (!_onScreen || (_round == null && _missed.isEmpty)) return;
    unawaited(NativeAlarm.stopRoundAlarm());
    for (final m in _missed) {
      final id = m['id'] as String?;
      if (id == null || m['seen'] == true || !_seenSent.add(id)) continue;
      try {
        await supabase.rpc('patrol_missed_seen', params: {'p_round': id}).timeout(const Duration(seconds: 12));
      } catch (_) {
        _seenSent.remove(id); // sin señal: se intenta en la próxima consulta
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _clock?.cancel();
    super.dispose();
  }

  void _fromCache() {
    final c = _store.patrolState(widget.siteId);
    if (c == null) return;
    final r = c['round'];
    _round = r is Map ? Map<String, dynamic>.from(r) : null;
    _missed = _missedOf(c);
    _settings(c);
    final saved = DateTime.tryParse(c['server_time'] as String? ?? '');
    final at = DateTime.tryParse(c['saved_at'] as String? ?? '');
    if (saved != null && at != null) _skew = saved.difference(at.toUtc());
  }

  Future<void> _load() async {
    try {
      final r = await supabase
          .rpc('patrol_guard_state', params: {'p_site': widget.siteId})
          .timeout(const Duration(seconds: 12));
      final m = Map<String, dynamic>.from(r as Map);
      final server = DateTime.tryParse(m['server_time'] as String? ?? '');
      await _store.setPatrolState(widget.siteId, {...m, 'saved_at': DateTime.now().toUtc().toIso8601String()});
      if (!mounted) return;
      final round = m['round'];
      final isNew = round is Map && (_round == null || _round!['id'] != round['id']);
      if (round is Map) await _dropRejected(Map<String, dynamic>.from(round));
      if (!mounted) return;
      setState(() {
        _round = round is Map ? Map<String, dynamic>.from(round) : null;
        _missed = _missedOf(m);
        _settings(m);
        if (server != null) _skew = server.difference(DateTime.now().toUtc());
      });
      if (isNew && !_rang) {
        _rang = true;
        SystemSound.play(SystemSoundType.alert);
        HapticFeedback.heavyImpact();
      }
      if (_round == null) _rang = false;
      unawaited(_ack());
    } catch (_) {
      // Sin señal: se queda con lo último que bajó.
    }
  }

  void _settings(Map<String, dynamic> m) {
    _method = m['method'] == 'photo' ? 'photo' : 'qr';
    _validate = m['gps_mode'] != 'record';
    _prefix = m['photo_prefix'] as String? ?? _prefix;
  }

  /// El servidor no contó un punto (fuera del lugar con "Validar GPS"): si no queda otro intento en la cola,
  /// el punto vuelve a pendiente en el teléfono para que el guarda lo repita.
  Future<void> _dropRejected(Map<String, dynamic> round) async {
    final id = round['id'] as String?;
    if (id == null) return;
    for (final raw in (round['points'] as List<dynamic>? ?? const [])) {
      final p = Map<String, dynamic>.from(raw as Map);
      if (p['retry'] != true || p['done'] == true) continue;
      final queued = _store.outbox.any((o) =>
          (o.kind == 'patrol_photo' && o.params['p_point'] == p['id']) ||
          (o.kind == 'patrol_scan' && patrolHash('${o.params['p_code']}') == p['h']));
      if (!queued) await _store.removePatrolLocalDone(id, p['id'] as String);
    }
  }

  DateTime get _now => DateTime.now().toUtc().add(_skew);

  /// Con "Validar GPS" y el lugar del punto marcado: ¿está el guarda lo bastante cerca? (el servidor decide igual).
  Future<bool> _nearEnough(Map<String, dynamic> point, Place pos) async {
    final lat = (point['lat'] as num?)?.toDouble();
    final lng = (point['lng'] as num?)?.toDouble();
    if (!_validate || lat == null || lng == null || !pos.hasFix) return true;
    final radius = (point['radius_m'] as num?)?.toDouble() ?? 30;
    final d = Geolocator.distanceBetween(lat, lng, pos.lat!, pos.lng!);
    final slack = (pos.accuracyM ?? 0).clamp(0, 50);
    if (d - slack <= radius) return true;
    if (mounted) {
      await showDone(context,
          title: 'Está a ${d.round()} m de ${point['name']}',
          sub: 'Acérquese al punto (máximo ${radius.round()} m) y repita.',
          color: gOrange,
          icon: Icons.location_searching_rounded);
    }
    return false;
  }

  List<Map<String, dynamic>> get _points {
    final r = _round;
    if (r == null) return const [];
    final local = _store.patrolLocalDone(r['id'] as String);
    final out = <Map<String, dynamic>>[];
    for (final raw in (r['points'] as List<dynamic>? ?? const [])) {
      final p = Map<String, dynamic>.from(raw as Map);
      p['done'] = p['done'] == true || local.contains(p['id']);
      out.add(p);
    }
    return out;
  }

  Future<Place> _where() => readPlace(limit: const Duration(seconds: 10));

  Future<void> _scan() async {
    if (_busy || _round == null) return;
    final raw = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const PatrolScanPage()));
    if (raw == null || !mounted) return;
    final scannedAt = DateTime.now().toUtc();
    final code = patrolCodeFrom(raw);
    final points = _points;
    final h = code == null ? null : patrolHash(code);
    final hit = h == null ? null : points.where((p) => p['h'] == h).firstOrNull;
    // Rondas por zona: el QR es de otra zona del sitio (se avisa cuál; no se envía).
    final other = h == null || hit != null
        ? null
        : ((_round!['others'] as List?) ?? const []).cast<Map>().where((o) => o['h'] == h).firstOrNull;
    if (other != null) {
      await showDone(context,
          title: 'Ese punto es de ${other['post']}',
          sub: 'No es de su ronda. Busque los puntos de la lista.',
          color: gOrange,
          icon: Icons.qr_code_2_rounded);
      return;
    }
    if (hit == null) {
      await showDone(context,
          title: 'Ese QR no es de este sitio',
          sub: 'Busque el QR de uno de los puntos de la lista.',
          color: gRed,
          icon: Icons.qr_code_2_rounded);
      return;
    }
    if (hit['done'] == true) {
      await showDone(context,
          title: 'Ese punto ya está hecho', sub: hit['name'] as String?, color: gOrange, icon: Icons.info_rounded);
      return;
    }
    setState(() => _busy = true);
    try {
      final pos = await _where();
      if (!mounted || !await _nearEnough(hit, pos)) return;
      final id = newId();
      final roundId = _round!['id'] as String;
      await widget.session.enqueue(GuardOp(
        id: id,
        kind: 'patrol_scan',
        label: 'Ronda · ${hit['name']}',
        at: DateTime.now(),
        params: {
          'p_id': id,
          'p_code': code,
          'p_lat': pos.lat,
          'p_lng': pos.lng,
          'p_accuracy_m': pos.accuracyM,
          'p_is_mocked': pos.mocked,
          'p_happened_at': scannedAt.toIso8601String(),
        },
      ));
      await _pointDone(roundId, hit);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pointDone(String roundId, Map<String, dynamic> point) async {
    await _store.addPatrolLocalDone(roundId, point['id'] as String);
    if (!mounted) return;
    setState(() {});
    unawaited(widget.session.sync().then((_) => _load()));
    final left = _points.where((p) => p['done'] != true).length;
    await showDone(context,
        title: left == 0 ? '¡Ronda completa!' : 'Punto hecho: ${point['name']}',
        sub: left == 0 ? null : (left == 1 ? 'Falta 1 punto' : 'Faltan $left puntos'));
  }

  /// Método foto: el guarda toca el punto, toma la foto con la cámara (sin galería) y sale por la cola.
  Future<void> _photo(Map<String, dynamic> point) async {
    if (_busy || _round == null) return;
    if (point['done'] == true) {
      await showDone(context,
          title: 'Ese punto ya está hecho', sub: point['name'] as String?, color: gOrange, icon: Icons.info_rounded);
      return;
    }
    final prefix = _prefix;
    if (prefix == null) {
      await showDone(context,
          title: 'Falta conectarse una vez',
          sub: 'Abra la app con señal para bajar la ronda y vuelva a intentar.',
          color: gOrange,
          icon: Icons.wifi_off_rounded);
      return;
    }
    XFile? x;
    try {
      x = await ImagePicker().pickImage(
        source: ImageSource.camera,
        maxWidth: 1280,
        imageQuality: 60,
        preferredCameraDevice: CameraDevice.rear,
      );
    } catch (_) {
      if (mounted) {
        await showDone(context,
            title: 'No se pudo abrir la cámara', sub: 'Avise a su supervisor.', color: gOrange, icon: Icons.no_photography_rounded);
      }
      return;
    }
    if (x == null || !mounted) return;
    final takenAt = DateTime.now().toUtc();
    setState(() => _busy = true);
    try {
      final pos = await _where();
      if (!mounted || !await _nearEnough(point, pos)) return;
      final id = newId();
      final kept = await keepPhoto(x.path, 'ronda_$id');
      if (kept == null) {
        if (mounted) {
          await showDone(context, title: 'No se pudo guardar la foto', sub: 'Tómela otra vez.', color: gRed, icon: Icons.error_rounded);
        }
        return;
      }
      final roundId = _round!['id'] as String;
      await widget.session.enqueue(GuardOp(
        id: id,
        kind: 'patrol_photo',
        label: 'Ronda · ${point['name']}',
        at: DateTime.now(),
        params: {
          'local_path': kept,
          'path': '$prefix/$id.jpg',
          'p_id': id,
          'p_point': point['id'],
          'p_lat': pos.lat,
          'p_lng': pos.lng,
          'p_accuracy_m': pos.accuracyM,
          'p_is_mocked': pos.mocked,
          'p_happened_at': takenAt.toIso8601String(),
        },
      ));
      if (!mounted) return;
      await _pointDone(roundId, point);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final round = _roundCard();
    if (_missed.isEmpty) return round ?? const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _missedCard(),
      if (round != null) round,
    ]);
  }

  /// Ronda(s) no hecha(s) de este guarda con la alerta todavía abierta: lo mismo que ve el admin.
  Widget _missedCard() {
    final red = _missed.any((m) => m['red'] == true);
    String when(Map<String, dynamic> m) {
      final a = DateTime.tryParse(m['due_at'] as String? ?? '');
      final b = DateTime.tryParse(m['expires_at'] as String? ?? '');
      return a == null || b == null ? '' : '${hhmm(a)} a ${hhmm(b)}';
    }

    return GuardCard(
      color: const Color(0xFFFDECEA),
      border: gRed,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Icon(Icons.warning_amber_rounded, color: gRed, size: 34),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
                red ? 'Dos rondas seguidas sin hacer' : (_missed.length == 1 ? 'Ronda no hecha' : '${_missed.length} rondas no hechas'),
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: gRed)),
          ),
        ]),
        const SizedBox(height: 6),
        for (final m in _missed)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text(
              [
                'Ronda de ${when(m)}',
                if (m['post_name'] is String) m['post_name'],
                '${m['scanned'] ?? 0} de ${m['total'] ?? 0} puntos',
              ].join(' · '),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
          ),
        const SizedBox(height: 6),
        const Text('Su supervisor ya recibió la alerta. Haga la próxima ronda a tiempo.',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: gRed)),
      ]),
    );
  }

  Widget? _roundCard() {
    final r = _round;
    if (r == null) return null;
    final exp = DateTime.tryParse(r['expires_at'] as String? ?? '');
    final left = exp == null ? 0 : (exp.difference(_now).inSeconds / 60).ceil();
    // Venció hace rato: la alerta ya salió; la tarjeta roja de "no hecha" la reemplaza cuando el servidor lo confirme.
    if (left < -10) return null;
    final points = _points;
    final done = points.where((p) => p['done'] == true).length;
    final all = points.isNotEmpty && done == points.length;
    final late = left <= 0;
    final color = all ? gGreen : (late ? gRed : gBlue);
    final photo = _method == 'photo';
    return GuardCard(
      color: late && !all ? const Color(0xFFFDECEA) : Colors.white, // solo el atraso lleva color (alerta)
      border: color,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Icon(photo ? Icons.photo_camera_rounded : Icons.qr_code_scanner_rounded, color: color, size: 34),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                  [all ? 'Ronda completa' : 'Toca la ronda', if (r['post_name'] is String) '· ${r['post_name']}'].join(' '),
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: color)),
            ),
            Text('$done de ${points.length}', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: color)),
          ]),
          const SizedBox(height: 6),
          if (!all)
            Text(
              late ? 'Ya pasó el tiempo. Termínela ya.' : (left == 1 ? 'Queda 1 minuto' : 'Quedan $left minutos'),
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: color),
            ),
          const SizedBox(height: 6),
          for (final p in points)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(children: [
                Icon(p['done'] == true ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                    color: p['done'] == true ? gGreen : gSoft, size: 28),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(
                      [p['name'], if ((p['instructions'] as String?)?.trim().isNotEmpty ?? false) '· ${p['instructions']}']
                          .join(' '),
                      style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          decoration: p['done'] == true ? TextDecoration.lineThrough : null),
                    ),
                    if (p['retry'] == true && p['done'] != true)
                      const Text('No contó: estaba lejos del punto. Repítalo ahí.',
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: gOrange)),
                  ]),
                ),
                if (photo && p['done'] != true)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: gBlue, minimumSize: const Size(0, 48)),
                      onPressed: _busy ? null : () => _photo(p),
                      icon: const Icon(Icons.photo_camera_rounded),
                      label: const Text('Foto', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    ),
                  ),
              ]),
            ),
          if (!all && !photo) ...[
            const SizedBox(height: 10),
            GuardMainButton(label: 'Escanear un punto', busy: _busy, color: gBlue, onTap: _scan),
          ],
          if (!all && photo)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('Vaya a cada punto y toque "Foto".', style: TextStyle(fontSize: 15, color: gSoft)),
            ),
        ],
      ),
    );
  }
}

/// Cámara para leer el QR. Devuelve el texto leído.
class PatrolScanPage extends StatefulWidget {
  const PatrolScanPage({super.key});

  @override
  State<PatrolScanPage> createState() => _PatrolScanPageState();
}

class _PatrolScanPageState extends State<PatrolScanPage> {
  final _ctrl = MobileScannerController(formats: const [BarcodeFormat.qrCode], detectionSpeed: DetectionSpeed.noDuplicates);
  bool _done = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture cap) {
    if (_done) return;
    for (final b in cap.barcodes) {
      final v = b.rawValue;
      if (v != null && v.isNotEmpty) {
        _done = true;
        Navigator.of(context).pop(v);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return guardFrame(
      context,
      Scaffold(
        // Título y flecha DENTRO de la imagen (no en una barra aparte): así siempre se ven sobre la cámara.
        body: Stack(children: [
          MobileScanner(
            controller: _ctrl,
            onDetect: _onDetect,
            errorBuilder: (context, error) => Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  error.errorCode == MobileScannerErrorCode.permissionDenied
                      ? 'Falta el permiso de la cámara. Actívelo en los ajustes del teléfono.'
                      : 'No se pudo abrir la cámara. Avise a su supervisor.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: Material(
              color: Colors.black.withValues(alpha: 0.65),
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(4, 4, 16, 4),
                  child: Row(children: [
                    IconButton(
                      tooltip: 'Volver',
                      iconSize: 28,
                      color: Colors.white,
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                    const Expanded(
                      child: Text('Escanee el QR del punto',
                          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Colors.white)),
                    ),
                  ]),
                ),
              ),
            ),
          ),
          const Positioned(
            left: 0,
            right: 0,
            bottom: 28,
            child: Text('Apunte la cámara al código del punto',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Colors.white, shadows: [Shadow(blurRadius: 6)])),
          ),
        ]),
      ),
    );
  }
}
