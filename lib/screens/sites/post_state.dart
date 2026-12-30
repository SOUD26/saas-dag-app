import 'package:flutter/material.dart';

import '../../theme.dart';
import '../../util/clock.dart';
import '../supervisor/site_board.dart' show SiteLevel, SiteLevels;

// Cómo está cada puesto, dicho en pantalla. Quién está, si pide guarda y desde cuándo está solo lo contesta la base
// (`private.post_state`, en `post_states`); aquí solo se pone en palabras, las mismas para supervisor, monitoreo y administración
// (docs/disenos/estado-del-puesto.md). Ninguna pantalla lo deduce de quién tiene turno ni de quién recibió.

/// [unknown]: la base mandó algo que esta versión no entiende. Nunca cuenta como en orden.
enum PostStatus { occupied, off, coming, empty, unknown }

/// Alguien que está en el puesto.
class PostPerson {
  PostPerson(Map f)
      : id = f['guard_id'] as String?,
        name = (f['name'] as String?) ?? 'Una persona',
        since = _at(f['since']),
        covers = f['cover'] == true,
        away = f['away'] as String?;
  final String? id;
  final String name;
  final DateTime? since;
  final bool covers;

  /// "está fuera del sitio desde las…" o "no reporta desde las…": la frase de la alerta, hecha en la base.
  final String? away;
}

DateTime? _at(Object? v) => DateTime.tryParse('${v ?? ''}')?.toLocal();

// Toda hora que no es de hoy lleva su día.
String _from(DateTime d, DateTime? now) => switch (fmtDayName(d, now: now)) { null => 'desde las ${timeOf(d)}', final day => 'desde el $day, ${timeOf(d)}' };
String _before(DateTime d, DateTime? now) => switch (fmtDayName(d, now: now)) { null => 'antes de las ${timeOf(d)}', final day => 'antes del $day, ${timeOf(d)}' };
String _when(DateTime d, DateTime? now) => switch (fmtDayName(d, now: now)) { null => 'a las ${timeOf(d)}', final day => 'el $day, ${timeOf(d)}' };

class PostState {
  PostState._(this.id, this.name, this.siteId, this.site, this.status, this.level, this.since, this.alertAt, this.noShift, this.people, this.goes,
      this.goesUntil, this.goesLate);

  factory PostState(Map f, {String? site}) {
    final goes = f['coming'] as Map?;
    final status = switch (f['state']) {
      'occupied' => PostStatus.occupied,
      'off' => PostStatus.off,
      'coming' => PostStatus.coming,
      'empty' => PostStatus.empty,
      _ => PostStatus.unknown,
    };
    final level = switch (f['level']) {
      'ok' => SiteLevel.ok,
      'yellow' => SiteLevel.yellow,
      'orange' => SiteLevel.orange,
      'red' => SiteLevel.red,
      _ => SiteLevel.unknown,
    };
    return PostState._(
      '${f['post_id']}',
      (f['post'] as String?) ?? 'Puesto',
      f['site_id'] as String?,
      site ?? f['site'] as String?,
      status,
      status == PostStatus.unknown && level == SiteLevel.ok ? SiteLevel.unknown : level,
      _at(f['since']),
      _at(f['red_at']),
      f['no_shift'] == true,
      [for (final p in f['people'] as List? ?? const []) PostPerson(p as Map)],
      goes == null ? null : (goes['name'] as String?) ?? 'Alguien',
      _at(goes?['until']),
      goes?['late'] == true,
    );
  }

  final String id;
  final String name;
  final String? siteId;
  final String? site;
  final PostStatus status;
  final SiteLevel level;

  /// Desde cuándo pide guarda y no lo tiene.
  final DateTime? since;

  /// A qué hora se pone en rojo; nulo si ya lo está o no va a estarlo.
  final DateTime? alertAt;

  /// Pide guarda, nunca entró nadie y no hay turno cargado.
  final bool noShift;
  final List<PostPerson> people;

  /// Quién va o viene, hasta qué hora se le espera, y si ya se pasó.
  final String? goes;
  final DateTime? goesUntil;
  final bool goesLate;

  /// Pide guarda a esta hora y no lo tiene, vaya alguien o no.
  bool get alone => status == PostStatus.empty || status == PostStatus.coming;

  /// "Garita", o "Garita, en Casa," donde se ven varios sitios.
  String placed(bool manySites) => manySites && site != null ? '$name, en $site,' : name;

  /// Lo que se lee del puesto en las tres pantallas.
  String text({DateTime? now}) => switch (status) {
        PostStatus.occupied => _manned(now),
        PostStatus.off => '$name: no pide guarda a esta hora.',
        PostStatus.coming => '$name sin guarda. $goes va en camino${goesUntil == null ? '' : ': debe llegar ${_before(goesUntil!, now)}'}. Si tarda, llámelo.',
        PostStatus.empty => _empty(now),
        PostStatus.unknown => '$name: $kPostsUnread',
      };

