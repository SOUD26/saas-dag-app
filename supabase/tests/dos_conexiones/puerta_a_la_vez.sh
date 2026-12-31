#!/usr/bin/env bash
# DOS TELÉFONOS A LA VEZ EN LA PUERTA DEL CUADERNO (docs/disenos/la-puerta-del-cuaderno.md, casos C19, C20, C21 y C35).
# Uso: puerta_a_la_vez.sh <url de la base de pruebas>. Escribe datos de verdad: SOLO en la réplica local de pruebas.
#   VECES=15  cuántas veces se repite cada cruce
set -u
DB="${1:?falta la url de la base}"; VECES="${VECES:-15}"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
COMUN="$(cd "$(dirname "$0")" && pwd)/comun"
q() { psql "$DB" -qAt -v ON_ERROR_STOP=1 "$@" 2>&1; }
r=""; t() { if [ "$2" = "1" ]; then r="$r"$'\n'"$1: ok"; else r="$r"$'\n'"$1: FALLA"; fi; }
id() { cat /proc/sys/kernel/random/uuid; }
q -c "grant usage on schema extensions to public" -f "$COMUN/latido.sql" -f "$COMUN/puerta.sql" -c "grant usage on schema puerta, latido to public" \
  -c "create table puerta.casos (n text primary key, c latido.caso, juan uuid, llave text) with (autovacuum_enabled = false)" > "$TMP/prep" || { echo "INFORME: FALLA no se pudo preparar: $(grep -m1 ERROR "$TMP/prep")"; exit 1; }
nuevo() { q -c "insert into puerta.casos (n, c) select '$1', latido.caso()" -c "update puerta.casos set juan = puerta.otro_guarda(c), llave = puerta.llave((c).g, (c).k) where n = '$1'" > /dev/null; }
de() { q -c "select $2 from puerta.casos where n = '$1'"; }
# Una anotación de Beto, de hace una hora. Quién la lleva: "llave", "beto" o "juan" (con su sesión, lo de Beto). Imprime la respuesta.
manda() {  # caso, quién, id, (opcional) segundos que tarda en guardar, marca que pone al contestar
  local u="(c).g" k=null due=null; [ "$2" = llave ] && k=llave; [ "$2" = juan ] && { u=juan; due="(c).g"; }
  { echo "begin;"; echo "select puerta.manda($u, $k, '$3', 'log', puerta.novedad(c, '$3'), '1 hour', puerta.contador('1 hour'), $due) from puerta.casos where n = '$1';"
    echo "\\! touch ${5:-$TMP/nada}"; echo "select from pg_sleep(${4:-0});"; echo "commit;"; } | psql "$DB" -qAt 2>&1 | grep -m1 -E '^\{|ERROR'; }
hay() { q -c "select (select count(*) from public.site_log where id = '$1' and author_id = $(de "$2" "quote_literal((c).g)")) || ' ' || (select count(*) from public.site_log where id = '$1')"; }
renglon() { q -c "select count(*) || ' ' || coalesce(max(answer), '') from private.note_inbox where id = '$1'"; }
espera_a() { local i; for i in $(seq 300); do [ -e "$1" ] && return; sleep 0.02; done; }

# ── C19: la misma anotación dos veces ──
nuevo c19; a="$(id)"; A="$(manda c19 llave "$a")"; B="$(manda c19 llave "$a")"; C="$(manda c19 beto "$a")"
t "C19 la misma, una tras otra, con la llave y luego con la sesión: una sola respuesta y un registro [$A | $B | $C | $(hay "$a" c19) | $(renglon "$a")]" \
  "$([[ "$A" = '{"answer": "aplicada"}' && "$B" = "$A" && "$C" = *'"aplicada"'* ]] && [ "$(hay "$a" c19)" = "1 1" ] && [ "$(renglon "$a")" = "1 aplicada" ] && echo 1)"
