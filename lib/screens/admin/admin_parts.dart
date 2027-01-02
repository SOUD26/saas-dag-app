import 'dart:async';

import 'package:flutter/foundation.dart' show VoidCallback;

import '../../alerts/alert_live.dart';
import '../../util/ritmo.dart';
import '../../util/saves.dart';
import '../../widgets/load_state.dart';
import 'admin_data.dart';

// ¿Qué partes del panel se piden ahora, y qué partes toca cada guardado? Dueño único de las dos respuestas
// (docs/disenos/el-panel-pide-solo-lo-que-cambio.md). Cómo se trae cada una está en `admin_data.dart`; cada cuánto, en `ritmo.dart`.

/// Con un aviso en vivo.
const kNoticeParts = {AdminPart.alerts, AdminPart.posts, AdminPart.board};

/// Con la vuelta de cada minuto: todo lo que un guardado puede mover por dentro, por disparadores de la base.
const kMinuteParts = {
  AdminPart.alerts,
  AdminPart.posts,
  AdminPart.shifts,
  AdminPart.verifs,
  AdminPart.sites,
  AdminPart.assign,
  AdminPart.supervisors,
  AdminPart.photos,
  AdminPart.justifications,
  AdminPart.board,
  AdminPart.regions,
};

const _duty = {AdminPart.shifts, AdminPart.verifs, AdminPart.assign};
const _site = {AdminPart.sites, AdminPart.clients, AdminPart.assign, AdminPart.supervisors};
const _posts = {AdminPart.assign, AdminPart.supervisors};
const _person = {
  AdminPart.guards,
  AdminPart.staff,
  AdminPart.userPerms,
  AdminPart.assign,
  AdminPart.supervisors,
  AdminPart.docs,
};
const _personOff = {..._person, AdminPart.shifts};
const _all = {...AdminPart.values};

/// Lo que cuenta como guardado, por su nombre en la base (`saves.dart`), y qué partes toca además de las alertas. Lista cerrada: lo que
/// no está aquí no pide nada. Que no falte ninguno lo cuida `test/guardados_clasificados_test.dart`.
const kSaves = <String, Set<AdminPart>>{
  // Responder, llegar o abrir una alerta o su caso; revisar o reabrir.
  'alert_respond': _duty,
  'alert_arrive': _duty,
  'alert_case_open': _duty,
  'case_change': _duty,
  'case_close': _duty,
  'case_consequence_set': _duty,
  'case_escalate': _duty,
  'case_reopen': _duty,
  'review_alert': _duty,
  'reopen_alert': _duty,
  'review_verification': _duty,
  'reopen_verification': _duty,
  'phone_grant_decide': _duty,
  'novelty_to_incident': _duty,
  // Cubrir, relevo, llegada, cierre y turnos.
  'shift_cover': _duty,
  'site_cover_open': _duty,
  'shift_cover_leave': _duty,
  'note_send': _duty, // de quien tiene este panel, aquí solo sale lo de ir a cubrir: llegó, se atrasa o no puede
  'post_move': _duty,
  'relief_decide': _duty,
  'mark_arrival': _duty,
  'mark_late_seen': _duty,
  'shift_clock_review': _duty,
  'duty_close_by_admin': _duty,
  'close_shift_absence': _duty,
  'shifts': _duty,
  'note_apply': _duty,
  'presence_justification_confirm': {AdminPart.verifs},
  // Sitios y asignaciones.
  'save_site': _site,
  'approve_site': _site,
  'return_site': _site,
  'sites': {..._site, AdminPart.shifts},
  'set_site_guards': _posts,
  'set_guard_sites': _posts,
  'set_site_supervisors': _posts,
  'set_supervisor_sites': _posts,
  // Clientes.
  'clients': {AdminPart.clients, AdminPart.sites},
  'save_client': {AdminPart.clients, AdminPart.sites},
  'set_client_sites': {AdminPart.clients, AdminPart.sites},
  // Personas.
  'admin-users': _person,
  'save_staff_file': _person,
  'profiles': _person,
  'profiles.active': _personOff,
  // Quitar a alguien de una casa puede apagar su cuenta.
  'deactivate_unit_member': _personOff,
  'unit_move_out': _personOff,
  'user_permissions': {AdminPart.userPerms},
  'documents': {AdminPart.docs},
  'snooze_document_alert': {AdminPart.docs},
  'review_repeat_guard': {AdminPart.repeats},
  // Empresa.
  'companies': _all,
  'company_subscriptions': _all,
  'set_company_module': _all,
  'set_company_alert_engine': _all,
};

