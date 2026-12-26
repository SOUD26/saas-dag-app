import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/supervisor/site_board.dart';

/// Todos los casos del segundo renglón de la tarjeta de un sitio sin nadie en turno. `punctuality` habla de un solo
/// turno (el último que empezó): con varios puestos nunca se afirma nada del sitio entero a partir de él.
void main() {
  String text(int posts, String? status, {int red = 0}) => SiteLevels.emptyPost({
        'posts': posts,
        'pending_red': red,
        'punctuality': status == null ? null : {'status': status},
      });
  const rest = [null, 'missing', 'late', 'late_seen', 'waiting', 'closed', 'clock', 'on_time'];

  test('un puesto', () {
    for (final red in [0, 1]) {
      expect(text(1, 'covered_way', red: red), 'El sitio está sin guarda ahora. Alguien ya va en camino: si tarda, llámelo.');
      for (final s in rest) {
        expect(text(1, s, red: red), 'El sitio está sin guarda ahora. Revise sus turnos y llame a quien debía estar.');
      }
    }
    expect(text(1, 'covered'), 'El puesto está cubierto, sin guarda de turno propio.');
    expect(text(1, 'covered', red: 1), 'El puesto figura cubierto, pero hay alertas rojas: abra el sitio y revíselas.');
  });

  test('varios puestos', () {
    for (final red in [0, 1]) {
      expect(text(2, 'covered', red: red),
          'Un puesto figura cubierto, sin guarda de turno propio: abra el sitio y revise los demás.');
      expect(text(2, 'covered_way', red: red),
          'El sitio está sin guarda ahora. Alguien va en camino a un puesto: abra el sitio y revise los demás.');
      for (final s in rest) {
        expect(text(2, s, red: red),
            'El sitio está sin guarda ahora. Abra el sitio, revise cada puesto y llame a quien debía estar.');
      }
    }
  });
}
