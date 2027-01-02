/// Envía una consulta de Supabase YA y una sola vez.
///
/// Las consultas de Supabase (`supabase.from(...).select()`, `supabase.rpc(...)`) son "perezosas": no salen hasta
/// que alguien las espera, y CADA espera (`await`, `then`, `Future.wait`) las vuelve a enviar. Guardar una en una
/// variable y esperarla dos veces (primero en un `Future.wait` y luego para leer el resultado) pide el dato dos
/// veces al servidor. Esto la convierte en un `Future` normal: sale en este momento y su resultado se puede leer
/// las veces que haga falta.
Future<T> runOnce<T>(Future<T> query) => query.then((v) => v);
