import 'dart:async';
import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

@JS()
extension type _Modulo._(JSObject _) implements JSObject {
  external _Mapa crear(web.HTMLElement caja, JSFunction avisar, JSFunction alFallar);
}

@JS()
extension type _Mapa._(JSObject _) implements JSObject {
  external void datos(String json);
  external void quitar();
}

int _n = 0;

/// Caja donde vive el mapa (`vista_web/mapa.js`). Recibe datos y devuelve toques; no sabe nada más.
class MapaPlataforma extends StatefulWidget {
  const MapaPlataforma({super.key, required this.datos, required this.avisar, required this.alFallar});
  final String datos;

  /// Qué se tocó y su valor (`avisar`, en `vista_web/mapa.js`).
  final void Function(String que, Object? valor) avisar;
  final VoidCallback alFallar;

  @override
  State<MapaPlataforma> createState() => _MapaPlataformaState();
}

class _MapaPlataformaState extends State<MapaPlataforma> {
  final _tipo = 'vista-mapa-${_n++}';
  final _caja = web.HTMLDivElement();
  _Mapa? _mapa;

  @override
  void initState() {
    super.initState();
    _caja.style
      ..width = '100%'
      ..height = '100%';
    ui_web.platformViewRegistry.registerViewFactory(_tipo, (int _) => _caja);
    unawaited(_abrir());
  }

  Future<void> _abrir() async {
    try {
      final m = await importModule(Uri.base.resolve('mapa.js').toString().toJS).toDart as _Modulo;
      if (!mounted) return;
      _mapa = m.crear(
        _caja,
        ((String que, JSAny? valor) => widget.avisar(que, valor.dartify())).toJS,
        (() {
          if (mounted) widget.alFallar();
        }).toJS,
      );
      _mapa!.datos(widget.datos);
    } catch (_) {
      if (mounted) widget.alFallar(); // se le dice a la persona: "no pudo abrir el mapa"
    }
  }

  @override
  void didUpdateWidget(MapaPlataforma old) {
    super.didUpdateWidget(old);
    if (old.datos != widget.datos) _mapa?.datos(widget.datos);
  }

  @override
  void dispose() {
    _mapa?.quitar();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => HtmlElementView(viewType: _tipo);
}
