import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../push/notice_router.dart';
import '../../supabase.dart';
import 'files.dart';
import 'guard_progress.dart';
import 'guard_session.dart';
import 'guard_store.dart';
import 'guard_ui.dart';
import '../../util/server_error.dart';
import 'readers.dart' show newId;

/// Avisos de "reporte de punto con foto" en la pantalla de inicio del guarda.
/// Pregunta al servidor cada minuto (él sortea el momento); suena una vez cuando llega uno nuevo,
/// pero solo si el guarda está en la pantalla de inicio: un ingreso o salida en curso nunca se interrumpe.
class PhotoTasksPanel extends StatefulWidget {
  const PhotoTasksPanel({super.key, required this.session, required this.siteId});
  final GuardSession session;
  final String siteId;

  @override
  State<PhotoTasksPanel> createState() => _PhotoTasksPanelState();
}

class _PhotoTasksPanelState extends State<PhotoTasksPanel> with WidgetsBindingObserver {
  final _picker = ImagePicker();
  List<Map<String, dynamic>> _tasks = [];
  final Set<String> _done = {}; // ya atendidos en este teléfono (esperando señal)
  final Set<String> _rang = {};
  int _postponesLeft = 0;
  int _postponeMinutes = 10;
  Duration _skew = Duration.zero; // hora del servidor − hora del teléfono
  bool _busy = false;
  Timer? _poll;
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NoticeRouter.instance.start();
    NoticeRouter.instance.pending.addListener(_onNotice);
    _load();
    _poll = Timer.periodic(const Duration(seconds: 60), (_) => _load());
    _clock = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(PhotoTasksPanel old) {
    super.didUpdateWidget(old);
    if (old.siteId != widget.siteId) {
      _tasks = [];
      _load();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Al abrir la app desde la notificación, la tarjeta aparece de una vez.
    if (state == AppLifecycleState.resumed) _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    NoticeRouter.instance.pending.removeListener(_onNotice);
    _poll?.cancel();
    _clock?.cancel();
    super.dispose();
  }

  bool get _onHome => ModalRoute.of(context)?.isCurrent ?? true;

  Future<void> _load() async {
    try {
      final r = await supabase
          .rpc('photo_guard_tasks', params: {'p_site': widget.siteId})
          .timeout(const Duration(seconds: 12));
      final m = Map<String, dynamic>.from(r as Map);
      final server = DateTime.tryParse(m['server_time'] as String? ?? '');
      final tasks = [
        for (final t in (m['tasks'] as List<dynamic>? ?? const [])) Map<String, dynamic>.from(t as Map),
      ];
      if (!mounted) return;
      final fresh = tasks.where((t) => !_rang.contains(t['id']) && !_done.contains(t['id'])).toList();
      setState(() {
        _tasks = tasks;
        GuardProgress.setPending(tasks.where((x) => !_done.contains(x['id'])).length);
        _postponesLeft = (m['postpones_left'] as num?)?.toInt() ?? 0;
        _postponeMinutes = (m['postpone_minutes'] as num?)?.toInt() ?? 10;
        if (server != null) _skew = server.difference(DateTime.now().toUtc());
      });
      if (fresh.isNotEmpty) {
        for (final t in fresh) {
          _rang.add(t['id'] as String);
        }
        if (_onHome) _ring();
      }
      unawaited(_handleNotice());
    } catch (_) {
      // Sin señal: se queda con lo último que bajó.
    }
  }

  /// Se tocó la notificación de un aviso de foto: se recarga y se abre la cámara de ese aviso.
  void _onNotice() {
    final m = NoticeRouter.instance.pending.value;
    if (m != null && NoticeRouter.isPhoto(m)) _load();
  }

  Future<void> _handleNotice() async {
    // Nunca encima de un ingreso o salida en curso: espera a que vuelva a la pantalla de inicio.
    if (!mounted || _busy || !_onHome) return;
    final m = NoticeRouter.instance.take(NoticeRouter.isPhoto);
    if (m == null) return;
    Map<String, dynamic>? task;
    for (final t in _tasks) {
      if (t['id'] == m['task_id'] && !_done.contains(t['id'])) task = t;
    }
    if (task != null) {
      // Primero se ve QUÉ se pide; la cámara solo se abre si el guarda lo decide.
      final go = await _showTask(task);
      if (go == true && mounted) await _takePhoto(task);
    } else {
      await showDone(context,
          title: 'Ese aviso ya no está pendiente',
          sub: 'Ya se atendió o ya venció.',
          color: gNavy,
          icon: Icons.info_rounded);
    }
  }

  /// El aviso en grande: punto, qué debe verse, quién lo pide y cuánto queda.
  /// "Después" (o atrás) lo deja como tarjeta en la pantalla de inicio, con el tiempo corriendo.
  Future<bool?> _showTask(Map<String, dynamic> t) {
    final request = t['kind'] == 'request';
    final point = t['point'] as String? ?? 'Punto';
    final instructions = (t['instructions'] as String?)?.trim() ?? '';
    final note = (t['note'] as String?)?.trim() ?? '';
    final by = t['requested_by'] as String?;
    final left = _minutesLeft(t);
    return showDialog<bool>(
      context: context,
      builder: (ctx) => guardFrame(
        ctx,
        Dialog(
          insetPadding: const EdgeInsets.all(16),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.photo_camera_rounded, color: gOrange, size: 56),
                const SizedBox(height: 8),
                Text(request ? 'Piden una foto' : 'Toca reporte con foto',
                    textAlign: TextAlign.center, style: const TextStyle(fontSize: 19, color: gSoft)),
                Text(point,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w700, color: gInk)),
                const SizedBox(height: 10),
                if (request && by != null)
                  Text('Lo pide: $by', textAlign: TextAlign.center, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
                if (note.isNotEmpty)
                  Text('“$note”', textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                if (instructions.isNotEmpty)
                  Text(instructions, textAlign: TextAlign.center, style: const TextStyle(fontSize: 19, color: gSoft)),
                const SizedBox(height: 10),
                Text(left <= 0 ? 'Ya pasó el tiempo. Tómela ya.' : (left == 1 ? 'Queda 1 minuto' : 'Quedan $left minutos'),
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: left <= 0 ? gRed : gOrange)),
                const SizedBox(height: 16),
                GuardMainButton(label: 'Tomar la foto', onTap: () => Navigator.of(ctx).pop(true)),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: const Text('Después (queda en la pantalla de inicio)',
                      textAlign: TextAlign.center, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _ring() {
    SystemSound.play(SystemSoundType.alert);
    HapticFeedback.heavyImpact();
  }

  DateTime get _now => DateTime.now().toUtc().add(_skew);

  int _minutesLeft(Map<String, dynamic> t) {
    final exp = DateTime.tryParse(t['expires_at'] as String? ?? '');
    if (exp == null) return 0;
    return (exp.difference(_now).inSeconds / 60).ceil();
  }

  Future<({double? lat, double? lng})> _where() async {
    try {
      final perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        return (lat: null, lng: null);
      }
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 10)),
      );
      return (lat: p.latitude, lng: p.longitude);
    } catch (_) {
      return (lat: null, lng: null);
    }
  }

  /// ¿Todo en orden? Si hay novedad, el guarda la escribe y la foto se conserva.
  ///
  /// Si la foto la PIDIÓ alguien con una nota libre (`request`), el nombre del punto puede ser una frase entera
  /// ("prueba: foto del portón principal"): se pregunta "¿Todo en orden?" y esa frase queda abajo.
  Future<({bool ok, String? issue})?> _askIssue(String point, {bool request = false}) async {
    final ctrl = TextEditingController();
    var withIssue = false;
    final r = await showDialog<({bool ok, String? issue})>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => guardFrame(
        ctx,
        StatefulBuilder(
          builder: (ctx, set) => Dialog(
            insetPadding: const EdgeInsets.all(20),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                      withIssue
                          ? (request ? '¿Qué pasa?' : '¿Qué pasa en $point?')
                          : (request ? '¿Todo en orden?' : '¿Todo en orden en $point?'),
                      style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w700, color: gInk)),
                  const SizedBox(height: 10),
                  if (withIssue) ...[
                    TextField(
                      controller: ctrl,
                      autofocus: true,
                      maxLines: 3,
                      maxLength: 300,
                      style: const TextStyle(fontSize: 19),
                      decoration: const InputDecoration(hintText: 'Ej.: portón sin candado'),
                    ),
                    const SizedBox(height: 8),
                    GuardMainButton(
                      label: 'Enviar con novedad',
                      color: gRed,
                      onTap: () {
                        final txt = ctrl.text.trim();
                        if (txt.isEmpty) return;
                        Navigator.of(ctx).pop((ok: false, issue: txt));
                      },
                    ),
                    const SizedBox(height: 6),
                    TextButton(
                      onPressed: () => set(() => withIssue = false),
                      child: const Text('Volver', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                    ),
                  ] else ...[
                    if (request) Text(point, style: const TextStyle(fontSize: 19, color: gSoft)),
                    const SizedBox(height: 18),
                    // Dos botones grandes del mismo tamaño (pedido de Isaac 2026-12-18): SIN NOVEDAD en verde y
                    // HAY NOVEDAD en rojo. Antes "Hay una novedad" era un enlace de texto fácil de pasar por alto.
                    GuardMainButton(
                      label: 'SIN NOVEDAD',
                      color: gOkFill,
                      onTap: () => Navigator.of(ctx).pop((ok: true, issue: null)),
                    ),
                    const SizedBox(height: 12),
                    GuardMainButton(
                      label: 'HAY NOVEDAD',
                      color: gRed,
                      onTap: () => set(() => withIssue = true),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
    ctrl.dispose();
    return r;
  }

  Future<void> _takePhoto(Map<String, dynamic> t) async {
    if (_busy) return;
    final id = t['id'] as String;
    final point = t['point'] as String? ?? 'el punto';
    XFile? x;
    try {
      // Solo cámara (sin galería), comprimida: ~150 KB.
      x = await _picker.pickImage(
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
      if (!mounted) return;
      final answer = await _askIssue(point, request: t['kind'] == 'request');
      if (answer == null || !mounted) return;
      final kept = await keepPhoto(x.path, 'reporte_$id');
      if (kept == null) {
        if (mounted) {
          await showDone(context, title: 'No se pudo guardar la foto', sub: 'Tómela otra vez.', color: gRed, icon: Icons.error_rounded);
        }
        return;
      }
      final s = widget.session;
      await s.enqueue(GuardOp(
        id: newId(),
        kind: 'report',
        label: 'Foto · $point',
        at: DateTime.now(),
        params: {
          'local_path': kept,
          'path': t['path'],
          'p_task': id,
          'p_lat': pos.lat,
          'p_lng': pos.lng,
          'p_issue': answer.issue,
          'p_happened_at': takenAt.toIso8601String(),
        },
      ));
      setState(() => _done.add(id));
      GuardProgress.markDone(id);
      GuardProgress.setPending(_tasks.where((x) => !_done.contains(x['id'])).length);
      unawaited(s.sync());
      if (mounted) {
        await showDone(context,
            title: 'Foto enviada',
            sub: answer.issue == null ? point : '$point · con novedad',
            color: answer.issue == null ? gGreen : gOrange);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _postpone(Map<String, dynamic> t) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final r = await supabase.rpc('photo_postpone', params: {
        'p_task': t['id'],
        'p_count': (t['postponed_count'] as num?)?.toInt() ?? 0,
      }).timeout(const Duration(seconds: 10));
      final m = Map<String, dynamic>.from(r as Map);
      if (!mounted) return;
      setState(() {
        t['expires_at'] = m['expires_at'];
        t['postponed_count'] = m['postponed_count'];
        _postponesLeft = (_postponesLeft - 1).clamp(0, 99);
      });
    } on PostgrestException catch (e) {
      if (mounted) await showDone(context, title: serverText(e, 'No se pudo posponer. Revise su conexión e intente de nuevo.'), color: gOrange, icon: Icons.info_rounded);
    } catch (_) {
      if (mounted) {
        await showDone(context,
            title: 'Sin señal', sub: 'No se pudo posponer. Tome la foto apenas pueda.', color: gOrange, icon: Icons.cloud_off_rounded);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// "No puedo": el guarda dice la razón real (opciones rápidas o texto libre) y le llega a quien pidió la foto.
  Future<String?> _askReason() {
    const quick = [
      'Estoy solo en la garita',
      'Atendiendo una llamada del supervisor',
      'Atendiendo un ingreso o una visita',
      'Hay una situación en el sitio',
    ];
    final other = TextEditingController();
    final error = ValueNotifier<String?>(null); // "Enviar mi razón" con la caja vacía dice qué falta (antes no hacía nada)
    return showDialog<String>(
      context: context,
      builder: (ctx) => guardFrame(
        ctx,
        Dialog(
          insetPadding: const EdgeInsets.all(20),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 24, 22, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('¿Por qué no puede tomar la foto?',
                    style: TextStyle(fontSize: 23, fontWeight: FontWeight.w700, color: gInk)),
                const SizedBox(height: 6),
                const Text('Le llega a quien la pidió. Escoja una razón o escriba la suya.',
                    style: TextStyle(fontSize: 17, color: gSoft, height: 1.3)),
                const SizedBox(height: 14),
                for (final q in quick)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(double.infinity, 54),
                        alignment: Alignment.centerLeft,
                        textStyle: const TextStyle(fontFamily: gFont, fontSize: 18, fontWeight: FontWeight.w700),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      ),
                      onPressed: () => Navigator.of(ctx).pop(q),
                      child: Text(q),
                    ),
                  ),
                const SizedBox(height: 4),
                ValueListenableBuilder<String?>(
                  valueListenable: error,
                  builder: (_, msg, __) => TextField(
                    controller: other,
                    minLines: 2,
                    maxLines: 4,
                    maxLength: 300,
                    textCapitalization: TextCapitalization.sentences,
                    style: const TextStyle(fontSize: 18),
                    decoration: InputDecoration(
                        labelText: 'Otra razón', hintText: 'Escriba qué está pasando', border: const OutlineInputBorder(), errorText: msg),
                    onChanged: (_) => error.value = null,
                  ),
                ),
                const SizedBox(height: 8),
                GuardMainButton(
                  label: 'Enviar mi razón',
                  color: gAmber,
                  onTap: () {
                    final v = other.text.trim();
                    if (v.length < 3) {
                      error.value = 'Escriba su razón, o escoja una de arriba.';
                      return;
                    }
                    Navigator.of(ctx).pop(v);
                  },
                ),
                const SizedBox(height: 10),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 54),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Cancelar', style: TextStyle(fontSize: 18)),
                ),
              ],
            ),
          ),
        ),
      ),
    ).whenComplete(() {
      other.dispose();
      error.dispose();
    });
  }

  Future<void> _cannotLeave(Map<String, dynamic> t) async {
    final reason = await _askReason();
    if (reason == null || !mounted) return;
    final id = t['id'] as String;
    final s = widget.session;
    await s.enqueue(GuardOp(
      id: newId(),
      kind: 'report_cannot',
      label: 'No pudo salir · ${t['point'] ?? ''}',
      at: DateTime.now(),
      params: {
        'p_task': id,
        'p_note': reason,
        'p_happened_at': DateTime.now().toUtc().toIso8601String(),
      },
    ));
    setState(() => _done.add(id));
    unawaited(s.sync());
    if (mounted) {
      await showDone(context,
          title: 'Enviado', sub: 'Quien pidió la foto ya recibe su razón. Si pregunta algo, le llega a su aviso.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _tasks.where((t) => !_done.contains(t['id'])).toList();
    if (list.isEmpty) return const SizedBox.shrink();
    return Column(children: [for (final t in list) _card(t)]);
  }

  Widget _card(Map<String, dynamic> t) {
    final left = _minutesLeft(t);
    final late = left <= 0;
    final request = t['kind'] == 'request';
    final point = t['point'] as String? ?? 'Punto';
    final instructions = (t['instructions'] as String?)?.trim() ?? '';
    final note = (t['note'] as String?)?.trim() ?? '';
    final by = t['requested_by'] as String?;
    final color = late ? gRed : gOrange;
    return GuardCard(
      color: late ? const Color(0xFFFDECEA) : const Color(0xFFFFF4E5),
      border: color,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.photo_camera_rounded, color: color, size: 34),
              const SizedBox(width: 10),
              Expanded(
                child: Text(request ? 'Piden foto: $point' : 'Foto: $point',
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: color)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (request && by != null)
            Text('Lo pide: $by', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          if (note.isNotEmpty) Text('“$note”', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
          if (instructions.isNotEmpty) Text(instructions, style: const TextStyle(fontSize: 18, color: gSoft)),
          const SizedBox(height: 6),
          Text(
            late ? 'Ya pasó el tiempo. Tómela ya.' : (left == 1 ? 'Queda 1 minuto' : 'Quedan $left minutos'),
            style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: color),
          ),
          const SizedBox(height: 12),
          GuardMainButton(label: 'Tomar la foto', busy: _busy, onTap: () => _takePhoto(t)),
          const SizedBox(height: 8),
          if (_postponesLeft > 0)
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(double.infinity, 56)),
              onPressed: _busy ? null : () => _postpone(t),
              child: Text('Estoy atendiendo, posponer $_postponeMinutes min',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
          TextButton(
            onPressed: _busy ? null : () => _cannotLeave(t),
            child: const Text('No puedo tomar la foto ahora',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: gAmber)),
          ),
        ],
      ),
    );
  }
}
