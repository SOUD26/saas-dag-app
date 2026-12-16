import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../supabase.dart';

import '../admin/staff_file.dart' show dpiLooksValid, fmtDpi, onlyDigits;
import 'cloud_reader.dart';
import 'entry_backend.dart';
import 'files.dart';
import 'guard_session.dart';
import 'guard_store.dart';
import 'guard_ui.dart';
import 'plates.dart';
import 'readers.dart';
import '../../util/clock.dart';

/// Ingreso en pocos toques: qué entra → placa (foto) → documento (foto) → de dónde viene → guardar.
/// La fecha y la hora se ponen solas. Queda "dentro" hasta que se marque la salida.
class GuardEntryPage extends StatefulWidget {
  GuardEntryPage({super.key, GuardSession? session, EntryBackend? backend})
      : backend = backend ?? GuardEntryBackend(session!);
  final EntryBackend backend;

  @override
  State<GuardEntryPage> createState() => _GuardEntryPageState();
}

class _GuardEntryPageState extends State<GuardEntryPage> {
  int _step = 0; // 0 qué entra · 1 placa · 2 documento · 3 de dónde viene · 4 revisar
  // 'unset' = entra en vehículo pero aún no se sabe si carro o moto (se deduce de la placa o lo marca el guarda).
  String _kind = 'unset';
  String? _kindAuto; // lo que dedujo la placa ("Particular", "Moto"…); null si lo marcó el guarda o no se reconoció
  String? _kindManualFor; // letras de la placa para las que el guarda corrigió el tipo a mano
  String _docKind = 'dpi';
  final _plate = TextEditingController();
  final _name = TextEditingController();
  final _doc = TextEditingController();
  final _dest = TextEditingController();
  final _other = TextEditingController();
  final _search = TextEditingController();
  String? _photo; // foto del documento, hasta guardar
  String? _companyId;
  String? _companyName;
  bool _otherCompany = false;
  bool _reading = false;
  String? _excBy; // excepción al documento que exige el sitio: quién autorizó
  String? _excReason;
  // Sitio residencial (condominio, residencial, edificio): tipo de visita + unidad a la que va.
  String _visitType = 'visit';
  String? _unitId;
  String? _unitLabel;
  final _unitSearch = TextEditingController();
  // Visita repetida ("es el mismo de la última vez"): el servidor copia nombre y documento.
  String? _repeatOf;
  String? _repeatDocKind;
  String? _repeatLast4;
  bool _busy = false;
  bool _saved = false;
  // Pase que dio el condómino (visita anunciada, trabajador, obra) y ficha del documento retenido.
  List<Map<String, dynamic>> _passes = const [];
  Map<String, dynamic>? _pass;
  final _ticket = TextEditingController();

  @override
  void initState() {
    super.initState();
    // El guarda nunca elige el tipo de ingreso: el modo del sitio decide por dónde se empieza.
    _step = _firstStep;
    if (_mode == 'pedestrians') _kind = 'pedestrian';
    _b.passesNow().then((p) {
      if (mounted) setState(() => _passes = p);
    });
  }

  static const _passKinds = {
    'visit': 'Visita',
    'frequent': 'Frecuente',
    'delivery': 'Delivery',
    'worker': 'Trabajador',
    'works': 'Obra',
  };

  String _t(Object? v) => v is String ? fmtTimeText(v) : '';

