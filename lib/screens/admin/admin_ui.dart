import 'package:flutter/material.dart';

import '../../theme.dart';
import '../../widgets/load_state.dart';
import '../../widgets/breathing.dart';
import '../../widgets/toast_layer.dart';
import 'admin_data.dart';

// "Bien" ya no es verde: el color es de las alertas. kWarn es el naranja de alerta.
const kOk = AppColors.ink;
const kWarn = AppColors.warn;

Color outcomeColor(String? o) {
  switch (o) {
    case Outcome.justified:
      return kOk;
    case Outcome.falseAlarm:
      return AppColors.muted;
    case Outcome.action:
      return AppColors.danger;
    default:
      return kWarn;
  }
}

class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.onTap,
    this.breathing = false,
  });

  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;

  /// Alerta roja: la tarjeta respira por dentro (widgets/breathing.dart).
  final bool breathing;

  @override
  Widget build(BuildContext context) {
    final card = Material(
      color: Colors.white,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: AppColors.line),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(padding: padding, child: child),
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), boxShadow: kCardShadow),
      child: breathing ? BreathingSurface(child: card) : card,
    );
  }
}

class Pill extends StatelessWidget {
  const Pill(this.text, this.color, {super.key});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    // Solo las alertas llevan color; lo demás es gris.
    final alert = AppColors.isAlert(color);
    final fg = alert ? color : AppColors.muted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: alert ? color.withValues(alpha: 0.12) : AppColors.tile,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        text,
        style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 12),
      ),
    );
  }
}

class Kpi extends StatelessWidget {
  const Kpi({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
    required this.onTap,
    this.known = true,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color color;

  /// Falso: lo que cuenta esta tarjeta no se pudo cargar.
  final bool known;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // Un cero viejo o que no cargó no se escribe como cero: diría que no hay nada pendiente.
    final value = !known || (this.value == '0' && !LoadScope.of(context)) ? kNoData : this.value;
    final color = value == kNoData ? AppColors.muted : this.color;
    return Panel(
      breathing: color == AppColors.danger, // un contador en rojo es una alerta roja
      onTap: onTap,
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: AppColors.isAlert(color) ? color.withValues(alpha: 0.12) : AppColors.tile,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: AppColors.isAlert(color) ? color : AppColors.ink),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value,
                  style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
                ),
                Text(
                  label,
                  style: const TextStyle(color: AppColors.muted, fontSize: 12),
                ),
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded, color: AppColors.muted),
        ],
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState(this.icon, this.text, {super.key, this.action});
  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    // Una lista vacía solo quiere decir "no hay" si el dato es bueno.
    if (!LoadScope.of(context)) return const NotSure();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
      child: Column(
        children: [
          Icon(icon, size: 40, color: AppColors.line),
          const SizedBox(height: 10),
          Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.muted),
          ),
          if (action != null) ...[const SizedBox(height: 14), action!],
        ],
      ),
    );
  }
}

class SectionHead extends StatelessWidget {
  const SectionHead(this.title, {super.key, this.trailing});
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// Página con ancho máximo y jalar-para-actualizar.
/// Identidad de una tarjeta del panel: su nombre + la empresa. El nombre la distingue de sus vecinas y la
/// empresa hace que se reinicie al cambiar de empresa (súper admin). NUNCA usar solo la empresa: dos tarjetas
/// vecinas con la misma llave dentro de una lista hacen que Flutter las confunda al recargar y una quede sin
/// dibujar ("Null check operator" / "RenderBox was not laid out", 2026-12-19).
Key cardKey(String card, String? companyId) => ValueKey('$card-$companyId');

/// Llaves repetidas entre los hijos directos de una lista (vacío = todo bien).
List<Key> duplicateKeys(List<Widget> children) {
  final seen = <Key>{};
  return [
    for (final w in children)
      if (w.key != null && !seen.add(w.key!)) w.key!,
  ];
}

class AdminPage extends StatelessWidget {
  AdminPage({super.key, required this.children, required this.onRefresh})
      : assert(duplicateKeys(children).isEmpty, 'Tarjetas con la misma llave en el panel: ${duplicateKeys(children)}');
  final List<Widget> children;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final side = ((c.maxWidth - 1100) / 2).clamp(16.0, double.infinity);
        return DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [AppColors.bg, AppColors.bgBottom]),
          ),
          child: RefreshIndicator(
            onRefresh: onRefresh,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(side, 16, side, 32),
              children: children,
            ),
          ),
        );
      },
    );
  }
}

/// Aviso corto. Sale encima de cualquier ventana u hoja abierta ([ToastLayer]); [context] se conserva por los 200 y pico
/// lugares que ya lo llaman.
void toast(BuildContext context, String msg) => ToastLayer.show(msg);

ButtonStyle smallBtn() => FilledButton.styleFrom(minimumSize: const Size(0, 44));

ButtonStyle smallOutline() => OutlinedButton.styleFrom(minimumSize: const Size(0, 44));

/// Foto de la persona (o un ícono si no tiene).
class PersonAvatar extends StatelessWidget {
  const PersonAvatar({super.key, this.url, required this.icon, this.radius = 20});
  final String? url;
  final IconData icon;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return CircleAvatar(
      radius: radius,
      backgroundColor: AppColors.navy.withValues(alpha: 0.08),
      foregroundImage: url == null ? null : NetworkImage(url!),
      child: Icon(icon, color: AppColors.navy, size: radius),
    );
  }
}

/// Bloque de formulario con título y subtítulo.
class FormCard extends StatelessWidget {
  const FormCard({super.key, required this.title, required this.children, this.subtitle});
  final String title;
  final String? subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            if (subtitle != null) ...[
              const SizedBox(height: 2),
              Text(subtitle!, style: const TextStyle(color: AppColors.muted, fontSize: 13)),
            ],
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }
}
