import 'dart:js_interop';

import 'package:qr/qr.dart';
import 'package:web/web.dart' as web;

import 'patrol_print.dart';

const bool qrPrintSupported = true;

String _esc(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

/// QR como imagen vectorial (no depende de ninguna página externa).
String qrSvg(String data) {
  final img = QrImage(QrCode.fromData(data: data, errorCorrectLevel: QrErrorCorrectLevel.M));
  final n = img.moduleCount;
  final b = StringBuffer('<svg xmlns="http://www.w3.org/2000/svg" viewBox="-2 -2 ${n + 4} ${n + 4}" shape-rendering="crispEdges">')
    ..write('<rect x="-2" y="-2" width="${n + 4}" height="${n + 4}" fill="#fff"/><path fill="#000" d="');
  for (var r = 0; r < n; r++) {
    for (var c = 0; c < n; c++) {
      if (img.isDark(r, c)) b.write('M$c $r h1 v1 h-1 z ');
    }
  }
  b.write('"/></svg>');
  return b.toString();
}

/// Abre una hoja con un QR por punto (nombre grande debajo) y lanza el diálogo de impresión.
Future<bool> printQrSheet(String siteName, List<QrSheetItem> items, {String title = 'QR de rondas'}) async {
  final cards = StringBuffer();
  for (final it in items) {
    cards.write('<div class="card">${qrSvg(it.payload)}<h2>${_esc(it.name)}</h2>'
        '<p>${_esc(siteName)}</p>${it.instructions == null ? '' : '<p class="i">${_esc(it.instructions!)}</p>'}</div>');
  }
  final html = '<!doctype html><html><head><meta charset="utf-8"><title>${_esc(title)} · ${_esc(siteName)}</title><style>'
      'body{font-family:sans-serif;margin:16px}.grid{display:flex;flex-wrap:wrap;gap:16px}'
      '.card{width:300px;border:2px dashed #888;padding:12px;text-align:center;page-break-inside:avoid}'
      '.card svg{width:260px;height:260px}h2{margin:8px 0 2px;font-size:26px}p{margin:2px;color:#333}.i{font-size:14px}'
      '</style></head><body><div class="grid">$cards</div><script>window.onload=function(){window.print()}</script></body></html>';
  try {
    final blob = web.Blob([html.toJS].toJS, web.BlobPropertyBag(type: 'text/html'));
    final url = web.URL.createObjectURL(blob);
    final w = web.window.open(url, '_blank');
    return w != null;
  } catch (_) {
    return false;
  }
}
