import 'dart:async';

import 'package:flutter/material.dart';

import '../theme.dart';
import '../util/clock.dart';

// "¿Este dato es bueno, y de cuándo?" Dueño único de la respuesta para toda la app (docs/pantallas-y-diseno.md).
//
// La regla: si no se pudo cargar se dice "No se pudo actualizar", con la hora del último dato bueno y un botón para
// reintentar. Nunca se pinta como "todo bien": una lista vacía solo significa "nada pendiente" si [LoadState.good].
//
// Antes cada pantalla guardaba por su lado los datos, "ya cargó" y "falló"; un fallo terminaba en una lista vacía y la
// lista vacía en "Todo atendido".

/// Estado de una carga. Cada pantalla o tarjeta que lee del servidor tiene el suyo y lo cambia dentro de `setState`.
class LoadState {
  DateTime? _at;
  bool _failed = false;

  /// La carga llegó completa.
  void ok({DateTime? now}) {
    _at = now ?? DateTime.now();
    _failed = false;
  }

  /// La carga falló, entera o en parte. Lo que ya se veía se conserva, pero deja de darse por bueno.
  void fail() => _failed = true;

  /// Se cambió de empresa o de sitio: lo cargado ya no corresponde a lo que se está viendo.
  void reset() {
    _at = null;
    _failed = false;
  }

  /// Hora del último dato bueno (null = todavía no hubo ninguno).
  DateTime? get at => _at;
  bool get failed => _failed;

  /// Primera carga todavía en camino.
  bool get waiting => _at == null && !_failed;

  /// Lo único que permite decir "todo en orden", "nada pendiente" o "0".
  bool get good => _at != null && !_failed;
}

/// Le dice a todo lo que está debajo si sus datos son buenos, para no pasarlo de mano en mano.
class LoadScope extends InheritedWidget {
  const LoadScope({super.key, required this.good, required super.child});
  final bool good;

  /// Sin nadie arriba que lo diga, el dato es de quien pinta y responde por él.
  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<LoadScope>()?.good ?? true;

  @override
  bool updateShouldNotify(LoadScope old) => old.good != good;
}

/// Lo que se escribe en lugar de un número que no se pudo confirmar.
const kNoData = '—';

/// Una cuenta: el cero solo se escribe si está confirmado.
String countText(int n, {required bool good}) => n == 0 && !good ? kNoData : '$n';

/// Franja "No se pudo actualizar", con la hora del último dato bueno y Reintentar.
/// [StaleStrip] va de lado a lado arriba de la pantalla; [StaleStrip.card] va dentro de una tarjeta o de una lista.
class StaleStrip extends StatefulWidget {
  const StaleStrip({super.key, required this.since, required this.onRetry, this.what}) : inCard = false;
  const StaleStrip.card({super.key, required this.since, required this.onRetry, this.what}) : inCard = true;

  /// Hora de la última carga buena; null = nunca cargó.
  final DateTime? since;
  final FutureOr<void> Function() onRetry;

  /// Qué parte falló, si no fue todo ("documentos").
  final String? what;
  final bool inCard;

  @override
  State<StaleStrip> createState() => _StaleStripState();
}

class _StaleStripState extends State<StaleStrip> {
  bool _busy = false;

  Future<void> _retry() async {
    setState(() => _busy = true);
    try {
      await widget.onRetry();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String get _text {
    final head = widget.what == null ? 'No se pudo actualizar.' : 'No se pudo actualizar: ${widget.what}.';
    final d = widget.since;
    if (d == null) return '$head Todavía no hay datos: no quiere decir que todo esté bien.';
    final n = DateTime.now();
    final today = d.year == n.year && d.month == n.month && d.day == n.day;
    return '$head Lo que ve es de las ${timeOf(d)}${today ? '' : ' del ${d.day}/${d.month}'}.';
  }

  @override
  Widget build(BuildContext context) {
    final ink = widget.inCard ? AppColors.danger : Colors.white;
    return Material(
      color: widget.inCard ? AppColors.danger.withValues(alpha: 0.08) : AppColors.danger,
      borderRadius: widget.inCard ? BorderRadius.circular(12) : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
        child: Row(children: [
          Icon(Icons.cloud_off_rounded, color: ink, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(_text,
                style: TextStyle(color: ink, fontWeight: FontWeight.w800, fontSize: widget.inCard ? 13 : 14)),
          ),
          TextButton(
            onPressed: _busy ? null : _retry,
            style: TextButton.styleFrom(foregroundColor: ink, disabledForegroundColor: ink.withValues(alpha: 0.7)),
            child: Text(_busy ? 'Actualizando…' : 'Reintentar'),
          ),
        ]),
      ),
    );
  }
}

/// Pantalla completa que todavía no tiene nada que mostrar: cargando, o "No se pudo actualizar" con Reintentar.
class FirstLoad extends StatelessWidget {
  const FirstLoad({super.key, required this.load, required this.onRetry});
  final LoadState load;
  final FutureOr<void> Function() onRetry;

