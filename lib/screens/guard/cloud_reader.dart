import 'dart:async';
import 'dart:convert';

import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FunctionException;

import '../../supabase.dart';

/// Resultado del lector en la nube (función `ocr-reader` en Supabase, que usa Gemini).
/// La foto viaja al servidor y a Google para leerse; el servidor no la guarda.
class CloudRead {
  const CloudRead({this.plate, this.cui, this.docNumber, this.firstNames, this.lastNames, this.isLicense = false, this.error});
  final String? plate;
  final String? cui; // CUI guatemalteco de 13 dígitos
  final String? docNumber; // número principal del documento (también extranjeros)
  final String? firstNames;
  final String? lastNames;
  final bool isLicense;

  /// Por qué no se pudo leer (sin señal, límite del día, etc.). null si respondió.
  final String? error;
}

/// [kind]: 'plate' o 'id'.
Future<CloudRead> cloudRead(XFile file, String kind) async {
  try {
    final bytes = await file.readAsBytes();
    final mime = file.mimeType ?? 'image/jpeg';
    final res = await supabase.functions
        .invoke('ocr-reader', body: {
          'kind': kind,
          'mime': mime == 'image/jpg' ? 'image/jpeg' : mime,
          'image_base64': base64Encode(bytes),
        })
        .timeout(const Duration(seconds: 25));
    final d = res.data;
    if (d is! Map) return const CloudRead(error: 'El lector no respondió.');
    return CloudRead(
      plate: d['plate'] as String?,
      cui: d['cui'] as String?,
      docNumber: d['doc_number'] as String?,
      firstNames: d['first_names'] as String?,
      lastNames: d['last_names'] as String?,
      isLicense: d['is_license'] == true,
    );
  } on FunctionException catch (e) {
    final det = e.details;
    return CloudRead(error: det is Map && det['error'] is String ? det['error'] as String : 'El lector no respondió.');
  } on TimeoutException {
    return const CloudRead(error: 'El lector tardó demasiado.');
  } catch (_) {
    return const CloudRead(error: 'Sin señal: el lector no está disponible.');
  }
}
