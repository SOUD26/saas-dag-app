// Lector de texto del teléfono, solo como RESPALDO sin señal. El lector principal es la nube
// (`cloud_reader.dart`: la foto va al servidor y a Google Gemini para leerse; no se guarda allí).
// En la web no hay respaldo: sin señal, el guarda escribe los datos.
export 'ocr_stub.dart' if (dart.library.io) 'ocr_mlkit.dart';
