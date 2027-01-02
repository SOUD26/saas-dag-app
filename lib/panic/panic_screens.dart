/// Cómo se ve y qué dice un pánico según en qué va y quién lo mira. Es el ÚNICO lugar escrito a mano: color, título, texto y
/// botón de quitar de la pantalla roja del teléfono, la grande de la app y la web, y la de quien pidió auxilio; y la frase
/// corta de la franja, las listas y la tarjeta. Diseño: docs/disenos/la-pantalla-del-panico-en-un-solo-lugar.md.
///
/// En qué estado se está NO se decide aquí: lo dicen `PanicAnswer` y, para quien pidió auxilio, `PanicHelpStatus`. Con cuál de
/// las filas azules se dice que ya no es suyo lo elige cada pantalla: `_leftRow` (panic.dart) y `Answer.row` (PanicAnswerService.kt).
///
/// No depende de Flutter: `tool/pantallas_del_panico.dart` escribe con esta tabla la copia que lee el teléfono,
/// `PanicScreens.kt`. Después de cambiar algo aquí: `dart run tool/pantallas_del_panico.dart`.
library;

/// Rojo: nadie lo atiende, hay que actuar. Naranja: alguien va o lo atiende, y sigue abierto. Azul: ya no le toca a quien
/// mira. [ink]: la letra sobre el fondo. [strong]: la letra del botón blanco. [soft]: el fondo de los demás botones, con letra blanca.
enum PanicTone {
  red(background: 0xFFC62828, ink: 0xFFFFFFFF, strong: 0xFFC62828, soft: 0xFF8E0000),
  orange(background: 0xFFF57C00, ink: 0xFF14161A, strong: 0xFF14161A, soft: 0xFF5D2F00),
  blue(background: 0xFF0D47A1, ink: 0xFFFFFFFF, strong: 0xFF0D47A1, soft: 0xFF08306B);

  const PanicTone({required this.background, required this.ink, required this.strong, required this.soft});
  final int background, ink, strong, soft;
}

/// Quién mira: va, atiende a distancia (monitoreo), compañero del sitio, quien pidió auxilio, u otra persona que solo lo ve.
enum PanicEye {
  goes('va', 'usted va'),
  remote('atiende', 'usted lo atiende'),
  peer('companero', 'usted va'),
  asked('pidio', ''),
  watches('mira', '');

  const PanicEye(this.key, this.you);
  final String key, you;
}

/// El botón que quita la pantalla. [none]: ninguno, hay algo que contestar. [absent]: ese estado no existe ahí.
enum PanicLeave {
  none(''),
  understood('ENTENDIDO'),
  hide('OCULTAR'),
  close('Cerrar'),
  absent('');

  const PanicLeave(this.label);
  final String label;
}

/// Una fila de la tabla. En [title] y [text]: `{nombre}` (vacío, [nobody]), `{hora}` y `{llame}` (al sitio o a la persona).
class PanicScreen {
  const PanicScreen(this.state, this.eyes, this.tone, this.title,
      {this.text = '', this.nobody = 'otra persona', this.phone = PanicLeave.absent, this.app = PanicLeave.absent});
  final String state;
  final Set<PanicEye> eyes;
  final PanicTone tone;
  final String title, text, nobody;

  /// En el teléfono bloqueado, y en la app o la web.
  final PanicLeave phone, app;

  /// La misma fila con las palabras de su envío, que no están en la tabla.
  PanicScreen saying(String title, String text) => PanicScreen(state, eyes, tone, title, text: text, nobody: nobody, phone: phone, app: app);

  PanicScreen fill(PanicEye eye, {required String name, required String at, required bool site}) {
    String put(String t) => t
        .replaceAll('{USTED}', eye.you.toUpperCase())
        .replaceAll('{usted}', eye.you)
        .replaceAll('{nombre}', name.trim().isEmpty ? nobody : name)
        .replaceAll('{hora}', at)
        .replaceAll('{llame}', site ? PanicScreens.callSite : PanicScreens.callPerson);
    return PanicScreen(state, {eye}, tone, put(title), text: put(text), nobody: nobody, phone: phone, app: app);
  }
}

