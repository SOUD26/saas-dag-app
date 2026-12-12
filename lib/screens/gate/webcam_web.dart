import 'dart:async';
import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:web/web.dart' as web;

import '../guard/guard_ui.dart';

class CameraInfo {
  const CameraInfo(this.id, this.label);
  final String id;
  final String label;
}

const bool webcamSupported = true;

/// Cámaras de la computadora. Pide permiso una vez para que el navegador muestre sus nombres.
Future<List<CameraInfo>> listCameras() async {
  final md = web.window.navigator.mediaDevices;
  try {
    final s = await md.getUserMedia(web.MediaStreamConstraints(video: true.toJS)).toDart;
    for (final t in s.getTracks().toDart) {
      t.stop();
    }
  } catch (_) {
    // Sin permiso: igual se listan, sin nombre.
  }
  final list = (await md.enumerateDevices().toDart).toDart;
  var n = 0;
  return [
    for (final d in list)
      if (d.kind == 'videoinput') CameraInfo(d.deviceId, d.label.isEmpty ? 'Cámara ${++n}' : d.label),
  ];
}

/// Abre la cámara elegida en vivo y devuelve la foto al tocar "Tomar". null si se cancela o falla.
Future<XFile?> captureWebcam(BuildContext context, String deviceId, String title,
    {double maxWidth = 1600, int quality = 85}) {
  return Navigator.of(context).push<XFile?>(MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => _WebcamPage(deviceId: deviceId, title: title, maxWidth: maxWidth, quality: quality),
  ));
}

int _seq = 0;

class _WebcamPage extends StatefulWidget {
  const _WebcamPage({required this.deviceId, required this.title, required this.maxWidth, required this.quality});
  final String deviceId;
  final String title;
  final double maxWidth;
  final int quality;

  @override
  State<_WebcamPage> createState() => _WebcamPageState();
}

class _WebcamPageState extends State<_WebcamPage> {
  late final String _viewType = 'dag-webcam-${_seq++}';
  final web.HTMLVideoElement _video = web.HTMLVideoElement();
  web.MediaStream? _stream;
  String? _error;
  bool _ready = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _video
      ..autoplay = true
      ..muted = true
      ..setAttribute('playsinline', 'true');
    _video.style
      ..width = '100%'
      ..height = '100%'
      ..objectFit = 'contain'
      ..backgroundColor = '#000';
    ui_web.platformViewRegistry.registerViewFactory(_viewType, (int _) => _video);
    _start();
  }

  Future<void> _start() async {
    try {
      final constraints = web.MediaStreamConstraints(
        video: {
          if (widget.deviceId.isNotEmpty) 'deviceId': {'exact': widget.deviceId},
          'width': {'ideal': 1920},
          'height': {'ideal': 1080},
        }.jsify()!,
      );
      final s = await web.window.navigator.mediaDevices.getUserMedia(constraints).toDart;
      _stream = s;
      _video.srcObject = s;
      if (mounted) setState(() => _ready = true);
    } catch (_) {
      if (mounted) setState(() => _error = 'No se pudo abrir la cámara. Revise que esté conectada y que el navegador tenga permiso.');
    }
  }

  @override
  void dispose() {
    final s = _stream;
    if (s != null) {
      for (final t in s.getTracks().toDart) {
        t.stop();
      }
    }
    _video.srcObject = null;
    super.dispose();
  }

  Future<void> _take() async {
    final w = _video.videoWidth;
    final h = _video.videoHeight;
    if (w == 0 || h == 0) return;
    setState(() => _busy = true);
    final scale = w > widget.maxWidth ? widget.maxWidth / w : 1.0;
    final cw = (w * scale).round();
    final ch = (h * scale).round();
    final canvas = web.HTMLCanvasElement()
      ..width = cw
      ..height = ch;
    final ctx = canvas.getContext('2d') as web.CanvasRenderingContext2D;
    ctx.drawImage(_video, 0, 0, cw, ch);
    final done = Completer<web.Blob?>();
    canvas.toBlob(
      ((web.Blob? b) => done.complete(b)).toJS,
      'image/jpeg',
      (widget.quality / 100).toJS,
    );
    final blob = await done.future;
    if (!mounted) return;
    if (blob == null) {
      setState(() => _busy = false);
      return;
    }
    final url = web.URL.createObjectURL(blob);
    Navigator.of(context).pop(XFile(url, mimeType: 'image/jpeg', name: 'foto.jpg'));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: gNavy,
        foregroundColor: Colors.white,
        toolbarHeight: 64,
        title: Text(widget.title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
      ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 20)),
              ),
            )
          : HtmlElementView(viewType: _viewType),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      backgroundColor: Colors.transparent, // el tema pinta blanco: sin esto el texto no se ve
                      minimumSize: const Size(0, 64),
                      side: const BorderSide(color: Colors.white)),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Cancelar', style: TextStyle(fontSize: 20)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: gGreen, minimumSize: const Size(0, 64)),
                  onPressed: _ready && !_busy ? _take : null,
                  icon: const Icon(Icons.photo_camera_rounded, size: 30),
                  label: const Text('Tomar', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
