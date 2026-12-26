import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../supabase.dart';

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

/// Avisos en vivo de alertas para supervisor, administración y monitoreo.
/// - Escucha en tiempo real `alerts` y `alert_messages` (la base filtra lo que cada persona puede ver).
/// - Si no hay conexión en vivo, consulta cada 20 segundos y al volver a la app.
/// - Con la app en segundo plano no consulta (la conexión en vivo la pausa la propia librería); el pánico va aparte.
/// - [tick] dice "algo cambió en la lista": sube con un cambio en vivo, con lo que hace la propia persona ([acted]), si cambió
///   lo que está sin leer, o cada minuto. Marcar "leído" sin que nada cambie no lo sube. Un caso abierto en pantalla no se
///   recarga con esto: lo lleva su vigilante (`case_watch.dart`).
/// - [unread] son las conversaciones con mensajes nuevos del guarda; [total] su cantidad.
class AlertLive with WidgetsBindingObserver {
  AlertLive._();
  static final AlertLive instance = AlertLive._();

  final ValueNotifier<int> tick = ValueNotifier(0);
  final ValueNotifier<List<UnreadChat>> unread = ValueNotifier(const []);
  int get total => unread.value.length;

  int _users = 0;
  Timer? _poll;
  Timer? _debounce;
  RealtimeChannel? _channel;
  String? companyId; // empresa de quien entró; nulo: sin filtro

  /// Quien muestra alertas llama a start() al abrirse y a stop() al cerrarse.
  void start() {
    _users++;
    if (_users > 1) return;
    WidgetsBinding.instance.addObserver(this);
    _startPoll();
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
    _refreshUnread();
  }

  void stop() {
    if (_users == 0) return;
    _users--;
    if (_users > 0) return;
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _poll = null;
    _debounce?.cancel();
    try {
      final c = _channel;
      if (c != null) supabase.removeChannel(c);
    } catch (_) {}
    _channel = null;
    unread.value = const [];
  }

  void _startPoll() {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 20), (_) => _pollTick());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _poll?.cancel();
      _poll = null;
    } else if (state == AppLifecycleState.resumed) {
      _startPoll();
      _changed();
    }
  }

  int _polls = 0;

  /// Cada 20 s se mira si hay mensajes nuevos; las pantallas solo se recargan si algo cambió
  /// (o cada minuto, por si la conexión en vivo no funciona).
  Future<void> _pollTick() async {
    _polls++;
    final minute = _polls % 3 == 0;
    await refresh(orElse: minute);
  }

  String _signature() => unread.value.map((u) => '${u.alertId}:${u.count}').join(',');

  /// Algo cambió (o toca revisar): se espera un instante por si llegan varios cambios juntos.
  void _changed() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () async {
      await _refreshUnread();
      tick.value++;
    });
  }

  /// Vuelve a contar lo que está sin leer y avisa solo si cambió.
  Future<void> refresh({bool orElse = false}) async {
    final before = _signature();
    await _refreshUnread();
    if (_signature() != before || orElse) tick.value++;
  }

  /// La persona hizo algo y el servidor lo aceptó: la lista se pone al día ya, sin esperar la conexión en vivo.
  void acted() {
    tick.value++;
    unawaited(refresh());
  }

  Future<void> _refreshUnread() async {
    try {
      final r = await supabase.rpc('alert_unread');
      final list = [for (final x in (r as List)) UnreadChat(Map<String, dynamic>.from(x as Map))];
      unread.value = freshOnly(list, DateTime.now());
    } catch (_) {
      // Sin señal: se queda lo último que se vio.
    }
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