/// Cómo va un pánico, sin importar quién mira. [state]: su fila en la pantalla de quien pidió auxilio. [line]: la frase corta.
/// [below]: lo que agrega la tarjeta de la alerta (`{llegue}`: el botón de llegada). [pill]: la etiqueta del caso.
enum PanicCase {
  open('enviando', 'Sin atender'),
  again('volvio', 'Volvió a sonar: nadie marcó la llegada', pill: 'Volvió a sonar'),
  going('va', '{nombre} va en camino', below: 'Debe marcar "{llegue}".', pill: 'En camino'),
  remote('a_distancia', '{nombre} lo atiende a distancia',
      below: 'Nadie va en camino todavía. A los 10 minutos vuelve a sonar y ahí el supervisor puede tocar "VOY EN CAMINO".',
      pill: 'Lo atienden a distancia'),
  someone('atienden', '{nombre} lo atiende', pill: 'Tomada'),
  arrived('llego', '{nombre} ya llegó', pill: 'En el sitio'),
  closed('cerrado', '');

  const PanicCase(this.state, this._line, {String below = '', this.pill = ''}) : _below = below;
  final String state, _line, _below, pill;

  PanicTone get tone => PanicScreens.of(state, PanicEye.asked).tone;
  /// [name]: de quién habla (quien llegó, o quien atiende). [eye]: la de [PanicScreens.eyeOf], que dice si es quien lee.
  String line(String name, PanicEye eye) {
    final mine = eye == PanicEye.goes || eye == PanicEye.remote;
    return switch (this) {
      PanicCase.going when mine => 'Usted va en camino',
      PanicCase.remote when mine => 'Usted lo atiende a distancia',
      PanicCase.someone when mine => 'Usted lo atiende',
      PanicCase.arrived when mine => 'Usted ya llegó',
      // Quien lee solo la alerta no sabe quién llegó: no se nombra a quien atiende.
      PanicCase.arrived when name.trim().isEmpty => 'La ayuda ya llegó',
      _ => _line.replaceAll('{nombre}', name.trim().isEmpty ? 'Alguien' : name),
    };
  }
  String below({required bool site}) => _below.replaceAll('{llegue}', site ? 'Llegué al sitio' : 'Llegué');
}

abstract final class PanicScreens {
  static const callSite = 'llame al sitio', callPerson = 'llame a la persona';

  static const _responds = {PanicEye.goes, PanicEye.remote, PanicEye.peer};
  static const _go = {PanicEye.goes, PanicEye.peer};
  static const _ask = 'llame a la central o a la administración', _askUp = 'Llame a la central o a la administración';
  static const _panic = 'PÁNICO', _peerPanic = 'PÁNICO DE UN COMPAÑERO';
  static const _coming = 'AYUDA EN CAMINO', _arrived = 'LA AYUDA LLEGÓ', _other = 'LO ATIENDE OTRA PERSONA';
  static const _youGo = 'USTED VA EN CAMINO', _youArrived = 'USTED YA LLEGÓ';
  static const _closed = 'PÁNICO CERRADO A LAS {hora}', _closedNoHour = 'ESTE PÁNICO YA SE CERRÓ';
  static const _noNews = 'SIN NOTICIAS DESDE LAS {hora}';
  static const _none = PanicLeave.none, _understood = PanicLeave.understood, _hide = PanicLeave.hide, _close = PanicLeave.close;

  /// Mientras suena: el mismo título en todos sus estados; cambia lo que se lee debajo.
  static const _ringing = <(String, String)>[
    ('suena', ''),
    ('avisando', 'AVISANDO QUE {USTED}… La sirena se calla cuando quede registrado.'),
    ('fallo', 'No se pudo registrar que {usted}: el sistema no responde. Toque REINTENTAR o {llame}.'),
    (
      'sin_respuesta',
      'No hubo respuesta: puede que haya quedado registrado que {usted}, o que no. Toque REINTENTAR para confirmarlo, o {llame}.'
    ),
    (
      'sin_internet',
      'No se pudo registrar que {usted}: este teléfono no tiene internet. Active los datos o el Wi-Fi y toque REINTENTAR, o {llame}.'
    ),
    ('rechazo', 'Usted no puede atender este pánico: lo envió usted, o cambió su sitio o su cuenta. $_askUp.'),
    ('sin_llave', 'No se pudo registrar que {usted} desde esta pantalla. Toque ABRIR LA APP y atiéndalo ahí.'),
  ];

