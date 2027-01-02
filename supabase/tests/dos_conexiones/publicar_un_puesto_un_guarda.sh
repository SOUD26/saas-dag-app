#!/usr/bin/env bash
# PUBLICAR "UN PUESTO, UN GUARDA" CON GENTE ADENTRO (caso C322 de docs/disenos/un-puesto-un-guarda-en-la-ficha.md).
# Alguien ya escribió un 2 y su guardado no ha terminado cuando se publica. Si la migración contara antes de tomar la tabla, no lo vería,
# lo esperaría y dejaría ese puesto en 2 con la regla publicada y sin ningún error. La prueba lo hace también con la migración mal
# ordenada, y ahí tiene que quedar el 2: si no, no estaría midiendo nada.
# Uso: publicar_un_puesto_un_guarda.sh <url de la base de pruebas>. Trabaja en copias, que borra al final.
set -u
DB="${1:?falta la url de la base}"
. "$(dirname "$0")/comun/preparar.sh"
MIGRACION="$RAIZ/supabase/migrations/20261225213700_un_puesto_un_guarda.sql"

# La misma migración con la cuenta antes de tomar la tabla. Si el texto cambia y no se puede armar, se dice.
python3 - "$MIGRACION" "$TMP/mal.sql" <<'PY' || { echo "INFORME: FALLA no se pudo armar la migración mal ordenada"; exit 1; }
import sys
t = open(sys.argv[1]).read()
i = t.index("  select count(*), count(*) filter"); j = t.index("  end if;\n", i) + len("  end if;\n")
cuenta = t[i:j]; t = t[:i] + t[j:]
inicio = "  perform set_config('lock_timeout', '2s', true);\n"
assert t.count(inicio) == 1
open(sys.argv[2], "w").write(t.replace(inicio, cuenta + inicio))
PY

# La base como estaba antes de publicar, con un sitio y su Garita.
cat > "$TMP/antes.sql" <<'SQL'
drop trigger site_post_one_guard on public.site_posts;
alter table public.site_posts add constraint site_posts_guards_on_duty_check check (guards_on_duty between 1 and 50);
insert into public.companies (id, name) values ('00000000-0000-4000-8000-000000000001', 'Empresa Publicar');
insert into public.sites (id, company_id, name, lat, lng, radius_m) values ('00000000-0000-4000-8000-000000000002', '00000000-0000-4000-8000-000000000001', 'Casa', 14.6, -90.5, 100);
insert into public.site_posts (id, company_id, site_id, name) values ('00000000-0000-4000-8000-000000000003', '00000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000002', 'Garita');
SQL
c() { psql "$COPIA" -qAtX -v ON_ERROR_STOP=1 "$@" 2>&1; }

# Ana escribe un 2 y no termina; se publica; cuando la migración ya la está esperando, Ana termina ($2: commit o rollback).
# Deja ESPERO (si la migración la esperó), SALE (qué dijo) y QUEDA (cuántos a la vez pide la Garita y si quedó la regla).
publica() {  # migración, cómo termina Ana
  copia publicar_uno "$TMP/antes.sql"
  local tubo="$TMP/ana"; rm -f "$tubo"; mkfifo "$tubo"
  c < "$tubo" > "$TMP/ana.out" & local ana=$!
  exec 7> "$tubo"
  echo "begin; update public.site_posts set guards_on_duty = 2 where name = 'Garita'; select pg_advisory_lock(260);" >&7
  local i; for i in $(seq 100); do [ "$(c -c "select count(*) from pg_locks where locktype = 'advisory' and objid = 260")" = 1 ] && break; sleep 0.1; done
  c -1 -f "$1" > "$TMP/publica.out" & local publica=$!
  ESPERO=no
  for i in $(seq 150); do
    [ "$(c -c "select count(*) from pg_locks where relation = 'public.site_posts'::regclass and mode = 'AccessExclusiveLock' and not granted")" = 1 ] && { ESPERO=si; break; }
    sleep 0.05
  done
  echo "$2;" >&7; exec 7>&-; wait "$ana"
  wait "$publica"; SALE="$(grep -m1 ERROR "$TMP/publica.out" || echo publicada)"
  QUEDA="$(c -c "select guards_on_duty || case when exists (select 1 from pg_trigger where tgname = 'site_post_one_guard') then ' con la regla' else ' sin la regla' end from public.site_posts where name = 'Garita'")"
}

publica "$MIGRACION" commit
t "C322 alguien escribió 2 y no ha terminado: la migración lo espera, lo cuenta y se cancela ($ESPERO; $SALE; $QUEDA)" \
  "$([ "$ESPERO" = si ] && [[ "$SALE" == *"Hay 1 puesto(s)"* ]] && [ "$QUEDA" = "2 sin la regla" ] && echo 1)"
publica "$MIGRACION" rollback
t "C322 si ese guardado se deshace, la migración sigue ($ESPERO; $SALE; $QUEDA)" \
  "$([ "$ESPERO" = si ] && [ "$SALE" = publicada ] && [ "$QUEDA" = "1 con la regla" ] && echo 1)"
publica "$TMP/mal.sql" commit
t "C322 contando antes de tomar la tabla, el 2 se colaría: la prueba lo ve ($ESPERO; $SALE; $QUEDA)" \
  "$([ "$ESPERO" = si ] && [ "$SALE" = publicada ] && [ "$QUEDA" = "2 con la regla" ] && echo 1)"
echo "INFORME:$r"
