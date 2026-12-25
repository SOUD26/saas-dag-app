import 'dart:ui' as ui show Image;

import 'package:flutter/material.dart';

import '../screens/supervisor/site_board.dart' show SiteLevel;
import 'muestra.dart';
import 'vista_datos.dart';

// Las piezas con que se arman la lista y las fichas, con las medidas y los colores del diseño que aprobó Isaac.

const kTinta = Color(0xFF14171B), kApagado = Color(0xFF4A525C), kLinea = Color(0xFFC9CFD5), kSuave = Color(0xFFEEF1F3);
const kBien = Color(0xFF1A7A44), kMal = Color(0xFFC8202A);

const kApagadoEstilo = TextStyle(color: kApagado, fontSize: 16, height: 1.45);
const kChico = TextStyle(color: kApagado, fontSize: 14, height: 1.35);
const kFuerte = TextStyle(color: kTinta, fontSize: 16, height: 1.3, fontWeight: FontWeight.w700);
const _titulo = TextStyle(color: kTinta, fontSize: 30, height: 1.05, fontWeight: FontWeight.w700, letterSpacing: -.9);

/// (fondo, tinta) con que se pinta lo que pide atención. Nulo si el sitio no la pide. El nivel lo decide `SiteLevels`.
(Color, Color)? atencion(SiteLevel n) => switch (n) {
      SiteLevel.red => (const Color(0xFFE0222D), Colors.white),
      SiteLevel.orange => (const Color(0xFFF58A1F), const Color(0xFF1D1206)),
      SiteLevel.yellow => (const Color(0xFFFFC01E), const Color(0xFF1D1206)),
      _ => null,
    };

/// Título grande de la lista o de un sitio.
class Titular extends StatelessWidget {
  const Titular(this.texto, {super.key});
  final String texto;
  @override
  Widget build(BuildContext context) => Semantics(header: true, child: Text(texto, style: _titulo));
}

class Volver extends StatelessWidget {
  const Volver(this.a, this.alTocar, {super.key});
  final String a;
  final VoidCallback alTocar;
  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerLeft,
        child: InkWell(
          onTap: alTocar,
          borderRadius: BorderRadius.circular(8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Trazo('M15 5l-7 7 7 7', tamano: 22),
              const SizedBox(width: 6),
              Flexible(child: Text(a, style: const TextStyle(color: kTinta, fontSize: 16, fontWeight: FontWeight.w600))),
              const SizedBox(width: 10),
            ]),
          ),
        ),
      );
}

/// Un título de parte, con lo que va debajo.
class Parte extends StatelessWidget {
  const Parte(this.titulo, this.hijos, {super.key, this.etiqueta});
  final String titulo;
  final String? etiqueta;
  final List<Widget> hijos;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 8),
          child: Semantics(header: true, container: true, child: ConEtiqueta(titulo, etiqueta, estilo: kFuerte)),
        ),
        ...hijos,
      ]);
}

/// Un texto con su etiqueta al lado ("nuevo", "ya se guarda").
class ConEtiqueta extends StatelessWidget {
  const ConEtiqueta(this.texto, this.etiqueta, {super.key, required this.estilo});
  final String texto;
  final String? etiqueta;
  final TextStyle estilo;
  @override
  Widget build(BuildContext context) {
    if (etiqueta == null) return Text(texto, style: estilo);
    final nuevo = etiqueta == 'nuevo';
    return Text.rich(TextSpan(style: estilo, children: [
      TextSpan(text: texto),
      WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: Container(
          margin: const EdgeInsets.only(left: 7),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(color: nuevo ? const Color(0xFFDCE9FF) : kSuave, borderRadius: BorderRadius.circular(6)),
          child: Text(etiqueta!,
              style: TextStyle(color: nuevo ? const Color(0xFF123F87) : kApagado, fontSize: 13, height: 1.2, fontWeight: FontWeight.w600)),
        ),
      ),
    ]));
  }
}

/// Una fila con su raya arriba. Si se toca, ocupa todo el ancho.
class Linea extends StatelessWidget {
  const Linea({super.key, required this.child, this.alTocar, this.alto = 60, this.raya = true, this.elegida});
  final Widget child;
  final VoidCallback? alTocar;
  final double alto;
  final bool raya;
  final bool? elegida;
  @override
  Widget build(BuildContext context) {
    final caja = Container(
      constraints: BoxConstraints(minHeight: alto),
      padding: const EdgeInsets.symmetric(vertical: 8),
      alignment: Alignment.centerLeft,
      decoration: raya ? const BoxDecoration(border: Border(top: BorderSide(color: kLinea))) : null,
      child: child,
    );
    return alTocar == null ? caja : InkWell(onTap: alTocar, child: caja);
  }
}

