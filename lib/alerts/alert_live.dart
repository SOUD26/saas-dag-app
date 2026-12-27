import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../supabase.dart';
import '../util/ritmo.dart';

/// Conversación con mensajes del guarda que esta persona todavía no ha leído.
class UnreadChat {
  UnreadChat(Map<String, dynamic> m)
      : alertId = m['alert_id'] as String,
        siteId = m['site_id'] as String?,
        siteName = m['site_name'] as String?,
        title = (m['title'] as String?) ?? 'Alerta',
        count = ((m['unread'] as num?) ?? 0).toInt(),
        lastAt = DateTime.tryParse((m['last_at'] as String?) ?? ''),
        lastName = m['last_name'] as String?,
        lastBody = (m['last_body'] as String?) ?? '',
        dispute = (m['dispute'] as bool?) ?? false;
  final String alertId;
  final String? siteId;
  final String? siteName;
  final String title;
  final int count;
  final DateTime? lastAt;
  final String? lastName;
  final String lastBody;

  /// Lo nuevo es solo la versión del guarda sobre una falta (desacuerdo con la consecuencia): no es una emergencia.
  /// Solo le llega a quien decide sobre la falta (administración y quien la registró o decidió la consecuencia).
  final bool dispute;
}

/// Por qué avisa [AlertLive].
enum LiveWhy {
  /// Un cambio en vivo, o cambió lo que está sin leer.
  notice,

  /// La vuelta de cada minuto.
  minute,

  /// La propia persona hizo algo con una alerta.
  own,

  /// Volvió a la app.
  back,
}

/// Avisos en vivo de alertas para supervisor, administración y monitoreo.
/// - Escucha en tiempo real `alerts` y `alert_messages` (la base filtra lo que cada persona puede ver).
/// - Si no hay conexión en vivo, consulta cada 20 segundos y al volver a la app.
/// - Con la app en segundo plano no consulta (la conexión en vivo la pausa la propia librería); el pánico va aparte.
/// - [tick] dice "algo cambió en la lista": sube con un cambio en vivo, con lo que hace la propia persona ([acted]), si cambió
///   lo que está sin leer, o cada minuto. No espera a la cuenta de lo sin leer, que se pide aparte. Marcar "leído" sin que nada
///   cambie no lo sube. Las listas lo siguen con [follow], o con [listen] si les importa por qué. Un caso abierto en pantalla no se recarga con esto: lo lleva su
///   vigilante (`case_watch.dart`).
/// - [unread] son las conversaciones con mensajes nuevos del guarda; [total] su cantidad.
class AlertLive with WidgetsBindingObserver {
  AlertLive._();
  static final AlertLive instance = AlertLive._();

  final ValueNotifier<int> tick = ValueNotifier(0);
  final ValueNotifier<List<UnreadChat>> unread = ValueNotifier(const []);
  int get total => unread.value.length;

  int _users = 0;
  Ritmo<List<UnreadChat>>? _unread;
  bool _paused = false;
  Timer? _debounce;
  RealtimeChannel? _channel;
  String? companyId; // empresa de quien entró; nulo: sin filtro

  /// Quien muestra alertas llama a start() al abrirse y a stop() al cerrarse.
  void start() {
    _users++;
    if (_users > 1) return;
    WidgetsBinding.instance.addObserver(this);
    _beats = 0;
    _told = _paused = false;
    _unread = Ritmo(_askUnread, every: Every.unread, got: _gotUnread, failed: (_, __) => _told = false, onBeat: _onBeat)..start();
    try {
      _channel = supabase
          .channel('alert-live-${DateTime.now().microsecondsSinceEpoch}')
          .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'alerts',
              filter: companyFilter(companyId),
              callback: (_) => _changed())
          .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'alert_messages',
              filter: companyFilter(companyId),
              callback: (_) => _changed())
          .subscribe();
    } catch (_) {
      // Sin conexión en vivo, el sondeo cada 20 segundos lo cubre.
    }
  }

  void stop() {
    if (_users == 0) return;
    _users--;
    if (_users > 0) return;
    WidgetsBinding.instance.removeObserver(this);
    _unread?.dispose();
    _unread = null;
    _debounce?.cancel();
    try {
      final c = _channel;
      if (c != null) supabase.removeChannel(c);
    } catch (_) {}
    _channel = null;
    unread.value = const [];
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _paused = true;
      _unread?.pause();
    } else if (state == AppLifecycleState.resumed) {
      if (!_paused) return _changed();
      _paused = false;
      _tell(LiveWhy.back);
      _told = true;
      unawaited(_unread?.start());
    }
  }

  int _beats = 0;

  /// Las listas ya se enteraron de lo que trae la cuenta que viene: no hace falta volver a avisarles.
  bool _told = false;

  /// Cada minuto, por si la conexión en vivo no funciona.
  void _onBeat() {
    if (++_beats % 3 == 0) _tell(LiveWhy.minute);
  }

  /// Algo cambió: se espera un instante por si llegan varios cambios juntos.
  void _changed() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      _tell(LiveWhy.notice);
      _told = true;
      _unread?.notice();
    });
  }

  /// Por qué subió [tick] la última vez.
  LiveWhy _why = LiveWhy.notice;

  void _tell(LiveWhy why) {
    _why = why;
    tick.value++;
    _why = LiveWhy.notice;
  }

  final Map<Object, VoidCallback> _heard = {};

  /// Como [follow], para quien necesita saber por qué se avisa. [who] es quien escucha, para soltarlo con [unlisten].
  void listen(Object who, void Function(LiveWhy why) heard) => tick.addListener(_heard[who] = () => heard(_why));

  void unlisten(Object who) {
    final told = _heard.remove(who);
    if (told != null) tick.removeListener(told);
  }

  /// Una lista que se recarga con los avisos: con uno en vivo espera su turno; con lo que hizo la propia persona, o al volver a la
  /// app, pregunta ya.
  void follow(Ritmo<Object?> list) =>
      listen(list, (why) => why == LiveWhy.own || why == LiveWhy.back ? unawaited(list.now()) : list.notice());

  void unfollow(Ritmo<Object?> list) => unlisten(list);

  /// Vuelve a contar ya lo que está sin leer. Si cambió, avisa.
  Future<void> refresh() async => _unread?.now();

  /// La persona hizo algo y el servidor lo aceptó: la lista se pone al día ya, sin esperar la conexión en vivo.
  void acted() {
    _tell(LiveWhy.own);
    unawaited(refresh());
  }

  String _signature() => unread.value.map((u) => '${u.alertId}:${u.count}').join(',');

  static Future<List<UnreadChat>> _askUnread() async => [
        for (final x in await supabase.rpc('alert_unread') as List) UnreadChat(Map<String, dynamic>.from(x as Map)),
      ];

  bool _gotUnread(List<UnreadChat> list) {
    final before = _signature();
    unread.value = freshOnly(list, DateTime.now());
    final told = _told;
    _told = false;
    if (!told && _signature() != before) _tell(LiveWhy.notice);
    return true;
  }

  /// Regla: un mensaje de más de 24 horas ya no cuenta como "nuevo" (sigue en la conversación de la alerta).
  static List<UnreadChat> freshOnly(List<UnreadChat> list, DateTime now) => [
        for (final u in list)
          if (u.lastAt == null || now.difference(u.lastAt!).inHours < 24) u,
      ];

  /// Mensajes nuevos de una alerta (0 = ninguno).
  int unreadOf(String alertId) {
    for (final u in unread.value) {
      if (u.alertId == alertId) return u.count;
    }
    return 0;
  }
}