  @override
  Widget build(BuildContext context) => Center(
        child: load.failed
            ? Padding(
                padding: const EdgeInsets.all(16),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: StaleStrip.card(since: load.at, onRetry: onRetry),
                ),
              )
            : const CircularProgressIndicator(color: AppColors.navy),
      );
}

/// Aviso de "nada pendiente" que solo se pinta como bueno si el dato lo es ([LoadScope]).
class AllGood extends StatelessWidget {
  const AllGood(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) =>
      LoadScope.of(context) ? _EmptyNote(Icons.verified_rounded, text) : const NotSure();
}

/// Lo que va en lugar de "no hay nada" cuando no se pudo confirmar.
class NotSure extends StatelessWidget {
  const NotSure({super.key});

  @override
  Widget build(BuildContext context) => const _EmptyNote(
      Icons.cloud_off_rounded, 'No se pudo actualizar. Puede haber algo pendiente que aquí no se ve.');
}

class _EmptyNote extends StatelessWidget {
  const _EmptyNote(this.icon, this.text);
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
        child: Column(children: [
          Icon(icon, size: 40, color: AppColors.line),
          const SizedBox(height: 10),
          Text(text, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.muted)),
        ]),
      );
}

/// Frase corta de "no hay ninguno" dentro de una tarjeta: solo se dice si el dato es bueno; si no, "—".
class NoneText extends StatelessWidget {
  const NoneText(this.text, {super.key, this.style = const TextStyle(color: AppColors.muted), this.textAlign});
  final String text;
  final TextStyle style;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) =>
      Text(LoadScope.of(context) ? text : kNoData, style: style, textAlign: textAlign);
}

/// Pantalla o tarjeta que lee del servidor, con la regla completa: mientras no haya nada, cargando o "No se pudo
/// actualizar"; con datos que no se pudieron renovar, la franja encima y los datos tal como se vieron.
/// Es la forma normal de usar este archivo: [builder] solo se llama cuando ya hubo una carga buena.
class LoadGate extends StatelessWidget {
  const LoadGate({super.key, required this.load, required this.onRetry, required this.builder, this.what}) : inCard = false;

  /// Dentro de una tarjeta, una ventana o una lista (no ocupa toda la pantalla).
  const LoadGate.card({super.key, required this.load, required this.onRetry, required this.builder, this.what})
      : inCard = true;

  final LoadState load;
  final FutureOr<void> Function() onRetry;
  final WidgetBuilder builder;
  final String? what;
  final bool inCard;

  @override
  Widget build(BuildContext context) {
    final never = load.at == null;
    if (!inCard) {
      if (never) return FirstLoad(load: load, onRetry: onRetry);
      return Column(children: [
        if (load.failed) StaleStrip(since: load.at, what: what, onRetry: onRetry),
        Expanded(child: LoadScope(good: load.good, child: Builder(builder: builder))),
      ]);
    }
    if (never && !load.failed) {
      return const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: LinearProgressIndicator());
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      if (load.failed)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: StaleStrip.card(since: load.at, what: what, onRetry: onRetry),
        ),
      if (!never) LoadScope(good: load.good, child: Builder(builder: builder)),
    ]);
  }
}

/// Lo que se edita y se guarda entero (ajustes, puntos, horarios): sin un dato bueno no se toca, porque guardar
/// escribiría encima de lo que hay de verdad. La franja de arriba dice por qué está apagado.
class EditLock extends StatelessWidget {
  const EditLock({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final locked = !LoadScope.of(context);
    return ExcludeFocus(
      excluding: locked,
      child: AbsorbPointer(absorbing: locked, child: Opacity(opacity: locked ? 0.55 : 1, child: child)),
    );
  }
}

/// Resultado de una parte que puede fallar sin tumbar a las demás ([loadPart]).
class PartResult<T> {
  const PartResult.ok(T value)
      : ok = true,
        _value = value;
  const PartResult.failed()
      : ok = false,
        _value = null;
  final bool ok;
  final T? _value;

  /// El dato nuevo o, si no llegó, el último que se vio: un fallo nunca borra lo que ya se sabía.
  T or(T last) => ok ? _value as T : last;

  void mark(LoadState s) => ok ? s.ok() : s.fail();
}

/// Cuánto se espera el enlace de una foto. El depósito no pasa por el límite de las consultas (`TimedClient`), así que sin esto
/// una foto que no contesta no fallaría nunca.
const kPhotoLinkWait = Duration(seconds: 10);

/// Cuánto vale un enlace de foto, y cada cuánto se pide otro para que no venza con la pantalla abierta.
const kPhotoLinkLife = Duration(hours: 1);
const kPhotoLinkRenew = Duration(minutes: 50);

/// Carga una parte aparte: si falla lo dice en el resultado, en lugar de volverse una lista vacía o un "no hay".
Future<PartResult<T>> loadPart<T>(Future<T> f) =>
    f.then<PartResult<T>>(PartResult<T>.ok, onError: (Object _) => PartResult<T>.failed());
