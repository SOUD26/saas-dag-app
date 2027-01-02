import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Guardiana de "si no se pudo cargar, se dice" (docs/pantallas-y-diseno.md): lee el código y no deja que una pantalla
/// nueva vuelva a resolverlo por su cuenta. Cada excepción lleva su motivo; una excepción que ya no hace falta también falla.
///
/// Fuera: la app del guarda y la garita, que trabajan sin señal con su propia cola y su propio aviso.
const outside = ['lib/screens/guard/', 'lib/screens/gate/', 'lib/widgets/load_state.dart'];

/// Piezas del teléfono (sirena, vibración, cola del pánico): sus fallos no son cargas y los cuida el módulo de pánico.
const device = ['lib/panic/', 'lib/push/', 'lib/screens/monitor/beep_web.dart', 'lib/screens/monitor/wake_web.dart'];

final Map<String, String> sources = {
  for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
    if (f.path.endsWith('.dart') && !outside.any(f.path.replaceAll('\\', '/').startsWith))
      f.path.replaceAll('\\', '/'): f.readAsStringSync(),
};

/// Condominios va en su propio PR (módulos separados, CLAUDE.md). La cuenta exacta no deja que crezca mientras tanto.
const condo = 'módulo Condominios, pendiente';

/// Compara lo encontrado con las excepciones: archivo → (cuántas, por qué).
void check(Map<String, List<String>> found, Map<String, (int, String)> allowed, String fix) {
  final bad = <String>[];
  for (final e in found.entries) {
    final max = allowed[e.key]?.$1 ?? 0;
    if (e.value.length > max) bad.add('${e.key}: ${e.value.length} (permitidas $max)\n    ${e.value.join('\n    ')}');
  }
  expect(bad, isEmpty, reason: fix);
  final spare = [
    for (final e in allowed.entries)
      if ((found[e.key]?.length ?? 0) < e.value.$1) '${e.key}: sobra (${found[e.key]?.length ?? 0} de ${e.value.$1})',
  ];
  expect(spare, isEmpty, reason: 'quite la excepción: ya no hace falta');
}

Map<String, List<String>> matches(RegExp re, {bool Function(String text)? skip, List<String> without = const []}) {
  final out = <String, List<String>>{};
  for (final e in sources.entries) {
    if (without.any(e.key.startsWith)) continue;
    for (final m in re.allMatches(e.value)) {
      final text = m[0]!.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (skip?.call(text) ?? false) continue;
      (out[e.key] ??= []).add(text);
    }
  }
  return out;
}

