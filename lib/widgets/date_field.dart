import 'package:flutter/material.dart';

import 'formatters.dart';

/// Campo de fecha dd/mm/aaaa: se escribe con el teclado numérico (no deja poner un mes 94)
/// o se elige en el calendario con el ícono. Avisa en cuanto la fecha está completa
/// si no existe (por ejemplo 31/02/2027), sin esperar a "Guardar".
class DateField extends StatefulWidget {
  const DateField({
    super.key,
    required this.controller,
    required this.label,
    this.errorText,
    this.enabled = true,
    this.firstYear = 1920,
    this.lastYear = 2100,
    this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final String? errorText;
  final bool enabled;
  final int firstYear;
  final int lastYear;
  final VoidCallback? onChanged;

  @override
  State<DateField> createState() => _DateFieldState();
}

/// dd/mm/aaaa → fecha, o null si no existe.
DateTime? _parse(String s) {
  final m = RegExp(r'^(\d{2})/(\d{2})/(\d{4})$').firstMatch(s.trim());
  if (m == null) return null;
  final d = int.parse(m.group(1)!), mo = int.parse(m.group(2)!), y = int.parse(m.group(3)!);
  final dt = DateTime(y, mo, d);
  return (dt.year == y && dt.month == mo && dt.day == d) ? dt : null;
}

String _two(int n) => n.toString().padLeft(2, '0');

class _DateFieldState extends State<DateField> {
  String? _live;

  void _check() {
    final t = widget.controller.text;
    String? e;
    if (t.length == 10) {
      final d = _parse(t);
      if (d == null) {
        e = 'Esa fecha no existe.';
      } else if (d.year < widget.firstYear || d.year > widget.lastYear) {
        e = 'El año debe estar entre ${widget.firstYear} y ${widget.lastYear}.';
      }
    }
    if (e != _live) setState(() => _live = e);
    widget.onChanged?.call();
  }

  Future<void> _pick() async {
    final now = DateTime.now();
    final first = DateTime(widget.firstYear);
    final last = DateTime(widget.lastYear, 12, 31);
    var initial = _parse(widget.controller.text) ?? now;
    if (initial.isBefore(first)) initial = first;
    if (initial.isAfter(last)) initial = last;
    final d = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: last,
      helpText: widget.label.replaceAll(' *', ''),
      cancelText: 'Cancelar',
      confirmText: 'Listo',
      fieldLabelText: 'dd/mm/aaaa',
      fieldHintText: 'dd/mm/aaaa',
      errorFormatText: 'Use dd/mm/aaaa',
      errorInvalidText: 'Fecha fuera de rango',
    );
    if (d == null || !mounted) return;
    widget.controller.text = '${_two(d.day)}/${_two(d.month)}/${d.year}';
    _check();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: widget.controller,
        enabled: widget.enabled,
        keyboardType: TextInputType.number,
        inputFormatters: [DateTextFormatter()],
        onChanged: (_) => _check(),
        decoration: InputDecoration(
          labelText: widget.label,
          hintText: 'dd/mm/aaaa',
          errorText: _live ?? widget.errorText,
          suffixIcon: IconButton(
            tooltip: 'Elegir en el calendario',
            icon: const Icon(Icons.calendar_month_rounded),
            onPressed: widget.enabled ? _pick : null,
          ),
        ),
      ),
    );
  }
}