/// Imagen o número a la izquierda; al lado, un nombre con su detalle.
class Renglon extends StatelessWidget {
  const Renglon({super.key, this.antes, required this.nombre, this.detalle, this.alTocar, this.alto = 60});
  final Widget? antes;
  final String nombre;
  final String? detalle;
  final VoidCallback? alTocar;
  final double alto;
  @override
  Widget build(BuildContext context) => Linea(
        alto: alto,
        alTocar: alTocar,
        child: Row(children: [
          if (antes != null) ...[antes!, const SizedBox(width: 12)],
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(nombre, style: kFuerte.copyWith(height: 1.25)),
              if (detalle != null) Text(detalle!, style: kChico.copyWith(height: 1.25)),
            ]),
          ),
        ]),
      );
}

/// Una hora a la izquierda y lo que pasó al lado.
class RenglonHora extends StatelessWidget {
  const RenglonHora(this.hora, this.texto, this.detalle, {super.key, this.ancho = 72, this.apagado = false, this.fuerte = true, this.renglones});
  final String hora;
  final int? renglones; // más largo que esto, se corta y se abre al tocarlo
  final String texto;
  final String? detalle;
  final double ancho;
  final bool apagado; // la hora en gris: un hecho, no un cambio de turno
  final bool fuerte;
  @override
  Widget build(BuildContext context) {
    final estilo = fuerte ? kFuerte.copyWith(height: 1.25) : const TextStyle(color: kTinta, fontSize: 15, height: 1.45);
    // Cada renglón se lee aparte: sin esto, el lector de pantalla lee toda la parte de corrido, como si fuera su título.
    return Semantics(
      container: true,
      child: Linea(
        alto: apagado ? 0 : 56,
        child: Row(crossAxisAlignment: apagado ? CrossAxisAlignment.start : CrossAxisAlignment.center, children: [
          SizedBox(
            width: ancho,
            child: Text(hora, style: apagado ? const TextStyle(color: kApagado, fontSize: 15, height: 1.45) : kFuerte.copyWith(fontSize: 15, height: 1.25)),
          ),
          SizedBox(width: apagado ? 8 : 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (renglones case final r?) TextoLargo(texto, r, estilo: estilo) else Text(texto, style: estilo),
              if (detalle != null) Text(detalle!, style: kChico.copyWith(height: apagado ? 1.45 : 1.25)),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Un texto que, si pasa de tantos renglones, se corta y se abre entero al tocarlo.
class TextoLargo extends StatefulWidget {
  const TextoLargo(this.texto, this.renglones, {super.key, required this.estilo});
  final String texto;
  final int renglones;
  final TextStyle estilo;
  @override
  State<TextoLargo> createState() => _TextoLargoState();
}

class _TextoLargoState extends State<TextoLargo> {
  bool _abierto = false;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final medida = TextPainter(
          text: TextSpan(text: widget.texto, style: DefaultTextStyle.of(context).style.merge(widget.estilo)),
          maxLines: widget.renglones,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: c.maxWidth);
        final largo = medida.didExceedMaxLines;
        medida.dispose();
        if (!largo) return Text(widget.texto, style: widget.estilo);
        return Semantics(
          container: true,
          button: true,
          expanded: _abierto,
          child: InkWell(
            onTap: () => setState(() => _abierto = !_abierto),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(widget.texto,
                  style: widget.estilo, maxLines: _abierto ? null : widget.renglones, overflow: _abierto ? null : TextOverflow.ellipsis),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(_abierto ? 'Ver menos' : 'Ver completo', style: kChico.copyWith(color: kTinta, fontWeight: FontWeight.w600)),
              ),
            ]),
          ),
        );
      });
}

/// Un dato: su nombre a la izquierda y su valor a la derecha.
class Dato extends StatelessWidget {
  const Dato(this.nombre, this.valor, {super.key, this.etiqueta});
  final String nombre;
  final String valor;
  final String? etiqueta;
  @override
  Widget build(BuildContext context) => Linea(
        alto: 0,
        child: MergeSemantics(
          // Los dos se reparten la fila, pero el nombre con etiqueta necesita más.
          child: LayoutBuilder(
            builder: (context, c) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: ConEtiqueta(nombre, etiqueta, estilo: const TextStyle(color: kApagado, fontSize: 15, height: 1.45))),
              const SizedBox(width: 12),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: c.maxWidth * (etiqueta == null ? .72 : .5)),
                child: Text(valor,
                    textAlign: TextAlign.right, style: const TextStyle(color: kTinta, fontSize: 15, height: 1.45, fontWeight: FontWeight.w600)),
              ),
            ]),
          ),
        ),
      );
}

