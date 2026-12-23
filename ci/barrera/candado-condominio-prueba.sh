#!/usr/bin/env bash
# Prueba del candado de Condominios (.github/scripts/candado-condominio.sh): qué PR deja pasar y cuál frena.
# Uso: bash ci/barrera/candado-condominio-prueba.sh
set -u
C=.github/scripts/candado-condominio.sh
mal=0
# caso <nombre> <rama> <etiqueta> <salida esperada> <archivos...>
caso() {
  local nombre="$1" rama="$2" etiqueta="$3" espera="$4"; shift 4
  printf '%s\n' "$@" | bash "$C" "$rama" "$etiqueta" >/tmp/candado.out 2>&1; local dio=$?
  if [ "$dio" = "$espera" ]; then echo "ok   $nombre"
  else echo "MAL  $nombre: salió $dio y se esperaba $espera"; sed 's/^/       /' /tmp/candado.out; mal=1; fi
}
M=supabase/migrations/20270101193000_condo_unidades.sql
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
caso "PR vacío"                                                   claude/x false 0 ""
[ "$mal" = 0 ] && echo "Candado de Condominios: todos los casos como se esperaba."
exit "$mal"