  static final List<PanicScreen> rows = [
    for (final (state, text) in _ringing) ...[
      PanicScreen(state, {PanicEye.goes, PanicEye.remote}, PanicTone.red, _panic,
          text: text, phone: _none, app: state == 'sin_llave' ? PanicLeave.absent : _none),
      PanicScreen(state, {PanicEye.peer}, PanicTone.red, _peerPanic, text: text, phone: _none),
    ],

    // Quedó: en la app, debajo del título va cómo marcar la llegada (`PanicRouteView`), no este texto.
    for (final (hour, done) in [('', 'QUEDÓ REGISTRADO A LAS {hora}'), ('_sin_hora', 'QUEDÓ REGISTRADO')]) ...[
      PanicScreen('quedo$hour', {PanicEye.goes}, PanicTone.orange, _youGo,
          text: '$done: USTED VA. A {nombre} se le avisa. Al llegar, abra la app y marque «Llegué».',
          nobody: 'quien pidió ayuda', phone: _understood, app: _hide),
      PanicScreen('quedo$hour', {PanicEye.remote}, PanicTone.orange, 'LO ATIENDE USTED',
          text: '$done: USTED LO ATIENDE A DISTANCIA. A {nombre} se le avisa. Abra la app para seguir el caso.',
          nobody: 'quien pidió ayuda', phone: _understood, app: _hide),
      PanicScreen('quedo$hour', {PanicEye.peer}, PanicTone.orange, _youGo,
          text: '$done: USTED VA. Su supervisor y la central ya lo saben. El aviso a ellos no se detiene.', phone: _understood),
    ],
    // Solo la ve quien marcó la llegada: a los demás `_takeMine` les quita el pánico.
    const PanicScreen('llego', {PanicEye.goes}, PanicTone.orange, _youArrived, app: _hide),

    const PanicScreen('otro', _responds, PanicTone.blue, _other,
        text: 'Ya lo atiende {nombre}. La sirena se calló aquí.', phone: _understood, app: _understood),
    const PanicScreen('ahora_otro', _go, PanicTone.blue, _other,
        text: 'Ahora lo atiende {nombre}. $_askUp para saber si usted sigue yendo.', phone: _understood, app: _understood),
    const PanicScreen('ahora_otro', {PanicEye.remote}, PanicTone.blue, _other,
        text: 'Ahora lo atiende {nombre}. Puede ver el caso en la lista de alertas.', phone: _understood, app: _understood),
    const PanicScreen('no_se_sabe', {PanicEye.goes, PanicEye.remote}, PanicTone.blue, 'YA LO ATIENDEN O YA SE CERRÓ',
        text: 'La sirena se calló aquí.', app: _understood),

    for (final (hour, title) in [('', _closed), ('_sin_hora', _closedNoHour)]) ...[
      PanicScreen('cerrado$hour', _go, PanicTone.blue, title,
          text: 'Ya no tiene que ir. Si tiene dudas, $_ask.', phone: _understood, app: _understood),
      PanicScreen('cerrado$hour', {PanicEye.remote}, PanicTone.blue, title,
          text: 'Ya no tiene que atenderlo.', phone: _understood, app: _understood),
      PanicScreen('cerrado$hour', {PanicEye.asked}, PanicTone.blue, title,
          text: 'Ya nadie va hacia usted. Si todavía necesita ayuda, llame o presione el SOS otra vez.', app: _understood),
      // La ayuda ya había llegado: a quien fue no le falta saber nada.
      PanicScreen('cerrado_llego$hour', {PanicEye.goes}, PanicTone.blue, title, app: _understood),
      // Quien la pidió: no hay que decirle que ya nadie va, porque la ayuda llegó o porque nadie iba.
      PanicScreen('cerrado_sin_ida$hour', {PanicEye.asked}, PanicTone.blue, title,
          text: 'Si todavía necesita ayuda, llame o presione el SOS otra vez.', app: _understood),
    ],
    const PanicScreen('prueba', _responds, PanicTone.blue, 'ERA UNA PRUEBA',
        text: 'La alarma de pánico funciona en este teléfono.', phone: _understood),

    // Quien pidió auxilio. Mientras nadie lo atiende, el título y el texto son los de su envío (`PanicProgress`).
    const PanicScreen('enviando', {PanicEye.asked}, PanicTone.red, '', app: _close),
    const PanicScreen('volvio', {PanicEye.asked}, PanicTone.red, 'SU PÁNICO VUELVE A SONAR',
        text: 'Nadie ha marcado que llegó con usted. Se está avisando otra vez. Póngase a salvo y llame si puede.', app: _close),
    // Los dos avisos que manda `public.attend_panic` dicen esto mismo, letra por letra (test/pantallas_del_panico_test.dart, C24).
    const PanicScreen('va', {PanicEye.asked}, PanicTone.orange, _coming,
        text: '{nombre} va hacia usted desde las {hora}. Mantenga la calma.', nobody: 'Alguien', app: _close),
    const PanicScreen('a_distancia', {PanicEye.asked}, PanicTone.orange, 'YA LO ATIENDEN',
        text: '{nombre} atiende su pánico a distancia, desde monitoreo. Póngase a salvo y llame si puede.',
        nobody: 'Alguien', app: _close),
    const PanicScreen('atienden', {PanicEye.asked}, PanicTone.orange, 'YA LO ATIENDEN',
        text: '{nombre} está atendiendo su pánico. Póngase a salvo y llame si puede.', nobody: 'Alguien', app: _close),
    const PanicScreen('llego', {PanicEye.asked}, PanicTone.orange, _arrived, text: '{nombre} ya llegó.', nobody: 'Alguien', app: _close),
    // Alguien iba o lo atendía, y su teléfono dejó de recibir noticias. {hora}: la de la última.
    const PanicScreen('va_sin_noticias', {PanicEye.asked}, PanicTone.red, _noNews,
        text: 'A las {hora} {nombre} iba hacia usted. $_noMore para saber si siguen en camino.', nobody: 'alguien', app: _close),
    const PanicScreen('a_distancia_sin_noticias', {PanicEye.asked}, PanicTone.red, _noNews,
        text: 'A las {hora} {nombre} atendía su pánico a distancia, desde monitoreo. $_noMore para saber si alguien va.',
        nobody: 'alguien', app: _close),
    const PanicScreen('atienden_sin_noticias', {PanicEye.asked}, PanicTone.red, _noNews,
        text: 'A las {hora} {nombre} estaba atendiendo su pánico. $_noMore para saber si alguien va.', nobody: 'alguien', app: _close),
  ];

