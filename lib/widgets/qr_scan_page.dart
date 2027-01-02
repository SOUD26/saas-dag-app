import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../screens/guard/guard_ui.dart';

/// Cámara en vivo para leer un QR (rondas y entrada del sitio). Devuelve el texto leído, null si la persona volvió atrás, o
/// [cantRead] si tocó el botón de "no se puede leer". No acepta fotos guardadas.
class QrScanPage extends StatefulWidget {
  const QrScanPage({super.key, required this.title, required this.hint, this.cantReadLabel});
  const QrScanPage.patrol({super.key})
      : title = 'Escanee el QR del punto',
        hint = 'Apunte la cámara al código del punto',
        cantReadLabel = null;

  final String title;
  final String hint;

  /// Salida para un QR dañado o una cámara que no abre; null = no se ofrece.
  final String? cantReadLabel;

  static const cantRead = '';

  @override
  State<QrScanPage> createState() => _QrScanPageState();
}

class _QrScanPageState extends State<QrScanPage> {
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
                    Expanded(
                      child: Text(widget.title,
                          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Colors.white)),
                    ),
                  ]),
                ),
              ),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: 28,
            child: SafeArea(
              top: false,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(widget.hint,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 20, fontWeight: FontWeight.w800, color: Colors.white, shadows: [Shadow(blurRadius: 6)])),
                if (widget.cantReadLabel != null) ...[
                  const SizedBox(height: 14),
                  GuardButton(
                    icon: Icons.no_photography_rounded,
                    label: widget.cantReadLabel!,
                    color: gNavy,
                    height: 60,
                    onTap: () {
                      if (_done) return;
                      _done = true;
                      Navigator.of(context).pop(QrScanPage.cantRead);
                    },
                  ),
                ],
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}
