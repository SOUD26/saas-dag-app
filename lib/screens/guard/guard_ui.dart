import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../models/profile.dart' show AppRole;
import '../../panic/panic.dart';
import '../../theme.dart';

// Pantallas del guarda: letra grande, botones enormes con ícono y palabra, mucho contraste y una
// sola cosa por pantalla. Pensado para guardas mayores o con poca vista.

const gNavy = Color(0xFF0B2545);
const gGreen = Color(0xFF1B7F3B);
const gRed = Color(0xFFB3261E);
const gOrange = Color(0xFFB54A00);
const gBlue = Color(0xFF1E4FD8);
const gAmber = Color(0xFF8A5A00);
const gInk = Color(0xFF111827);
const gSoft = Color(0xFF4B5563); // gris oscuro: nunca gris claro para el texto
const gBg = Color(0xFFF0EEE6); // mismo gris de toda la app

/// Envuelve cada pantalla del guarda: letra al menos 20 % más grande y tema de alto contraste.
Widget guardFrame(BuildContext context, Widget child) {
  final mq = MediaQuery.of(context);
  final base = Theme.of(context);
  final scale = math.max(mq.textScaler.scale(1), 1.2);
  return MediaQuery(
    data: mq.copyWith(textScaler: TextScaler.linear(scale)),
    child: Theme(
      data: base.copyWith(
        scaffoldBackgroundColor: gBg,
        colorScheme: base.colorScheme.copyWith(primary: gBlue),
        textTheme: base.textTheme.apply(bodyColor: gInk, displayColor: gInk),
        inputDecorationTheme: const InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(14))),
          contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 18),
        ),
      ),
      child: child,
    ),
  );
}

/// Marca que la pantalla está dentro de las pestañas del guarda (deja lugar a la barra flotante).
class GuardNavScope extends InheritedWidget {
  const GuardNavScope({super.key, required super.child});
  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<GuardNavScope>() != null;
  @override
  bool updateShouldNotify(GuardNavScope oldWidget) => false;
}

/// Estructura de cada pantalla del guarda: título grande sobre el gris de la app.
/// Las pantallas de las pestañas llevan el pánico en la barra flotante; las que se abren encima
/// (ingreso, salida…) lo llevan arriba a la derecha para que nunca falte.
class GuardPage extends StatelessWidget {
  const GuardPage({super.key, required this.title, required this.children, this.bottom, this.actions, this.showPanic = true, this.kicker, this.showHeader = true});
  final String title;
  final String? kicker; // línea chica arriba del título
  final bool showHeader; // false: sin barra de arriba (inicio del guarda)
  final bool showPanic;
  final List<Widget> children;
  final Widget? bottom;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) {
    final inTabs = GuardNavScope.of(context);
    final panic = showPanic && !inTabs;
    return guardFrame(
      context,
      // Fondo gris + luz roja del pánico DEBAJO de todo el contenido (Isaac): la cortina nunca tapa las letras.
      Stack(children: [
      const Positioned.fill(child: ColoredBox(color: gBg)),
      const PanicCurtainLayer(),
      Scaffold(
        backgroundColor: Colors.transparent,
        appBar: !showHeader
            ? null
            : AppBar(
          backgroundColor: Colors.transparent,
          foregroundColor: gInk,
          surfaceTintColor: Colors.transparent,
          scrolledUnderElevation: 0,
          toolbarHeight: kicker == null ? 68 : 76,
          titleSpacing: 16,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (kicker != null) Text(kicker!, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: gSoft)),
              Text(title, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: gInk)),
            ],
          ),
          actions: [if (panic) ...[const PanicButton(role: AppRole.guard), const SizedBox(width: 6)], ...?actions],
        ),
        body: SafeArea(
          bottom: false,
          top: !showHeader,
          child: LayoutBuilder(
            builder: (context, c) {
              final side = ((c.maxWidth - 640) / 2).clamp(16.0, double.infinity);
              return ListView(
                padding: EdgeInsets.fromLTRB(side, showHeader ? 8 : 16, side, inTabs ? 170 : 28),
                children: children,
              );
            },
          ),
        ),
        bottomNavigationBar: bottom == null
            ? null
            : SafeArea(
                child: Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 12), child: bottom),
              ),
      ),
      ]),
    );
  }
}

/// Botón grande: blanco con el ícono de su color (como los botones del administrador).
class GuardButton extends StatelessWidget {
  const GuardButton({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.sub,
    this.height = 92,
  });

  final IconData icon;
  final String label;
  final String? sub;
  final Color color;
  final VoidCallback? onTap;
  final double height;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final c = enabled ? color : AppColors.faint;
    final r = BorderRadius.circular(22);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: r,
          border: Border.all(color: AppColors.lineStrong),
          boxShadow: const [BoxShadow(color: Color(0x0F0F172A), blurRadius: 10, offset: Offset(0, 2))],
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: r,
            onTap: onTap,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: height),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                child: Row(
                  children: [
                    Icon(icon, size: 42, color: c),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(label, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: enabled ? gInk : AppColors.faint)),
                          if (sub != null) Text(sub!, style: const TextStyle(fontSize: 15, color: gSoft, height: 1.25)),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, size: 34, color: enabled ? gSoft : AppColors.faint),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Dos botones grandes lado a lado (Ingreso / Salida): blancos, ícono de color arriba y palabra.
