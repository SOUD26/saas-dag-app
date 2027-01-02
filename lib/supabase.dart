import 'package:supabase_flutter/supabase_flutter.dart';

SupabaseClient get supabase => Supabase.instance.client;

/// Filtro de tiempo real por empresa (la base ya limita por permisos; esto evita trabajo de más).
PostgresChangeFilter? companyFilter(String? companyId) => companyId == null
    ? null
    : PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'company_id', value: companyId);

/// Tope de filas de las listas (el mismo que ya aplica Supabase): ninguna consulta queda sin límite escrito.
const kMaxRows = 1000;

/// Tope de los historiales que crecen sin fin: se piden los más nuevos.
const kHistoryRows = 500;
