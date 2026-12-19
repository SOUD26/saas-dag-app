import 'package:flutter/material.dart';

/// Estilo de toda la app (Isaac, 2026-12-02): blanco, negro y gris; el color queda SOLO para las
/// alertas (rojo = actuar ya, naranja = revisar hoy, amarillo = revisar cuando se pueda) para que
/// resalten. Letra Instrument Sans (licencia OFL, assets/fonts). Es el mismo estilo del guarda.
const kFont = 'InstrumentSans';

class AppColors {
  // Neutros. Los nombres viejos (navy, navyLight) se quedan para no tocar cada pantalla, pero ya
  // no son azules: navy es el negro de los botones principales y navyLight un gris oscuro.
  static const navy = Color(0xFF14161A);
  static const navyLight = Color(0xFF2B2F36);
  static const bg = Color(0xFFF7F8FA);
  static const bgBottom = Color(0xFFD3D6DB); // fin del degradado de fondo
  static const ink = Color(0xFF14161A);
  static const muted = Color(0xFF4F5663); // gris de texto: nunca más claro (contraste)
  static const line = Color(0xFFE1E4E9);
  static const tile = Color(0xFFEEF0F3); // fichas de ícono y fondos suaves

  // Alertas: los únicos colores de la app.
  static const danger = Color(0xFFD62F32); // rojo: actuar ya
  static const warn = Color(0xFFB36B00); // naranja (texto sobre claro): revisar hoy
  static const amber = Color(0xFFF4A300); // amarillo/ámbar: revisar cuando se pueda
  // Niveles de alerta de los sitios (sites/site_data.dart: sevColor): naranja y amarillo oscuros.
  static const orange = Color(0xFFE65100);
  static const yellow = Color(0xFFB58900);

  // Solo en la rama front: restos de otro rediseño (widgets/ds.dart, widgets/brand.dart) que usan
  // estos nombres. Se dejan con su equivalente neutro hasta que esas piezas se rehagan.
  static const blue = navy;
  static const surface = Colors.white;
  static const red = danger;
  static const yellowInk = Color(0xFF5C4A00);

  /// ¿Es un color de alerta? Los demás se muestran en gris.
  static bool isAlert(Color c) => c == danger || c == warn || c == amber || c == orange || c == yellow;
}

/// Sombra suave de tarjetas.
const kCardShadow = [
  BoxShadow(color: Color(0x0F14161A), blurRadius: 2, offset: Offset(0, 1)),
  BoxShadow(color: Color(0x1214161A), blurRadius: 18, offset: Offset(0, 6)),
];

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: AppColors.navy,
    brightness: Brightness.light,
  ).copyWith(
    primary: AppColors.navy,
    onPrimary: Colors.white,
    secondary: AppColors.navyLight,
    surface: Colors.white,
    error: AppColors.danger,
  );

  OutlineInputBorder border(Color color, [double width = 1]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: color, width: width),
      );

  const buttonText = TextStyle(fontFamily: kFont, fontSize: 16, fontWeight: FontWeight.w600);

  final base = ThemeData(
    useMaterial3: true,
    fontFamily: kFont,
    colorScheme: scheme,
    scaffoldBackgroundColor: AppColors.bg,
    // Barra de arriba clara, sin color: el título en negro sobre el fondo.
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.bg,
      foregroundColor: AppColors.ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      iconTheme: IconThemeData(color: AppColors.ink),
      actionsIconTheme: IconThemeData(color: AppColors.ink),
      titleTextStyle: TextStyle(fontFamily: kFont, color: AppColors.ink, fontSize: 22, fontWeight: FontWeight.w700),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: const BorderSide(color: AppColors.line)),
    ),
    dividerTheme: const DividerThemeData(color: AppColors.line, thickness: 1, space: 1),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: border(AppColors.line),
      enabledBorder: border(AppColors.line),
      focusedBorder: border(AppColors.navy, 2),
      errorBorder: border(AppColors.danger),
      focusedErrorBorder: border(AppColors.danger, 2),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: buttonText,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        foregroundColor: AppColors.ink,
        side: const BorderSide(color: AppColors.line),
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: buttonText,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: AppColors.ink, textStyle: buttonText),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      indicatorColor: AppColors.tile,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => TextStyle(
          fontFamily: kFont,
          fontSize: 12,
          fontWeight: s.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w600,
          color: s.contains(WidgetState.selected) ? AppColors.ink : AppColors.muted,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(color: s.contains(WidgetState.selected) ? AppColors.ink : AppColors.muted),
      ),
    ),
    navigationRailTheme: const NavigationRailThemeData(
      backgroundColor: Colors.white,
      indicatorColor: AppColors.tile,
      selectedIconTheme: IconThemeData(color: AppColors.ink),
      unselectedIconTheme: IconThemeData(color: AppColors.muted),
      selectedLabelTextStyle: TextStyle(fontFamily: kFont, fontWeight: FontWeight.w700, color: AppColors.ink),
      unselectedLabelTextStyle: TextStyle(fontFamily: kFont, fontWeight: FontWeight.w600, color: AppColors.muted),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: AppColors.navy,
      foregroundColor: Colors.white,
      elevation: 3,
      extendedTextStyle: buttonText,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.navy,
      contentTextStyle: const TextStyle(fontFamily: kFont, color: Colors.white, fontSize: 15),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
    ),
  );

  return base.copyWith(
    textTheme: base.textTheme.apply(fontFamily: kFont, bodyColor: AppColors.ink, displayColor: AppColors.ink),
  );
}
