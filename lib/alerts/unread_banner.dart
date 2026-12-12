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

  String _ago(DateTime? d) => agoFrom(d);

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<UnreadChat>>(
      valueListenable: AlertLive.instance.unread,
      builder: (context, list, _) {
        if (list.isEmpty) return const SizedBox.shrink();
        final n = list.fold<int>(0, (a, u) => a + u.count);
        // Un mensaje de hace más de un día ya no es "nuevo": se muestra tranquilo (ámbar), no en rojo.
        final fresh = list.any((u) => u.lastAt == null || DateTime.now().difference(u.lastAt!).inHours < 24);
        final tone = fresh ? AppColors.danger : const Color(0xFFB45309);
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
              Icon(Icons.mark_chat_unread_rounded, color: tone),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  fresh
                      ? (n == 1 ? '1 mensaje nuevo del guarda' : '$n mensajes nuevos de guardas')
                      : (n == 1 ? '1 mensaje del guarda sin leer' : '$n mensajes de guardas sin leer'),
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: tone),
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
                        decoration: BoxDecoration(color: AppColors.danger, borderRadius: BorderRadius.circular(10)),
                        child: Text('${u.count}',
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900)),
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
