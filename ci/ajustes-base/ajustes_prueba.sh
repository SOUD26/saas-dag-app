#!/usr/bin/env bash
# Prueba de ajustes.sh con un Supabase de juguete (sin red): qué cambia, qué no toca y cuándo frena.
set -u
A="$(cd "$(dirname "$0")" && pwd)/ajustes.sh"; J="$(mktemp -d)"; trap 'rm -rf "$J"' EXIT; mal=0; mkdir "$J/bin"
cat > "$J/bin/curl" <<'F'
#!/usr/bin/env bash
m=GET; d=""; o=/dev/null; u=""
while [ $# -gt 0 ]; do case "$1" in -X) m="$2"; shift ;; -o) o="$2"; shift ;; --data) d="$2"; shift ;; -m|-w|-H) shift ;; https:*) u="$1" ;; esac; shift; done
echo "$m $u $d" >> "$J/pedidos"
f="$J/pg"; case "$u" in */postgrest) f="$J/api" ;; esac
[ "$m" = GET ] || { [ -e "$J/rechaza" ] && { echo '{"message":"no permitido"}' > "$o"; printf 403; exit 0; }; case "$d" in *'"db_pool":null'*) echo '{"message":"expected number, received null"}' > "$o"; printf 400; exit 0 ;; esac; [ -e "$J/ignora" ] || { case "$m" in PUT) jq -c 'del(.restart_database)' <<< "$d" > "$f.n" ;; *) jq -c --argjson n "$d" '. + $n' "$f" > "$f.n" ;; esac; mv "$f.n" "$f"; }; }
cat "$f" > "$o"; printf 200
F
chmod +x "$J/bin/curl"
caso() { # caso nombre salida-esperada valores ref-accion...  (deja $J/sale)
  local n="$1" esp="$2"; echo "$3" > "$J/v.json"; shift 3; : > "$J/pedidos"
  J="$J" PATH="$J/bin:$PATH" VALORES="$J/v.json" SUPABASE_ACCESS_TOKEN=x bash "$A" "$@" > "$J/sale" 2>&1; local r=$?
  [ "$r" = "$esp" ] && echo "ok   $n" || { echo "MAL  $n (salió $r)"; cat "$J/sale"; mal=1; }
}
mira() { if eval "$2"; then echo "ok   $1"; else echo "MAL  $1"; cat "$J/sale" "$J/pedidos"; mal=1; fi; }
de_cero() { rm -f "$J/rechaza" "$J/ignora"; echo '{}' > "$J/pg"; echo '{"db_pool":null,"jwt_secret":"SECRETO"}' > "$J/api"; }
V='{"staging":{"shared_buffers":"128MB","db_pool":5}}'
de_cero; caso "aplica los dos en staging" 0 "$V" staging aplicar
mira "le habla solo a staging, con reinicio" 'grep -q "PUT .*vculw.*restart_database" "$J/pedidos" && ! grep -q tkjga "$J/pedidos"'
caso "repetir no cambia nada" 0 "$V" staging aplicar;  mira "sin PUT ni PATCH al repetir" '! grep -qE "^(PUT|PATCH)" "$J/pedidos"'
de_cero; caso "la real, si no está en el archivo, no se toca" 0 "$V" real aplicar; mira "la real no recibió cambios" '! grep -qE "^(PUT|PATCH)" "$J/pedidos"'
de_cero; echo '{"shared_buffers":"128MB","work_mem":"4MB"}' > "$J/pg"; echo '{"db_pool":5}' > "$J/api"; caso "volver atrás" 0 '{"real":{"shared_buffers":null,"db_pool":10}}' real aplicar
mira "quita solo lo suyo" '[ "$(cat "$J/pg")" = "{\"work_mem\":\"4MB\"}" ] && [ "$(jq .db_pool "$J/api")" = 10 ]'
de_cero; caso "db_pool en null: frena" 1 '{"real":{"shared_buffers":null,"db_pool":null}}' real aplicar; mira "sin cambiar nada a medias" '[ ! -s "$J/pedidos" ]'
de_cero; caso "ver no cambia nada" 0 "$V" staging ver; mira "no imprime la clave" '! grep -q SECRETO "$J/sale" && ! grep -qE "^(PUT|PATCH)" "$J/pedidos"'
de_cero; caso "3 conexiones: frena" 1 '{"real":{"db_pool":3}}' real aplicar; mira "sin pedir nada" '[ ! -s "$J/pedidos" ]'
de_cero; caso "16MB: frena" 1 '{"real":{"shared_buffers":"16MB"}}' real aplicar
de_cero; caso "un ajuste desconocido: frena" 1 '{"real":{"max_connections":5}}' real aplicar
de_cero; touch "$J/rechaza"; caso "Supabase no lo permite: frena" 1 "$V" staging aplicar
de_cero; touch "$J/ignora"; caso "dice que sí pero no quedó: frena" 1 "$V" staging aplicar
exit $mal