/// Lo que se vuelve a pedir junto con cada parte: el estado de los puestos y lo que una pestaña pide por su cuenta. El minuto lo dice
/// [kMinuteParts].
const _withPart = <AdminPart, Set<AdminPart>>{
  AdminPart.staff: {AdminPart.gaps},
  AdminPart.verifs: {AdminPart.justifications},
  AdminPart.alerts: {AdminPart.board},
  AdminPart.shifts: {AdminPart.posts, AdminPart.board, AdminPart.history},
  AdminPart.sites: {AdminPart.posts, AdminPart.board, AdminPart.regions},
};

Set<AdminPart> _withTabs(Set<AdminPart> parts) => {...parts, for (final p in parts) ...?_withPart[p]};

/// Qué se marca con un guardado; vacío si ninguno de [names] cuenta.
Set<AdminPart> partsOfSaves(Set<String> names) {
  final parts = {for (final n in names) ...?kSaves[n]};
  return parts.isEmpty ? const {} : _withTabs({...parts, AdminPart.alerts});
}

/// ¿Esta tarjeta vuelve a pedir lo suyo ([part])? Sí, si le tocó; y si la última vez falló ([failed]), con la vuelta de cada minuto.
bool asksAgain(AdminPart part, AdminData old, AdminData now, {bool failed = false}) =>
    old.companyId != now.companyId ||
    old.came[part] != now.came[part] ||
    (failed && old.came[AdminPart.photos] != now.came[AdminPart.photos]); // las fotos le tocan a toda vuelta de minuto

/// El panel de una empresa: guarda lo último de cada parte, sabe cuáles toca pedir y lo vuelve a armar cuando llegan.
class AdminPanel {
  /// [painted] se llama cada vez que cambia lo que se ve. Con [live] sigue los avisos de alertas y la vuelta de cada minuto.
  AdminPanel({String? companyId, this.live = false, required this.painted}) : _company = companyId {
    Saves.listen(_saved);
    if (live) AlertLive.instance.listen(this, _heard);
  }

  final VoidCallback painted;
  final bool live;

  final Marks<AdminPart> _marks = Marks();
  AdminRows _rows = const AdminRows.none();
  ({Set<AdminPart> parts, int at}) _trip = (parts: const {}, at: 0);
  bool _alertsOk = true;
  int _minutes = 0;

  /// Sitios y personas que salieron en una alerta o un turno sin que el panel los conociera, y ya se buscaron.
  final Set<String> _looked = {};

  String? _company; // la elige solo el súper administrador

  /// Lo que se ve; nulo hasta que haya con qué armarlo.
  AdminData? data;

  /// El estado de las alertas, que es el del panel. Lo de cada otra parte lo dice [AdminData.staleNotes].
  final LoadState state = LoadState();

  /// Empresas entre las que elige el súper administrador: se conservan para poder volver a otra.
  List<(String, String)> companies = const [];
  String? get companyId => _company;

  /// Todo lo que sostiene al panel está al día.
  bool get good => state.good && (data?.solid ?? false);

  /// Otra pantalla lo tapa entero: lo que se guarde se marca, y se pide al volver, con [reload].
  bool covered = false;

  late final Ritmo<Map<AdminPart, PartAnswer>> _ritmo = Ritmo(
    _ask,
    every: Every.notices,
    gap: Every.notices,
    clock: false,
    got: _got,
    failed: (_, __) => _got(const {}), // no terminó: ninguna contestó
  );

  /// "Traer lo marcado": lo que llama un formulario al guardar. El aviso de ese guardado ya lo pidió, así que espera esa misma carga.
  Future<void> reload() => _marks.bring(_ritmo.now);

