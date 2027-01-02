import 'package:flutter/foundation.dart' show Uint8List;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../supabase.dart';
import '../../util/orden.dart';
import 'files.dart';
import 'guard_log_detail.dart';
import 'guard_session.dart';
import 'guard_store.dart';
import 'guard_ui.dart';
import 'readers.dart' show newId;

const _cats = <String, (String, String, IconData, Color)>{
  'sin_novedad': ('Sin novedad', 'Un toque y queda anotado con la hora', Icons.check_circle_rounded, gGreen),
  'novedad': ('Novedad', 'Algo que el supervisor debe saber', Icons.edit_note_rounded, gBlue),
  'incidente': ('Incidente', 'Avisa de inmediato al supervisor', Icons.report_rounded, gRed),
  'mantenimiento': ('Mantenimiento', 'Luz, portón, agua, cámaras…', Icons.build_rounded, gAmber),
};

/// Lo que no escribe el guarda pero aparece en la bitácora.
const _otherLabels = {
  'visita_supervisor': 'Visita del supervisor',
  'relevo': 'Relevo',
  'panico': 'Pánico',
  'respuesta': 'Atención de alerta',
};

/// Bitácora de novedades del sitio.
class GuardLogPage extends StatefulWidget {
  const GuardLogPage({super.key, required this.session});
  final GuardSession session;

  @override
  State<GuardLogPage> createState() => _GuardLogPageState();
}

class _GuardLogPageState extends State<GuardLogPage> {
  String? _cat;
  final _text = TextEditingController();
  bool _busy = false;
  List<Map<String, dynamic>> _recent = [];
  final _picker = ImagePicker();
  XFile? _photo; // foto opcional del incidente
  Uint8List? _photoBytes;

  @override
  void initState() {
    super.initState();
    _loadRecent();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _loadRecent() async {
    final id = widget.session.siteId;
    if (id == null) return;
    try {
      final rows = await supabase
          .from('site_log')
          .select('id, category, body, happened_at, author_name, author_label')
          .eq('site_id', id)
          .primeroLoMasNuevo('created_at') // lo que llega tarde se ve arriba, con la hora en que pasó
          .limit(15);
      if (mounted) setState(() => _recent = rows);
    } catch (_) {
      // Sin señal: se muestran solo las que esperan envío.
    }
  }

  Future<void> _takePhoto() async {
    try {
      // Solo cámara (sin galería), comprimida: ~150 KB.
      final x = await _picker.pickImage(
          source: ImageSource.camera, maxWidth: 1280, imageQuality: 60, preferredCameraDevice: CameraDevice.rear);
      if (x == null || !mounted) return;
      final b = await x.readAsBytes();
      if (mounted) setState(() {
        _photo = x;
        _photoBytes = b;
      });
    } catch (_) {
      if (mounted) {
        await showDone(context,
            title: 'No se pudo abrir la cámara', sub: 'Puede enviar el reporte sin foto.', color: gOrange, icon: Icons.no_photography_rounded);
      }
    }
  }

  Future<void> _save(String cat) async {
    setState(() => _busy = true);
    final s = widget.session;
    final id = newId();
    final now = DateTime.now();
    // La foto se guarda en el teléfono primero: si no hay señal, espera junto con el reporte.
    String? kept;
    final companyId = (s.ctx?['company'] as Map?)?['id'] as String?;
    if (cat == 'incidente' && _photo != null && companyId != null) {
      kept = await keepPhoto(_photo!.path, 'incidente_$id');
      if (kept == null) {
        if (mounted) {
          await showDone(context, title: 'No se pudo guardar la foto', sub: 'Tómela otra vez o envíe sin foto.', color: gRed, icon: Icons.error_rounded);
          setState(() => _busy = false);
        }
        return;
      }
    }
    await s.enqueue(GuardOp(
      id: id,
      kind: 'log',
      label: _cats[cat]!.$1,
      at: now,
      params: {
        'p_id': id,
        'p_site_id': s.siteId,
        'p_post_id': s.dutyPost?['id'],
        'p_category': cat,
        'p_body': _text.text.trim().isEmpty ? null : _text.text.trim(),
        'p_happened_at': now.toUtc().toIso8601String(),
        'p_device_id': null,
      },
    ));
    if (kept != null) {
      // Va después del reporte (la cola envía en orden): sube la foto y la liga al incidente.
      await s.enqueue(GuardOp(
        id: newId(),
        kind: 'log_photo',
        label: 'Foto del incidente',
        at: now,
        params: {
          'local_path': kept,
          'path': '$companyId/${s.siteId}/$id.jpg',
          'p_log_id': id,
        },
      ));
    }
    await s.sync();
    if (!mounted) return;
    await showDone(
      context,
      title: 'Anotado en la bitácora',
      sub: '${_cats[cat]!.$1} · ${s.store.outbox.any((o) => o.id == id) ? 'guardada a las ${hhmm(now)}' : 'enviada a las ${hhmm(now)}'}'
          '${cat == 'incidente' ? ' · Se avisó al supervisor.' : (cat == 'novedad' ? ' · Queda en la bitácora para su supervisor.' : '')}'
          '${s.store.outbox.any((o) => o.id == id) ? '\nSin señal: se enviará sola.' : ''}',
      color: cat == 'incidente' ? gRed : gGreen,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _cat = null;
      _photo = null;
      _photoBytes = null;
      _text.clear();
    });
    _loadRecent();
  }

