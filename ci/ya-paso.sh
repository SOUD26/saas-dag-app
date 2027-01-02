#!/usr/bin/env bash
# ¿Este trabajo ya pasó completo con este mismo código? Única dueña de la regla: qué se compara y qué no cuenta.
# La usa .github/actions/ya-paso en los trabajos largos de un pull request. Detalle: docs/ci-y-entorno.md.
#
# Uso: EVENTO=<evento de GitHub> INTENTO=<número de intento> bash ci/ya-paso.sh <trabajo>
# Escribe en $GITHUB_OUTPUT (o en pantalla):
#   llave   nombre con el que se anota que pasó. Vacía = no se busca ni se anota nada: corre todo.
#   buscar  true solo si se puede aprovechar una corrida anterior.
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

sin_llave() { { echo "llave="; echo "buscar=false"; } >> "$SALIDA"; echo "Corre todo: $1"; exit 0; }

[ "${EVENTO:-}" = pull_request ] || sin_llave "no es un pull request."
[[ "$TRABAJO" =~ ^[a-z0-9-]+$ ]] || { echo "::error::Nombre de trabajo inválido: solo minúsculas, números y guiones."; exit 1; }

lista="$(mktemp)"; trap 'rm -f "$lista"' EXIT
# core.quotePath=false y -z: un nombre con tildes o espacios entra igual que los demás.
git -c core.quotePath=false ls-tree -r -z HEAD > "$lista" || sin_llave "no se pudo leer el código."
[ -s "$lista" ] || sin_llave "el código salió vacío."
documentos=()
huella="$(while IFS= read -r -d '' fila; do
  documento "${fila#*$'\t'}" || printf '%s\0' "$fila"
done < "$lista" | sha256sum | cut -d' ' -f1)"
while IFS= read -r -d '' fila; do
  if documento "${fila#*$'\t'}"; then documentos+=("${fila#*$'\t'}"); fi
done < "$lista"
[ "${#documentos[@]}" = 0 ] || rm -f -- "${documentos[@]}"

buscar=false; [ "${INTENTO:-}" = 1 ] && buscar=true
{ echo "llave=probado-$TRABAJO-$(date -u +%Y%m%d)-$huella"; echo "buscar=$buscar"; } >> "$SALIDA"
echo "Código a probar: $huella (sin contar ${#documentos[@]} documentos)."