  /// "Traer todo": al abrir, "Reintentar", deslizar, volver a la app.
  Future<void> refreshAll() {
    _marks.mark(_all);
    return _marks.bring(_ritmo.now);
  }

  /// El súper administrador cambia de empresa: nada de la anterior queda ni pinta.
  Future<void> choose(String? company) {
    _company = company;
    _forget();
    _marks.mark(_all);
    painted();
    return _marks.bring(_ritmo.renew);
  }

  void _forget() {
    _rows = const AdminRows.none();
    data = null;
    state.reset();
    _looked.clear();
  }

  void _saved(Set<String> names) {
    final parts = partsOfSaves(names);
    if (parts.isEmpty) return;
    _marks.mark(parts);
    if (!covered) unawaited(reload());
  }

  void _heard(LiveWhy why) {
    switch (why) {
      case LiveWhy.notice:
        _marks.mark(kNoticeParts);
        _ritmo.notice();
      case LiveWhy.minute:
        _marks.mark(++_minutes % Every.slowPartsRound == 0 ? _all : {...kMinuteParts, ..._marks.pending});
        _ritmo.notice();
      case LiveWhy.own:
        unawaited(reload());
      case LiveWhy.back:
        unawaited(refreshAll());
    }
  }

  Future<Map<AdminPart, PartAnswer>> _ask() {
    final (:parts, :at) = _marks.leave();
    // Sin saber qué empresa mira no se puede pedir nada de ella.
    _trip = (parts: {...parts, if (parts.isNotEmpty && _rows.who == null) AdminPart.who}, at: at);
    final before = _rows;
    return askAdminParts(
      _trip.parts,
      selectedCompanyId: _company,
      who: before.who,
      early: (alerts) {
        if (data == null || !identical(before, _rows)) return; // cambió de empresa, o esa carga ya terminó
        _rows = _rows.ahead(alerts);
        _alertsOk = true;
        _paint();
      },
    );
  }

  bool _got(Map<AdminPart, PartAnswer> answers) {
    final asked = _trip.parts;
    if (asked.isEmpty) return _alertsOk;
    final who = answers[AdminPart.who]?.value as AdminWho?;
    if (who != null && _rows.who != null && who.cid != _rows.who!.cid) {
      // La empresa que miraba ya no está entre las suyas: lo guardado era de esa.
      _company = who.cid;
      _forget();
      _marks.mark(_all);
      _ritmo.notice();
    }
    _rows = _rows.after(asked, answers);
    _marks.back(_trip, failed: {for (final p in asked) if (!p.ofTab && !answers.containsKey(p)) p});
    if (asked.contains(AdminPart.alerts)) _alertsOk = answers.containsKey(AdminPart.alerts);
    _paint();
    _lookUp(asked);
    return _alertsOk && data != null;
  }

  void _paint() {
    if (_rows.ready) {
      final d = data = _rows.build();
      if (d.isSuper) {
        _company = d.companyId;
        companies = d.companies;
      }
      state.ok(now: _rows.at(AdminPart.alerts));
    }
    if (!_rows.ready || !_alertsOk) state.fail();
    painted();
  }

  /// Llegó una alerta o un turno de un sitio o una persona que el panel no conoce (los acaba de crear otro): se buscan una sola vez.
  void _lookUp(Set<AdminPart> asked) {
    final d = data;
    if (d == null) return;
    final known = {for (final s in d.sites) s.id, for (final g in d.guards) g.id, for (final p in d.staff) p.id};
    final unknown = {
      for (final a in d.alerts) ...[a.siteId, a.guardId, a.relatedGuardId],
      for (final x in d.shifts) ...[x.siteId, x.guardId],
    }.nonNulls.where((id) => !known.contains(id) && _looked.add(id)).toList();
    const where = {AdminPart.sites, AdminPart.guards, AdminPart.staff};
    if (unknown.isEmpty || asked.containsAll(where)) return; // si se acaban de pedir, no hay más dónde buscar
    _marks.mark(_withTabs(where));
    unawaited(reload());
  }

  void dispose() {
    Saves.unlisten(_saved);
    if (live) AlertLive.instance.unlisten(this);
    _ritmo.dispose();
    _forget(); // lo que venga en camino ya no pinta
  }
}
