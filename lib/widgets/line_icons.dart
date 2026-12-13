import 'package:flutter/material.dart';

/// Íconos de línea de la barra de abajo (los de la maqueta de Isaac): trazo de 2 sobre una
/// cuadrícula de 24, puntas y uniones redondas, sin relleno. Se dibujan a mano para no agregar
/// ningún paquete.
class LineIconData {
  const LineIconData(
      {this.paths = const [], this.circles = const [], this.rects = const []});

  /// Trazos en formato SVG (solo M, L, H, V, C, S, A y Z, en mayúscula o minúscula).
  final List<String> paths;

  /// Círculos: (cx, cy, r).
  final List<(double, double, double)> circles;

  /// Rectángulos redondeados: (x, y, ancho, alto, radio).
  final List<(double, double, double, double, double)> rects;
}

class LineIcons {
  static const sos =
      LineIconData(paths: ['M12 3l10 18H2z', 'M12 10v5M12 18v.5']);
  static const inside = LineIconData(
    paths: ['M3 20c0-3.5 2.7-6 6-6s6 2.5 6 6', 'M16 14.2c3 .1 5 2.2 5 5.3'],
    circles: [(9, 8, 3.2), (17, 9, 2.4)],
  );
  static const home = LineIconData(paths: ['M4 11l8-7 8 7v9H4z']);
  static const log = LineIconData(
      paths: ['M5 4h11a3 3 0 013 3v13H8a3 3 0 01-3-3z', 'M9 9h6M9 13h6']);
  static const door = LineIconData(paths: ['M6 21V4a1 1 0 011-1h10a1 1 0 011 1v17', 'M4 21h16', 'M14 12v.5']);
  static const bell = LineIconData(paths: ['M6 16v-4.5a6 6 0 0112 0V16l1.5 2h-15z', 'M10 20.5a2 2 0 004 0']);
  static const more = LineIconData(circles: [(5, 12, 1.3), (12, 12, 1.3), (19, 12, 1.3)]);
  static const panel = LineIconData(rects: [(4, 4, 7, 7, 1.5), (13, 4, 7, 7, 1.5), (4, 13, 7, 7, 1.5), (13, 13, 7, 7, 1.5)]);
  static const flag = LineIconData(paths: ['M5 21V4', 'M5 4h12l-2.5 4 2.5 4H5']);
  static const pin = LineIconData(
    paths: ['M12 21s-7-6.2-7-11.5a7 7 0 0114 0C19 14.8 12 21 12 21z'],
    circles: [(12, 9.5, 2.5)],
  );
  static const calendar = LineIconData(paths: ['M4 10h16', 'M8 3v4M16 3v4'], rects: [(4, 5, 16, 15, 2)]);
  static const building = LineIconData(paths: [
    'M4 21V5a1 1 0 011-1h9a1 1 0 011 1v16',
    'M15 9h4a1 1 0 011 1v11',
    'M3 21h18',
    'M8 8h3M8 12h3M8 16h3',
  ]);
  static const supervisor = LineIconData(
    paths: ['M4 14v-2a8 8 0 0116 0v2'],
    rects: [(3, 14, 4, 5, 1.5), (17, 14, 4, 5, 1.5)],
  );
}

class LineIcon extends StatelessWidget {
  const LineIcon(this.data, {super.key, this.size = 25, required this.color});
  final LineIconData data;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
        width: size,
        height: size,
        child: CustomPaint(painter: _IconPainter(data, color)));
  }
}

class _IconPainter extends CustomPainter {
  _IconPainter(this.data, this.color);
  final LineIconData data;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final d in data.paths) {
      canvas.drawPath(parseSvgPath(d), paint);
    }
    for (final c in data.circles) {
      canvas.drawCircle(Offset(c.$1, c.$2), c.$3, paint);
    }
    for (final r in data.rects) {
      canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTWH(r.$1, r.$2, r.$3, r.$4), Radius.circular(r.$5)),
          paint);
    }
  }

  @override
  bool shouldRepaint(covariant _IconPainter old) =>
      old.data != data || old.color != color;
}

