// Licencia de operación de la empresa (DIGESSP): estado, documento escaneado, renovación y "Posponer" el aviso.
// La usan el súper admin (ficha de la empresa) y el administrador de la empresa (desde Documentos).
// Lo que se puede hacer lo decide la base de datos (documents, storage y snooze_document_alert).
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FileOptions, PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../../util/saves.dart';
import '../../util/orden.dart';
import '../../widgets/load_state.dart';
import '../../widgets/date_field.dart';
import 'admin_ui.dart';
import 'staff_file.dart' show daysFromToday, fmtDate, isoDate, parseDmy, parseIsoDate, todayDate;

Future<void> openCompanyLicense(BuildContext context, {required String companyId, String typeKey = 'digessp_license'}) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute(builder: (_) => CompanyLicensePage(companyId: companyId, typeKey: typeKey)),
  );
}

class CompanyLicensePage extends StatefulWidget {
  const CompanyLicensePage({super.key, required this.companyId, this.typeKey = 'digessp_license'});
  final String companyId;
  final String typeKey;

  @override
  State<CompanyLicensePage> createState() => _CompanyLicensePageState();
}

class _CompanyLicensePageState extends State<CompanyLicensePage> {
  Map<String, dynamic>? _type;
  Map<String, dynamic>? _doc;
  List<Map<String, dynamic>> _snoozes = const [];
  final LoadState _state = LoadState();
  bool _busy = false;
  bool _registering = false;
  final _number = TextEditingController();
  final _expires = TextEditingController();
  String? _formError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _number.dispose();
    _expires.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final type = await supabase
          .from('document_types')
          .select('id, name')
          .eq('company_id', widget.companyId)
          .eq('key', widget.typeKey)
          .single();
      final docs = await supabase
          .from('documents')
          .select('id, number, issued_on, expires_on, file_path')
          .eq('company_id', widget.companyId)
          .eq('type_id', type['id'] as String)
          .isFilter('profile_id', null)
          .isFilter('client_id', null)
          .primeroLoMasNuevo('expires_on')
          .limit(1);
      final snoozes = await supabase
          .from('document_snoozes')
          .select('kind, days, until, note, created_at, profiles(full_name)')
          .eq('company_id', widget.companyId)
          .eq('type_id', type['id'] as String)
          .primeroLoMasNuevo('created_at')
          .limit(20);
      if (!mounted) return;
      setState(() {
        _type = type;
        _doc = docs.isEmpty ? null : docs.first;
        _snoozes = [for (final s in snoozes) Map<String, dynamic>.from(s as Map)];
        _state.ok();
      });
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  DateTime? get _expiry => parseIsoDate(_doc?['expires_on']);

  String _err(Object e) => e is PostgrestException && (e.code == '22023' || e.code == '42501')
      ? e.message
      : 'No se pudo guardar. Revise la conexión e intente de nuevo.';

