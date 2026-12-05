import 'package:flutter/services.dart';

String _digits(String s) => s.replaceAll(RegExp(r'[^0-9]'), '');

/// Escribe "15031990" y queda "15/03/1990".
/// No deja escribir una fecha imposible: día 01–31, mes 01–12, año 19xx–21xx.
/// Si escribe 4–9 como primer dígito del día (o 2–9 en el mes) pone el 0 delante.
class DateTextFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final out = <int>[];
    for (final ch in _digits(newValue.text).split('')) {
      if (ch.isEmpty || out.length >= 8) break;
      final v = int.parse(ch);
      switch (out.length) {
        case 0: // decena del día
          if (v > 3) {
            out.addAll([0, v]);
          } else {
            out.add(v);
          }
        case 1: // unidad del día
          final t = out[0];
          if ((t == 0 && v == 0) || (t == 3 && v > 1)) continue;
          out.add(v);
        case 2: // decena del mes
          if (v > 1) {
            out.addAll([0, v]);
          } else {
            out.add(v);
          }
        case 3: // unidad del mes
          final t = out[2];
          if ((t == 0 && v == 0) || (t == 1 && v > 2)) continue;
          out.add(v);
        case 4: // primer dígito del año
          if (v < 1 || v > 2) continue;
          out.add(v);
        case 5:
          if ((out[4] == 1 && v != 9) || (out[4] == 2 && v > 1)) continue;
          out.add(v);
        default:
          out.add(v);
      }
    }
    final b = StringBuffer();
    for (var i = 0; i < out.length && i < 8; i++) {
      if (i == 2 || i == 4) b.write('/');
      b.write(out[i]);
    }
    final t = b.toString();
    return TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
  }
}

/// DPI como viene en la tarjeta: "1234 56789 0101".
class DpiTextFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final digits = _digits(newValue.text);
    final b = StringBuffer();
    for (var i = 0; i < digits.length && i < 13; i++) {
      if (i == 4 || i == 9) b.write(' ');
      b.write(digits[i]);
    }
    final t = b.toString();
    return TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
  }
}
