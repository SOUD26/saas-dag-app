/// Lo que alguien anotó en este teléfono y todavía no tiene una respuesta final del servidor, o la respuesta que tuvo.
library;

/// Qué contestó el servidor. Solo las tres primeras son finales; qué hacer con cada una lo dice la base (`public.note_send`).
enum NoteAnswer {
  applied('aplicada'),
  review('por_revisar'),
  refused('no_aplicada'),
  again('otra_vez'),
  wait('espera');

  const NoteAnswer(this.db);
  final String db;

  static NoteAnswer? of(Object? db) => values.where((a) => a.db == db).firstOrNull;
  bool get isFinal => index < 3;
}

/// Cómo quedó una anotación. [told]: la base contestó que le avisó al supervisor. [result]: el detalle (a quién se le avisó, con qué
/// novedades se recibió el puesto).
typedef NoteEnd = ({NoteAnswer answer, String? reason, bool told, Object? result});

/// Cómo está lo que se acaba de tocar. Lo dice el cuaderno; ninguna pantalla lo deduce de que le falte un dato.
enum NoteState { applied, review, refused, waiting }

class Note {
  Note({
    required this.id,
    required this.kind,
    required this.person,
    required this.seq,
    required this.at,
    required this.label,
    required this.data,
    this.site,
    this.after,
    this.photo = false,
    this.clock,
    this.told = false,
    this.damaged = false,
    this.failing,
    this.end,
    this.read = false,
  });

  /// El mismo que viaja al servidor: si llega dos veces, no se duplica.
  final String id;

  /// Su clase en `private.note_kinds`.
  final String kind;

  /// Quién la hizo.
  final String person;

  /// El orden de los toques. La hora del teléfono puede atrasarse; este número no.
  final int seq;

  /// La hora del toque, según este teléfono.
  final DateTime at;

  /// Para mostrar: "Ingreso P-123ABC".
  final String label;

  /// Lo que recibe la función del servidor.
  final Map<String, dynamic> data;
  final String? site;

  /// Detrás de cuál va. De qué manera lo dice la base (`private.note_after`).
  final String? after;

  /// Lleva una foto, guardada al lado con este mismo identificador.
  final bool photo;

  /// El contador del teléfono en el momento del toque (`PhoneClock.stamp`).
  final Map<String, dynamic>? clock;

  /// La app anterior ya le había avisado al supervisor que no lograba guardarla.
  final bool told;

  /// Su archivo no se pudo leer: de ella solo queda lo que dice su nombre.
  final bool damaged;

  /// La base contestó que falla solo esta, desde cuándo y si ya avisó.
  final ({DateTime since, bool told})? failing;

  /// Su respuesta final. Vacío: todavía está pendiente.
  final NoteEnd? end;

  /// Ya leyó cómo quedó.
  final bool read;

  Note withFailing(({DateTime since, bool told})? f) => _copy(failing: f, end: end);
  Note withEnd(NoteEnd e) => _copy(failing: null, end: e);

  Note withData(Map<String, dynamic> d) => _copy(failing: failing, end: end, data: d);

  Note asRead() => _copy(failing: failing, end: end, read: true);

  Note _copy({required ({DateTime since, bool told})? failing, required NoteEnd? end, Map<String, dynamic>? data, bool read = false}) => Note(
      id: id, kind: kind, person: person, seq: seq, at: at, label: label, data: data ?? this.data, site: site, after: after, photo: photo,
      clock: clock, told: told, damaged: damaged, failing: failing, end: end, read: read);

  /// Lo que dice el nombre de su archivo. Con esto basta para avisar qué era si adentro no se puede leer.
  String get name => [
        end != null ? 'r' : (damaged ? 'x' : 'n'),
        '$seq'.padLeft(12, '0'), kind, person, site ?? '_', '${at.millisecondsSinceEpoch}', id,
      ].join('~');

  Map<String, dynamic> toJson() => {
        'label': label,
        'data': data,
        if (after != null) 'after': after,
        if (photo) 'photo': true,
        if (clock != null) 'clock': clock,
        if (told) 'told': true,
        if (damaged) 'damaged': true,
        if (failing case final f?) 'failing': {'since': f.since.toUtc().toIso8601String(), 'told': f.told},
        if (end case final e?) 'end': {'answer': e.answer.db, 'reason': e.reason, 'told': e.told, if (e.result is Map) 'result': e.result},
        if (read) 'read': true,
      };