  Future<void> _saveLicense() async {
    final exp = parseDmy(_expires.text);
    if (_number.text.trim().isEmpty || exp == null) {
      setState(() => _formError = 'Escriba el número de la licencia y su fecha de vencimiento.');
      return;
    }
    setState(() {
      _busy = true;
      _formError = null;
    });
    try {
      // Renovar = documento nuevo; el anterior queda en el historial.
      await supabase.from('documents').insert({
        'company_id': widget.companyId,
        'type_id': _type!['id'],
        'number': _number.text.trim(),
        'expires_on': isoDate(exp),
      });
      _number.clear();
      _expires.clear();
      _registering = false;
      await _load();
      if (mounted) toast(context, 'Licencia guardada.');
    } catch (e) {
      if (mounted) setState(() => _formError = _err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _upload() async {
    final doc = _doc;
    if (doc == null) return;
    setState(() => _busy = true);
    try {
      final x = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 2200, maxHeight: 2200, imageQuality: 85);
      if (x == null) return;
      final bytes = await x.readAsBytes();
      final name = x.name.toLowerCase();
      final ext = name.endsWith('.png') ? 'png' : (name.endsWith('.webp') ? 'webp' : 'jpg');
      final path = '${widget.companyId}/${doc['id']}/${DateTime.now().millisecondsSinceEpoch}.$ext';
      // Archivo y registro son un solo guardado para quien lo escucha.
      await Saves.group(() async {
        await supabase.storage.from('documents').uploadBinary(
              path,
              bytes,
              fileOptions: FileOptions(contentType: ext == 'png' ? 'image/png' : (ext == 'webp' ? 'image/webp' : 'image/jpeg')),
            );
        await supabase.from('documents').update({'file_path': path}).eq('id', doc['id'] as String);
      });
      final old = doc['file_path'] as String?;
      if (old != null && old != path) {
        try {
          await supabase.storage.from('documents').remove([old]);
        } catch (_) {
          // El archivo viejo se queda: no es grave.
        }
      }
      await _load();
      if (mounted) toast(context, 'Documento guardado.');
    } catch (_) {
      if (mounted) toast(context, 'No se pudo subir el documento (foto o imagen, máximo 10 MB).');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _view() async {
    final path = _doc?['file_path'] as String?;
    if (path == null) return;
    try {
      final url = await supabase.storage.from('documents').createSignedUrl(path, 600);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => Dialog(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Flexible(child: InteractiveViewer(child: Image.network(url, fit: BoxFit.contain))),
            Padding(
              padding: const EdgeInsets.all(8),
              child: TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cerrar')),
            ),
          ]),
        ),
      );
    } catch (_) {
      if (mounted) toast(context, 'No se pudo abrir el documento.');
    }
  }

  Future<void> _snooze({bool noRenew = false}) async {
    var days = 30;
    final note = TextEditingController();
    String? error;
    final done = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(noRenew ? 'Decidir no renovar' : 'Posponer el aviso'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                noRenew
                    ? 'El aviso se cierra y la licencia sigue figurando como vencida. Si más adelante registra una renovación, vuelve a avisar.'
                    : (daysFromToday(_expiry!) > 0
                        ? 'El aviso no se borra: se esconde y vuelve solo al terminar el aplazo, o una semana antes del vencimiento si el aplazo pasaría de ahí.'
                        : 'La licencia sigue figurando como vencida; solo se esconde el aviso hasta que termine el aplazo.'),
                style: const TextStyle(color: AppColors.muted),
              ),
              const SizedBox(height: 12),
              if (!noRenew) SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 30, label: Text('30 días')),
                  ButtonSegment(value: 60, label: Text('60 días')),
                  ButtonSegment(value: 90, label: Text('90 días')),
                ],
                selected: {days},
                onSelectionChanged: (v) => setD(() => days = v.first),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: note,
                maxLines: 3,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: noRenew ? 'Por qué no se renueva *' : 'Por qué se pospone *',
                  hintText: 'Ej. La renovación está en trámite en DIGESSP',
                  errorText: error,
                ),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
            FilledButton(
              onPressed: () async {
                if (note.text.trim().length < 5) {
                  setD(() => error = 'Escriba el motivo (mínimo 5 letras).');
                  return;
                }
                try {
                  final r = await supabase.rpc('snooze_document_alert', params: {
                    'p_company': widget.companyId,
                    'p_type': _type!['id'],
                    'p_days': noRenew ? null : days,
                    'p_note': note.text.trim(),
                    'p_kind': noRenew ? 'no_renew' : 'snooze',
                  });
                  final until = parseIsoDate(r);
                  final asked = todayDate().add(Duration(days: days));
                  final adjusted = !noRenew && until != null && until.isBefore(asked);
                  if (ctx.mounted) {
                    Navigator.pop(
                      ctx,
                      noRenew
                          ? 'no renovar'
                          : (adjusted
                              ? 'ajustado a ${fmtDate(until)}: una semana antes del vencimiento'
                              : 'hasta ${fmtDate(until!)}'),
                    );
                  }
                } catch (e) {
                  setD(() => error = _err(e));
                }
              },
              child: const Text('Posponer'),
            ),
          ],
        ),
      ),
    );
    note.dispose();
    if (done == null) return;
    await _load();
    if (mounted) {
      toast(context, done == 'no renovar' ? 'Listo: se decidió no renovar y el aviso se cerró.' : 'Aviso pospuesto $done.');
    }
  }

  Widget _status() {
    final exp = _expiry;
    if (_doc == null) {
      return const Text('Licencia sin registrar.', style: TextStyle(color: AppColors.danger, fontWeight: FontWeight.w700));
    }
    if (exp == null) return const Text('Sin fecha de vencimiento.');
    final n = daysFromToday(exp);
    final color = n < 0 ? AppColors.danger : (n <= 60 ? kWarn : kOk);
    final text = n < 0
        ? 'Vencida desde ${fmtDate(exp)}'
        : (n == 0 ? 'Vence hoy (${fmtDate(exp)})' : 'Vigente hasta ${fmtDate(exp)}${n <= 60 ? ' (vence en $n días)' : ''}');
    return Text(text, style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 16));
  }

  Widget _registerForm() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(controller: _number, decoration: const InputDecoration(labelText: 'Número o resolución *')),
        const SizedBox(height: 12),
        DateField(controller: _expires, label: 'Vence *', firstYear: 2020, lastYear: 2100),
        if (_formError != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_formError!, style: const TextStyle(color: AppColors.danger)),
          ),
        const SizedBox(height: 8),
        FilledButton(onPressed: _busy ? null : _saveLicense, child: const Text('Guardar licencia')),
      ]);

  @override
  Widget build(BuildContext context) {
    final exp = _expiry;
    final expired = exp != null && daysFromToday(exp) < 0;
    final canSnooze = _doc != null && exp != null && (expired || daysFromToday(exp) > 7);
    return Scaffold(
      appBar: AppBar(title: Text((_type?['name'] as String?) ?? 'Licencia de operación')),
      body: LoadGate(
          load: _state,
          onRetry: _load,
          builder: (_) => AdminPage(
                  onRefresh: _load,
                  children: [
                    EditLock(child: Panel(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        _status(),
                        if (_doc?['number'] != null)
                          Text('Número: ${_doc!['number']}', style: const TextStyle(color: AppColors.muted)),
                        const SizedBox(height: 10),
                        if (_doc != null) ...[
                          Text(
                            _doc!['file_path'] == null ? 'Documento escaneado: falta subirlo.' : 'Documento escaneado: subido.',
                            style: TextStyle(color: _doc!['file_path'] == null ? kWarn : AppColors.muted),
                          ),
                          const SizedBox(height: 8),
                          Wrap(spacing: 8, runSpacing: 4, children: [
                            OutlinedButton.icon(
                              onPressed: _busy ? null : _upload,
                              icon: const Icon(Icons.upload_file_rounded),
                              label: Text(_doc!['file_path'] == null ? 'Subir documento' : 'Cambiar documento'),
                            ),
                            if (_doc!['file_path'] != null)
                              OutlinedButton.icon(
                                onPressed: _busy ? null : _view,
                                icon: const Icon(Icons.visibility_rounded),
                                label: const Text('Ver documento'),
                              ),
                            if (canSnooze)
                              OutlinedButton.icon(
                                onPressed: _busy ? null : _snooze,
                                icon: const Icon(Icons.snooze_rounded),
                                label: const Text('Posponer aviso'),
                              ),
                          ]),
                          if (expired)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: OutlinedButton.icon(
                                onPressed: _busy ? null : () => _snooze(noRenew: true),
                                icon: const Icon(Icons.block_rounded),
                                label: const Text('No renovar'),
                              ),
                            ),
                          if (!canSnooze)
                            const Padding(
                              padding: EdgeInsets.only(top: 6),
                              child: Text('Vence en una semana o menos: renuévela; el aviso ya no se pospone.',
                                  style: TextStyle(color: AppColors.muted, fontSize: 12)),
                            ),
                        ],
                      ]),
                    )),
                    const SectionHead('Registrar o renovar'),
                    EditLock(child: Panel(
                      child: (_doc == null || _registering)
                          ? _registerForm()
                          : Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton(
                                onPressed: () => setState(() => _registering = true),
                                child: const Text('Registrar renovación (licencia nueva)'),
                              ),
                            ),
                    )),
                    if (_snoozes.isNotEmpty) ...[
                      const SectionHead('Avisos pospuestos'),
                      for (final s in _snoozes)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Panel(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(s['kind'] == 'no_renew' ? 'Se decidió no renovar' : '${s['days']} días · hasta ${fmtDate(parseIsoDate(s['until'])!)}',
                                  style: const TextStyle(fontWeight: FontWeight.w700)),
                              Text('${s['note']}'),
                              Text(
                                '${(s['profiles'] as Map?)?['full_name'] ?? ''} · ${fmtDate(DateTime.parse(s['created_at'] as String).toLocal())}',
                                style: const TextStyle(color: AppColors.muted, fontSize: 12),
                              ),
                            ]),
                          ),
                        ),
                    ],
                  ],
                )),
    );
  }
}