a="$(id)"; rm -f "$TMP/ya"; manda c19 llave "$a" 1.5 "$TMP/ya" > "$TMP/a" & espera_a "$TMP/ya"; B="$(manda c19 beto "$a")"; wait; A="$(cat "$TMP/a")"
t "C19 la segunda llega con la primera a medias: contesta \"otra vez\" o lo mismo, nunca otra cosa [$A | $B | $(hay "$a" c19)]" \
  "$([[ "$A" = *'"aplicada"'* ]] && [[ "$B" = *'"aplicada"'* || "$B" = *55P03* || "$B" = *'"otra_vez"'* ]] && [ "$(hay "$a" c19)" = "1 1" ] && echo 1)"
B="$(manda c19 beto "$a")"; t "C19 ... y al repetirla recibe lo mismo [$B]" "$([[ "$B" = *'"aplicada"'* ]] && [ "$(hay "$a" c19)$(renglon "$a")" = "1 11 aplicada" ] && echo 1)"
malos=""; for i in $(seq "$VECES"); do a="$(id)"; manda c19 llave "$a" > "$TMP/a" & manda c19 beto "$a" > "$TMP/b"; wait
  grep -hv '"aplicada"\|"otra_vez"' "$TMP/a" "$TMP/b" > "$TMP/raro"; [ ! -s "$TMP/raro" ] && [ "$(cat "$TMP/a" "$TMP/b" | wc -l)" = 2 ] && [ "$(hay "$a" c19)$(renglon "$a")" = "1 11 aplicada" ] || malos="$malos [$(cat "$TMP/a" "$TMP/b" | tr '\n' '|') $(hay "$a" c19)]"; done
t "C19 $VECES veces en el mismo instante, una con sesión y otra con llave: un registro$malos" "$([ -z "$malos" ] && echo 1)"

# ── C20: Juan entra mientras sube lo de Beto ──
uno=0; dos=0; malos=""
for i in $(seq "$VECES"); do
  nuevo "c20_$i"; a="$(id)"; b="$(id)"
  # Una de antes de que entrara Juan (hace una hora) y otra de después (hace un minuto); Juan entra hace 30 minutos.
  manda "c20_$i" llave "$a" > "$TMP/a" &
  q -c "select puerta.manda(null, llave, '$b', 'log', puerta.novedad(c, '$b'), '1 minute', puerta.contador('1 minute')) from puerta.casos where n = 'c20_$i'" > "$TMP/b" &
  q -c "select puerta.llave(juan, (c).k, '30 minutes') from puerta.casos where n = 'c20_$i'" > "$TMP/j"; wait
  x="$(grep -o '"answer": "[a-z_]*"' "$TMP/a")"; y="$(grep -o '"answer": "[a-z_]*"' "$TMP/b")"
  [ "$x" = '"answer": "aplicada"' ] && [ "$(hay "$a" "c20_$i")" = "1 1" ] || malos="$malos [la de antes: $(cat "$TMP/a")]"
  case "$y" in
    '"answer": "aplicada"') uno=$((uno+1)); [ "$(hay "$b" "c20_$i")" = "1 1" ] || malos="$malos [aplicada y no está]";;
    '"answer": "por_revisar"') dos=$((dos+1)); [ "$(hay "$b" "c20_$i")" = "0 0" ] && [ "$(q -c "select body ->> 'p_body' from private.note_inbox where id = '$b'")" = "La puerta quedó abierta" ] || malos="$malos [por revisar y no guardó lo que decía]";;
    *) malos="$malos [$(cat "$TMP/b")]";; esac
done
t "C20 $VECES veces, Juan entra a la vez: lo de Beto queda aplicado a su nombre ($uno) o por revisar con todo lo que decía ($dos), nada se pierde$malos" "$([ -z "$malos" ] && [ $((uno+dos)) = "$VECES" ] && echo 1)"

# ── C21: el freno lleno ──
nuevo lleno; nuevo otro; nuevo tres
rm -f "$TMP"/m?; manda lleno llave "$(id)" 6 "$TMP/m1" > "$TMP/1" & manda lleno beto "$(id)" 6 "$TMP/m2" > "$TMP/2" & espera_a "$TMP/m1"; espera_a "$TMP/m2"
a="$(id)"; A="$(manda lleno llave "$a")"; B="$(manda otro llave "$(id)")"
t "C21 dos de la misma empresa a la vez: la tercera, otra vez en 5 a 20 segundos y sin escribir nada; otra empresa entra [$A | $B]" \
  "$([[ "$A" =~ \"wait_s\":\ ([5-9]|1[0-9]|20)\} ]] && [[ "$A" = *'"otra_vez"'* && "$B" = *'"aplicada"'* ]] && [ "$(renglon "$a")" = "0 " ] && echo 1)"
