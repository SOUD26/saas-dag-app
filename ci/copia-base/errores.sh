# El registro de GitHub es público: un error sale en una línea, cortada y sin servidor, usuario ni dirección.
falla() { echo "::error::$1: $( { grep -m1 -iE 'error|fatal' "$2" || head -1 "$2"; } 2>/dev/null \
  | sed -E 's/::error:://g; s/"[^"]*"/"…"/g; s/([0-9]{1,3}\.){3}[0-9]{1,3}/…/g; s/[A-Za-z0-9_.@-]+\.(com|co|net|io)(:[0-9]+)?/…/g; s/eyJ[A-Za-z0-9_.-]+/…/g; s/postgres\.[a-z0-9]+/…/g' | cut -c1-200)" >&2; exit 1; }
