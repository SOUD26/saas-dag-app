import 'package:flutter/material.dart';

/// Colores de SaaS-DAG (maqueta aprobada por Isaac, 2026-11-28; detalle en `plan-front` del Project).
/// Rojo, naranja y amarillo son SOLO para alertas y pánico. El azul es la acción principal y el
/// verde confirma (Salida, Llamar, En turno). Fondo gris claro cálido en toda la app.
class AppColors {
  // Fondo y superficies
  static const bg = Color(0xFFF0EEE6);
  static const surface = Colors.white;
  static const line = Color(0xFFE2DED3);
  static const lineStrong = Color(0xFFD6D1C4);

  // Texto
  static const ink = Color(0xFF111827);
  static const muted = Color(0xFF4B5563);
  static const faint = Color(0xFF6B7280);

  // Acción
  static const blue = Color(0xFF1E4FD8);
  static const blueLight = Color(0xFF3B6BFF);
  static const green = Color(0xFF1B7F3B);

  // Alertas (intocables)
  static const red = Color(0xFFB3261E);
  static const orange = Color(0xFFB54A00);
  static const yellow = Color(0xFFE6B800);
  static const yellowInk = Color(0xFF5C4A00);

  // Nombres anteriores: se conservan para no romper pantallas que aún no se rediseñan.
  static const navy = Color(0xFF0B2545);
  static const navyLight = blue;
  static const amber = blue; // el ámbar se quitó de la marca (se confundía con la alerta naranja)
  static const danger = red;
}

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: AppColors.blue, brightness: Brightness.light).copyWith(
    primary: AppColors.blue,
    onPrimary: Colors.white,
    secondary: AppColors.green,
    onSecondary: Colors.white,
    error: AppColors.red,
    surface: AppColors.surface,
    onSurface: AppColors.ink,
    outline: AppColors.lineStrong,
    outlineVariant: AppColors.line,
  );

  OutlineInputBorder border(Color color, [double width = 1]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: color, width: width),
      );

  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: AppColors.bg,
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.bg,
      foregroundColor: AppColors.ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppColors.ink),
    ),
    cardTheme: CardThemeData(
      color: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: AppColors.line),
      ),
    ),
    dividerTheme: const DividerThemeData(color: AppColors.line, thickness: 1, space: 1),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: border(AppColors.lineStrong),
      enabledBorder: border(AppColors.lineStrong),
      focusedBorder: border(AppColors.blue, 2),
      errorBorder: border(AppColors.red),
      focusedErrorBorder: border(AppColors.red, 2),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        backgroundColor: AppColors.blue,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        foregroundColor: AppColors.ink,
        side: const BorderSide(color: AppColors.lineStrong),
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppColors.blue,
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
      ),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: AppColors.blue,
      foregroundColor: Colors.white,
    ),
    chipTheme: ChipThemeData(
      backgroundColor: Colors.white,
      side: const BorderSide(color: AppColors.line),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(99)),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );

  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: AppColors.ink, displayColor: AppColors.ink),
  );
}
