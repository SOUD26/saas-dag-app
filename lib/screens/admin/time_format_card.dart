import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../../util/clock.dart';
import 'admin_ui.dart' show Panel, toast;

/// Formato de hora de la empresa (12 h o 24 h), en el panel del administrador.
/// Lo ven todos los roles de la empresa: la hora se escribe igual en alertas, turnos y bitácora.
/// Solo cambia cómo se muestra; lo guardado no se toca. Guarda con `set_time_format`.
class TimeFormatCard extends StatefulWidget {
  const TimeFormatCard({super.key, required this.companyId, this.onChanged, @visibleForTesting this.initialFormat});
  final String? companyId;

  /// Solo para pruebas de diseño: evita leer del servidor.
  final String? initialFormat;

  /// Para que el panel se vuelva a dibujar con el formato nuevo.
  final VoidCallback? onChanged;

  @override
  State<TimeFormatCard> createState() => _TimeFormatCardState();
}

class _TimeFormatCardState extends State<TimeFormatCard> {
  String? _format; // '12h' | '24h'
  bool _failed = false; // no se pudo leer: NO se dibuja como si fuera 12 h
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _format = widget.initialFormat;
    if (_format == null) _load();
  }

  Future<void> _load() async {
    final cid = widget.companyId;
    if (cid == null) return;
    try {
      final c = await supabase.from('companies').select('time_format').eq('id', cid).single();
      if (!mounted) return;
      setState(() {
        _format = (c['time_format'] as String?) == '24h' ? '24h' : '12h';
        _failed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _save(String format) async {
    if (_busy || format == _format) return;
    setState(() => _busy = true);
    try {
      await supabase.rpc('set_time_format', params: {'p_company': widget.companyId, 'p_format': format});
      Clock.setFromDb(format);
      if (!mounted) return;
      setState(() => _format = format);
      toast(context, format == '24h' ? 'Las horas se verán en 24 horas' : 'Las horas se verán en 12 horas');
      widget.onChanged?.call();
    } on PostgrestException catch (e) {
      if (mounted) toast(context, e.code == '42501' ? 'No tienes permiso para hacer esto.' : e.message);
    } catch (_) {
      if (mounted) toast(context, 'No se guardó. Revisa tu conexión.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.companyId == null) return const SizedBox.shrink();
    final f = _format;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Row(children: [
            Icon(Icons.schedule_rounded, color: AppColors.navy),
            SizedBox(width: 8),
            Expanded(child: Text('Formato de hora', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
          ]),
          const SizedBox(height: 4),
          const Text('Así ven la hora todos en tu empresa: administración, supervisores, guardas, monitoreo y clientes.',
              style: TextStyle(color: AppColors.muted, fontSize: 13)),
          const SizedBox(height: 10),
          if (f == null && _failed)
            Row(children: [
              const Expanded(
                  child: Text('No se pudo leer el formato de hora. Revisa tu conexión.',
                      style: TextStyle(color: AppColors.muted))),
              TextButton(onPressed: _load, child: const Text('Reintentar')),
            ])
          else if (f == null)
            const LinearProgressIndicator()
          else
            Wrap(spacing: 8, runSpacing: 8, children: [
              ChoiceChip(
                label: const Text('12 horas · 3:05 PM'),
                selected: f == '12h',
                onSelected: _busy ? null : (_) => _save('12h'),
              ),
              ChoiceChip(
                label: const Text('24 horas · 15:05'),
                selected: f == '24h',
                onSelected: _busy ? null : (_) => _save('24h'),
              ),
            ]),
        ]),
      ),
    );
  }
}
