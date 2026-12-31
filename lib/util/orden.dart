import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestTransformBuilder;

/// En qué orden sale una lista que se le pide a la base. Es el ÚNICO archivo de `lib/` que llama a `.order(`.
///
/// La librería ordena de MAYOR A MENOR si no se le dice el sentido, al revés que SQL. Por eso aquí no hay sentido por
/// omisión: quien pide una lista elige una de estas cinco formas. Diseño: docs/disenos/orden-de-las-listas.md.
///
/// Una consulta nueva se agrega también a `supabase/tests/orden_de_las_listas.sql`: allí se comprueba que la columna
/// exista (la base rechaza la consulta entera si no) y `test/orden_de_listas_test.dart` compara esa lista con el código.
///
/// El desempate es obligatorio donde dos filas pueden empatar: sin él saldrían en un orden distinto cada vez, y el
/// siguiente guardado las numeraría así.
extension OrdenDeLaLista<T> on PostgrestTransformBuilder<T> {
  /// Lo que la empresa ordena a mano (`sort_order`): puestos, puntos, casas, números de emergencia…
  PostgrestTransformBuilder<T> ordenDeLaEmpresa({required String desempate}) =>
      order('sort_order', ascending: true).order(desempate, ascending: true);

  /// De la A a la Z: nombres y claves.
  PostgrestTransformBuilder<T> alfabetico(String columna) => order(columna, ascending: true);

  /// Lo que se lee en el orden en que pasó.
  PostgrestTransformBuilder<T> primeroLoMasViejo(String columna, {required String desempate}) =>
      order(columna, ascending: true).order(desempate, ascending: true);

  /// Historiales y bandejas. Con tope de filas, se pierde lo viejo.
  PostgrestTransformBuilder<T> primeroLoMasNuevo(String columna) => order(columna, ascending: false);

  /// Primero lo que nadie ha tomado (la columna vacía) y después lo que se tomó hace menos; [desempate], del más nuevo al más viejo.
  /// Con tope de filas, se pierde lo que se tomó hace más tiempo, nunca lo pendiente.
  PostgrestTransformBuilder<T> primeroLoPendiente(String columna, {required String desempate}) =>
      order(columna, ascending: false, nullsFirst: true).order(desempate, ascending: false);
}
