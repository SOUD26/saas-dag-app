import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../place.dart';
import '../../supabase.dart';
import 'guard_session.dart';
import 'guard_store.dart';
import 'guard_ui.dart';
import 'patrol_code.dart';
import 'readers.dart' show newId;

/// Ronda con puntos QR en la pantalla de inicio del guarda. Diseño: `plan-rondas-qr-y-sin-senal`.
/// El servidor decide cuándo toca la ronda (cada N horas, con plazo). El guarda escanea cada punto;
/// funciona sin señal: el teléfono valida el QR con el md5 que bajó y el escaneo sale por la cola.
class PatrolPanel extends StatefulWidget {
  const PatrolPanel({super.key, required this.session, required this.siteId});
  final GuardSession session;
  final String siteId;

  @override
  State<PatrolPanel> createState() => _PatrolPanelState();
}

class _PatrolPanelState extends State<PatrolPanel> with WidgetsBindingObserver {
  Map<String, dynamic>? _round;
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
      _rang = false;
      _fromCache();
      _load();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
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
      setState(() {
        _round = round is Map ? Map<String, dynamic>.from(round) : null;
        if (server != null) _skew = server.difference(DateTime.now().toUtc());
      });
      if (isNew && !_rang) {
        _rang = true;
        SystemSound.play(SystemSoundType.alert);
        HapticFeedback.heavyImpact();
      }
      if (_round == null) _rang = false;
    } catch (_) {
      // Sin señal: se queda con lo último que bajó.
    }
  }

  DateTime get _now => DateTime.now().toUtc().add(_skew);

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
      if (!mounted) return;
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
      await _store.addPatrolLocalDone(roundId, hit['id'] as String);
      if (!mounted) return;
      setState(() {});
      unawaited(widget.session.sync().then((_) => _load()));
      final left = _points.where((p) => p['done'] != true).length;
      await showDone(context,
          title: left == 0 ? '¡Ronda completa!' : 'Punto hecho: ${hit['name']}',
          sub: left == 0 ? null : (left == 1 ? 'Falta 1 punto' : 'Faltan $left puntos'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _round;
    if (r == null) return const SizedBox.shrink();
    final exp = DateTime.tryParse(r['expires_at'] as String? ?? '');
    final left = exp == null ? 0 : (exp.difference(_now).inSeconds / 60).ceil();
    // Venció hace rato: la alerta ya salió; la tarjeta se va cuando el servidor lo confirme.
    if (left < -10) return const SizedBox.shrink();
    final points = _points;
    final done = points.where((p) => p['done'] == true).length;
    final all = points.isNotEmpty && done == points.length;
    final late = left <= 0;
    final color = all ? gGreen : (late ? gRed : gBlue);
    return GuardCard(
      color: late && !all ? const Color(0xFFFDECEA) : Colors.white, // solo el atraso lleva color (alerta)
      border: color,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Icon(Icons.qr_code_scanner_rounded, color: color, size: 34),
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
                  child: Text(
                    [p['name'], if ((p['instructions'] as String?)?.trim().isNotEmpty ?? false) '· ${p['instructions']}']
                        .join(' '),
                    style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        decoration: p['done'] == true ? TextDecoration.lineThrough : null),
                  ),
                ),
              ]),
            ),
          if (!all) ...[
            const SizedBox(height: 10),
            GuardMainButton(label: 'Escanear un punto', busy: _busy, color: gBlue, onTap: _scan),
          ],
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
