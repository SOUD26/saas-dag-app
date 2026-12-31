import 'package:flutter/material.dart';

import '../../models/profile.dart' show AppRole;
import '../../panic/panic.dart';
import '../../util/time_text.dart';
import '../../widgets/breathing.dart';
import '../../util/clock.dart';

// Pantallas del guarda: la app es blanco, negro y gris; el color queda SOLO para las alertas
// (rojo = actuar ya, naranja = revisar hoy, amarillo = revisar cuando se pueda), para que
// resalten (Isaac, 2026-12-02). Letra grande, botones claros con ícono y palabra, y una sola
// cosa por pantalla: pensado para guardas mayores o con poca vista.

/// Letra de las pantallas del guarda.
const gFont = 'InstrumentSans';

// Neutros. Los nombres viejos (gNavy, gGreen, gBlue) se quedan para no tocar cada pantalla,
// pero ya no son de color: son el negro de los botones principales y un gris oscuro.
const gInk = Color(0xFF14161A);
const gNavy = gInk; // botón principal: negro
const gGreen = gInk; // "listo" ya no es verde: el color es de las alertas
const gBlue = Color(0xFF2B2F36); // gris oscuro
const gSoft = Color(0xFF4F5663); // gris de texto: nunca más claro (contraste)
const gLine = Color(0xFFE1E4E9);
const gTile = Color(0xFFEEF0F3);
const gBg = Color(0xFFF3F5F8);
const gBgTop = Color(0xFFFAFAFB);
const gBgBottom = Color(0xFFD3D6DB);

// Alertas (únicos colores de la app).
const gRed = Color(0xFFD62F32);
const gOrange = Color(0xFFC25100); // texto naranja sobre fondo claro
const gAmber = Color(0xFF8A5A00); // texto de aviso sobre fondo claro
const gOrangeFill = Color(0xFFF28C28);
const gYellowFill = Color(0xFFF2C94C);
// Verde solo para la respuesta "SIN NOVEDAD" (pedido de Isaac 2026-12-18): con texto blanco pasa el contraste AA.
const gOkFill = Color(0xFF1E7B34);

/// Envuelve cada pantalla del guarda: letra al menos 20 % más grande y tema de alto contraste.
Widget guardFrame(BuildContext context, Widget child) {
  final mq = MediaQuery.of(context);
  final base = Theme.of(context);
  // Respeta el tamaño de letra del teléfono (entre 1 y 1,5 veces); ya no se fuerza 20 % más grande.
  final scale = mq.textScaler.scale(1).clamp(1.0, 1.5);
  return MediaQuery(
    data: mq.copyWith(textScaler: TextScaler.linear(scale)),
    child: Theme(
      data: base.copyWith(
        scaffoldBackgroundColor: gBg,
        colorScheme: base.colorScheme.copyWith(primary: gInk),
        textTheme: base.textTheme
            .apply(fontFamily: gFont, bodyColor: gInk, displayColor: gInk),
        inputDecorationTheme: const InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
              borderRadius: BorderRadius.all(Radius.circular(16))),
          contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 18),
        ),
      ),
      // En una pantalla ancha (la web en computadora) la app del guarda se muestra como en el
      // teléfono: una columna angosta al centro. En el teléfono no cambia nada.
      child: LayoutBuilder(
        builder: (context, c) {
          if (c.maxWidth <= 560) return child;
          return ColoredBox(
            color: const Color(0xFFD8DADE),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: DecoratedBox(
                  decoration: const BoxDecoration(boxShadow: [
                    BoxShadow(color: Color(0x33000000), blurRadius: 30)
                  ]),
                  child: child,
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}

/// Fondo de todas las pantallas del guarda: degradado suave de casi blanco a gris.
class GuardBackground extends StatelessWidget {
  const GuardBackground({super.key});
  @override
  Widget build(BuildContext context) {
    return const Positioned.fill(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [gBgTop, gBgBottom]),
        ),
      ),
    );
  }
}

/// Marca que la pantalla está dentro de las pestañas del guarda (deja lugar a la barra flotante).
class GuardNavScope extends InheritedWidget {
  const GuardNavScope({super.key, required super.child});
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GuardNavScope>() != null;
  @override
  bool updateShouldNotify(GuardNavScope oldWidget) => false;
}

