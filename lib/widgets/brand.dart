import 'package:flutter/material.dart';

import '../theme.dart';

/// Marca provisional: escudo blanco sobre azul (el ámbar se quitó de la marca, 2026-11-28).
class LogoMark extends StatelessWidget {
  const LogoMark({super.key, this.size = 48});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: AppColors.blue,
        borderRadius: BorderRadius.circular(size * 0.28),
      ),
      child: Icon(Icons.shield_rounded, color: Colors.white, size: size * 0.62),
    );
  }
}
