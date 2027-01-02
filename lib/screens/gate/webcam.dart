// Cámaras USB conectadas a la computadora de la garita (nivel 1). Solo en la web;
// en el teléfono se usa la cámara normal.
export 'webcam_stub.dart' if (dart.library.js_interop) 'webcam_web.dart';
