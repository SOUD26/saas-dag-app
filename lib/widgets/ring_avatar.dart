import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Foto de perfil con un anillo delgado de color. `color` dice cómo está la persona (verde en
/// orden, naranja con atraso, rojo con problema). `progress` (0 a 1) es el porcentaje de tareas del
/// turno: con un número el anillo se dibuja como un arco; sin número (hoy, porque el servidor aún
/// no lo calcula) el anillo va completo.
class RingAvatar extends StatelessWidget {
  const RingAvatar(
      {super.key,
      required this.name,
      required this.color,
      this.url,
      this.size = 40,
      this.progress});
  final String name;
  final Color color;
  final String? url;
  final double size;
  final double? progress;

  String get _initials {
    final parts =
        name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    return parts.take(2).map((w) => w[0].toUpperCase()).join();
  }

  @override
  Widget build(BuildContext context) {
    const ring = 2.0; // grosor del anillo
    const gap = 2.0; // borde blanco entre el anillo y la foto
    final inner = size - 2 * (ring + gap) + 2 * gap;
    return Semantics(
      label: name,
      child: SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _RingPainter(color: color, progress: progress, width: ring),
          child: Center(
            child: Container(
              width: inner,
              height: inner,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF6B7280),
                border: Border.all(color: Colors.white, width: gap),
                image: url == null
                    ? null
                    : DecorationImage(
                        image: NetworkImage(url!), fit: BoxFit.cover),
              ),
              alignment: Alignment.center,
              child: url == null
                  ? Text(_initials,
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: size * 0.32,
                          fontWeight: FontWeight.w600,
                          height: 1))
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(
      {required this.color, required this.progress, required this.width});
  final Color color;
  final double? progress;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final r = rect.deflate(width / 2);
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..color = color.withValues(alpha: progress == null ? 1 : 0.18);
    canvas.drawOval(r, track);
    if (progress != null) {
      final arc = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..color = color;
      canvas.drawArc(
          r, -math.pi / 2, 2 * math.pi * progress!.clamp(0.0, 1.0), false, arc);
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) =>
      old.color != color || old.progress != progress || old.width != width;
}