/// Estructura de cada pantalla del guarda. Las pantallas de las pestañas llevan el pánico en la
/// barra flotante; las que se abren encima (ingreso, salida…) lo llevan arriba a la derecha para
/// que nunca falte.
class GuardPage extends StatelessWidget {
  const GuardPage({
    super.key,
    required this.title,
    required this.children,
    this.bottom,
    this.actions,
    this.showPanic = true,
    this.kicker,
    this.showHeader = true,
  });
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
      // Fondo gris + luz roja del pánico DEBAJO de todo el contenido: la cortina nunca tapa las letras.
      Stack(children: [
        const GuardBackground(),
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
                      if (kicker != null)
                        Text(kicker!,
                            style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                                color: gSoft)),
                      Text(title,
                          style: const TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w700,
                              color: gInk)),
                    ],
                  ),
                  actions: [
                    if (panic) ...[
                      const PanicButton(role: AppRole.guard),
                      const SizedBox(width: 6)
                    ],
                    ...?actions
                  ],
                ),
          body: SafeArea(
            bottom: false,
            top: !showHeader,
            child: LayoutBuilder(
              builder: (context, c) {
                final side =
                    ((c.maxWidth - 640) / 2).clamp(16.0, double.infinity);
                return ListView(
                  padding: EdgeInsets.fromLTRB(
                      side, showHeader ? 8 : 16, side, inTabs ? 150 : 28),
                  children: [
                    ...children,
                    if (inTabs && bottom != null)
                      Padding(
                          padding: const EdgeInsets.only(top: 8), child: bottom)
                  ],
                );
              },
            ),
          ),
          bottomNavigationBar: bottom == null || inTabs
              ? null
              : SafeArea(
                  child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                      child: bottom),
                ),
        ),
      ]),
    );
  }
}

const _cardShadow = [
  BoxShadow(color: Color(0x0F14161A), blurRadius: 2, offset: Offset(0, 1)),
  BoxShadow(color: Color(0x1214161A), blurRadius: 18, offset: Offset(0, 6)),
];

/// Ficha de ícono: cuadro redondeado de gris con el ícono en gris oscuro. Si `color` es una alerta
/// (rojo o naranja) la ficha se tiñe de ese color; así solo las alertas tienen color.
class GuardIconTile extends StatelessWidget {
  const GuardIconTile(
      {super.key, required this.icon, this.color, this.size = 44});
  final IconData icon;
  final Color? color;
  final double size;

  bool get _alert => color == gRed || color == gOrange || color == gAmber;

  @override
  Widget build(BuildContext context) {
    final c = _alert ? color! : gInk;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
          color: _alert ? c.withValues(alpha: 0.12) : gTile,
          borderRadius: BorderRadius.circular(13)),
      child: Icon(icon, size: size * 0.54, color: c),
    );
  }
}

/// Fila grande y blanca con ícono, palabra y, opcional, una línea de ayuda.
class GuardButton extends StatelessWidget {
  const GuardButton({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.sub,
    this.height = 76,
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
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Ink(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: gLine),
              boxShadow: _cardShadow,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: height),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(
                  children: [
                    GuardIconTile(icon: icon, color: enabled ? color : gSoft),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(label,
                              style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                  color: enabled ? gInk : gSoft)),
                          if (sub != null)
                            Text(sub!,
                                style: const TextStyle(
                                    fontSize: 14, color: gSoft, height: 1.25)),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right_rounded,
                        size: 26, color: gSoft),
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

/// Botón principal de abajo (Guardar, Siguiente…): negro, sin color.
class GuardMainButton extends StatelessWidget {
  const GuardMainButton(
      {super.key,
      required this.label,
      required this.onTap,
      this.color = gGreen,
      this.busy = false});
  final String label;
  final VoidCallback? onTap;
  final Color color;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: color,
        foregroundColor: Colors.white,
        minimumSize: const Size(double.infinity, 60),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        textStyle: const TextStyle(
            fontFamily: gFont, fontSize: 18, fontWeight: FontWeight.w700),
      ),
      onPressed: busy ? null : onTap,
      child: busy
          ? const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(
                  color: Colors.white, strokeWidth: 3))
          : Text(label),
    );
  }
}

class GuardCard extends StatelessWidget {
  const GuardCard(
      {super.key, required this.child, this.color = Colors.white, this.border});
  final Widget child;
  final Color color;
  final Color? border;

  @override
  Widget build(BuildContext context) {
    final card = Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(18),
        border:
            Border.all(color: border ?? gLine, width: border == null ? 1 : 2),
        boxShadow: border == null ? _cardShadow : null,
      ),
      child: child,
    );
    // Borde rojo = alerta roja: la tarjeta respira por dentro.
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: border == gRed ? BreathingSurface(child: card) : card,
    );
  }
}

/// Aviso de alerta del ancho de la pantalla. Tres niveles, los únicos colores de la app.
enum GuardAlertLevel { red, orange, yellow }

