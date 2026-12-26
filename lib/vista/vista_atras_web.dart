import 'dart:js_interop';

import 'package:web/web.dart' as web;

@JS('vistaAtras')
external set _vistaAtras(JSFunction f);

/// La app de Android (`vista_android/`) le pregunta aquí a la página si cerró algo; si no, sale ella.
void atenderAtras(bool Function() cerrarAlgo) => _vistaAtras = (() => cerrarAlgo().toJS).toJS;

/// En el navegador, volver a la página de antes. Flutter ocupa dos lugares del historial (el suyo y el de entrada), y ya repuso el
/// suyo cuando avisa. Si antes no había nada, no pasa nada y el botón sigue sirviendo.
void salirDeLaPagina() => web.window.history.go(-2);