manda otro llave "$(id)" 4 "$TMP/m3" > "$TMP/3" & manda otro beto "$(id)" 4 "$TMP/m4" > "$TMP/4" & espera_a "$TMP/m3"; espera_a "$TMP/m4"
A="$(manda tres llave "$(id)")"
p="$(id)"; ini="$(date +%s%N)"
P="$(psql "$DB" -qAt 2>&1 <<SQL
select (c).tk as tk, (c).s as s, (c).po as po from puerta.casos where n = 'lleno' \gset
set role anon;
select public.trigger_panic_ticket(:'tk', '$p', :'s', :'po', 14.6, -90.5, now());
SQL
)"
ms=$(( ($(date +%s%N) - ini) / 1000000 )); sigue="$(jobs -r | wc -l)"
t "C21 cuatro en total: la quinta, de una tercera empresa, otra vez [$A]" "$([[ "$A" = *'"otra_vez"'* ]] && echo 1)"
t "C21 y con todo lleno el pánico entra en el acto [$ms ms, ${P:0:80}]" "$([ "$sigue" -ge 4 ] && [ "$(q -c "select count(*) from public.panic_events where id = '$p'")" = 1 ] && [ "$ms" -lt 1500 ] && echo 1)"
wait
A="$(manda lleno llave "$a")"; t "C21 al vaciarse, la que esperó entra [$A]" "$([[ "$A" = *'"aplicada"'* ]] && echo 1)"

# ── C35: entra lo que llevaba rato sin guardarse mientras otra acción tiene su aviso y espera a la puerta. Peor caso: la otra empezó a esperar antes. ──
nuevo cruce; a="$(id)"
q -c "create function puerta.lenta() returns trigger language plpgsql as \$f\$ begin
  if new.id = '$a' and exists (select 1 from pg_class where relname = 'cruce_falla') then raise 'base ocupada' using errcode = '40001'; end if;
  if new.id = '$a' then perform pg_sleep(0.8); end if; return new; end \$f\$" -c "create trigger zz_lenta before insert on public.site_log for each row execute function puerta.lenta()" -c "create table puerta.cruce_falla ()" > /dev/null
manda cruce llave "$a" > /dev/null; q -c "update private.note_inbox set first_failed_at = now() - interval '11 minutes' where id = '$a'" > /dev/null; manda cruce llave "$a" > /dev/null
aviso() { q -c "select count(*) || ' ' || coalesce(bool_or(reviewed_at is not null), false) from public.alerts where source = 'other' and source_id = private.op_retry_key('$a')"; }
antes="$(aviso)"; q -c "drop table puerta.cruce_falla" > /dev/null; rm -f "$TMP/ya"
psql "$DB" -qAt > "$TMP/otra" 2>&1 <<SQL &
begin;
update public.alerts set review_note = 'lo atiende otra acción' where source = 'other' and source_id = private.op_retry_key('$a');
\! touch $TMP/ya
select pg_sleep(0.3);
select 'espero' from private.note_inbox where id = '$a' for update;
commit;
select 'terminó';
SQL
espera_a "$TMP/ya"; A="$(manda cruce llave "$a")"; wait; O="$(tr '\n' ' ' < "$TMP/otra")"
t "C35 dos que se cruzan, y la otra esperaba desde antes: cede la puerta y la otra termina [aviso: $antes | puerta: $A | la otra: ${O:0:120}]" \
  "$([ "$antes" = "1 false" ] && [[ "$A" = *55P03* && "$O" = *espero*terminó* && "$O" != *ERROR* ]] && [ "$(hay "$a" cruce)" = "0 0" ] && echo 1)"
A="$(manda cruce llave "$a")"; t "C35 ... y al repetirla entra, y su aviso se cierra solo [$A | $(aviso)]" "$([[ "$A" = *'"aplicada"'* ]] && [ "$(hay "$a" cruce) $(aviso)" = "1 1 1 true" ] && echo 1)"

echo "INFORME:$r"