  String _manned(DateTime? now) {
    final many = people.length > 1;
    String one(PostPerson p) => '${p.name}${p.covers ? ' cubre' : ''}${p.since == null ? '' : ', ${_from(p.since!, now)}'}';
    final away = [
      for (final p in people)
        if (p.away case final a?) '${many ? '${p.name} $a' : '${a[0].toUpperCase()}${a.substring(1)}'}. Llámelo.',
    ];
    final next = goes == null
        ? null
        : goesUntil == null
            ? 'Viene $goes.'
            : goesLate
                ? '$goes debía llegar ${_before(goesUntil!, now)} y no ha llegado.'
                : 'Viene $goes: debe llegar ${_before(goesUntil!, now)}.';
    return ['$name: ${people.map(one).join(', y ')}.', ...away, if (next != null) next].join(' ');
  }

  String _empty(DateTime? now) {
    final from = since == null ? '' : ' ${_from(since!, now)}';
    if (goes != null && goesUntil != null) {
      return '$name sin guarda$from. $goes debía llegar ${_before(goesUntil!, now)} y no ha llegado. Llámelo o mande a otra persona.';
    }
    if (noShift) return '$name sin guarda y sin turno cargado. Mande a alguien y cargue el turno.';
    if (alertAt != null) return '$name sin guarda$from. Si nadie lo recibe, ${_when(alertAt!, now)} suena la alerta.';
    return '$name sin guarda$from. Llame a quien debía estar o mande a alguien.';
  }
}

/// Lo que se dice cuando no se pudo leer el estado de los puestos.
const kPostsUnread = 'No se pudo confirmar cómo están los puestos. Vuelva a actualizar.';

/// Los puestos de una fila de `supervisor_overview`. Nulo si no vino el dato: entonces no se sabe.
List<PostState>? postsOf(Map<String, dynamic> site) => switch (site['post_states']) {
      final List l => [for (final x in l) PostState(x as Map, site: site['name'] as String?)],
      _ => null,
    };

/// Los de varios sitios juntos. Nulo si falta el de alguno: no se puede decir que todos están bien.
List<PostState>? postsOfAll(Iterable<Map<String, dynamic>>? sites) {
  if (sites == null) return null;
  final out = <PostState>[];
  for (final s in sites) {
    final p = postsOf(s);
    if (p == null) return null;
    out.addAll(p);
  }
  return out;
}

/// El peor de todos; `ok` si no hay ninguno.
SiteLevel worstOf(Iterable<PostState> posts) =>
    posts.fold(SiteLevel.ok, (worst, p) => p.level.index > worst.index ? p.level : worst);

/// En corto, para un letrero o una etiqueta: qué puesto está solo y a cuál va alguien. Nulo si ninguno pide nada.
String? aloneShort(Iterable<PostState> posts) {
  final empty = [for (final p in posts) if (p.status == PostStatus.empty) p.name];
  final coming = [for (final p in posts) if (p.status == PostStatus.coming) p];
  final parts = [
    if (empty.length > 2) '${empty.length} puestos sin guarda' else if (empty.isNotEmpty) '${empty.join(' y ')} sin guarda',
    for (final p in coming) '${p.goes} va en camino a ${p.name}',
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

/// Cuando no hay alertas por atender: qué puestos siguen solos. Nulo si ninguno. [manySites]: la lista es de varios sitios.
String? noAlertsButAlone(List<PostState> posts, {bool manySites = false}) {
  final alone = [for (final p in posts) if (p.alone) p];
  return switch (alone) {
    [] => null,
    [final p] => 'No hay alertas abiertas, pero ${p.placed(manySites)} sigue sin guarda.',
    _ => 'No hay alertas abiertas, pero ${alone.length} puestos siguen sin guarda.',
  };
}

/// Lo mismo en el panel de la administración, que además lleva al sitio o a la lista.
String panelAlone(List<PostState> alone, {DateTime? now}) => switch (alone) {
      [final p] => 'No hay alertas por revisar, pero ${p.placed(true)} está sin guarda'
          '${p.status == PostStatus.coming ? ' y ${p.goes} va en camino' : p.since == null ? '' : ' ${_from(p.since!, now)}'}. '
          'Toque para abrir el sitio.',
      _ => 'No hay alertas por revisar, pero hay ${alone.length} puestos sin guarda. Toque para verlos.',
    };

/// Un puesto en una línea: su color y su texto completo.
class PostStateLine extends StatelessWidget {
  const PostStateLine(this.post, {super.key, this.confirmed = true, this.padding = const EdgeInsets.only(bottom: 8)});
  final PostState post;

  /// Falso: el dato es viejo. Lo malo conserva su color; lo que estaba bien no sale en verde.
  final bool confirmed;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final level = post.level == SiteLevel.ok && !confirmed ? SiteLevel.unknown : post.level;
    return Padding(
      padding: padding,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.only(top: 5, right: 8),
          child: Container(width: 9, height: 9, decoration: BoxDecoration(color: SiteLevels.colors(level).$1, shape: BoxShape.circle)),
        ),
        Expanded(
          child: Text(post.text(),
              style: TextStyle(
                  color: level == SiteLevel.red ? AppColors.danger : AppColors.ink,
                  fontWeight: post.alone ? FontWeight.w700 : FontWeight.w600,
                  height: 1.3)),
        ),
      ]),
    );
  }
}

/// "No se pudo confirmar cómo están los puestos."
class PostsUnread extends StatelessWidget {
  const PostsUnread({super.key});

  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.only(bottom: 8),
        child: Text(kPostsUnread, style: TextStyle(color: AppColors.muted, fontWeight: FontWeight.w700)),
      );
}
