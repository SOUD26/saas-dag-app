// ¿Qué se vuelve a pedir de la ficha de un sitio después de un guardado? Dueño único de la respuesta
// (docs/disenos/el-panel-pide-solo-lo-que-cambio.md). Cómo se trae cada parte está en `site_detail.dart`.

import '../../alerts/alert_live.dart' show LiveWhy;

/// Las partes de la ficha.
enum SitePart {
  /// Los datos del sitio: nombre, puestos, implementos, contactos, guardas y provincia.
  data,

  /// Los tipos de implemento de la empresa.
  types,

  /// Quién está adentro y los ingresos, si el sitio controla visitas.
  visits,

  /// Su estado en el tablero.
  board,

  /// Su bitácora.
  log,

  /// Las alertas de presencia apagadas.
  off,
}

const kWholeSite = {...SitePart.values};
const _data = {SitePart.data, SitePart.board};
const _duty = {SitePart.board, SitePart.log};

/// Los guardados que tocan la ficha, por su nombre en la base (`saves.dart`), sin importar qué tarjeta los hizo. Lo que no está aquí
/// no pide nada: cada tarjeta se actualiza sola.
const kSiteSaves = <String, Set<SitePart>>{
  'save_site': _data,
  'set_site_guards': _data,
  'set_guard_sites': _data,
  'set_site_supervisors': _data,
  'set_supervisor_sites': _data,
  'mark_arrival': _duty,
  'mark_late_seen': _duty,
  'shift_clock_review': _duty,
  'shift_cover': _duty,
  'site_cover_open': _duty,
  'shift_cover_arrive': _duty,
  'alert_arrive': _duty,
  'relief_decide': _duty,
  'duty_close_by_admin': _duty,
  'note_apply': _duty,
  'approve_site': kWholeSite,
  'return_site': kWholeSite,
  'sites.active': kWholeSite,
  'save_site_survey': kWholeSite,
  'set_site_alert_timing': kWholeSite,
  'clear_entry_photos': kWholeSite,
};

/// Qué se marca con un guardado; vacío si ninguno de [names] toca la ficha.
Set<SitePart> sitePartsOfSaves(Set<String> names) => {for (final n in names) ...?kSiteSaves[n]};

/// Qué se vuelve a pedir cuando avisa `AlertLive`: lo que hizo otra persona. Un cambio de puesto no crea alerta, así que la vuelta
/// de cada minuto trae también los datos.
Set<SitePart> sitePartsOfLive(LiveWhy why) => switch (why) {
      LiveWhy.notice || LiveWhy.own => {SitePart.board, SitePart.log},
      LiveWhy.minute => _data,
      LiveWhy.back => kWholeSite,
    };