/// La barra de color de una alerta: de quién es y qué pasa.
class BarraAviso extends StatelessWidget {
  const BarraAviso(this.quien, this.que, {super.key, required this.colores, this.alTocar});
  final String? quien;
  final String que;
  final (Color, Color) colores;
  final VoidCallback? alTocar;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Material(
          color: colores.$1,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: alTocar,
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              alignment: Alignment.centerLeft,
              child: DefaultTextStyle.merge(
                style: TextStyle(color: colores.$2, fontSize: 15, height: 1.35),
                child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  if (quien != null) ...[Text(quien!, style: const TextStyle(fontWeight: FontWeight.w700)), const SizedBox(width: 10)],
                  Flexible(child: Text(que)),
                ]),
              ),
            ),
          ),
        ),
      );
}

/// Un dibujo de línea del diseño, en una caja de 24.
class Trazo extends StatelessWidget {
  const Trazo(this.camino, {super.key, this.tamano = 24, this.color = kTinta, this.grueso = 2});
  final String camino;
  final double tamano;
  final Color color;
  final double grueso;
  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(tamano), painter: _Trazo(camino, color, grueso));
}

class _Trazo extends CustomPainter {
  _Trazo(this.camino, this.color, this.grueso);
  final String camino;
  final Color color;
  final double grueso;
  @override
  void paint(Canvas c, Size s) {
    c.scale(s.width / 24);
    c.drawPath(
        dibujo(camino),
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = grueso
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round);
  }

  @override
  bool shouldRepaint(_Trazo o) => o.camino != camino || o.color != color || o.grueso != grueso;
}

/// Lee un camino de SVG con las órdenes que usan los dibujos de esta vista (M, L, H, V, C, S, Q y Z).
Path dibujo(String d) {
  final p = Path(), partes = RegExp(r'[a-zA-Z]|-?(?:\d+\.?\d*|\.\d+)').allMatches(d).map((m) => m[0]!).toList();
  var i = 0, orden = 'M';
  var x = 0.0, y = 0.0, cx = 0.0, cy = 0.0;
  double n() => double.parse(partes[i++]);
  while (i < partes.length) {
    if (RegExp('[a-zA-Z]').hasMatch(partes[i])) orden = partes[i++];
    final rel = orden == orden.toLowerCase(), ox = rel ? x : 0.0, oy = rel ? y : 0.0;
    switch (orden.toUpperCase()) {
      case 'M':
        p.moveTo(x = ox + n(), y = oy + n());
        orden = rel ? 'l' : 'L';
      case 'L':
        p.lineTo(x = ox + n(), y = oy + n());
      case 'H':
        p.lineTo(x = ox + n(), y);
      case 'V':
        p.lineTo(x, y = oy + n());
      case 'C':
        final a = ox + n(), b = oy + n();
        cx = ox + n();
        cy = oy + n();
        p.cubicTo(a, b, cx, cy, x = ox + n(), y = oy + n());
      case 'S':
        final a = 2 * x - cx, b = 2 * y - cy;
        cx = ox + n();
        cy = oy + n();
        p.cubicTo(a, b, cx, cy, x = ox + n(), y = oy + n());
      case 'Q':
        final a = ox + n(), b = oy + n();
        p.quadraticBezierTo(a, b, x = ox + n(), y = oy + n());
      case 'Z':
        p.close();
      default:
        throw FormatException('Orden $orden sin leer', d);
    }
  }
  return p;
}

/// El retrato de un guarda: en el ejemplo, un dibujo; con cuenta, su foto con un borde de su color, que la une con su figura en la
/// maqueta. Sin foto va una figura lisa de ese color.
class Retrato extends StatelessWidget {
  const Retrato({super.key, required this.color, this.persona, this.foto, this.nombre, this.grande = false});
  final Color color;
  final MuestraPersona? persona;
  final ui.Image? foto;
  final String? nombre;
  final bool grande;
  @override
  Widget build(BuildContext context) {
    final lado = grande ? 84.0 : 44.0;
    final esquina = BorderRadius.circular(grande ? 20 : 12);
    if (foto case final f?) {
      return Semantics(
        label: nombre == null ? 'Foto' : 'Foto de $nombre',
        image: true,
        container: true,
        child: Container(
          width: lado,
          height: lado,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(color: color, borderRadius: esquina),
          foregroundDecoration: BoxDecoration(border: Border.all(color: color, width: grande ? 4 : 3), borderRadius: esquina),
          child: RawImage(image: f, fit: BoxFit.cover, filterQuality: FilterQuality.medium),
        ),
      );
    }
    return ClipRRect(
      borderRadius: esquina,
      child: persona == null
          ? Container(
              width: lado,
              height: lado,
              color: color,
              alignment: Alignment.center,
              child: Icon(Icons.person_outline_rounded, color: Colors.white, size: grande ? 44 : 24),
            )
          : Semantics(
              label: 'Retrato de ejemplo',
              image: true,
              child: CustomPaint(size: Size.square(lado), painter: _Retrato(persona!)),
            ),
    );
  }
}

