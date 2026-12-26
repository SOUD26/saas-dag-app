// Pedir foto a un guarda elegido (diseño "Diseños de Sitios", aprobado por Isaac 2026-12-12).
// Piden: administrador, supervisor, monitoreo y la cuenta del cliente, cada uno en los sitios que ve.
// El servidor decide quién puede y a quién le llega (`photo_request_form`, `photo_request`); aquí solo se
// muestra la ventana. El tiempo para responder (1 a 30 min) lo elige el personal; el cliente usa el del sitio.
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import '../admin/admin_ui.dart' show Panel, Pill, toast, kOk;
import 'site_data.dart' show EditContact, kOrange;
import '../../util/clock.dart';
import '../../util/server_error.dart';

class PhotoAskGuard {
  const PhotoAskGuard({required this.id, required this.name, this.post, this.ready = true});
  final String id;
  final String name;
  final String? post;
  final bool ready; // false = tiene turno pero aún no recibe puesto ("sin llegar")

  String get label => ready ? (post == null ? name : '$name · $post') : '$name · sin llegar';
}

class PhotoAskForm {
  const PhotoAskForm({
    required this.site,
    required this.staff,
    required this.minutes,
    required this.siteMinutes,
    required this.clientLeft,
    required this.guards,
    required this.points,
  });
  final String site;
  final bool staff; // personal (admin, supervisor, monitoreo) o cuenta del cliente
  final int minutes;
  final int siteMinutes;
  final int clientLeft;
  final List<PhotoAskGuard> guards;
  final List<({String id, String name})> points;

  bool get anyReady => guards.any((g) => g.ready);

  factory PhotoAskForm.fromJson(Map<String, dynamic> j) => PhotoAskForm(
        site: '${j['site'] ?? 'Sitio'}',
        staff: j['kind'] == 'staff',
        minutes: (j['minutes'] as num?)?.toInt() ?? 15,
        siteMinutes: (j['site_minutes'] as num?)?.toInt() ?? 15,
        clientLeft: (j['client_left'] as num?)?.toInt() ?? 0,
        guards: [
          for (final g in (j['guards'] as List? ?? const []))
            PhotoAskGuard(
              id: '${(g as Map)['id']}',
              name: '${g['name'] ?? 'Guarda'}',
              post: g['post'] as String?,
              ready: g['ready'] != false,
            ),
        ],
        points: [
          for (final p in (j['points'] as List? ?? const [])) (id: '${(p as Map)['id']}', name: '${p['name']}'),
        ],
      );
}

/// Lo que se manda al servidor: un punto del sitio si el texto es su nombre; si no, texto libre.
/// El nombre del lugar cabe en 80 letras; si se escribió más, el texto completo va como nota.
@visibleForTesting
Map<String, dynamic> photoAskParams({
  required String siteId,
  required String text,
  required List<({String id, String name})> points,
  String? guardId,
  int? minutes,
  String? contactId,
}) {
  final t = text.trim();
  String? point;
  for (final p in points) {
    if (p.name.trim().toLowerCase() == t.toLowerCase()) point = p.id;
  }
  final long = t.length > 80;
  return {
    'p_site': siteId,
    'p_point': point,
    'p_place': point != null ? null : (long ? '${t.substring(0, 77).trimRight()}…' : t),
    'p_contact': contactId,
    'p_note': point == null && long ? t : null,
    'p_guard': guardId,
    'p_minutes': minutes,
  };
}

String photoAskError(Object e) {
  if (e is PostgrestException) {
    if (e.code == '42501') return 'No tiene permiso para pedir fotos en este sitio.';
    return serverText(e, 'No se pudo pedir la foto. Intente de nuevo.');
  }
  return 'No se pudo enviar. Revise su conexión.';
}

/// Abre la ventana "Pedir foto al guarda". Devuelve true si la solicitud salió.
Future<bool> openPhotoRequest(BuildContext context,
    {required String siteId, List<EditContact> contacts = const []}) async {
  PhotoAskForm form;
  try {
    form = PhotoAskForm.fromJson(Map<String, dynamic>.from(
        (await supabase.rpc('photo_request_form', params: {'p_site': siteId})) as Map));
  } catch (e) {
    if (context.mounted) toast(context, photoAskError(e));
    return false;
  }
  if (!context.mounted) return false;
  final sent = await showDialog<bool>(
    context: context,
    builder: (_) => PhotoAskDialog(siteId: siteId, form: form, contacts: contacts),
  );
  if (sent == true && context.mounted) toast(context, 'Solicitud enviada al guarda');
  return sent == true;
}

class PhotoAskDialog extends StatefulWidget {
  const PhotoAskDialog({super.key, required this.siteId, required this.form, this.contacts = const [], this.send});
  final String siteId;
  final PhotoAskForm form;
  final List<EditContact> contacts;

  /// Para pruebas: reemplaza la llamada al servidor.
  final Future<void> Function(Map<String, dynamic> params)? send;

  @override
  State<PhotoAskDialog> createState() => _PhotoAskDialogState();
}

