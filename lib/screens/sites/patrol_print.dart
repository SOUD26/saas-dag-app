// Hoja de QR para imprimir. Solo en la web (se abre una hoja lista para imprimir); en el teléfono
// se muestra cada QR en pantalla.
export 'patrol_print_stub.dart' if (dart.library.js_interop) 'patrol_print_web.dart';

class QrSheetItem {
  const QrSheetItem(this.name, this.payload, {this.instructions});
  final String name;
  final String payload;
  final String? instructions;
}
