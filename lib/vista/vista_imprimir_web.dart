import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../screens/sites/patrol_print_web.dart' show qrSvg;

/// La app de Android abre la vista en una ventana que no sabe imprimir.
final puedeImprimir = !web.window.navigator.userAgent.contains('; wv');

/// Abre una hoja con los QR y la manda a imprimir. Falso: el navegador no dejó abrirla.
///
/// La arma esta página y no un guion suyo: la política de la vista no deja correr guiones escritos en la hoja.
bool imprimirQr(String titulo, String aviso, List<({String nombre, String qr})> puntos) {
  final hoja = web.window.open('', '_blank');
  if (hoja == null) return false;
  final d = hoja.document;
  web.HTMLElement caja(String etiqueta, String estilo, [String? texto]) {
    final e = d.createElement(etiqueta) as web.HTMLElement..style.cssText = estilo;
    if (texto != null) e.textContent = texto;
    return e;
  }

  d.title = titulo;
  final cuadros = caja('div', 'display:grid;grid-template-columns:1fr 1fr;gap:16px');
  for (final p in puntos) {
    cuadros.append(caja('div', 'border:2px dashed #888;padding:12px;text-align:center;break-inside:avoid')
      ..append(caja('div', 'width:72mm;height:72mm;max-width:100%;margin:0 auto')..innerHTML = qrSvg(p.qr).toJS)
      ..append(caja('h2', 'margin:8px 0 2px;font-size:22px;overflow-wrap:anywhere', p.nombre))
      ..append(caja('p', 'margin:0;font-size:12px', aviso)));
  }
  d.body!
    ..style.cssText = 'font-family:sans-serif;margin:16px;color:#14171b'
    ..append(caja('h1', 'margin:0;font-size:22px', titulo))
    ..append(caja('p', 'margin:4px 0 16px;font-size:16px;font-weight:700', aviso))
    ..append(cuadros);
  hoja
    ..focus()
    ..print();
  return true;
}
