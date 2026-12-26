import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../admin/admin_ui.dart' show toast;
import 'site_data.dart' show surveyQuestions, surveyAnswered, surveyValueText;
import '../../util/clock.dart';
import '../../util/server_error.dart';

/// Levantamiento de seguridad de un sitio, en su propia pantalla. Lo llenan el supervisor
/// (en el lugar) o el admin, también en un sitio ya aprobado (`save_site_survey`).
/// Devuelve true si se guardó.
Future<bool?> openSiteSurvey(BuildContext context,
    {required String siteId, required String siteName, required Map<String, dynamic> survey}) {
  return Navigator.of(context).push<bool>(MaterialPageRoute(
    builder: (_) => _SiteSurveyPage(siteId: siteId, siteName: siteName, initial: survey),
  ));
}

class _SiteSurveyPage extends StatefulWidget {
  const _SiteSurveyPage({required this.siteId, required this.siteName, required this.initial});
  final String siteId;
  final String siteName;
  final Map<String, dynamic> initial;

  @override
  State<_SiteSurveyPage> createState() => _SiteSurveyPageState();
}

class _SiteSurveyPageState extends State<_SiteSurveyPage> {
  late final Map<String, dynamic> _a = {...widget.initial};
  final Map<String, TextEditingController> _ctl = {};
  bool _busy = false;

  TextEditingController _c(String k) =>
      _ctl.putIfAbsent(k, () => TextEditingController(text: surveyValueText(_a[k])));

  List<String> _multi(String k) {
    final v = _a[k];
    return v is List ? [for (final x in v) x.toString()] : <String>[];
  }

  @override
  void dispose() {
    for (final c in _ctl.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      await supabase.rpc('save_site_survey', params: {'p_site': widget.siteId, 'p_survey': _a});
      if (!mounted) return;
      toast(context, 'Levantamiento guardado');
      Navigator.pop(context, true);
    } on PostgrestException catch (e) {
      if (mounted) toast(context, serverText(e, 'No se guardó. Intente de nuevo; si sigue igual, avise a quien le creó la cuenta.'));
    } catch (_) {
      if (mounted) toast(context, 'No se guardó. Revise su conexión.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static final _hoursRe = RegExp(r'^(\d{2}:\d{2}) a (\d{2}:\d{2})$');

  Future<void> _pickHour(bool from) async {
    final cur = _hoursRe.firstMatch((_a['horario'] as String?) ?? '');
    final txt = cur == null ? (from ? '07:00' : '18:00') : cur.group(from ? 1 : 2)!;
    final parts = txt.split(':');
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1])),
      helpText: from ? 'Abre a las' : 'Cierra a las',
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: Clock.use24h),
        child: child!,
      ),
    );
    if (t == null) return;
    final v = Clock.store(t.hour, t.minute);
    setState(() {
      final a = cur?.group(1) ?? '07:00';
      final b = cur?.group(2) ?? '18:00';
      _a['horario'] = from ? '$v a $b' : '$a a $v';
    });
  }

  /// Horario del cliente: "24 horas" o "07:00 a 18:00" (con selector de hora).
  Widget _hoursField() {
    final v = (_a['horario'] as String?) ?? '';
    final m = _hoursRe.firstMatch(v);
    final legacy = v.isNotEmpty && v != '24 horas' && m == null;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 6, runSpacing: 6, children: [
        ChoiceChip(
          label: const Text('24 horas'),
          selected: v == '24 horas',
          onSelected: (on) => setState(() => on ? _a['horario'] = '24 horas' : _a.remove('horario')),
        ),
        ChoiceChip(
          label: const Text('Horario fijo'),
          selected: m != null,
          onSelected: (on) => setState(() => on ? _a['horario'] = '07:00 a 18:00' : _a.remove('horario')),
        ),
      ]),
      if (m != null) ...[
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => _pickHour(true),
              icon: const Icon(Icons.schedule_rounded),
              label: Text('Abre ${fmtTimeText(m.group(1))}'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => _pickHour(false),
              icon: const Icon(Icons.schedule_rounded),
              label: Text('Cierra ${fmtTimeText(m.group(2))}'),
            ),
          ),
        ]),
      ],
      if (legacy)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text('Respuesta anterior: "$v". Elija una opción para reemplazarla.',
              style: const TextStyle(color: AppColors.muted, fontSize: 13)),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final n = surveyAnswered(_a);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Levantamiento de seguridad'),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton(
            onPressed: _busy ? null : _save,
            child: Text(_busy ? 'Guardando…' : 'Guardar ($n de ${surveyQuestions.length})'),
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          Text(widget.siteName, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const Text('Ayuda a decidir guardas, armas y rondas, y prepara al descansero que no conoce el sitio. '
              'Puede guardar a medias y seguir después.',
              style: TextStyle(color: AppColors.muted)),
          const SizedBox(height: 16),
          for (final q in surveyQuestions)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(q.label, style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                if (q.key == 'horario')
                  _hoursField()
                else if (q.isText)
                  TextField(
                    controller: _c(q.key),
                    textCapitalization: TextCapitalization.sentences,
                    minLines: q.key == 'observaciones' ? 2 : 1,
                    maxLines: q.key == 'observaciones' ? 6 : 2,
                    onChanged: (v) => setState(() => _a[q.key] = v),
                  )
                else
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final o in q.options)
                      q.multi
                          ? FilterChip(
                              label: Text(o),
                              selected: _multi(q.key).contains(o),
                              onSelected: (on) => setState(() {
                                final l = _multi(q.key);
                                on ? l.add(o) : l.remove(o);
                                _a[q.key] = l;
                              }),
                            )
                          : ChoiceChip(
                              label: Text(o),
                              selected: _a[q.key] == o,
                              onSelected: (on) => setState(() => on ? _a[q.key] = o : _a.remove(q.key)),
                            ),
                  ]),
              ]),
            ),
        ],
      ),
    );
  }
}