class _Retrato extends CustomPainter {
  _Retrato(this.p);
  final MuestraPersona p;
  @override
  void paint(Canvas c, Size s) {
    c.scale(s.width / 48);
    Paint de(Color x) => Paint()..color = x;
    final tez = de(p.tez);
    c.drawRect(const Rect.fromLTWH(0, 0, 48, 48), de(const Color(0xFFDFE5EA)));
    c.drawPath(dibujo('M6 50c0-12 8-17 18-17s18 5 18 17z'), de(p.color));
    c.drawPath(
        Path()
          ..moveTo(19, 28)
          ..lineTo(29, 28)
          ..lineTo(29, 36)
          ..arcToPoint(const Offset(19, 36), radius: const Radius.circular(5))
          ..close(),
        tez);
    c.drawOval(Rect.fromCenter(center: const Offset(24, 22), width: 17, height: 20), tez);
    c.drawPath(dibujo('M14.5 18c0-8 4-11 9.5-11s9.5 3 9.5 11c-6-2-13-2-19 0z'), de(const Color(0xFF20262C)));
    c.drawPath(dibujo('M13 18.5c7-3 15-3 22 0l-1 2c-7-2-13-2-20 0z'), de(const Color(0xFF11151A)));
    if (p.trenzas) {
      final t = de(const Color(0xFF20262C))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3;
      c.drawPath(dibujo('M15 20c-2 6-1 11 1 13M33 20c2 6 1 11-1 13'), t);
    }
    c.drawCircle(const Offset(24, 13), 1.8, de(const Color(0xFFE8C24A)));
  }

  @override
  bool shouldRepaint(_Retrato o) => o.p != p;
}

/// El cuadro de color de una entrada o una cámara.
class FichaMarca extends StatelessWidget {
  const FichaMarca(this.tipo, {super.key, this.grande = false});
  final TipoMarca tipo;
  final bool grande;
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Container(
          width: grande ? 64 : 40,
          height: grande ? 64 : 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: tipo.color, borderRadius: BorderRadius.circular(grande ? 18 : 12)),
          child: Trazo(
            switch (tipo) {
              TipoMarca.entrada => 'M12 21V4M5 11l7-7 7 7',
              TipoMarca.salida => 'M12 3v17M5 13l7 7 7-7',
              TipoMarca.ambas => 'M12 3v18M6 9l6-6 6 6M6 15l6 6 6-6',
              TipoMarca.camara => 'M3 7h12v10H3zM15 11l6-4v10l-6-4z',
            },
            tamano: 22,
            color: Colors.white,
          ),
        ),
      );
}

/// "7:00 AM a 7:00 PM", o nada si la base no dio las dos horas.
String? horario(GuardaVista g, String Function(DateTime) hora) =>
    g.turnoEmpieza == null || g.turnoTermina == null ? null : '${hora(g.turnoEmpieza!)} a ${hora(g.turnoTermina!)}';

const kNota = TextStyle(color: kApagado, fontSize: 14, height: 1.45);

/// Un interruptor con su nombre y lo que hace.
class Interruptor extends StatelessWidget {
  const Interruptor(this.nombre, this.detalle, {super.key, required this.valor, required this.alCambiar});
  final String nombre;
  final String detalle;
  final bool valor;
  final ValueChanged<bool> alCambiar;
  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: Semantics(
          toggled: valor,
          child: Linea(
            alTocar: () => alCambiar(!valor),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(nombre, style: kFuerte.copyWith(height: 1.25)),
                  Text(detalle, style: kChico.copyWith(height: 1.25)),
                ]),
              ),
              const SizedBox(width: 12),
              AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: 52,
                height: 32,
                padding: const EdgeInsets.all(4),
                alignment: valor ? Alignment.centerRight : Alignment.centerLeft,
                decoration: BoxDecoration(color: valor ? kBien : kLinea, borderRadius: BorderRadius.circular(16)),
                child: Container(width: 24, decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle)),
              ),
            ]),
          ),
        ),
      );
}