final _numRe = RegExp(r'[-+]?(?:\d+\.?\d*|\.\d+)');

/// Lee un trazo SVG sencillo. Soporta M m L l H h V v C c S s A a Z z.
Path parseSvgPath(String d) {
  final path = Path();
  var i = 0;
  var x = 0.0, y = 0.0; // punto actual
  var sx = 0.0, sy = 0.0; // inicio del trazo
  double? lcx, lcy; // último punto de control de una curva (para S)
  var cmd = '';

  void skip() {
    while (i < d.length && (d[i] == ' ' || d[i] == ',' || d[i] == '\n')) {
      i++;
    }
  }

  double num() {
    skip();
    final m = _numRe.matchAsPrefix(d, i)!;
    i = m.end;
    return double.parse(m[0]!);
  }

  // Las banderas del arco pueden venir pegadas ("013 3"): una sola cifra cada una.
  bool flag() {
    skip();
    final v = d.codeUnitAt(i) == 49;
    i++;
    return v;
  }

  bool isLetter(String c) => RegExp(r'[A-Za-z]').hasMatch(c);

  while (true) {
    skip();
    if (i >= d.length) break;
    if (isLetter(d[i])) {
      cmd = d[i];
      i++;
      if (cmd == 'z' || cmd == 'Z') {
        path.close();
        x = sx;
        y = sy;
        lcx = lcy = null;
        continue;
      }
    } else {
      // Números sueltos: se repite el comando anterior (después de M viene L).
      if (cmd == 'M') cmd = 'L';
      if (cmd == 'm') cmd = 'l';
    }
    final rel = cmd == cmd.toLowerCase();
    switch (cmd.toUpperCase()) {
      case 'M':
        final nx = num() + (rel ? x : 0), ny = num() + (rel ? y : 0);
        path.moveTo(nx, ny);
        x = sx = nx;
        y = sy = ny;
        lcx = lcy = null;
      case 'L':
        final nx = num() + (rel ? x : 0), ny = num() + (rel ? y : 0);
        path.lineTo(nx, ny);
        x = nx;
        y = ny;
        lcx = lcy = null;
      case 'H':
        final nx = num() + (rel ? x : 0);
        path.lineTo(nx, y);
        x = nx;
        lcx = lcy = null;
      case 'V':
        final ny = num() + (rel ? y : 0);
        path.lineTo(x, ny);
        y = ny;
        lcx = lcy = null;
      case 'C':
        final x1 = num() + (rel ? x : 0), y1 = num() + (rel ? y : 0);
        final x2 = num() + (rel ? x : 0), y2 = num() + (rel ? y : 0);
        final nx = num() + (rel ? x : 0), ny = num() + (rel ? y : 0);
        path.cubicTo(x1, y1, x2, y2, nx, ny);
        lcx = x2;
        lcy = y2;
        x = nx;
        y = ny;
      case 'S':
        final x2 = num() + (rel ? x : 0), y2 = num() + (rel ? y : 0);
        final nx = num() + (rel ? x : 0), ny = num() + (rel ? y : 0);
        final x1 = lcx != null ? 2 * x - lcx : x;
        final y1 = lcy != null ? 2 * y - lcy : y;
        path.cubicTo(x1, y1, x2, y2, nx, ny);
        lcx = x2;
        lcy = y2;
        x = nx;
        y = ny;
      case 'A':
        final rx = num(), ry = num(), rot = num();
        final large = flag(), sweep = flag();
        final nx = num() + (rel ? x : 0), ny = num() + (rel ? y : 0);
        path.arcToPoint(Offset(nx, ny),
            radius: Radius.elliptical(rx, ry),
            rotation: rot,
            largeArc: large,
            clockwise: sweep);
        x = nx;
        y = ny;
        lcx = lcy = null;
      default:
        throw FormatException('Comando de trazo no soportado: $cmd');
    }
  }
  return path;
}
