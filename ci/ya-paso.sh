#!/usr/bin/env bash
# ¿Este trabajo ya pasó completo con este mismo código? Única dueña de la regla: qué se compara y qué no cuenta.
# La usa .github/actions/ya-paso en los trabajos largos de un pull request. Detalle: docs/ci-y-entorno.md.
#
# Uso: EVENTO=<evento de GitHub> INTENTO=<número de intento> bash ci/ya-paso.sh <trabajo>
# Escribe en $GITHUB_OUTPUT (o en pantalla):
#   llave   nombre con el que se anota que pasó. Vacía = no se busca ni se anota nada: corre todo.
#   buscar  true solo si se puede aprovechar una corrida anterior.
#   solo_documentos  true si el PR, unido con app-login, no cambia nada más que documentos: no hay código que probar.
#
# La llave cambia, y entonces corre todo, si cambia cualquier archivo que no sea un documento (también si cambió en
# app-login: en un PR se compara lo que quedaría al fusionar), si es otro trabajo u otro día (hay pruebas que miran la
# hora de verdad). Al publicar o a mano la llave va vacía: ahí nunca se salta nada. Repetir a mano una corrida que ya
# pasó ("Re-run all jobs") tampoco busca: sirve para obligar a correr todo.
#
# Los documentos se BORRAN de la copia de este equipo: si una prueba leyera uno, fallaría aquí mismo. Así no hay que
# confiar en que nadie los lee.
set -euo pipefail
TRABAJO="${1:?falta el trabajo}"
SALIDA="${GITHUB_OUTPUT:-/dev/stdout}"

# Lo único que no cuenta. En carpetas de código un .md sí cuenta.
documento() { case "$1" in docs/*.md|CLAUDE.md|README.md) return 0;; *) return 1;; esac; }

sin_llave() { { echo "llave="; echo "buscar=false"; echo "solo_documentos=false"; } >> "$SALIDA"; echo "Corre todo: $1"; exit 0; }

[ "${EVENTO:-}" = pull_request ] || sin_llave "no es un pull request."
[[ "$TRABAJO" =~ ^[a-z0-9-]+$ ]] || { echo "::error::Nombre de trabajo inválido: solo minúsculas, números y guiones."; exit 1; }

lista="$(mktemp)"; trap 'rm -f "$lista"' EXIT
# core.quotePath=false y -z: un nombre con tildes o espacios entra igual que los demás.
git -c core.quotePath=false ls-tree -r -z HEAD > "$lista" || sin_llave "no se pudo leer el código."
[ -s "$lista" ] || sin_llave "el código salió vacío."
documentos=()
sin_documentos() { while IFS= read -r -d '' fila; do
  documento "${fila#*$'\t'}" || printf '%s\0' "$fila"
done < "$1" | sha256sum | cut -d' ' -f1; }
huella="$(sin_documentos "$lista")"
while IFS= read -r -d '' fila; do
  if documento "${fila#*$'\t'}"; then documentos+=("${fila#*$'\t'}"); fi
done < "$lista"
[ "${#documentos[@]}" = 0 ] || rm -f -- "${documentos[@]}"

buscar=false; [ "${INTENTO:-}" = 1 ] && buscar=true

# En un PR, HEAD es la unión con app-login y su primer padre es app-login (lo mismo usa ci/recorridos-correr.sh). Si sin
# contar documentos son iguales, el PR no trae código. Ante cualquier duda, false: corre todo.
solo=false
read -r base otro <<< "$(git cat-file -p HEAD | awk '$1 == "parent" { print $2 }' | paste -sd' ')"
if [ "$buscar" = true ] && [ -n "${otro:-}" ]; then
  git cat-file -e "$base^{tree}" 2>/dev/null || git fetch -q --depth=1 origin "$base" 2>/dev/null || true
  if git -c core.quotePath=false ls-tree -r -z "$base" > "$lista" 2>/dev/null && [ -s "$lista" ]; then
    [ "$(sin_documentos "$lista")" != "$huella" ] || solo=true
  fi
fi
{ echo "llave=probado-$TRABAJO-$(date -u +%Y%m%d)-$huella"; echo "buscar=$buscar"; echo "solo_documentos=$solo"; } >> "$SALIDA"
echo "Código a probar: $huella (sin contar ${#documentos[@]} documentos). Solo documentos: $solo."