class GuardAlertBanner extends StatelessWidget {
  const GuardAlertBanner(
      {super.key,
      required this.level,
      required this.icon,
      required this.title,
      this.sub,
      this.onTap});
  final GuardAlertLevel level;
  final IconData icon;
  final String title;
  final String? sub;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final bg = switch (level) {
      GuardAlertLevel.red => gRed,
      GuardAlertLevel.orange => gOrangeFill,
      GuardAlertLevel.yellow => gYellowFill,
    };
    final fg =
        level == GuardAlertLevel.red ? Colors.white : const Color(0xFF1E1100);
    final banner = Material(
      color: bg,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Icon(icon, size: 28, color: fg),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: fg,
                            height: 1.25)),
                    if (sub != null)
                      Text(sub!,
                          style: TextStyle(
                              fontSize: 13.5, color: fg, height: 1.25)),
                  ],
                ),
              ),
              if (onTap != null)
                Icon(Icons.chevron_right_rounded, size: 28, color: fg),
            ],
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      // Alerta roja: respira por dentro (el brillo es blanco porque el fondo ya es rojo).
      child: level == GuardAlertLevel.red
          ? BreathingSurface(glow: Colors.white, child: banner)
          : banner,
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
          Text(text,
              style: const TextStyle(
                  fontSize: 26, fontWeight: FontWeight.w700, color: gInk)),
          if (sub != null) ...[
            const SizedBox(height: 4),
            Text(sub!,
                style:
                    const TextStyle(fontSize: 17, color: gSoft, height: 1.3)),
          ],
        ],
      ),
    );
  }
}

/// Pantalla grande de confirmación (verde = listo; otro color = guardado con aviso).
Future<void> showDone(BuildContext context,
    {required String title,
    String? sub,
    Color color = gGreen,
    IconData icon = Icons.check_circle_rounded}) {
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
                  style: TextStyle(
                      fontSize: 24, fontWeight: FontWeight.w700, color: color)),
              if (sub != null) ...[
                const SizedBox(height: 8),
                Text(sub,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 17, color: gInk, height: 1.3)),
              ],
              const SizedBox(height: 18),
              GuardMainButton(
                  label: 'Aceptar',
                  color: color,
                  onTap: () => Navigator.of(ctx).pop()),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Pregunta de sí o no con botones grandes.
Future<bool> askYesNo(BuildContext context, String title,
    {String? sub,
    String yes = 'Sí',
    String no = 'No',
    Color color = gGreen}) async {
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
              Text(title,
                  style: const TextStyle(
                      fontSize: 23, fontWeight: FontWeight.w700, color: gInk)),
              if (sub != null) ...[
                const SizedBox(height: 8),
                Text(sub,
                    style: const TextStyle(
                        fontSize: 17, color: gSoft, height: 1.3)),
              ],
              const SizedBox(height: 18),
              GuardMainButton(
                  label: yes,
                  color: color,
                  onTap: () => Navigator.of(ctx).pop(true)),
              const SizedBox(height: 10),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 58),
                  textStyle: const TextStyle(
                      fontFamily: gFont,
                      fontSize: 18,
                      fontWeight: FontWeight.w600),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16)),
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
  return timeOf(l);
}

String dayHhmm(DateTime d) {
  final l = d.toLocal();
  final now = DateTime.now();
  final today = l.year == now.year && l.month == now.month && l.day == now.day;
  return today
      ? 'hoy ${hhmm(l)}'
      : '${l.day.toString().padLeft(2, '0')}/${l.month.toString().padLeft(2, '0')} ${hhmm(l)}';
}

String sinceText(DateTime d) {
  final m = DateTime.now().difference(d).inMinutes;
  if (m < 1) return 'recién';
  return agoMinutes(m);
}

/// Ingreso / Salida: los dos botones que más usa el guarda. Piezas oscuras con la flecha grande en
/// blanco; se distinguen por la dirección de la flecha y la palabra, no por el color.
class GuardGoButton extends StatelessWidget {
  const GuardGoButton(
      {super.key,
      required this.label,
      required this.icon,
      required this.onTap});
  final String label;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Ink(
            height: 136,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: const Color(0xFF0A0B0D)),
              gradient: const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xFF2B2F36), Color(0xFF15171B)]),
              boxShadow: _cardShadow,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 54, color: Colors.white),
                const SizedBox(height: 8),
                Text(label.toUpperCase(),
                    style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 1.2,
                        color: Colors.white)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Lista de filas dentro de una sola tarjeta blanca (separadas por una línea fina).
class GuardListCard extends StatelessWidget {
  const GuardListCard({super.key, required this.rows});
  final List<GuardRow> rows;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: gLine),
          boxShadow: _cardShadow),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const Divider(height: 1, thickness: 1, color: gLine),
            rows[i],
          ],
        ],
      ),
    );
  }
}