void main() {
  test('Las frases de "todo bien" solo salen de las piezas que saben si el dato es bueno', () {
    check(
      matches(RegExp(r"^.*'[^'\n]*(Todo atendido|[Tt]odo en orden|Todo revisado|Todo cerrado|Todo al día|Nada pendiente|Nada por |[Tt]od[oa]s[^'\n]* (están|tienen) )[^'\n]*'.*$", multiLine: true),
          skip: (l) => l.contains('AllGood(') || l.startsWith('//')),
      const {
        'lib/screens/supervisor/site_board.dart': (1, 'SiteLevels: solo con el nivel "ok", que markUnsure quita'),
        'lib/screens/admin/sites_view.dart': (1, 'compara con la etiqueta de SiteLevels, no la escribe'),
        'lib/screens/admin/justifications_view.dart': (1, 'va en EmptyState, que se retira si el dato no es bueno'),
        'lib/screens/admin/push_people_card.dart': (1, 'detrás de LoadState.good'),
        'lib/screens/sites/site_alerts_card.dart': (3, 'emptyPendingText, detrás de LoadState.good'),
      },
      'use AllGood dentro de un LoadScope (lib/widgets/load_state.dart)',
    );
  });

  test('"No hay ninguno" escrito a mano: solo NoneText, AllGood o EmptyState saben si es cierto', () {
    check(
      matches(RegExp(
          r"\bText\(\s*'(No hay |Aún no hay |Aún no ha |Todavía no hay |Ningun[oa]?\b|Ningún |Nadie |Sin (novedades|anotaciones|movimientos|alertas|fallos|contactos|implementos|registros)\b)[^']*'")),
      const {
        'lib/screens/supervisor/shift_cover.dart': (1, 'la ventana solo se abre si la lista cargó'),
        'lib/screens/super/company_page.dart': (1, 'explica qué pasa al suspender; no es un dato'),
        'lib/screens/sites/site_detail.dart': (2, 'preguntas antes de aprobar y desactivar; no son un dato'),
        'lib/screens/condo/residents_page.dart': (3, condo),
        'lib/screens/condo/resident_home.dart': (2, condo),
        'lib/screens/condo/client_visits.dart': (1, condo),
      },
      'use NoneText (lib/widgets/load_state.dart): si el dato no es bueno pone "—"',
    );
  });

  test('El aviso de que no cargó es uno solo: ninguna pantalla escribe el suyo', () {
    check(
      matches(RegExp(r"^.*'[^'\n]*([Nn]o se pud(o|ieron) (cargar|actualizar|leer|consultar)|\bno cargó)[^'\n]*'.*$", multiLine: true),
          skip: (l) => l.contains('toast(') || l.contains('debugPrint(') || l.startsWith('//')),
      const {
        'lib/notebook/note_ui.dart': (1, 'la foto que acaba de tomar no sirve: es del teléfono, no una carga'),
        'lib/panic/panic_arrive_gps.dart': (1, 'es el GPS del teléfono, no una carga'),
        'lib/screens/supervisor/site_board.dart': (1, 'motivo del nivel "Sin actualizar" en la tarjeta del sitio'),
        'lib/screens/admin/sites_view.dart': (1, 'motivo del nivel "Sin actualizar" en la tarjeta del sitio'),
        'lib/screens/sites/site_detail.dart': (1, 'título del nivel "Sin actualizar"; la franja va arriba'),
        'lib/screens/sites/photo_reports.dart': (1, 'renglón de la tarjeta; la franja va al lado'),
        'lib/vista/vista_lugares.dart': (1, 'por qué la maqueta de un sitio está vacía o no deja poner puntos ni cámaras; lo dicen la escena y la ficha, y la franja va en la ficha'),
        'lib/vista/vista_sitios.dart': (2, 'los renglones de entradas y cámaras y del contorno: por qué están vacíos, con su Reintentar; la franja va arriba, en la misma ficha'),
        'lib/vista/vista_modelo.dart': (1, 'por qué ese sitio sale con el mapa público mientras tanto; la lista y la ficha sí cargaron'),
        'lib/screens/sites/alert_chat.dart': (2, 'una foto que no abre, dentro de un caso que sí cargó'),
        'lib/screens/sites/case_panel.dart': (2, 'una foto que no abre, dentro de un caso que sí cargó'),
      },
      'use LoadGate o StaleStrip (lib/widgets/load_state.dart)',
    );
  });

  test('Un fallo no se traga ni se convierte en una lista vacía', () {
    check(
      matches(RegExp(
          r'catch \(\w+(, \w+)?\) \{\s*(//[^\n]*\s*)*\}|onError: \([^)]*\) (=> (null|const|\[|\{)|\{\})|\.catchError\(|catch \(\w+\) \{\s*(if \(mounted\) )?setState\(\(\) => \w+ = (const )?[\[{]'),
          without: device),
      const {
        'lib/auth/session_guard.dart': (1, 'entrada: la sesión tiene su propia regla (SessionGuard)'),
        'lib/auth/profile_cache.dart': (1, 'copia guardada en el teléfono'),
        'lib/auth/auth_gate.dart': (2, 'entrada: la sesión tiene su propia regla (SessionGuard)'),
        'lib/legal/terms_gate.dart': (4, 'sin señal no se bloquea a la empresa; se pregunta la próxima vez'),
        'lib/update/update_gate.dart': (2, 'versión mínima: sin señal no se bloquea'),
        'lib/place.dart': (1, 'copia guardada en el teléfono'),
        'lib/modules.dart': (1, 'copia guardada en el teléfono'),
        'lib/errors/error_reporter.dart': (2, 'el reporte de un fallo no puede causar otro'),
        'lib/alerts/alert_live.dart': (2, 'conexión en vivo: la cubre el sondeo; el contador conserva lo último'),
        'lib/alerts/case_watch.dart': (1, 'sin respuesta: unas líneas después se anota en el LoadState de la pieza o de la parte'),
        'lib/screens/login_screen.dart': (2, 'entrada'),
        'lib/widgets/phone.dart': (2, 'reglas de teléfono del país: quedan las de Guatemala; no es un dato que se muestre'),
        'lib/screens/supervisor/site_board.dart': (1, 'null = sin confirmar: markUnsure'),
        'lib/screens/supervisor/supervisor_home.dart': (3, 'latido del supervisor y fotos de perfil (quedan las iniciales)'),
        'lib/screens/admin/company_license.dart': (1, 'borrar el archivo viejo'),
        'lib/screens/admin/sites_view.dart': (1, 'provincia y orden de la lista'),
        'lib/screens/admin/staff_file.dart': (1, 'borrar la foto vieja'),
        'lib/screens/admin/phones_card.dart': (1, 'lo dice la tarjeta de teléfonos, que lee lo mismo'),
        'lib/screens/super/super_home.dart': (1, 'lo anota en su LoadState después'),
        'lib/screens/sites/novelties.dart': (1, 'marcar visto'),
        'lib/screens/sites/patrol.dart': (1, 'miniatura: donde falta se escribe "Foto: —"'),
        'lib/screens/sites/photo_request.dart': (1, 'miniatura: el estado de cada pedido se muestra igual'),
        'lib/screens/sites/photo_reports.dart': (1, 'miniatura: el estado de cada reporte se muestra igual'),
        'lib/screens/sites/alert_attend.dart': (1, 'GPS del teléfono: el servidor rechaza la llegada y lo dice'),
        'lib/screens/sites/site_form.dart': (2, 'provincia después de guardar, y el mapa que aún no se dibuja'),
        'lib/screens/monitor/monitor_home.dart': (1, 'cerrar el turno al salir: la pantalla ya no existe'),
        'lib/gps_status.dart': (1, 'ajustes del teléfono'),
        'lib/screens/condo/residents_page.dart': (4, condo),
        'lib/screens/condo/invite_page.dart': (2, condo),
        'lib/screens/condo/client_patrol.dart': (1, condo),
        'lib/screens/condo/resident_home.dart': (1, condo),
      },
      'anótelo en el LoadState de la pantalla (fail) o use loadPart',
    );
  });

  // `CaseView` (lib/alerts/case_watch.dart) trae el suyo: lo principal del caso y cada parte.
  test('Toda pantalla que lee del servidor lleva su LoadState', () {
    check(
      {
        for (final e in sources.entries)
          if (e.value.contains('extends State<') &&
              RegExp(r'supabase\s*\.\s*(rpc|from)\(').hasMatch(e.value) &&
              !RegExp(r'\b(Load(State|Gate|Scope)|CaseView)\b').hasMatch(e.value))
            e.key: ['lee sin LoadState'],
      },
      const {
        'lib/auth/auth_gate.dart': (1, 'entrada: la sesión tiene su propia regla (SessionGuard)'),
        'lib/legal/terms_gate.dart': (1, 'no muestra datos: pregunta por los términos'),
        'lib/update/update_gate.dart': (1, 'no muestra datos: versión mínima'),
        'lib/panic/panic.dart': (1, 'pánico: carril propio, con su sondeo y su aviso'),
        'lib/panic/emergency_calls.dart': (1, 'pánico: usa los números guardados en el teléfono'),
        'lib/push/push_status.dart': (1, 'estado de los avisos de este teléfono: su propia franja dice "No se pudo revisar"'),
        'lib/push/push.dart': (1, 'avisos del teléfono'),
        'lib/screens/supervisor/cover_off_card.dart': (1, 'queda lo último que se supo; la pantalla que la lleva ya dice que no cargó'),
        'lib/screens/sites/site_survey_page.dart': (1, 'solo guarda; las respuestas llegan de la ficha ya cargada'),
        'lib/screens/condo/client_home.dart': (1, condo),
        'lib/screens/condo/client_novelties.dart': (1, condo),
        'lib/screens/condo/client_patrol.dart': (1, condo),
        'lib/screens/condo/client_visits.dart': (1, condo),
        'lib/screens/condo/invite_page.dart': (1, condo),
        'lib/screens/condo/resident_home.dart': (1, condo),
        'lib/screens/condo/residents_page.dart': (1, condo),
      },
      'use LoadState y LoadGate (lib/widgets/load_state.dart)',
    );
  });

  test('Un fallo que vuelve como null, vacío o false: quien lo recibe lo tiene que decir', () {
    check(
      matches(RegExp(r'catch \([^)]*\) \{(?:(?!\bcatch\b|\n  \}\n)[^{}])*?\breturn (null|false|0|(const )?[\[{])'), without: device,
          // Con toast ya se le dijo a la persona en el momento.
          skip: (l) => l.contains('toast(')),
      const {
        'lib/notebook/note_door.dart': (1, 'null = la foto no entra sola: su registro sigue y el servidor contesta por ella'),
        'lib/notebook/note_sender.dart': (1, 'no se pudo pasar lo viejo: sigue donde estaba, queda reportado como fallo y se intenta en cada envío'),
        'lib/notebook/old_notebooks.dart': (2, 'un cuaderno viejo ilegible, o uno de sus renglones: se aparta sin borrarlo y queda reportado como fallo'),
        'lib/util/ritmo.dart': (1, 'false = no se pudo: antes le pasa el error a quien pinta (failed)'),
        'lib/alerts/case_watch.dart': (1, 'el caso ya se cerró: no hay a quién decirle'),
        'lib/alerts/web_alarm_web.dart': (1, 'notificación del navegador: queda reportado como fallo'),
        'lib/screens/supervisor/cover_arrive.dart': (1, 'permiso de GPS del teléfono, no una carga'),
        'lib/screens/supervisor/cover_beat.dart': (1, 'latido de quien cubre: se reintenta a los 45 s'),
        'lib/screens/admin/staff_file.dart': (2, 'fotos de perfil: quedan las iniciales'),
        'lib/screens/admin/admin_access.dart': (1, 'puesto del guarda: la ventana dice "La consulta falló"'),
        'lib/screens/sites/site_region.dart': (1, 'provincia por el mapa: el formulario deja escribirla'),
        'lib/screens/sites/patrol_print_web.dart': (1, 'impresora del navegador: quien llama lo dice'),
        'lib/screens/sites/share_location_web.dart': (1, 'portapapeles del navegador: quien llama lo dice'),
        'lib/widgets/phone.dart': (1, 'reglas de teléfono del país: quedan las de Guatemala'),
      },
      'deje pasar el error y anótelo en el LoadState de la pantalla (fail) o use loadPart',
    );
  });

  test('Una ventana se lleva el LoadScope: con showAppSheet, o sin decir "no hay" adentro', () {
    final found = <String, List<String>>{};
    for (final e in sources.entries) {
      for (final m in RegExp(r'\b(showDialog|showModalBottomSheet)(<[^(]*>)?\(').allMatches(e.value)) {
        final call = _call(e.value, m.end);
        if (RegExp(r'\b(NoneText|AllGood|EmptyState|countText)\(').hasMatch(call) && !call.contains('LoadScope(')) {
          (found[e.key] ??= []).add(call.substring(0, 60).replaceAll(RegExp(r'\s+'), ' '));
        }
      }
    }
    check(found, const {}, 'use showAppSheet (lib/widgets/app_sheet.dart) o lleve el LoadScope');
  });

  test('Lo que se guarda como lista entera se lee del servidor en el mismo archivo, no del panel', () {
    // función → la lectura que tiene que estar al lado: si la lista viene de otra pantalla, puede ser vieja y borra.
    const reads = {
      'set_supervisor_sites': "from('supervisor_sites')",
      'set_client_sites': "eq('client_id'",
      'set_guard_sites': "from('guard_sites')",
      'set_site_guards': "from('guard_sites')",
      'set_site_supervisors': "rpc('site_supervisors'",
    };
    for (final r in reads.entries) {
      final savers = [for (final e in sources.entries) if (e.value.contains("rpc('${r.key}'")) e];
      expect(savers, isNotEmpty, reason: '${r.key}: ya no se usa; quítela de aquí');
      for (final e in savers) {
        expect(e.value.contains(r.value), isTrue, reason: '${e.key}: guarda con ${r.key} sin leer antes ${r.value}');
      }
    }
  });
}

/// El texto de una llamada desde después de su paréntesis hasta el que la cierra.
String _call(String s, int from) {
  var depth = 1, i = from;
  while (i < s.length && depth > 0) {
    if (s[i] == '(') depth++;
    if (s[i] == ')') depth--;
    i++;
  }
  return s.substring(from, i);
}
