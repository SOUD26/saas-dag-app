import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestFilterBuilder;

import 'admin_data.dart';

/// Única dueña de la pregunta "¿este turno es de hoy en adelante o ya es de días pasados?" en el panel del
/// administrador (docs/disenos/turnos-que-siguen-tras-medianoche.md).
///
/// **Es de hoy en adelante si termina después de las 00:00 de hoy**, sin importar cuándo empezó: el turno de noche
/// sigue en la lista mientras el guarda trabaja. La consulta y la lista usan la misma comparación, una al lado de
/// la otra; nadie más compara la hora de un turno con el día.
class ShiftDay {
  const ShiftDay(this.dayStart);

  /// El día de hoy en Guatemala.
  factory ShiftDay.today() => ShiftDay(todayStartUtc());

  /// Las 00:00 de ese día, en UTC.
  final DateTime dayStart;

  /// La base no guarda un turno más largo (`private.shift_fits`, regla base 1). Con esto las consultas acotan también la hora de inicio,
  /// que es la que tiene índice, sin dejar fuera ninguno.
  static const maxShift = Duration(days: 31);

  /// De hoy en adelante, ya cargado.
  bool isFromToday(AShift x) => x.endsAt.isAfter(dayStart);

  /// De hoy en adelante, en la consulta.
  PostgrestFilterBuilder<T> onlyFromToday<T>(PostgrestFilterBuilder<T> q) =>
      q.gt('ends_at', dayStart.toIso8601String()).gte('starts_at', dayStart.subtract(maxShift).toIso8601String());

  /// De días pasados, en la consulta: los que terminaron en los últimos [days] días.
  PostgrestFilterBuilder<T> onlyPast<T>(PostgrestFilterBuilder<T> q, {required int days}) {
    final since = dayStart.subtract(Duration(days: days));
    return q
        .lte('ends_at', dayStart.toIso8601String())
        .gt('ends_at', since.toIso8601String())
        .gte('starts_at', since.subtract(maxShift).toIso8601String())
        .lt('starts_at', dayStart.toIso8601String());
  }

  /// Empezó un día anterior (en "Hoy y próximos" van primero y dicen sus dos días).
  bool startedEarlier(AShift x) => x.startsAt.isBefore(dayStart);
}