  Future<void> _pickPass() async {
    final q = TextEditingController();
    final res = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          final s = q.text.trim().toLowerCase();
          final list = _passes
              .where((p) => s.isEmpty ||
                  '${p['person_name']} ${p['unit']} ${p['plate'] ?? ''}'.toLowerCase().contains(s))
              .toList();
          return SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(ctx).viewInsets.bottom),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Text('Anunciados para hoy', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
                const SizedBox(height: 8),
                TextField(
                  controller: q,
                  style: const TextStyle(fontSize: 20),
                  decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Nombre, casa o placa'),
                  onChanged: (_) => set(() {}),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView(shrinkWrap: true, children: [
                    for (final p in list)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text('${p['person_name']}', style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
                        subtitle: Text([
                          '${p['unit']}',
                          _passKinds[p['kind']] ?? '',
                          if (p['plate'] != null) fmtPlate(p['plate'] as String),
                          if (p['exit_by'] != null) 'sale a las ${_t(p['exit_by'])}',
                          if (p['inside'] == true) 'YA ESTÁ DENTRO',
                        ].join(' · '), style: const TextStyle(fontSize: 17)),
                        onTap: () => Navigator.pop(ctx, p),
                      ),
                    if (list.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('Nadie con ese dato. Registre el ingreso normal y llame a la casa.',
                            style: TextStyle(fontSize: 18, color: gSoft)),
                      ),
                  ]),
                ),
              ]),
            ),
          );
        },
      ),
    );
    q.dispose();
    if (res == null || !mounted) return;
    setState(() {
      _pass = res;
      _name.text = (res['person_name'] as String?) ?? '';
      _unitId = res['unit_id'] as String?;
      _unitLabel = res['unit'] as String?;
      final k = res['kind'] as String?;
      _visitType = k == 'delivery' ? 'delivery' : 'visit';
      final plate = res['plate'] as String?;
      if (plate != null && plate.isNotEmpty) {
        _kind = 'unset';
        _kindAuto = null;
        _kindManualFor = null;
        _plate.text = fmtPlate(plate);
        _deduceKind();
        _step = 1;
      } else {
        _kind = 'pedestrian';
        _step = 2;
      }
    });
  }

  Widget _passCard() {
    final p = _pass;
    if (p == null) return const SizedBox.shrink();
    return GuardCard(
      color: const Color(0xFFE8F5E9),
      border: gGreen,
      child: Text(
        'Anunciado por ${p['unit']} · ${_passKinds[p['kind']] ?? ''}'
        '${p['exit_by'] != null ? '\nDebe salir a las ${_t(p['exit_by'])}' : ''}'
        '\nIgual revise el documento.',
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: gGreen),
      ),
    );
  }

  Widget _ticketField() => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: TextField(
          controller: _ticket,
          keyboardType: TextInputType.number,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
          decoration: const InputDecoration(
            labelText: 'Ficha N.º (si deja su documento en garita)',
            helperText: 'Al salir, busque esta ficha para devolverle el documento.',
          ),
          onChanged: (_) => setState(() {}),
        ),
      );

  @override
  void dispose() {
    // Si no se guardó, la foto del documento no se queda en el teléfono.
    final p = _photo;
    if (!_saved && p != null) deletePhoto(p);
    for (final c in [_plate, _name, _doc, _dest, _other, _search, _unitSearch, _ticket]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _vehicle => _kind != 'pedestrian';

  /// Punto de acceso: 'mixed' (una foto decide), 'vehicles' (abre en la placa) o 'pedestrians' (abre en el documento).
  String get _mode {
    final m = _b.site?['entry_mode'];
    return m == 'vehicles' || m == 'pedestrians' ? m as String : 'mixed';
  }

  int get _firstStep => _mode == 'vehicles' ? 1 : (_mode == 'pedestrians' ? 2 : 0);

  /// Reglas de placa del país de la empresa (viajan con el contexto del guarda o de la garita).
  Map<String, dynamic>? get _plateRules => (_b.site?['plate_rules'] as Map?)?.cast<String, dynamic>();

  /// Marca carro o moto según el prefijo de la placa. Si el guarda ya lo corrigió para esas letras, se respeta.
  /// Prefijo desconocido: queda sin marcar.
  void _deduceKind() {
    if (_kind == 'pedestrian') return;
    final letters = plateLetters(_plate.text);
    if (_kindManualFor != null) {
      if (_kindManualFor!.isEmpty && letters != null) _kindManualFor = letters; // lo marcó antes de escribir la placa
      if (letters == null || _kindManualFor == letters) return; // el guarda manda mientras no cambie el prefijo
    }
    final g = guessPlateKind(_plateRules, _plate.text);
    if (g != null) {
      _kind = g.kind;
      _kindAuto = g.label;
      _kindManualFor = null;
    } else if (_kindAuto != null || _kindManualFor != null) {
      _kind = 'unset';
      _kindAuto = null;
      _kindManualFor = null;
    }
  }
  String get _plateClean => _plate.text.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  String get _docClean =>
      _docKind == 'dpi' || _docKind == 'license' ? onlyDigits(_doc.text) : _doc.text.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  EntryBackend get _b => widget.backend;
  bool get _residential => _b.site?['site_mode'] == 'residential';
  List<Map<String, dynamic>> get _units => [
        for (final u in (_b.site?['units'] as List?) ?? const [])
          if (u is Map) Map<String, dynamic>.from(u),
      ];
  int get _lastStep => _residential ? 3 : 4;
  int get _totalSteps => (_residential ? 3 : 4) - (_vehicle ? 0 : 1);
  int get _stepNumber => _vehicle ? _step : (_step <= 1 ? 1 : _step - 1);

  /// Documento que exige el sitio para entrar en carro o moto: 'any', 'license' o 'dpi'. A pie: cualquiera.
  String get _rule => _vehicle ? ((_b.site?['vehicle_doc_rule'] as String?) ?? 'any') : 'any';
  bool get _strict => _rule != 'any';
  bool get _needsRule => _strict && _excBy == null;
  String get _ruleDoc => _rule == 'license' ? 'licencia' : 'DPI';

  void _go(int step) => setState(() {
        _step = step;
        if (step == 2 && _needsRule && _doc.text.isEmpty) _docKind = _rule;
      });

  Future<XFile?> _takePhoto(String purpose, {int quality = 85, double maxWidth = 1600}) async {
    try {
      return await _b.capture(context, purpose, quality: quality, maxWidth: maxWidth);
    } catch (_) {
      if (mounted) {
        await showDone(context,
            title: 'No se pudo abrir la cámara', sub: 'Escriba los datos con el teclado.', color: gOrange, icon: Icons.no_photography_rounded);
      }
      return null;
    }
  }

  /// Lector en la nube (Gemini). Sin señal, el guarda escribe los datos.
  Future<void> _photoPlate() async {
    final x = await _takePhoto('plate', maxWidth: 2000);
    if (x == null || !mounted) return;
    setState(() => _reading = true);
    final cloud = await cloudRead(x, 'plate');
    final plate = cloud.plate;
    await deletePhoto(x.path); // la foto de la placa no se guarda
    if (!mounted) return;
    setState(() {
      _reading = false;
      if (plate != null) {
        _plate.text = fmtPlate(plate);
        _deduceKind();
      }
    });
    if (plate != null) {
      // Se queda en este paso para ver el tipo ya marcado y corregirlo; "Siguiente" continúa.
      if (_kind != 'unset') return;
      await showDone(context,
          title: 'Placa leída: ${fmtPlate(plate)}',
          sub: 'No se reconoce el tipo por la placa. Marque si es carro o moto.',
          color: gOrange,
          icon: Icons.two_wheeler_rounded);
    } else {
      await showDone(context,
          title: 'No se leyó la placa',
          sub: cloud.error == null ? 'Escríbala con el teclado.' : 'Escríbala con el teclado.\n\n${cloud.error}',
          color: gOrange,
          icon: Icons.edit_rounded);
    }
  }

  Future<void> _photoDoc(String kind) async {
    final x = await _takePhoto('doc', quality: 80);
    if (x == null || !mounted) return;
    await _processDoc(x, kind);
  }

  /// Guarda la foto del documento y la lee. También se usa con la foto única del modo mixto cuando no hay placa.
  Future<void> _processDoc(XFile x, String kind) async {
    setState(() {
      _reading = true;
      _docKind = kind;
    });
    final old = _photo;
    if (old != null) await deletePhoto(old);
    _photo = x.path;

    String? cui;
    String? name;
    String? actual; // qué documento es de verdad, según el lector
    final cloud = await cloudRead(x, 'id');
    if (cloud.error == null) {
      cui = cloud.cui ?? cloud.docNumber;
      actual = cloud.isLicense ? 'license' : (cloud.cui != null ? 'dpi' : (cui != null ? 'other' : null));
      final n = [cloud.firstNames, cloud.lastNames].whereType<String>().join(' ').trim();
      if (n.isNotEmpty) name = nameTitle(n);
    }
    if (!mounted) return;
    final readCui = cui;
    final readName = name;
    final actualKind = actual;
    final wrongKind = actualKind != null && _needsRule && actualKind != _rule;
    setState(() {
      _reading = false;
      if (actualKind != null) _docKind = actualKind;
      if (readCui != null) _doc.text = readCui.length == 13 ? fmtDpi(readCui) : readCui;
      if (readName != null && _name.text.trim().isEmpty) _name.text = readName;
    });
    if (wrongKind) {
      await showDone(context,
          title: 'No es $_ruleDoc',
          sub: 'Este sitio solo permite entrar en carro o moto con $_ruleDoc.\n\n'
              'No lo deje pasar, o toque "Pedir excepción" y anote quién lo autorizó.',
          color: gOrange,
          icon: Icons.warning_rounded);
    } else if (readCui != null) {
      if (mounted && _step == 2 && _canNext) _go(3);
    } else {
      await showDone(context,
          title: 'No se leyó el número',
          sub: cloud.error == null
              ? 'Escriba el número y el nombre.'
              : 'Escriba el número y el nombre.\n\n${cloud.error}',
          color: gOrange,
          icon: Icons.edit_rounded);
    }
  }

  /// El sitio exige un documento que la visita no trae. Se deja pasar solo con autorización anotada;
  /// el servidor crea una alerta naranja para el administrador.
  Future<void> _askException() async {
    const who = ['Administrador del condominio', 'Residente', 'Supervisor'];
    var picked = who.first;
    final name = TextEditingController();
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text('Entrar sin $_ruleDoc', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('¿Quién lo autorizó?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final w in who)
                    ChoiceChip(
                      label: Text(w, style: const TextStyle(fontSize: 17)),
                      selected: picked == w,
                      onSelected: (_) => set(() => picked = w),
                    ),
                ]),
                const SizedBox(height: 10),
                TextField(
                  controller: name,
                  textCapitalization: TextCapitalization.words,
                  style: const TextStyle(fontSize: 20),
                  decoration: const InputDecoration(labelText: 'Nombre de quien autorizó (o casa)'),
                  onChanged: (_) => set(() {}),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: reason,
                  textCapitalization: TextCapitalization.sentences,
                  style: const TextStyle(fontSize: 20),
                  maxLines: 2,
                  decoration: const InputDecoration(labelText: 'Motivo (p. ej. extranjera sin licencia)'),
                  onChanged: (_) => set(() {}),
                ),
                const SizedBox(height: 8),
                const Text('Se avisará al administrador.', style: TextStyle(fontSize: 16, color: gOrange)),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar', style: TextStyle(fontSize: 18))),
            FilledButton(
              onPressed: name.text.trim().isEmpty || reason.text.trim().isEmpty ? null : () => Navigator.pop(ctx, true),
              child: const Text('Autorizado', style: TextStyle(fontSize: 18)),
            ),
          ],
        ),
      ),
    );
    if (ok == true && mounted) {
      setState(() {
        _excBy = '$picked: ${name.text.trim()}';
        _excReason = reason.text.trim();
      });
    }
  }

  /// Después de la placa: si ya vino a este sitio, ofrece "es el mismo" y salta al final.
  Future<void> _afterPlate() async {
    if (_plateClean.length < 4) {
      _go(2);
      return;
    }
    final r = await _b.recognizePlate(_plateClean);
    if (!mounted) return;
    if (r == null || r['entry_id'] == null) {
      _go(2);
      return;
    }
    final m = r;
    final name = (m['person_name'] as String?) ?? 'Sin nombre';
    final docKind = m['doc_kind'] as String?;
    final last4 = m['doc_last4'] as String?;
    final dest = m['destination'] as String?;
    final visits = (m['visits'] as num?)?.toInt() ?? 1;
    final docTxt = docKind == null
        ? 'sin documento'
        : '${docKind == 'license' ? 'Licencia' : docKind == 'dpi' ? 'DPI' : 'Documento'} ····${last4 ?? ''}';
    final same = await askYesNo(
      context,
      '¿Es $name?',
      sub: 'Esta placa ya vino ${visits == 1 ? '1 vez' : '$visits veces'}.\n$docTxt${dest != null ? '\nFue a: $dest' : ''}',
      yes: 'Sí, es el mismo',
      no: 'No, es otra persona',
    );
    if (!mounted) return;
    if (!same) {
      _go(2);
      return;
    }
    setState(() {
      _repeatOf = m['entry_id'] as String;
      _repeatDocKind = docKind;
      _repeatLast4 = last4;
      if (_name.text.trim().isEmpty) _name.text = name == 'Sin nombre' ? '' : name;
      if (docKind != null) _docKind = docKind;
      final unit = m['unit_id'] as String?;
      if (unit != null) {
        _unitId = unit;
        _unitLabel = dest;
      } else if (dest != null && !_residential) {
        _dest.text = dest;
      }
      final vt = m['visit_type'] as String?;
      if (vt != null) _visitType = vt;
    });
    // Si el sitio exige otro documento que el de la última vez, hay que ver el documento (o pedir excepción).
    if (_strict && _repeatDocKind != _rule) {
      setState(() => _repeatOf = null);
      _go(2);
      return;
    }
    _go(3);
  }

  /// Paso final en sitios residenciales: tipo de visita y unidad, con el resumen y "Guardar".
  List<Widget> _unitStep() {
    final q = _unitSearch.text.trim().toLowerCase();
    final units = _units.where((u) => q.isEmpty || (u['label'] as String? ?? '').toLowerCase().contains(q)).toList();
    Widget typeBtn(String key, String label, IconData icon) {
      final sel = _visitType == key;
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: Material(
            color: sel ? gBlue : Colors.white,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => setState(() => _visitType = key),
              child: Container(
                height: 76,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: sel ? gBlue : const Color(0xFFD0D5DD), width: 2),
                ),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(icon, color: sel ? Colors.white : gInk, size: 28),
                  Text(label, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: sel ? Colors.white : gInk)),
                ]),
              ),
            ),
          ),
        ),
      );
    }

    return [
      _stepHeader('¿A dónde va?'),
      _passCard(),
      GuardCard(
        child: Text(
          [
            if (_vehicle) fmtPlate(_plateClean),
            if (_name.text.trim().isNotEmpty) _name.text.trim(),
            if (_repeatOf != null) 'Visita repetida${_repeatLast4 != null ? ' · doc ····$_repeatLast4' : ''}',
            if (_excBy != null) 'Excepción: $_excBy',
          ].join('\n'),
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
      ),
      Row(children: [
        typeBtn('visit', 'Visita', Icons.person_rounded),
        typeBtn('supplier', 'Proveedor', Icons.handyman_rounded),
        typeBtn('delivery', 'Delivery', Icons.delivery_dining_rounded),
      ]),
      const SizedBox(height: 12),
      if (_units.isEmpty)
        TextField(
          controller: _dest,
          textCapitalization: TextCapitalization.characters,
          style: const TextStyle(fontSize: 22),
          decoration: const InputDecoration(labelText: 'Casa / apartamento'),
          onChanged: (_) => setState(() {}),
        )
      else ...[
        if (_units.length > 12)
          TextField(
            controller: _unitSearch,
            textCapitalization: TextCapitalization.characters,
            style: const TextStyle(fontSize: 21),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Buscar casa (ej. A-12)'),
            onChanged: (_) => setState(() {}),
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final u in units.take(60))
              ChoiceChip(
                label: Text(u['label'] as String? ?? '', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                selected: _unitId == u['id'],
                onSelected: (_) => setState(() {
                  _unitId = u['id'] as String?;
                  _unitLabel = u['label'] as String?;
                }),
              ),
          ],
        ),
        if (units.length > 60)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('Escriba para buscar la casa.', style: TextStyle(fontSize: 17, color: gSoft)),
          ),
      ],
      _ticketField(),
    ];
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    final id = newId();
    final now = DateTime.now();
    final doc = _docClean;
    final plate = _vehicle ? _plateClean : null;
    final company = _otherCompany ? _other.text.trim() : _companyName;
    final data = {
      'kind': _kind,
      'plate': plate,
      'person_name': _name.text.trim(),
      'doc_kind': doc.isEmpty ? null : _docKind,
      'doc_number': doc,
      'visitor_company_id': _otherCompany ? null : _companyId,
      'visitor_company_text': _otherCompany ? _other.text.trim() : null,
      'destination': _unitLabel ?? _dest.text.trim(),
      if (_residential) 'visit_type': _visitType,
      if (_unitId != null) 'unit_id': _unitId,
      if (_repeatOf != null) 'repeat_of': _repeatOf,
      if (_excBy != null) 'exception_by': _excBy,
      if (_excReason != null) 'exception_reason': _excReason,
      if (_pass != null) 'pass_id': _pass!['id'],
      if (_ticket.text.trim().isNotEmpty) 'ticket_no': _ticket.text.trim(),
      if (_ticket.text.trim().isNotEmpty) 'doc_retained': true,
    };
    final photo = _photo;
    _photo = null;
    final int pending;
    try {
      pending = await _b.saveEntry(
        id: id,
        at: now,
        data: data,
        photoPath: photo,
        inside: InsideEntry(
          id: id,
          kind: _kind,
          enteredAt: now,
          plate: plate,
          personName: _name.text.trim().isEmpty ? null : _name.text.trim(),
          docKind: doc.isEmpty ? null : _docKind,
          docLast4: doc.length >= 4 ? doc.substring(doc.length - 4) : _repeatLast4,
          companyName: company,
          destination: () {
            final d = [
              _unitLabel ?? (_dest.text.trim().isEmpty ? null : _dest.text.trim()),
              if (_ticket.text.trim().isNotEmpty) 'ficha ${_ticket.text.trim()}',
            ].whereType<String>().join(' · ');
            return d.isEmpty ? null : d;
          }(),
          synced: false,
        ),
      );
    } catch (_) {
      _photo = photo;
      if (mounted) setState(() => _busy = false);
      return;
    }
    _saved = true;
    if (!mounted) return;
    await showDone(
      context,
      title: 'Ingreso guardado',
      sub: '${hhmm(now)} · ${plate != null ? fmtPlate(plate) : _name.text.trim()}. Queda "dentro" hasta que marque la salida.'
          '${pending > 0 ? '\nSin señal: se enviará solo.' : ''}',
    );
    if (mounted) Navigator.of(context).pop(true);
  }

  // ───────────────────────── Pasos ─────────────────────────

  Widget _stepHeader(String title, {String? sub}) {
    return GuardTitle(
      title,
      sub: '${_step == 0 ? '' : 'Paso $_stepNumber de $_totalSteps · '}Hoy ${hhmm(DateTime.now())}${sub == null ? '' : '\n$sub'}',
    );
  }

  Widget _passButton() => _passes.isEmpty
      ? const SizedBox.shrink()
      : GuardButton(
          icon: Icons.verified_user_rounded,
          label: 'Anunciado por un condómino (${_passes.length})',
          color: gGreen,
          onTap: _pickPass,
        );

  /// Modo mixto: una sola foto. Si se lee una placa es vehículo; si no, es a pie y la misma foto sirve de documento.
  Future<void> _photoDecide() async {
    final x = await _takePhoto('plate', maxWidth: 2000);
    if (x == null || !mounted) return;
    setState(() => _reading = true);
    final cloud = await cloudRead(x, 'plate');
    if (!mounted) return;
    final plate = cloud.plate;
    if (plate != null) {
      await deletePhoto(x.path); // la foto de la placa no se guarda
      if (!mounted) return;
      setState(() {
        _reading = false;
        _kind = 'unset';
        _kindAuto = null;
        _kindManualFor = null;
        _plate.text = fmtPlate(plate);
        _deduceKind();
        _step = 1;
      });
      return;
    }
    if (cloud.error != null) {
      // Sin señal no se puede decidir con la foto: se pregunta una sola vez.
      setState(() => _reading = false);
      final veh = await askYesNo(context, '¿Entra un vehículo?',
          sub: 'No se pudo leer la foto.', yes: 'Vehículo', no: 'A pie', color: gBlue);
      if (!mounted) return;
      if (veh) {
        await deletePhoto(x.path);
        if (!mounted) return;
        setState(() {
          _kind = 'unset';
          _kindAuto = null;
          _kindManualFor = null;
          _step = 1;
        });
      } else {
        final old = _photo;
        if (old != null) await deletePhoto(old);
        if (!mounted) return;
        setState(() {
          _photo = x.path;
          _kind = 'pedestrian';
          _step = 2;
        });
      }
      return;
    }
    setState(() {
      _kind = 'pedestrian';
      _step = 2;
    });
    await _processDoc(x, 'dpi');
  }

  void _toPedestrian() => setState(() {
        _kind = 'pedestrian';
        _kindAuto = null;
        _kindManualFor = null;
        _plate.clear();
        _step = 2;
      });

  Future<void> _toVehicle() async {
    final old = _photo;
    _photo = null;
    if (old != null) await deletePhoto(old);
    if (!mounted) return;
    setState(() {
      _kind = 'unset';
      _kindAuto = null;
      _kindManualFor = null;
      _doc.clear();
      _name.clear();
      _step = 1;
    });
  }

  List<Widget> _decideStep() => [
        _stepHeader('Ingreso', sub: 'Una sola foto: la placa si viene en vehículo, o el documento si viene a pie.'),
        _passButton(),
        GuardButton(
          icon: Icons.photo_camera_rounded,
          label: _reading ? 'Leyendo…' : 'Tomar foto',
          color: gNavy,
          onTap: _reading ? null : _photoDecide,
        ),
        Wrap(alignment: WrapAlignment.center, children: [
          TextButton(
            onPressed: _reading ? null : _toVehicle,
            child: const Text('Escribir la placa', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          ),
          TextButton(
            onPressed: _reading ? null : _toPedestrian,
            child: const Text('Entra a pie', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          ),
        ]),
      ];

  List<Widget> _plateStep() => [
        if (_firstStep == 1) _passButton(),
        _stepHeader('Placa', sub: 'Tome la foto de frente y de cerca.'),
        GuardButton(
            icon: Icons.photo_camera_rounded,
            label: _reading ? 'Leyendo…' : 'Tomar foto de la placa',
            color: gNavy,
            onTap: _reading ? null : _photoPlate,
          ),
        TextField(
          controller: _plate,
          textCapitalization: TextCapitalization.characters,
          style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w900, letterSpacing: 2),
          textAlign: TextAlign.center,
          // Ejemplo claramente de ayuda (gris y con "Ej."), para que no parezca una placa ya escrita (#M31).
          decoration: const InputDecoration(
            labelText: 'Placa',
            hintText: 'Ej.: P-123ABC',
            hintStyle: TextStyle(fontSize: 20, fontWeight: FontWeight.w500, letterSpacing: 0, color: gSoft),
          ),
          onChanged: (_) => setState(_deduceKind),
        ),
        const SizedBox(height: 12),
        _kindChips(),
        // Corrección discreta si la app se equivocó (solo en modo mixto).
        if (_mode == 'mixed')
          Align(
            child: TextButton(
              onPressed: _toPedestrian,
              child: const Text('No es vehículo: entra a pie', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ),
          ),
      ];

  void _pickKind(String k) => setState(() {
        _kind = k;
        _kindAuto = null;
        _kindManualFor = plateLetters(_plate.text) ?? '';
      });

  /// Carro o moto: lo marca la placa y el guarda lo corrige con un toque.
  Widget _kindChips() {
    Widget chip(String k, IconData icon, String label) {
      final on = _kind == k;
      return Expanded(
        child: Material(
          color: on ? gBlue : Colors.white,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => _pickKind(k),
            child: Container(
              height: 64,
              decoration: BoxDecoration(
                border: Border.all(color: on ? gBlue : gSoft, width: 2),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(icon, color: on ? Colors.white : gBlue),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(label,
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: on ? Colors.white : gBlue)),
                ),
              ]),
            ),
          ),
        ),
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        chip('vehicle', Icons.directions_car_rounded, 'Carro o camión'),
        const SizedBox(width: 10),
        chip('motorcycle', Icons.two_wheeler_rounded, 'Moto'),
      ]),
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          _kindAuto != null
              ? 'Marcado por la placa: $_kindAuto. Toque el otro si no es.'
              : _kind == 'unset'
                  ? 'Marque si es carro o moto.'
                  : 'Marcado por usted.',
          style: TextStyle(fontSize: 16, color: _kind == 'unset' ? gOrange : gSoft, fontWeight: FontWeight.w600),
        ),
      ),
    ]);
  }

  List<Widget> _docStep() {
    final digits = _docKind == 'dpi' || _docKind == 'license';
    final clean = _docClean;
    final suspicious = digits && clean.length == 13 && !dpiLooksValid(clean);
    return [
      if (_firstStep == 2) _passButton(),
      _passCard(),
      _stepHeader(_vehicle ? 'Documento del conductor' : 'Documento de la persona',
          sub: _rule == 'license'
              ? 'Este sitio solo permite entrar con LICENCIA. Tome la foto de frente.'
              : _rule == 'dpi'
                  ? 'Este sitio solo permite entrar con DPI. Tome la foto de frente.'
                  : 'Tome la foto del DPI o de la licencia, de frente.'),
      if (!_needsRule || _rule != 'license')
        GuardButton(
          icon: Icons.badge_rounded,
          label: _reading ? 'Leyendo…' : 'Foto del DPI',
          color: gNavy,
          onTap: _reading ? null : () => _photoDoc('dpi'),
        ),
      if (!_needsRule || _rule != 'dpi')
        GuardButton(
          icon: Icons.credit_card_rounded,
          label: _reading ? 'Leyendo…' : 'Foto de la licencia',
          color: gNavy,
          onTap: _reading ? null : () => _photoDoc('license'),
        ),
      if (_needsRule)
        GuardButton(
          icon: Icons.report_rounded,
          label: 'No trae $_ruleDoc: pedir excepción',
          color: gOrange,
          onTap: _reading ? null : _askException,
        ),
      if (_excBy != null)
        GuardCard(
          color: const Color(0xFFFFF3E0),
          border: gOrange,
          child: Row(
            children: [
              Expanded(
                child: Text('Excepción: sin $_ruleDoc\nAutorizó: $_excBy\nMotivo: $_excReason',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ),
              TextButton(
                onPressed: () => setState(() {
                  _excBy = null;
                  _excReason = null;
                }),
                child: const Text('Quitar', style: TextStyle(fontSize: 17)),
              ),
            ],
          ),
        ),
      if (_photo != null)
        const GuardCard(
          color: Color(0xFFE8F5E9),
          border: gGreen,
          child: Text('Foto del documento lista ✓', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: gGreen)),
        ),
      TextField(
        controller: _name,
        textCapitalization: TextCapitalization.words,
        style: const TextStyle(fontSize: 22),
        decoration: const InputDecoration(labelText: 'Nombre'),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _doc,
        keyboardType: digits ? TextInputType.number : TextInputType.text,
        style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: 1),
        decoration: InputDecoration(labelText: _docKind == 'license' ? 'Número de licencia' : _docKind == 'dpi' ? 'Número de DPI' : 'Número de documento'),
        onChanged: (_) => setState(() {}),
      ),
      if (suspicious)
        const Padding(
          padding: EdgeInsets.only(top: 6),
          child: Text('Revise el número: no parece un DPI válido.',
              style: TextStyle(fontSize: 17, color: gOrange, fontWeight: FontWeight.w700)),
        ),
      // Corrección discreta si la app creyó que era a pie y era un vehículo (solo en modo mixto).
      if (_mode == 'mixed' && !_vehicle)
        Align(
          child: TextButton(
            onPressed: _reading ? null : _toVehicle,
            child: const Text('Es un vehículo', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          ),
        ),
    ];
  }

  List<Widget> _companyStep() {
    final q = _search.text.trim().toLowerCase();
    final list = _b.visitorCompanies
        .where((c) => q.isEmpty || (c['name'] as String? ?? '').toLowerCase().contains(q))
        .toList();
    Widget option(String label, bool selected, VoidCallback onTap) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Material(
            color: selected ? gBlue : Colors.white,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: onTap,
              child: Container(
                constraints: const BoxConstraints(minHeight: 62),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: selected ? gBlue : const Color(0xFFD0D5DD), width: 2),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(label,
                          style: TextStyle(
                              fontSize: 21, fontWeight: FontWeight.w800, color: selected ? Colors.white : gInk)),
                    ),
                    if (selected) const Icon(Icons.check_circle_rounded, color: Colors.white, size: 30),
                  ],
                ),
              ),
            ),
          ),
        );
    return [
      _stepHeader('¿De dónde viene?'),
      if (_b.visitorCompanies.length > 6) ...[
        TextField(
          controller: _search,
          style: const TextStyle(fontSize: 20),
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Buscar'),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 10),
      ],
      for (final c in list)
        option(c['name'] as String? ?? '', !_otherCompany && _companyId == c['id'], () => setState(() {
              _otherCompany = false;
              _companyId = c['id'] as String?;
              _companyName = c['name'] as String?;
            })),
      option('Otra (escribir)', _otherCompany, () => setState(() => _otherCompany = true)),
      if (_otherCompany)
        TextField(
          controller: _other,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          style: const TextStyle(fontSize: 21),
          decoration: const InputDecoration(labelText: 'Nombre de la empresa'),
          onChanged: (_) => setState(() {}),
        ),
      const SizedBox(height: 12),
      TextField(
        controller: _dest,
        textCapitalization: TextCapitalization.sentences,
        style: const TextStyle(fontSize: 21),
        decoration: const InputDecoration(labelText: '¿A dónde va? (opcional)', hintText: 'Casa 12, Oficina 3…'),
      ),
    ];
  }

  List<Widget> _reviewStep() {
    final doc = _docClean;
    Widget line(String k, String v) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 120, child: Text(k, style: const TextStyle(fontSize: 18, color: gSoft))),
              Expanded(child: Text(v, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800))),
            ],
          ),
        );
    return [
      _stepHeader('Revise y guarde'),
      GuardCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            line('Entra', _kind == 'vehicle' ? 'Carro o camión' : (_kind == 'motorcycle' ? 'Moto' : 'A pie')),
            if (_vehicle) line('Placa', fmtPlate(_plateClean)),
            if (_name.text.trim().isNotEmpty) line('Nombre', _name.text.trim()),
            if (doc.isNotEmpty) line(_docKind == 'license' ? 'Licencia' : _docKind == 'dpi' ? 'DPI' : 'Documento', _docKind == 'dpi' ? fmtDpi(doc) : doc),
            if (_excBy != null) line('Excepción', 'Autorizó $_excBy · $_excReason'),
            line('Foto', _photo != null ? 'Sí' : 'No'),
            line('Viene de', _otherCompany ? _other.text.trim() : (_companyName ?? '—')),
            if (_dest.text.trim().isNotEmpty) line('Va a', _dest.text.trim()),
            line('Hora', 'Hoy ${hhmm(DateTime.now())} (automática)'),
          ],
        ),
      ),
      _ticketField(),
    ];
  }

  bool get _canNext {
    switch (_step) {
      case 1:
        return _plateClean.length >= 4 && _kind != 'unset';
      case 2:
        if (_needsRule) return _docKind == _rule && _docClean.isNotEmpty;
        if (_excBy != null) return _docClean.isNotEmpty || _name.text.trim().isNotEmpty;
        return _vehicle || _name.text.trim().isNotEmpty || _docClean.isNotEmpty;
      case 3:
        if (_residential) return _units.isEmpty ? _dest.text.trim().isNotEmpty : _unitId != null;
        return _otherCompany ? _other.text.trim().isNotEmpty : _companyId != null;
    }
    return true;
  }

  Widget? _bottom() {
    if (_step == 0) return null;
    final last = _step == _lastStep;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        GuardMainButton(
          label: last ? 'Guardar ingreso' : (_step == 2 && _docClean.isEmpty && _vehicle && !_strict ? 'Seguir sin documento' : 'Siguiente'),
          color: last ? gGreen : gNavy,
          busy: _busy,
          onTap: _canNext ? (last ? _save : (_step == 1 ? _afterPlate : () => _go(_step + 1))) : null,
        ),
        if (_step != _firstStep)
          TextButton(
            onPressed: _busy ? null : () => _go(_step == 2 && !_vehicle && _mode == 'mixed' ? 0 : (_step == 3 && _repeatOf != null ? 1 : _step - 1)),
            child: const Text('Atrás', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<Widget> body;
    switch (_step) {
      case 0:
        body = _decideStep();
        break;
      case 1:
        body = _plateStep();
        break;
      case 2:
        body = _docStep();
        break;
      case 3:
        body = _residential ? _unitStep() : _companyStep();
        break;
      default:
        body = _reviewStep();
    }
    return GuardPage(title: 'Ingreso', bottom: _bottom(), showPanic: _b.showPanic, children: body);
  }
}

/// El guarda: cola del teléfono (funciona sin señal) y cámara del teléfono.
class GuardEntryBackend implements EntryBackend {
  GuardEntryBackend(this.session);
  final GuardSession session;
  final _picker = ImagePicker();

  @override
  Map<String, dynamic>? get site => session.site;

  @override
  List<Map<String, dynamic>> get visitorCompanies => session.store.visitorCompanies;

  @override
  bool get showPanic => true;

  @override
  Future<Map<String, dynamic>?> recognizePlate(String plate) async {
    final site = session.siteId;
    if (site == null) return null;
    try {
      final res = await supabase
          .rpc('recognize_plate', params: {'p_site_id': site, 'p_plate': plate})
          .timeout(const Duration(seconds: 6));
      if (res is Map) return Map<String, dynamic>.from(res);
    } catch (_) {
      // Sin señal: flujo normal.
    }
    return null;
  }

  @override
  Future<List<Map<String, dynamic>>> passesNow() async {
    try {
      final res = await (session.siteId == null ? Future<dynamic>.value(const []) : supabase.rpc('site_passes_now', params: {'p_site': session.siteId})).timeout(const Duration(seconds: 6));
      return [for (final x in (res as List? ?? const [])) if (x is Map) Map<String, dynamic>.from(x)];
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<XFile?> capture(BuildContext context, String purpose, {int quality = 85, double maxWidth = 1600}) =>
      _picker.pickImage(source: ImageSource.camera, maxWidth: maxWidth, imageQuality: quality);

  @override
  Future<int> saveEntry({
    required String id,
    required DateTime at,
    required Map<String, dynamic> data,
    required InsideEntry inside,
    String? photoPath,
  }) async {
    final s = session;
    final site = s.site;
    if (site == null) throw StateError('sin sitio');
    final siteId = site['site_id'] as String;
    await s.store.addInside(siteId, inside);
    await s.enqueue(GuardOp(
      id: id,
      kind: 'entry',
      label: 'Ingreso ${inside.plate != null ? fmtPlate(inside.plate) : (inside.personName ?? '')}',
      at: at,
      params: {
        'p_id': id,
        'p_site_id': siteId,
        'p_post_id': s.dutyPost?['id'],
        'p_data': data,
        'p_happened_at': at.toUtc().toIso8601String(),
        'p_device_id': null,
      },
    ));
    final companyId = (s.ctx?['company'] as Map?)?['id'] as String?;
    if (photoPath != null && companyId != null) {
      final kept = await keepPhoto(photoPath, id);
      if (kept != null) {
        await s.enqueue(GuardOp(
          id: newId(),
          kind: 'photo',
          label: 'Foto del documento',
          at: at,
          params: {'entry_id': id, 'local_path': kept, 'path': '$companyId/$siteId/$id.jpg'},
        ));
      }
    }
    await s.sync();
    return s.pending;
  }
}
