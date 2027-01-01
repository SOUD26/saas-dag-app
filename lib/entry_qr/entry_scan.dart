import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../screens/guard/files.dart';
import '../screens/guard/guard_ui.dart';
import '../screens/guard/patrol_code.dart' show patrolHash;
import '../widgets/qr_scan_page.dart';
import 'entry_qr.dart';

/// Lo que se le avisa a quien va a un sitio así, antes de llegar.
const entryScanHint = 'Este sitio trabaja sin GPS: al llegar, escanee el QR de la entrada.';
const entryScanLabel = 'Escanear QR de la entrada';

/// "Aquí se marca con el QR", encima de "Iniciar turno". En los demás sitios no aparece.
class EntryQrNotice extends StatelessWidget {
  const EntryQrNotice({super.key, required this.siteId});
  final String? siteId;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: EntryQr.sites,
        builder: (_, __, ___) => EntryQr.hashFor(siteId) == null
            ? const SizedBox.shrink()
            : const GuardCard(
                border: gNavy,
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(Icons.qr_code_2_rounded, size: 30, color: gNavy),
                  SizedBox(width: 12),
                  Expanded(
                    child: Text('Este sitio trabaja sin GPS: para iniciar turno se escanea el QR de la entrada.',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                  ),
                ]),
              ),
      );
}

/// Abre la cámara para leer el QR de la entrada. Un QR que no es el de este sitio se dice y se vuelve a intentar. Con "No puedo
/// leer el QR" pide una foto de la entrada; si la cámara falla se sigue sin foto (la llegada vale y el administrador se
/// entera). null = la persona volvió atrás. [id] nombra la foto en el teléfono.
Future<EntryProof?> askEntry(BuildContext context, {required String siteId, required String id}) async {
  while (context.mounted) {
    final raw = await Navigator.of(context).push<String>(MaterialPageRoute(
        builder: (_) => const QrScanPage(
            title: entryScanLabel, hint: 'Apunte la cámara al QR de la entrada', cantReadLabel: 'No puedo leer el QR')));
    if (raw == null || !context.mounted) return null;
    if (raw == QrScanPage.cantRead) {
      final photo = await askYesNo(context, '¿No se puede leer el QR?',
          sub: 'Tome una foto de la entrada. Su llegada queda marcada igual y se avisa al administrador.',
          yes: 'Tomar la foto',
          no: 'Volver a escanear',
          color: gNavy);
      if (!photo || !context.mounted) continue;
      final proof = await _entryPhoto(context, id);
      if (proof != null) return proof;
      continue;
    }
    final at = DateTime.now();
    final code = entryCodeFrom(raw);
    if (code != null) {
      if (patrolHash(code) == EntryQr.hashFor(siteId)) return EntryProof(code: code, at: at);
      await EntryQr.load(); // ¿lo cambiaron hace un momento?
      if (patrolHash(code) == EntryQr.hashFor(siteId)) return EntryProof(code: code, at: at);
      if (!context.mounted) return null;
    }
    await showDone(context,
        title: 'Este QR no es el de la entrada de este sitio',
        sub: 'Busque el que está pegado en la entrada. Si está dañado, toque "No puedo leer el QR".',
        color: gRed,
        icon: Icons.qr_code_2_rounded);
  }
  return null;
}

/// null = canceló la foto.
Future<EntryProof?> _entryPhoto(BuildContext context, String id) async {
  final at = DateTime.now();
  try {
    final x = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 1280, imageQuality: 60);
    if (x == null) return null;
    final kept = await keepPhoto(x.path, 'entrada_$id');
    if (kept != null) return EntryProof(photo: kept, at: at);
  } on Exception catch (e) {
    debugPrint('Foto de la entrada: la cámara falló ($e)');
  }
  if (context.mounted) {
    await showDone(context,
        title: 'No se pudo tomar la foto',
        sub: 'Su llegada se marca sin foto y se avisa al administrador.',
        color: gOrange,
        icon: Icons.no_photography_rounded);
  }
  return EntryProof(at: at);
}
