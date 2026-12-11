import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/widgets/phone.dart';

void main() {
  const gt = PhoneRules('502', 8);
  test('el número local se guarda con el código del país', () {
    expect(gt.store('5555-1234'), '+50255551234');
    expect(gt.store('   '), isNull);
    expect(gt.store('+506 8888 1234'), '+50688881234');
  });
  test('al editar se quita el código de este país y los viejos quedan igual', () {
    expect(gt.edit('+50255551234'), '55551234');
    expect(gt.edit('55551234'), '55551234');
    expect(gt.edit(null), '');
    expect(gt.edit('+50688881234'), '+50688881234');
  });
  test('valida el largo local y el internacional', () {
    expect(gt.check('55551234'), isNull);
    expect(gt.check('5555123'), isNotNull);
    expect(gt.check(''), isNull);
    expect(gt.check('', required: true), isNotNull);
    expect(gt.check('+506 8888 1234'), isNull);
    expect(gt.check('+50'), isNotNull);
  });
  test('el detalle muestra el código', () {
    expect(gt.show('+50255551234'), '+502 5555 1234');
    expect(gt.show('55551234'), '+502 5555 1234');
    expect(gt.show(null), '');
  });
  test('para WhatsApp siempre sale con código', () {
    expect(gt.dialable('55551234'), '50255551234');
    expect(gt.dialable('+50255551234'), '50255551234');
    expect(gt.dialable('+506 8888 1234'), '50688881234');
  });
}
