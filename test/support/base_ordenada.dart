/// Contesta como la base de verdad: OBEDECE el orden y el tope que trae la consulta (`order=a.asc.nullslast,b.desc…`), con
/// los filtros `columna=eq.valor` de las columnas que traen las filas. Si la app pide al revés, le llega al revés; una respuesta
/// fija dejaría la prueba en verde con la falla puesta.
///
/// Las filas se dan desordenadas a propósito: sin `order` en la consulta salen así.
Object? Function(Uri) comoLaBase(List<Map<String, Object?>> filas) => (Uri u) {
      final q = u.queryParameters;
      final out = [
        for (final f in filas)
          if (q.entries.every((e) => !e.value.startsWith('eq.') || !f.containsKey(e.key) || '${f[e.key]}' == e.value.substring(3))) f,
      ];
      final pedido = [for (final p in (q['order'] ?? '').split(',')) if (p.isNotEmpty) p.split('.')];
      for (final p in pedido) {
        for (final f in out) {
          if (!f.containsKey(p.first)) throw 'la consulta de ${u.path} ordena por ${p.first}, que no está en las filas de la prueba';
        }
      }
      out.sort((a, b) {
        for (final [columna, sentido, ...] in pedido) {
          final x = a[columna], y = b[columna];
          if (x == y) continue;
          if (x == null) return 1; // nullslast
          if (y == null) return -1;
          final c = x is num && y is num ? x.compareTo(y) : '$x'.compareTo('$y');
          if (c != 0) return sentido == 'desc' ? -c : c;
        }
        return 0;
      });
      return out.take(int.tryParse(q['limit'] ?? '') ?? 1000).toList();
    };
