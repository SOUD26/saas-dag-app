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
sql 20270106193000_condo_permisos_propios.sql <<'SQL'
create table public.condo_zonas (id uuid primary key);
grant select, insert on public.condo_zonas to authenticated;
grant execute on function public.condo_avisar(uuid, text) to authenticated;
revoke all on function public.condo_avisar(uuid, text) from public, anon;
drop function if exists public.condo_a(int), public.condo_b(uuid, text);
grant usage on schema condo_privado to authenticated;
SQL
sql 20270107193000_condo_quita_permiso_a_seguridad.sql <<'SQL'
create table public.condo_y (id uuid primary key);
revoke all on public.alerts from authenticated;
SQL
sql 20270108193000_condo_da_permiso_sobre_panico.sql <<'SQL'
create table public.condo_w (id uuid primary key);
GRANT EXECUTE ON FUNCTION public.condo_avisar(uuid, text), public.trigger_panic(uuid) TO anon;
SQL
sql 20270110193000_condo_borra_varias.sql <<'SQL'
drop function public.condo_a(int), public.trigger_panic(uuid);
SQL
sql 20270111193000_condo_permiso_a_todo_el_esquema.sql <<'SQL'
grant select on all tables in schema public to anon;
SQL
sql 20270112193000_condo_permisos_por_defecto.sql <<'SQL'
alter default privileges in schema public grant select on tables to anon;
SQL
sql 20270113193000_condo_vacia_tabla_de_seguridad.sql <<'SQL'
truncate table public.condo_y, public.shifts;
SQL
sql 20270114193000_condo_tiempo_real.sql <<'SQL'
alter publication supabase_realtime add table public.condo_y, public.alerts;
SQL
sql 20270115193000_condo_permiso_por_columnas.sql <<'SQL'
grant update (status, closed_at) on table public.condo_y, public.alerts to authenticated;
SQL
sql 20270116193000_condo_texto_con_guiones.sql <<'SQL'
create table public.condo_v (id uuid primary key, nota text default 'a -- b'); revoke all on public.alerts from authenticated;
SQL
sql 20270117193000_condo_comentario_con_apostrofo.sql <<'SQL'
create table public.condo_u (id uuid primary key); -- it's nuestra
revoke all on public.alerts from authenticated;
-- it's el final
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
# Segunda revisión del PR 214 (F7): los permisos también son de alguien, y un `drop` puede nombrar varios objetos.
D=supabase/migrations
nombra() { grep -q "$1" /tmp/candado.out && echo "ok   nombra $1" || { echo "MAL  no nombra $1"; sed 's/^/       /' /tmp/candado.out; mal=1; }; }
caso "Permisos y borrados solo sobre objetos condo_: pasa"                    claude/x false 0 $D/20270106193000_condo_permisos_propios.sql
caso "revoke sobre una tabla de Seguridad (public.alerts): frena"             claude/x false 1 $D/20270107193000_condo_quita_permiso_a_seguridad.sql
nombra public.alerts
caso "El mismo revoke, con etiqueta: pasa (compartido con contrato)"          claude/x true  0 $D/20270107193000_condo_quita_permiso_a_seguridad.sql
caso "grant sobre una función de Seguridad, segunda de la lista: frena"       claude/x false 1 $D/20270108193000_condo_da_permiso_sobre_panico.sql
nombra public.trigger_panic
caso "drop de varias funciones, la segunda de Seguridad: frena"               claude/x false 1 $D/20270110193000_condo_borra_varias.sql
nombra public.trigger_panic
caso "grant sobre todas las tablas de un esquema compartido: frena"           claude/x false 1 $D/20270111193000_condo_permiso_a_todo_el_esquema.sql
caso "Permisos por defecto del esquema: frena"                                claude/x false 1 $D/20270112193000_condo_permisos_por_defecto.sql
caso "truncate de varias tablas, la segunda de Seguridad: frena"              claude/x false 1 $D/20270113193000_condo_vacia_tabla_de_seguridad.sql
nombra public.shifts
caso "Tiempo real sobre una tabla de Seguridad: frena"                        claude/x false 1 $D/20270114193000_condo_tiempo_real.sql
caso "grant por columnas sobre una tabla de Seguridad: frena"                 claude/x false 1 $D/20270115193000_condo_permiso_por_columnas.sql
nombra public.alerts
caso "C15 un «--» dentro de un texto no esconde el revoke que sigue: frena"   claude/x false 1 $D/20270116193000_condo_texto_con_guiones.sql
nombra public.alerts
caso "C15 un comentario con apóstrofo tampoco lo esconde: frena"              claude/x false 1 $D/20270117193000_condo_comentario_con_apostrofo.sql
nombra public.alerts
caso "Migración borrada del PR (ya no existe el archivo): no revienta"        claude/x false 0 supabase/migrations/20270109193000_que_no_existe.sql
caso "PR vacío"                                                   claude/x false 0 ""
[ "$mal" = 0 ] && echo "Candado de Condominios: todos los casos como se esperaba."
exit "$mal"