  static const _noMore = 'Desde entonces este teléfono no recibe noticias. Llame ahora';

  /// Nadie lo atendía y su teléfono dejó de recibir noticias: se agrega a lo que ya dice.
  static String noNewsYet(String at) => 'Este teléfono no recibe noticias desde las $at: puede que ya lo atiendan. Llame ahora.';

  /// ¿La frase de [c] habla de quien lee? Se compara con quien llegó cuando el caso es "llegó", y con quien atiende en los demás.
  static PanicEye eyeOf(PanicCase c, {required String? me, String? attendedBy, String? arrivedBy}) {
    final subject = c == PanicCase.arrived ? arrivedBy : attendedBy;
    if (me == null || subject != me) return PanicEye.watches;
    return c == PanicCase.remote ? PanicEye.remote : PanicEye.goes;
  }

  /// La fila de [state] para quien mira, con sus palabras puestas. [name]: quien pidió auxilio si quedó registrado; si no, quien
  /// lo atiende. [at]: la hora en que quedó, en que se cerró o de la última noticia; vacía, no se sabe.
  static PanicScreen of(String state, PanicEye eye, {String name = '', String at = '', bool site = true}) {
    PanicScreen? find(String s) => rows.where((r) => r.state == s && r.eyes.contains(eye)).firstOrNull;
    return ((at.isEmpty ? find('${state}_sin_hora') : null) ?? find(state)!).fill(eye, name: name, at: at, site: site);
  }

  static String _device(bool web) => web ? 'equipo' : 'teléfono';

  /// El botón que solo calla. En la web no es un teléfono.
  static String hush({required bool web}) => 'SOLO CALLAR ESTE ${_device(web).toUpperCase()}';

  /// Debajo de "SOLO CALLAR": el texto completo, una sola vez por pantalla.
  static String hushes({required bool web}) =>
      'Calla solo este ${_device(web)}; no atiende el pánico. A los demás les sigue sonando y, si nadie atiende, aquí vuelve a sonar.';

  /// Debajo de los otros botones que también callan.
  static String alsoHushes({required bool web}) => 'También calla solo este ${_device(web)}; no atiende el pánico.';

  /// Mientras suena, debajo de quién y dónde. En la web no hay app que abrir.
  static String ringing(PanicEye eye, {required bool web}) =>
      'La sirena sigue hasta que quede registrado que ${eye.you} o toque ${hush(web: web)}.${web ? '' : ' Abrir la app no la calla.'}';

  /// En la notificación, mientras avisa, si la persona salió de la pantalla.
  static String sending(PanicEye eye) => 'Avisando que ${eye.you}… Todavía no está registrado.';

  /// Al compañero que no pudo avisar: su "Voy" pasa a la cola de la app.
  static const peerQueue = 'También puede tocar ABRIR LA APP: su «Voy» se guarda y se manda solo cuando vuelva la señal.';
}