class GuardTile extends StatelessWidget {
  const GuardTile({super.key, required this.icon, required this.label, required this.color, required this.onTap, this.sub, this.height = 124, this.badge = 0});
  final IconData icon;
  final String label;
  final String? sub;
  final int badge; // número en la esquina de arriba a la derecha (0 = sin número)
  final Color color;
  final VoidCallback? onTap;
  final double height;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(22);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: r,
        border: Border.all(color: AppColors.lineStrong),
        boxShadow: const [BoxShadow(color: Color(0x0F0F172A), blurRadius: 10, offset: Offset(0, 2))],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: r,
          onTap: onTap,
          child: SizedBox(
            height: height,
            child: Stack(
              children: [
                Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(icon, size: 44, color: color),
                      const SizedBox(height: 8),
                      Text(label, style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w900, color: gInk)),
                      if (sub != null) Text(sub!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 15, color: gSoft)),
                    ],
                  ),
                ),
                if (badge > 0)
                  Positioned(
                    top: 10,
                    right: 12,
                    child: Container(
                      constraints: const BoxConstraints(minWidth: 28),
                      height: 28,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(14)),
                      alignment: Alignment.center,
                      child: Text(badge > 99 ? '99+' : '$badge', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: Colors.white)),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Botón principal de abajo (Guardar, Siguiente…).
class GuardMainButton extends StatelessWidget {
  const GuardMainButton({super.key, required this.label, required this.onTap, this.color = gGreen, this.busy = false});
  final String label;
  final VoidCallback? onTap;
  final Color color;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: color,
        minimumSize: const Size(double.infinity, 64),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900),
      ),
      onPressed: busy ? null : onTap,
      child: busy
          ? const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 3))
          : Text(label),
    );
  }
}

class GuardCard extends StatelessWidget {
  const GuardCard({super.key, required this.child, this.color = Colors.white, this.border});
  final Widget child;
  final Color color;
  final Color? border; // se conserva por compatibilidad: el diseño ya no usa bordes de color

  @override
  Widget build(BuildContext context) {
    final plain = color == Colors.white;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(22),
        border: plain ? Border.all(color: AppColors.line) : null,
        boxShadow: plain ? const [BoxShadow(color: Color(0x0F0F172A), blurRadius: 10, offset: Offset(0, 2))] : null,
      ),
      child: child,
    );
  }
}

/// Texto grande de título dentro de una pantalla.
class GuardTitle extends StatelessWidget {
  const GuardTitle(this.text, {super.key, this.sub});
  final String text;
  final String? sub;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(text, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: gInk)),
          if (sub != null) ...[
            const SizedBox(height: 4),
            Text(sub!, style: const TextStyle(fontSize: 17, color: gSoft, height: 1.3)),
          ],
        ],
      ),
    );
  }
}

/// Pantalla grande de confirmación (verde = listo; otro color = guardado con aviso).
Future<void> showDone(BuildContext context, {required String title, String? sub, Color color = gGreen, IconData icon = Icons.check_circle_rounded}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => guardFrame(
      ctx,
      Dialog(
        insetPadding: const EdgeInsets.all(20),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 26, 22, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 84, color: color),
              const SizedBox(height: 10),
              Text(title,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: color)),
              if (sub != null) ...[
                const SizedBox(height: 8),
                Text(sub, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, color: gInk, height: 1.3)),
              ],
              const SizedBox(height: 18),
              GuardMainButton(label: 'Aceptar', color: color, onTap: () => Navigator.of(ctx).pop()),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Pregunta de sí o no con botones grandes.
Future<bool> askYesNo(BuildContext context, String title, {String? sub, String yes = 'Sí', String no = 'No', Color color = gGreen}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => guardFrame(
      ctx,
      Dialog(
        insetPadding: const EdgeInsets.all(20),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 24, 22, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w900, color: gInk)),
              if (sub != null) ...[
                const SizedBox(height: 8),
                Text(sub, style: const TextStyle(fontSize: 17, color: gSoft, height: 1.3)),
              ],
              const SizedBox(height: 18),
              GuardMainButton(label: yes, color: color, onTap: () => Navigator.of(ctx).pop(true)),
              const SizedBox(height: 10),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 58),
                  textStyle: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                ),
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(no),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  return r ?? false;
}

String hhmm(DateTime d) {
  final l = d.toLocal();
  return '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
}

String dayHhmm(DateTime d) {
  final l = d.toLocal();
  final now = DateTime.now();
  final today = l.year == now.year && l.month == now.month && l.day == now.day;
  return today ? 'hoy ${hhmm(l)}' : '${l.day.toString().padLeft(2, '0')}/${l.month.toString().padLeft(2, '0')} ${hhmm(l)}';
}

String sinceText(DateTime d) {
  final m = DateTime.now().difference(d).inMinutes;
  if (m < 1) return 'recién';
  if (m < 60) return 'hace $m min';
  final h = m ~/ 60;
  return h == 1 ? 'hace 1 hora' : 'hace $h horas';
}
