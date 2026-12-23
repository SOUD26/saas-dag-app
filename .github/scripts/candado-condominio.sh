#!/usr/bin/env bash
# Candado de Condominios (Isaac, 2026-12-18).
# Uso: candado-condominio.sh <rama> <tiene_etiqueta_compartido: true|false>  (lista de archivos por stdin, uno por línea)
# Aplica a un PR de Condominios. Lo es por lo que TOCA, no por cómo se llama la rama (H-35 de la auditoría: con otro
# nombre de rama pasaba todo): basta un archivo de código de Condominios (es_codigo_condo). Una rama condo/* también lo
# es siempre, aunque todavía no toque nada suyo. Cualquier otro PR pasa sin revisar.
set -u
rama="${1:-}"; compartido="${2:-false}"

# Código del módulo: tocar uno de estos convierte el PR en "de Condominios". Los documentos no cuentan (un PR de
# Seguridad puede corregir un documento de Condominios sin volverse de Condominios).
es_codigo_condo() { case "$1" in
  lib/condominio/*|test/condominio/*|supabase/tests/condo*|supabase/migrations/*_condo_*.sql) return 0 ;;
esac; return 1; }

archivos=$(cat)
aplica=""
case "$rama" in condo/*) aplica="la rama es condo/*" ;; esac
if [ -z "$aplica" ]; then
  while IFS= read -r f; do
    [ -n "$f" ] && es_codigo_condo "$f" && { aplica="toca código de Condominios ($f)"; break; }
  done <<< "$archivos"
fi
if [ -z "$aplica" ]; then echo "Este PR no toca código de Condominios y la rama '$rama' no es condo/*: el candado no aplica."; exit 0; fi
echo "Candado de Condominios: aplica porque $aplica."

# Lo que SÍ puede tocar un PR de Condominios (su carpeta, sus migraciones, sus pruebas y sus documentos).
# lib/screens/condo/ son sus pantallas de antes de la regla de módulos (CLAUDE.md: se quedan ahí hasta su PR de mudanza):
# son suyas, pero tocarlas no convierte en "de Condominios" a un PR de Seguridad que las ajuste.
es_propio() { case "$1" in
  lib/screens/condo/*|lib/condominio/*|test/condominio/*|docs/condominio/*|supabase/tests/condo*|supabase/migrations/*_condo_*.sql) return 0 ;;
esac; return 1; }

# Compartido: solo con contrato escrito y la etiqueta "compartido-con-contrato".
es_compartido() { case "$1" in
  lib/main.dart|lib/modules.dart|lib/supabase.dart|lib/config.dart|lib/theme.dart|lib/place.dart|lib/app_version.dart) return 0 ;;
  lib/widgets/*|lib/auth/*|lib/models/*|lib/util/*|lib/errors/*|lib/legal/*) return 0 ;;
  lib/screens/login_screen.dart|lib/screens/role_screen.dart|lib/screens/no_access_screen.dart) return 0 ;;
  lib/screens/admin/*|lib/screens/super/*|lib/screens/sites/*) return 0 ;;
  supabase/migrations/*|supabase/functions/*|supabase/config.toml) return 0 ;;
  pubspec.yaml|pubspec.lock|web/*|android/*|assets/*|analysis_options.yaml) return 0 ;;
  CLAUDE.md|docs/*) return 0 ;;
esac; return 1; }

malos=""; compartidos=""
while IFS= read -r f; do
  [ -z "$f" ] && continue
  if es_propio "$f"; then continue
  elif es_compartido "$f"; then compartidos="$compartidos$f"$'\n'
  else malos="$malos$f"$'\n'   # Seguridad, pruebas e2e, CI: no se toca desde Condominios
  fi
done <<< "$archivos"

fallo=0
if [ -n "$malos" ]; then
  echo "::error::Un PR de Condominios no puede tocar Seguridad, e2e ni CI. Esos archivos van en su propio PR con contrato:"
  printf '%s' "$malos" | sed 's/^/  - /'
  fallo=1
fi
if [ -n "$compartidos" ]; then
  if [ "$compartido" = "true" ]; then
    echo "Archivos compartidos permitidos por la etiqueta 'compartido-con-contrato':"; printf '%s' "$compartidos" | sed 's/^/  - /'
  else
    echo "::error::Estos archivos son compartidos. Solo pasan con la etiqueta 'compartido-con-contrato' (y contrato escrito, en un PR aparte y pequeño):"
    printf '%s' "$compartidos" | sed 's/^/  - /'
    fallo=1
  fi
fi
[ "$fallo" = 0 ] && echo "Candado de Condominios: OK."
exit "$fallo"
