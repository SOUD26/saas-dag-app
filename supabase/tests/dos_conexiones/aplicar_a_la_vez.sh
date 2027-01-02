#!/usr/bin/env bash
# DOS PERSONAS A LA VEZ EN "APLICAR" (docs/disenos/aplicar-lo-que-no-entro.md, casos C26, C27 y C28).
# Uso: aplicar_a_la_vez.sh <url de la base de pruebas>. Escribe datos de verdad: SOLO en la réplica local de pruebas.
#   VECES=15  cuántas veces se repite cada cruce
set -u
DB="${1:?falta la url de la base}"; VECES="${VECES:-15}"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
COMUN="$(cd "$(dirname "$0")" && pwd)/comun"
q() { psql "$DB" -qAt -v ON_ERROR_STOP=1 "$@" 2>&1; }
r=""; t() { if [ "$2" = "1" ]; then r="$r"$'\n'"$1: ok"; else r="$r"$'\n'"$1: FALLA"; fi; }
id() { cat /proc/sys/kernel/random/uuid; }
q -c "grant usage on schema extensions to public" -f "$COMUN/latido.sql" -f "$COMUN/puerta.sql" -c "grant usage on schema puerta, latido to public" \
  -c "create table puerta.casos (n text primary key, c latido.caso, adm uuid) with (autovacuum_enabled = false)" > "$TMP/prep" || { echo "INFORME: FALLA no se pudo preparar: $(grep -m1 ERROR "$TMP/prep")"; exit 1; }
q -c "insert into puerta.casos (n, c) select 'c', latido.caso()" -c "update puerta.casos set adm = puerta.persona((c).co, 'company_admin', 'Josselyn')" > /dev/null
sitio() { q -c "update public.guard_sites g set active = $1 from puerta.casos x where g.guard_id = (x.c).g and g.site_id = (x.c).s" > /dev/null; }
q -c "delete from public.post_handovers h using puerta.casos x where h.site_id = (x.c).s" > /dev/null
# Una novedad de Beto que quedó por revisar, y la causa ya corregida.
rechazada() { sitio false; manda "$1" > /dev/null; sitio true; }
manda() { q -c "select puerta.manda((c).g, null, '$1', 'log', puerta.novedad(c, '$1'), '20 minutes', puerta.contador('20 minutes')) from puerta.casos"; }
# Quién lo aplica ("(c).sup" o "adm"), y si hace falta cuántos segundos tarda en soltar y la marca que pone al contestar.
aplica() { { echo "begin;"; echo "select puerta.aplica($2, '$1') from puerta.casos;"; echo "\\! touch ${4:-$TMP/nada}"; echo "select from pg_sleep(${3:-0});"; echo "commit;"; } | psql "$DB" -qAt 2>&1 | grep -m1 -E '^\{|ERROR'; }
hay() { q -c "select (select count(*) from public.site_log where id = '$1' and author_id = (c).g) || ' ' || (select coalesce(max(answer), '') from private.note_inbox where id = '$1') || ' ' || (select count(*) from public.audit_log where action = 'note_applied' and detail like '%$1') from puerta.casos"; }
espera_a() { local i; for i in $(seq 300); do [ -e "$1" ] && return; sleep 0.02; done; }

# ── C26: el supervisor y la administración tocan el mismo ──
a="$(id)"; rechazada "$a"; rm -f "$TMP/ya"; aplica "$a" "(c).sup" 0.5 "$TMP/ya" > "$TMP/a" & espera_a "$TMP/ya"; B="$(aplica "$a" adm)"; wait; A="$(cat "$TMP/a")"
t "C26 la segunda llega con la primera a medias: entra una vez y lee quién fue [$A | $B | $(hay "$a")]" "$([[ "$A" = *'"aplicada"'* && "$B" = *'"ya"'*'Sahir ya lo aplicó a las '* ]] && [ "$(hay "$a")" = "1 aplicada 1" ] && echo 1)"
malos=""; for i in $(seq "$VECES"); do a="$(id)"; rechazada "$a"; aplica "$a" "(c).sup" > "$TMP/a" & aplica "$a" adm > "$TMP/b"; wait
  [ "$(cat "$TMP/a" "$TMP/b" | grep -c '"aplicada"')" = 1 ] && [ "$(cat "$TMP/a" "$TMP/b" | grep -c '"ya".* ya lo aplicó a las ')" = 1 ] && [ "$(hay "$a")" = "1 aplicada 1" ] || malos="$malos [$(cat "$TMP/a" "$TMP/b" | tr '\n' '|') $(hay "$a")]"; done
t "C26 $VECES veces en el mismo instante: una lo aplica y la otra lee quién fue$malos" "$([ -z "$malos" ] && echo 1)"

# ── C27: el teléfono lo repite mientras se aplica ──
a="$(id)"; rechazada "$a"; rm -f "$TMP/ya"; aplica "$a" "(c).sup" 0.5 "$TMP/ya" > "$TMP/a" & espera_a "$TMP/ya"; B="$(manda "$a")"; wait; A="$(cat "$TMP/a")"; C="$(manda "$a")"
t "C27 el teléfono lo manda con el toque a medias: recibe lo mismo o lo repite, y entra una vez [$A | $B | $C | $(hay "$a")]" "$([[ "$A" = *'"aplicada"'* && ( "$B" = *'"aplicada"'* || "$B" = *55P03* ) && "$C" = *'"aplicada"'* ]] && [ "$(hay "$a")" = "1 aplicada 1" ] && echo 1)"
malos=""; for i in $(seq "$VECES"); do a="$(id)"; rechazada "$a"; aplica "$a" "(c).sup" > "$TMP/a" & manda "$a" > "$TMP/b"; wait
  [[ "$(cat "$TMP/a")" = *'"aplicada"'* ]] && grep -q '"aplicada"\|"por_revisar"\|55P03' "$TMP/b" && [ "$(hay "$a")" = "1 aplicada 1" ] || malos="$malos [$(cat "$TMP/a" "$TMP/b" | tr '\n' '|') $(hay "$a")]"; done
t "C27 $VECES veces en el mismo instante: un solo registro$malos" "$([ -z "$malos" ] && echo 1)"

# ── C28: Beto pide auxilio mientras aplican lo suyo ──
malos=""; peor=0
for i in $(seq 5); do
  a="$(id)"; rechazada "$a"; p="$(id)"; rm -f "$TMP/ya"; aplica "$a" "(c).sup" 2 "$TMP/ya" > "$TMP/a" & espera_a "$TMP/ya"; ini="$(date +%s%N)"
  P="$(psql "$DB" -qAt 2>&1 <<SQL
select (c).tk as tk, (c).s as s, (c).po as po from puerta.casos \gset
set role anon;
select public.trigger_panic_ticket(:'tk', '$p', :'s', :'po', 14.6, -90.5, now());
SQL
)"
  ms=$(( ($(date +%s%N) - ini) / 1000000 )); sigue="$(jobs -r | wc -l)"; [ "$ms" -gt "$peor" ] && peor="$ms"; wait
  [ "$sigue" = 1 ] && [ "$ms" -lt 1500 ] && [ "$(q -c "select count(*) from public.panic_events where id = '$p'")" = 1 ] && [ "$(hay "$a")" = "1 aplicada 1" ] || malos="$malos [$ms ms, ${P:0:120}, $(cat "$TMP/a"), $(hay "$a")]"
done
t "C28 el auxilio no espera a quien aplica, y lo aplicado también queda (el peor, $peor ms)$malos" "$([ -z "$malos" ] && echo 1)"

echo "INFORME:$r"
