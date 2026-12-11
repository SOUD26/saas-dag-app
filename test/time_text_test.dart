import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/util/time_text.dart';

void main() {
  test('hace cuánto: nunca minutos para más de una hora', () {
    expect(agoMinutes(0), 'hace un momento');
    expect(agoMinutes(5), 'hace 5 min');
    expect(agoMinutes(60), 'hace 1 hora');
    expect(agoMinutes(1298), 'hace 21 horas');
    expect(agoMinutes(1440), 'hace 1 día');
    expect(agoMinutes(7200), 'hace 5 días');
    expect(agoMinutes(null), '');
  });

  test('plural de casas y nombre de fase sin repetir', () {
    expect(casasText(1), '1 casa');
    expect(casasText(3), '3 casas');
    expect(areaTitle('Fase', 'Fase A'), 'Fase A');
    expect(areaTitle('Torre', 'B'), 'Torre B');
  });
}