  /// Lo que dice el nombre. Vacío si no es de una anotación.
  static Note? fromName(String name) {
    final p = name.split('~');
    final seq = p.length == 7 ? int.tryParse(p[1]) : null, ms = p.length == 7 ? int.tryParse(p[5]) : null;
    if (seq == null || ms == null || !const {'n', 'r', 'x'}.contains(p[0])) return null;
    return Note(
      id: p[6],
      kind: p[2],
      person: p[3],
      seq: seq,
      at: DateTime.fromMillisecondsSinceEpoch(ms),
      label: noteKindName(p[2]),
      data: const {},
      site: p[4] == '_' ? null : p[4],
      damaged: p[0] == 'x',
    );
  }

  /// Con lo que dice adentro. Lanza si no se entiende.
  Note withInside(Map<String, dynamic> j) {
    final f = j['failing'] as Map?, e = j['end'] as Map?;
    return Note(
      id: id, kind: kind, person: person, seq: seq, at: at, site: site, damaged: damaged || j['damaged'] == true,
      label: j['label'] as String,
      data: Map<String, dynamic>.from(j['data'] as Map),
      after: j['after'] as String?,
      photo: j['photo'] == true,
      clock: (j['clock'] as Map?)?.cast<String, dynamic>(),
      told: j['told'] == true,
      failing: f == null ? null : (since: DateTime.parse(f['since'] as String).toLocal(), told: f['told'] == true),
      end: e == null ? null : (answer: NoteAnswer.of(e['answer'])!, reason: e['reason'] as String?, told: e['told'] == true, result: e['result']),
      read: j['read'] == true,
    );
  }

  /// Lo que recibe la puerta en `p_data`.
  Map<String, dynamic> get toSend => {
        ...data,
        '_label': label,
        if (site != null) '_site': site,
        if (after != null) '_after': after,
        if (told) '_told': true,
        if (damaged) '_damaged': true,
      };

  /// Lo que solo acompaña a otro registro: no se cuenta ni se muestra aparte.
  bool get silent => const {'evidence', 'no_entry'}.contains(kind);

  /// Lo que dijo quien va a cubrir: se le contesta en ventanas, no en renglones.
  bool get cover => kind.startsWith('cover_');

  /// Con la respuesta que tuvo hay algo que decirle a la persona.
  bool get toTell {
    final e = end, r = e?.result;
    if (e == null) return false;
    if (e.answer != NoteAnswer.applied) return damaged || !silent;
    // Entró, pero no como la persona espera: la llegada ya no contaba, o a quien se atrasa le contestan qué sigue.
    return r is Map && (kind == 'cover_arrive' && r['late'] == true || kind == 'cover_delay' && r['message'] != null);
  }
}

/// Cómo se llama cada clase en la pantalla.
String noteKindName(String kind) => switch (kind) {
      'verification' => 'Inicio de turno',
      'handover' => 'Entrega o recepción del puesto',
      'rotate' => 'Cambio de puesto',
      'entry' => 'Visita',
      'exit' || 'gate_exit' => 'Salida',
      'gate_entry' => 'Ingreso',
      'log' => 'Novedad',
      'incident' => 'Parte del incidente',
      'evidence' => 'Ubicación',
      'patrol_scan' => 'Punto de ronda',
      'patrol_photo' => 'Ronda con foto',
      'report' => 'Foto pedida',
      'report_cannot' => 'Aviso de que no puede tomar la foto',
      'alert_reply' || 'fault_reply' => 'Respuesta',
      'return_answer' => 'Respuesta de dónde estaba',
      'consequence_answer' => 'Respuesta a la consecuencia',
      'clock_jump' => 'Cambio de hora del teléfono',
      'photo' || 'gate_photo' => 'Foto del documento',
      'log_photo' => 'Foto de la novedad',
      'verif_photo' => 'Foto del inicio de turno',
      'no_entry' => 'Aviso de que llegó',
      'cover_arrive' => 'Llegada a cubrir',
      'cover_cant' => 'Aviso de que no puede llegar',
      'cover_delay' => 'Aviso de que se atrasa',
      'cover_off_close' => 'Cerrar el aviso "Ya no vaya"',
      'cover_photo' => 'Foto de su llegada',
      _ => 'Registro',
    };
