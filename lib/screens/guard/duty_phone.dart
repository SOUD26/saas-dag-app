import 'package:flutter/foundation.dart';

import '../../supabase.dart';
import 'phone_gate.dart';

/// El puesto manda (Isaac, 2026-12-18): de turno, solo el teléfono que tiene el puesto trabaja el turno. Lo decide
/// el servidor (guard_phone_claim al abrir la app y guard_beat en cada latido); aquí solo se guarda su respuesta para
/// que la pantalla muestre "Está de turno en otro teléfono". El pánico no pasa por aquí: funciona en los dos.
class DutyPhone {
  /// No nulo = este teléfono NO es el del turno; la hora es desde cuándo el turno está en el otro.
  static final otherSince = ValueNotifier<DateTime?>(null);

  /// Al abrir la app del guarda. Sin turno, este teléfono gana y las otras sesiones del guarda se cierran.
  /// Si la app llegó sin sus datos y este era el teléfono del turno, el servidor avisa al supervisor.
  /// Sin señal lanza; quien llama lo reintenta al refrescar.
  static Future<void> claim(String uid) async {
    final fresh = await PhoneId.isFresh(uid);
    await PhoneId.linkLegacy();
    final r = await supabase
        .rpc('guard_phone_claim', params: {'p_phone_key': await PhoneId.get(), 'p_fresh': fresh})
        .timeout(const Duration(seconds: 8));
    await PhoneId.markSeen(uid);
    apply(r);
  }

  /// Respuesta del servidor (claim o latido).
  static void apply(Object? r) {
    if (r is! Map) return;
    if (r['state'] == 'other_phone' || r['other_phone'] == true) {
      otherSince.value = DateTime.tryParse('${r['since']}')?.toLocal() ?? otherSince.value ?? DateTime.now();
    } else if (r['state'] == 'ok' || r['stored'] == true || r['off_turn'] == true) {
      otherSince.value = null;
    }
  }
}
