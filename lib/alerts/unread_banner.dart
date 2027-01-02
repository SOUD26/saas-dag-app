import 'package:flutter/material.dart';

import '../screens/sites/alert_chat.dart';
import '../theme.dart';
import '../util/time_text.dart';
import 'alert_live.dart';

/// Aviso fijo arriba de la pantalla de supervisor, administración y monitoreo: conversaciones con
/// mensajes nuevos del guarda. Cada fila abre la conversación; desaparece al leerla.
class UnreadAlertsBanner extends StatelessWidget {
  const UnreadAlertsBanner({super.key, this.onChanged});
  final VoidCallback? onChanged;

  @override
  Key get key => super.key ?? const ValueKey('mensajes sin leer');

  String _ago(DateTime? d) => agoFrom(d);

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<UnreadChat>>(
      valueListenable: AlertLive.instance.unread,
      builder: (context, list, _) {
        if (list.isEmpty) return const SizedBox.shrink();
        final n = list.fold<int>(0, (a, u) => a + u.count);
        // El servidor ya deja fuera los mensajes de más de 24 h: todo lo que llega aquí es nuevo.
        // Rojo solo si hay mensajes de alertas vivas; la versión del guarda sobre una falta ya cerrada va en naranja.
        final live = list.any((u) => !u.dispute);
        final tone = live ? AppColors.danger : AppColors.warn;
        final header = live
            ? (n == 1 ? '1 mensaje nuevo' : '$n mensajes nuevos')
            : (n == 1 ? '1 respuesta del guarda sobre una falta' : '$n respuestas de guardas sobre faltas');
        return Container(
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 8),
          decoration: BoxDecoration(
            color: tone.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: tone, width: 2),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Icon(live ? Icons.mark_chat_unread_rounded : Icons.gavel_rounded, color: tone),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  header,
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: tone),
                ),
              ),
            ]),
            const SizedBox(height: 4),
            for (final u in list.take(4))
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () async {
                  await openAlertChat(context, u.alertId, title: u.title, site: u.siteName, onChanged: onChanged);
                  onChanged?.call();
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(
                          '${u.lastName ?? 'Guarda'}: ${u.lastBody}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                        ),
                        Text(
                          [if (u.siteName != null) u.siteName!, u.title, _ago(u.lastAt)].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13, color: AppColors.muted),
                        ),
                      ]),
                    ),
                    if (u.count > 1)
                      Container(
                        margin: const EdgeInsets.only(left: 8),
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                            color: u.dispute ? AppColors.warn : AppColors.danger, borderRadius: BorderRadius.circular(10)),
                        child: Text('${u.count}',
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                      ),
                    const Icon(Icons.chevron_right_rounded, color: AppColors.muted),
                  ]),
                ),
              ),
            if (list.length > 4)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('y ${list.length - 4} más en la lista de alertas',
                    style: const TextStyle(color: AppColors.muted, fontSize: 13)),
              ),
          ]),
        );
      },
    );
  }
}
