/// En la web no hay lector de texto.
bool get ocrAvailable => false;

String? get lastOcrError => null;

Future<String?> readTextFromImage(String path) async => null;

Future<void> discardImage(String path) async {}