class GuardRow extends StatelessWidget {
  const GuardRow(
      {super.key,
      required this.icon,
      required this.label,
      required this.onTap,
      this.sub});
  final IconData icon;
  final String label;
  final String? sub;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 68),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              GuardIconTile(icon: icon),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(label,
                        style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                            color: gInk)),
                    if (sub != null)
                      Text(sub!,
                          style: const TextStyle(
                              fontSize: 14, color: gSoft, height: 1.25)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, size: 28, color: gSoft),
            ],
          ),
        ),
      ),
    );
  }
}

/// Etiqueta de estado (neutra): "En turno", "Sin iniciar".
class GuardChip extends StatelessWidget {
  const GuardChip({super.key, required this.text, this.on = true});
  final String text;
  final bool on;

  @override
  Widget build(BuildContext context) {
    final c = on ? gInk : gSoft;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration:
          BoxDecoration(color: gTile, borderRadius: BorderRadius.circular(999)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
          const SizedBox(width: 7),
          Text(text,
              style: TextStyle(
                  fontSize: 13, fontWeight: FontWeight.w600, color: c)),
        ],
      ),
    );
  }
}

/// Salió del sitio sin entregar: su turno sigue abierto (regla base 27) y se le dice cómo seguir.
class OpenTurnBanner extends StatelessWidget {
  const OpenTurnBanner({super.key, required this.post});
  final String post;

  @override
  Widget build(BuildContext context) => GuardAlertBanner(
        level: GuardAlertLevel.orange,
        icon: Icons.person_off_rounded,
        title: 'Su turno sigue abierto',
        sub: 'Usted salió de $post sin entregar el puesto y su turno sigue abierto. Si va a seguir ahí, vuelva al sitio y '
            'toque Iniciar turno. Si ya terminó, avise a su supervisor.',
      );
}

/// Quien manda lo pasó a otro puesto de su sitio: uno solo, sin escoger. Sigue aquí hasta que lo reciba.
class PostMovedBanner extends StatelessWidget {
  const PostMovedBanner({super.key, required this.from, required this.to, required this.onMove});
  final String from;
  final Map<String, dynamic> to; // {id, name, orders}
  final void Function(Map<String, dynamic> to) onMove;

  @override
  Widget build(BuildContext context) {
    final name = '${to['name'] ?? 'otro puesto'}';
    return Column(children: [
      GuardAlertBanner(
        level: GuardAlertLevel.orange,
        icon: Icons.swap_horiz_rounded,
        title: 'Su puesto ahora es $name',
        sub: 'Entregue $from y reciba $name.',
      ),
      GuardMainButton(label: 'Cambiar a $name', onTap: () => onMove(to)),
      const SizedBox(height: 12),
    ]);
  }
}

/// Ya no tiene el puesto: la razón de verdad (`guard_duty_ended`), con el puesto y la hora.
class DutyEndedBanner extends StatelessWidget {
  const DutyEndedBanner({super.key, required this.ended});
  final Map<String, dynamic> ended; // {reason, post, at, by}

  /// Otro guarda acaba de recibir su puesto: sigue en su jornada y puede recibir otro.
  static bool canTakeAnother(Map<String, dynamic>? ended) {
    final at = DateTime.tryParse('${ended?['at']}');
    return ended?['reason'] == 'displaced' && at != null && DateTime.now().difference(at) < const Duration(hours: 14);
  }

  @override
  Widget build(BuildContext context) {
    final at = DateTime.tryParse('${ended['at']}')?.toLocal();
    final now = DateTime.now();
    // Puede leerlo en su siguiente turno: si no fue hoy, también va el día.
    final today = at != null && at.year == now.year && at.month == now.month && at.day == now.day;
    final when = at == null ? '' : '${today ? '' : 'el ${at.day}/${at.month} '}a las ${hhmm(at)}';
    final post = 'el puesto ${ended['post'] ?? ''}'.trim();
    final (title, sub) = switch (ended['reason']) {
      'displaced' => (
          'Ya no tiene $post',
          '${ended['by'] ?? 'Otro guarda'} lo recibió $when. '
              '${canTakeAnother(ended) ? 'Reciba otro puesto o llame a su supervisor.' : 'Su turno anterior terminó ahí.'}',
        ),
      'abandoned' => (
          'Su turno anterior se cerró solo',
          'No entregó $post y su teléfono dejó de reportar. Se cerró $when. Si es un error, llame a su supervisor.',
        ),
      _ => (
          'La administración cerró su turno',
          'Dejó de tener $post $when. Si es un error, llame a su supervisor.',
        ),
    };
    return GuardAlertBanner(level: GuardAlertLevel.orange, icon: Icons.person_off_rounded, title: title, sub: sub);
  }
}