class _PhotoAskDialogState extends State<PhotoAskDialog> {
  final _what = TextEditingController();
  String? _guard; // null = cualquiera del turno
  late int _minutes = widget.form.minutes;
  bool _byClient = false;
  String? _contact;
  bool _busy = false;
  String? _err;

  List<EditContact> get _contacts => [for (final c in widget.contacts) if (c.id != null) c];

  @override
  void initState() {
    super.initState();
    final c = _contacts;
    _contact = c.isEmpty ? null : c.first.id;
  }

  @override
  void dispose() {
    _what.dispose();
    super.dispose();
  }

  /// Por qué no se puede enviar (null = sí se puede).
  String? get _blocked {
    final f = widget.form;
    if (!f.anyReady) return 'Nadie ha recibido puesto en este sitio ahora: la solicitud no tendría a quién llegar.';
    if (!f.staff && f.clientLeft <= 0) return 'Ya usó las solicitudes de hoy en este sitio. Mañana se renuevan.';
    return null;
  }

  Future<void> _send() async {
    final text = _what.text.trim();
    if (text.length < 2) {
      setState(() => _err = 'Escriba qué debe fotografiar.');
      return;
    }
    final params = photoAskParams(
      siteId: widget.siteId,
      text: text,
      points: widget.form.points,
      guardId: _guard,
      minutes: widget.form.staff ? _minutes : null,
      contactId: widget.form.staff && _byClient ? _contact : null,
    );
    setState(() {
      _busy = true;
      _err = null;
    });
    try {
      final send = widget.send;
      if (send != null) {
        await send(params);
      } else {
        await supabase.rpc('photo_request', params: params);
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _err = photoAskError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.form;
    final blocked = _blocked;
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: const Text('Pedir foto al guarda'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('${f.site}. El guarda recibe el aviso en su teléfono y responde con la foto.',
                  style: const TextStyle(color: AppColors.muted)),
              const SizedBox(height: 14),
              const Text('¿A cuál guarda?', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              DropdownButtonFormField<String?>(
                initialValue: _guard,
                isExpanded: true,
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('Cualquiera del turno')),
                  for (final g in f.guards)
                    DropdownMenuItem<String?>(
                      value: g.id,
                      enabled: g.ready,
                      child: Text(g.label,
                          style: g.ready ? null : const TextStyle(color: AppColors.muted)),
                    ),
                ],
                onChanged: _busy ? null : (v) => setState(() => _guard = v),
              ),
              const SizedBox(height: 12),
              const Text('¿Qué debe fotografiar?', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              TextField(
                controller: _what,
                minLines: 2,
                maxLines: 4,
                maxLength: 300,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(hintText: 'Ej.: el radio de la garita, que se vea encendido'),
              ),
              if (f.points.isNotEmpty)
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final p in f.points.take(6))
                    ActionChip(
                      label: Text(p.name),
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                                _what.text = p.name;
                                _what.selection = TextSelection.collapsed(offset: p.name.length);
                              }),
                    ),
                ]),
              const SizedBox(height: 14),
              if (f.staff)
                Row(children: [
                  const Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Tiempo para responder', style: TextStyle(fontWeight: FontWeight.w700)),
                      Text('de 1 a 30 minutos', style: TextStyle(color: AppColors.muted, fontSize: 12)),
                    ]),
                  ),
                  IconButton.outlined(
                    tooltip: 'Menos tiempo',
                    onPressed: _busy || _minutes <= 1 ? null : () => setState(() => _minutes--),
                    icon: const Icon(Icons.remove_rounded),
                  ),
                  SizedBox(
                    width: 64,
                    child: Text('$_minutes min',
                        textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                  ),
                  IconButton.outlined(
                    tooltip: 'Más tiempo',
                    onPressed: _busy || _minutes >= 30 ? null : () => setState(() => _minutes++),
                    icon: const Icon(Icons.add_rounded),
                  ),
                ])
              else
                Text(
                  'El tiempo para responder lo define el sitio (hoy ${f.siteMinutes} minutos). '
                  '${f.clientLeft == 1 ? 'Le queda 1 solicitud hoy.' : 'Le quedan ${f.clientLeft} solicitudes hoy.'}',
                  style: const TextStyle(color: AppColors.muted),
                ),
              if (f.staff && _contacts.isNotEmpty) ...[
                const SizedBox(height: 6),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('La pide un contacto del cliente'),
                  value: _byClient,
                  onChanged: _busy ? null : (v) => setState(() => _byClient = v),
                ),
                if (_byClient)
                  DropdownButtonFormField<String>(
                    initialValue: _contact,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Contacto autorizado'),
                    items: [for (final c in _contacts) DropdownMenuItem(value: c.id, child: Text(c.name))],
                    onChanged: (v) => setState(() => _contact = v),
                  ),
              ],
              if (blocked != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(blocked, style: const TextStyle(color: AppColors.danger)),
                ),
              if (_err != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(_err!, style: const TextStyle(color: AppColors.danger)),
                ),
              const SizedBox(height: 8),
              const Text(
                'Queda registrada a su nombre. El guarda puede contestar "No puedo salir" si no debe dejar el puesto.',
                style: TextStyle(color: AppColors.muted, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(false), child: const Text('Cancelar')),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
          onPressed: _busy || blocked != null ? null : _send,
          child: Text(_busy ? 'Enviando…' : 'Enviar solicitud'),
        ),
      ],
    );
  }
}

