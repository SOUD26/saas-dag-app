#!/usr/bin/env bash
# Prueba del candado de Condominios (.github/scripts/candado-condominio.sh): qué PR deja pasar y cuál frena.
# Uso: bash ci/barrera/candado-condominio-prueba.sh
set -u
mal=0
# caso <nombre> <rama> <etiqueta> <salida esperada> <archivos...>
caso() {
  local nombre="$1" rama="$2" etiqueta="$3" espera="$4"; shift 4
  printf '%s\n' "$@" | bash "$C" "$rama" "$etiqueta" >/tmp/candado.out 2>&1; local dio=$?
  if [ "$dio" = "$espera" ]; then echo "ok   $nombre"
  else echo "MAL  $nombre: salió $dio y se esperaba $espera"; sed 's/^/       /' /tmp/candado.out; mal=1; fi
}
M=supabase/migrations/20270101193000_condo_unidades.sql
# Migraciones de juguete: el candado lee su CONTENIDO (qué objetos crea o cambia), no solo su nombre.
RAIZ="$(pwd)"; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/supabase/migrations" "$T/.github/scripts"; cp .github/scripts/candado-* "$T/.github/scripts/"; cd "$T" || exit 1
C="${CANDADO:-$T/.github/scripts/candado-condominio.sh}"
sql() { cat > "supabase/migrations/$1"; }
sql 20270101193000_condo_unidades.sql <<'SQL'
create table public.condo_units (id uuid primary key, site_id uuid references public.sites(id));
alter table public.condo_units enable row level security;
create policy condo_units_leer on public.condo_units for select using (private.condo_puede_ver(site_id));
create or replace function private.condo_puede_ver(p_site uuid) returns boolean language sql stable as $$ select true $$;
insert into public.permissions (key, label, module) values ('condo.unidades', 'Unidades', 'condominio');
SQL
sql 20270101193000_turnos.sql <<'SQL'
create or replace function public.shift_start(p uuid) returns void language sql as $$ select 1 $$;
SQL
sql 20270101193000_turnos_condominio.sql <<'SQL'
alter table public.shifts add column nota text;
SQL
sql 20270102193000_condo.sql <<'SQL'
create table public.condo_avisos (id uuid primary key);
SQL
sql 20270103193000_unidades_condominio.sql <<'SQL'
CREATE TABLE IF NOT EXISTS public.condo_pases (id uuid primary key);
SQL
sql 20270104193000_condo_y_panico.sql <<'SQL'
create table public.condo_cosas (id uuid primary key);
create or replace function public.trigger_panic(p_site uuid) returns uuid language sql as $$ select null::uuid $$;
SQL
sql 20270105193000_condo_toca_tabla_de_seguridad.sql <<'SQL'
create index condo_idx on public.alerts (site_id);
drop policy alerts_leer on public.alerts;
SQL
caso "Seguridad sola, rama cualquiera: no aplica"                 claude/x false 0 lib/screens/guard/guard_home.dart supabase/migrations/20270101193000_turnos.sql
caso "Condominios solo lo suyo, rama cualquiera"                  claude/x false 0 lib/condominio/unidades.dart "$M" supabase/tests/condo_unidades.sql
caso "Condominios + Seguridad, rama SIN nombre condo (H-35)"      claude/x false 1 "$M" lib/screens/guard/guard_home.dart
caso "Condominios + prueba de Seguridad, rama cualquiera"         claude/x false 1 "$M" supabase/tests/panico.sql
caso "Condominios + CI, rama cualquiera"                          claude/x false 1 lib/condominio/a.dart .github/workflows/build.yml
caso "Condominios + compartido sin etiqueta"                      claude/x false 1 "$M" docs/estabilidad.md
caso "Condominios + compartido con etiqueta"                      claude/x true  0 "$M" docs/estabilidad.md
caso "Etiqueta no abre Seguridad"                                 claude/x true  1 "$M" lib/screens/supervisor/home.dart
caso "Rama condo/* que solo toca Seguridad"                       condo/isaac/x false 1 lib/screens/guard/guard_home.dart
caso "Rama condo/* con lo suyo"                                   condo/isaac/x false 0 lib/condominio/a.dart docs/condominio/contrato.md
caso "Solo documento de Condominios desde Seguridad: no aplica"   claude/x false 0 docs/condominio/contrato.md lib/screens/guard/guard_home.dart
caso "Migración de Seguridad con 'condo' fuera del prefijo"       claude/x false 0 supabase/migrations/20270101193000_turnos_condominio.sql
caso "Condominios con sus pantallas de antes (lib/screens/condo)"   claude/x false 0 "$M" lib/screens/condo/resident_home.dart
G=lib/screens/guard/guard_home.dart
caso "Migración llamada _condo.sql (sin guion final) + Seguridad: frena"      claude/x false 1 supabase/migrations/20270102193000_condo.sql $G
caso "Migración con otro nombre que crea tablas condo_ + Seguridad: frena"    claude/x false 1 supabase/migrations/20270103193000_unidades_condominio.sql $G
caso "Función de servidor condo-* + Seguridad: frena"                         claude/x false 1 supabase/functions/condo-invite/index.ts $G
caso "Función de servidor condo-* sola: pasa"                                 claude/x false 0 supabase/functions/condo-invite/index.ts
caso "Migración _condo_ que reescribe una función de Seguridad: frena"        claude/x false 1 supabase/migrations/20270104193000_condo_y_panico.sql
caso "La misma, con etiqueta: pasa (compartido con contrato)"                 claude/x true  0 supabase/migrations/20270104193000_condo_y_panico.sql
caso "Migración _condo_ con índice y política sobre una tabla de Seguridad"   claude/x false 1 supabase/migrations/20270105193000_condo_toca_tabla_de_seguridad.sql
caso "Dice qué objeto ajeno toca"                                             claude/x false 1 supabase/migrations/20270104193000_condo_y_panico.sql
grep -q "public.trigger_panic" /tmp/candado.out && echo "ok   nombra public.trigger_panic" || { echo "MAL  no nombra el objeto ajeno"; mal=1; }
caso "Migración borrada del PR (ya no existe el archivo): no revienta"        claude/x false 0 supabase/migrations/20270109193000_que_no_existe.sql
caso "PR vacío"                                                   claude/x false 0 ""
[ "$mal" = 0 ] && echo "Candado de Condominios: todos los casos como se esperaba."
exit "$mal"