  @override
  Widget build(BuildContext context) {
    final cat = _cat;
    if (cat != null) {
      final c = _cats[cat]!;
      return GuardPage(
        title: c.$1,
        bottom: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GuardMainButton(
              label: 'Guardar',
              color: c.$4,
              busy: _busy,
              onTap: _text.text.trim().isEmpty ? null : () => _save(cat),
            ),
            TextButton(
              onPressed: _busy ? null : () => setState(() => _cat = null),
              child: const Text('Atrás', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
            ),
          ],
        ),
        children: [
          GuardTitle('¿Qué pasó?', sub: 'Hoy ${hhmm(DateTime.now())}. Puede usar el micrófono del teclado para dictar.'),
          TextField(
            controller: _text,
            autofocus: true,
            minLines: 4,
            maxLines: 10,
            maxLength: 2000,
            textCapitalization: TextCapitalization.sentences,
            style: const TextStyle(fontSize: 21),
            decoration: const InputDecoration(hintText: 'Escriba aquí'),
            onChanged: (_) => setState(() {}),
          ),
          if (cat == 'incidente') ...[
            const SizedBox(height: 12),
            if (_photoBytes != null) ...[
              ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.memory(_photoBytes!, height: 220, fit: BoxFit.cover)),
              TextButton(
                onPressed: _busy ? null : () => setState(() {
                  _photo = null;
                  _photoBytes = null;
                }),
                child: const Text('Quitar la foto', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              ),
            ] else
              GuardButton(
                icon: Icons.photo_camera_rounded,
                label: 'Agregar una foto',
                sub: 'Opcional. Su supervisor la verá con el reporte.',
                color: gBlue,
                onTap: _busy ? null : _takePhoto,
              ),
          ],
        ],
      );
    }

    final pending = widget.session.store.outbox.where((o) => o.kind == 'log').toList();
    final report = ['novedad', 'incidente', 'mantenimiento'];
    return GuardPage(
      title: 'Bitácora',
      children: [
        // 1) Un solo toque: todo en orden. Manda el mensaje "Sin novedad" con la hora; no hay que escribir.
        SizedBox(
          height: 76,
          child: GuardMainButton(label: 'SIN NOVEDAD', color: gOkFill, busy: _busy, onTap: _busy ? null : () => _save('sin_novedad')),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 8, 4, 20),
          child: Text('Un toque: queda anotado con la hora.', textAlign: TextAlign.center, style: TextStyle(fontSize: 16, color: gSoft)),
        ),
        // 2) Si hay algo que reportar, hay que escribir qué pasó.
        const Padding(
          padding: EdgeInsets.fromLTRB(6, 0, 6, 10),
          child: Text('¿Pasó algo? Escriba qué fue', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: gSoft)),
        ),
        for (final k in report)
          GuardButton(
            icon: _cats[k]!.$3,
            label: _cats[k]!.$1,
            sub: _cats[k]!.$2,
            color: _cats[k]!.$4,
            onTap: _busy ? null : () => setState(() => _cat = k),
          ),
        if (pending.isNotEmpty || _recent.isNotEmpty) ...[
          const SizedBox(height: 14),
          const Padding(
            padding: EdgeInsets.fromLTRB(6, 0, 6, 10),
            child: Text('Últimas anotaciones', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: gSoft)),
          ),
        ],
        for (final o in pending)
          _entry(cat: o.params['p_category'] as String? ?? '', time: hhmm(o.at), at: o.at, body: o.params['p_body'] as String?, unsent: true),
        for (final r in _recent)
          _entry(
            cat: r['category'] as String? ?? '',
            time: dayHhmm(DateTime.parse(r['happened_at'] as String)),
            at: DateTime.parse(r['happened_at'] as String),
            id: r['id'] as String?,
            body: r['body'] as String?,
            who: _who(r),
          ),
      ],
    );
  }

  /// Una anotación de la lista: círculo con el ícono de su tipo, nombre y hora arriba, el texto debajo.
  /// Quién escribió una atención de alerta: su rol y su nombre (nunca "supervisor" a secas).
  String? _who(Map<String, dynamic> r) {
    if (r['category'] != 'respuesta') return null;
    final role = r['author_label'] as String?;
    final name = r['author_name'] as String?;
    if (role == null && name == null) return null;
    return [if (role != null) role, if (name != null) name].join(' · ');
  }

  Widget _entry({required String cat, required String time, required DateTime at, String? id, String? body, bool unsent = false, String? who}) {
    final known = _cats[cat];
    final label = who ?? known?.$1 ?? _otherLabels[cat] ?? cat;
    final color = known?.$4 ?? gSoft;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2DED3)),
      ),
      child: InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => GuardLogDetailPage(
          id: id,
          label: known?.$1 ?? _otherLabels[cat] ?? cat,
          icon: known?.$3 ?? Icons.notes_rounded,
          color: color,
          at: at,
          body: body,
          unsent: unsent,
        ),
      )),
      child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(radius: 18, backgroundColor: color.withValues(alpha: 0.14), child: Icon(known?.$3 ?? Icons.notes_rounded, size: 20, color: color)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: gInk))),
                    Text(time, style: const TextStyle(fontSize: 15, color: gSoft)),
                  ],
                ),
                if (body != null && body.isNotEmpty)
                  Padding(padding: const EdgeInsets.only(top: 2), child: Text(body, style: const TextStyle(fontSize: 16, color: gInk))),
                if (unsent)
                  const Padding(padding: EdgeInsets.only(top: 2), child: Text('Sin enviar', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: gOrange))),
              ],
            ),
          ),
        ],
      ),
      ),
      ),
    );
  }
}