// ───────────────────────── Mis solicitudes (quien pidió ve su foto) ─────────────────────────

Future<void> openMyPhotoRequests(BuildContext context, {required String siteId, required String siteName}) =>
    Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => MyPhotoRequestsPage(siteId: siteId, siteName: siteName),
    ));

class MyPhotoRequestsPage extends StatefulWidget {
  const MyPhotoRequestsPage({super.key, required this.siteId, required this.siteName, this.testRows});
  final String siteId;
  final String siteName;
  @visibleForTesting
  final List<Map<String, dynamic>>? testRows;

  @override
  State<MyPhotoRequestsPage> createState() => _MyPhotoRequestsPageState();
}

class _MyPhotoRequestsPageState extends State<MyPhotoRequestsPage> {
  List<Map<String, dynamic>>? _rows;
  final Map<String, String> _urls = {};
  final LoadState _state = LoadState();

  @override
  void initState() {
    super.initState();
    final t = widget.testRows;
    if (t != null) {
      _rows = t;
      _state.ok();
    } else {
      _load();
    }
  }

  Future<void> _load() async {
    try {
      final r = [
        for (final x in ((await supabase.rpc('my_photo_requests', params: {'p_site': widget.siteId})) as List? ?? const []))
          Map<String, dynamic>.from(x as Map),
      ];
      final paths = [for (final t in r) if (t['photo_path'] != null) t['photo_path'] as String];
      if (paths.isNotEmpty) {
        try {
          final signed = await supabase.storage.from('photo_reports').createSignedUrls(paths, 3600);
          for (final s in signed) {
            if (s.signedUrl.isNotEmpty) _urls[s.path] = s.signedUrl;
          }
        } catch (_) {
          // Sin miniaturas: la lista se muestra igual.
        }
      }
      if (mounted) {
        setState(() {
          _rows = r;
          _state.ok();
        });
      }
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  Future<void> _ask() async {
    if (await openPhotoRequest(context, siteId: widget.siteId)) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows ?? const <Map<String, dynamic>>[];
    return Scaffold(
      appBar: AppBar(title: Text('Fotos pedidas · ${widget.siteName}')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  FilledButton.icon(
                    onPressed: _ask,
                    icon: const Icon(Icons.add_a_photo_rounded),
                    label: const Text('Pedir foto al guarda'),
                  ),
                  const SizedBox(height: 16),
                  const Text('Mis solicitudes (30 días)', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  LoadGate.card(
                    load: _state,
                    onRetry: _load,
                    builder: (_) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      if (rows.isEmpty) const NoneText('Aún no ha pedido fotos en este sitio.'),
                      for (final t in rows) _row(t),
                    ]),
                  ),
                ]),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(Map<String, dynamic> t) {
    final status = '${t['status']}';
    final (label, color) = switch (status) {
      'done' => ('Foto recibida', kOk),
      'cannot_leave' => ('No pudo tomarla', kOrange),
      'expired' => ('Sin respuesta', AppColors.danger),
      'cancelled' => ('Cancelada', AppColors.muted),
      _ => ('Esperando al guarda', kOrange),
    };
    final url = _urls['${t['photo_path']}'];
    final note = (t['note'] as String?)?.trim();
    final answer = (t['response_note'] as String?)?.trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Panel(
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          InkWell(
            onTap: url == null ? null : () => _show(url, '${t['point']}'),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(color: AppColors.tile, borderRadius: BorderRadius.circular(12)),
              clipBehavior: Clip.antiAlias,
              child: url == null
                  ? const Icon(Icons.photo_camera_outlined, color: AppColors.muted)
                  : Image.network(url, fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined, color: AppColors.muted)),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${t['point']}', style: const TextStyle(fontWeight: FontWeight.w800)),
              if (note != null && note.isNotEmpty && note != t['point'])
                Text(note, style: const TextStyle(color: AppColors.muted)),
              Text('${t['guard'] ?? 'Guarda de turno'} · ${_when(t['notify_at'] as String?)}',
                  style: const TextStyle(color: AppColors.muted, fontSize: 12)),
              if (answer != null && answer.isNotEmpty)
                Text('Respuesta: $answer', style: const TextStyle(fontSize: 13)),
              const SizedBox(height: 6),
              Pill(label, color),
            ]),
          ),
        ]),
      ),
    );
  }

  void _show(String url, String title) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(padding: const EdgeInsets.all(12), child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700))),
          Flexible(child: InteractiveViewer(child: Image.network(url, fit: BoxFit.contain))),
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cerrar')),
        ]),
      ),
    );
  }
}

String _two(int n) => n.toString().padLeft(2, '0');
String _when(String? iso) {
  if (iso == null) return '—';
  final d = DateTime.parse(iso).toLocal();
  return '${_two(d.day)}/${_two(d.month)} ${timeOf(d)}';
}
