#!/usr/bin/env bash
# Prueba de repartir.py con pruebas de juguete: ninguna se pierde, ninguna se repite, y el trabajo final lo nota si pasa.
# Uso: bash supabase/tests/replica/repartir_prueba.sh
set -u
AQUI="$(cd "$(dirname "$0")" && pwd)"; G="$AQUI/repartir.py"; T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export PRUEBAS_RAIZ="$T/tests"; mal=0
bien() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "MAL  $1: salió '$2' y se esperaba '$3'"; mal=1; fi; }
# caso <nombre> <salida esperada> <texto que tiene que decir>: corre `revisar` sobre lo que haya en $T/hechas
caso() { local dio; python3 "$G" revisar "$T/hechas" 3 > "$T/out" 2>&1; dio=$?
  if [ "$dio" = "$2" ] && grep -qF -- "$3" "$T/out"; then echo "ok   $1"; else echo "MAL  $1: salió $dio"; sed 's/^/       /' "$T/out"; mal=1; fi; }
hechas() { rm -rf "$T/hechas"; mkdir "$T/hechas"
  for k in 1 2 3; do python3 "$G" parte "$k/3" | sed 's/$/\t1\tPASA/' > "$T/hechas/parte-$k.txt"; done; }
mkdir -p "$PRUEBAS_RAIZ/dos_conexiones/comun" "$PRUEBAS_RAIZ/replica"
for n in a b c d e f g; do : > "$PRUEBAS_RAIZ/$n.sql"; done
: > "$PRUEBAS_RAIZ/dos_conexiones/larga.sh"; : > "$PRUEBAS_RAIZ/dos_conexiones/comun/ayuda.sh"
: > "$PRUEBAS_RAIZ/replica/stubs.sql"; : > "$PRUEBAS_RAIZ/replica/cruce_a_la_vez.sh"
printf '# nota\n900 dos_conexiones/larga.sh\n400 b.sql\n50 ya_no_existe.sql\n' > "$PRUEBAS_RAIZ/replica/tiempos.txt"

todas="$(python3 "$G" lista)"
bien "La lista trae las .sql, las de dos conexiones y el cruce, y no las ayudas" "$(echo $todas)" "a.sql b.sql c.sql d.sql e.sql f.sql g.sql dos_conexiones/larga.sh replica/cruce_a_la_vez.sh"
for n in 1 2 3 5; do
  bien "En $n partes salen todas, una vez cada una" "$(for k in $(seq "$n"); do python3 "$G" parte "$k/$n"; done | grep . | sort)" "$(echo "$todas" | sort)"
done
bien "La más larga va sola" "$(python3 "$G" parte 1/3)" "dos_conexiones/larga.sh"
hechas; caso "Corrieron todas y pasaron: verde" 0 "Las 9 pruebas corrieron una sola vez"
hechas; rm "$T/hechas/parte-2.txt"; caso "Una parte no entregó nada: rojo" 1 "la parte 2 no entregó"
hechas; sed -i '/^c\.sql/d' "$T"/hechas/*.txt; caso "Una prueba no corrió: rojo y dice cuál" 1 "c.sql no corrió en ninguna parte"
hechas; printf 'dos_conexiones/larga.sh\t1\tPASA\n' >> "$T/hechas/parte-3.txt"; caso "Una prueba corrió dos veces: rojo" 1 "corrió 2 veces"
hechas; sed -i 's/^\(d\.sql.*\)PASA/\1FALLA/' "$T"/hechas/*.txt; caso "Una prueba falló: rojo" 1 "d.sql no pasó"
hechas; printf 'otra.sql\t1\tPASA\n' >> "$T/hechas/parte-1.txt"; caso "Corrió una que no está en la lista: rojo" 1 "otra.sql corrió y no está"
hechas; : > "$PRUEBAS_RAIZ/nueva.sql"; caso "Hay una prueba nueva que nadie corrió: rojo" 1 "nueva.sql no corrió"
hechas; caso "La prueba nueva entra sola en una parte: verde" 0 "Las 10 pruebas"
sed -i 's/^900/100/; s/^400/30/' "$PRUEBAS_RAIZ/replica/tiempos.txt"; hechas; sed -i 's/^\(b\.sql\)\t1/\1\t200/' "$T"/hechas/*.txt
caso "Un tiempo viejo avisa y no pone rojo" 0 "b.sql tardó 200 s"
mkdir "$PRUEBAS_RAIZ/otra_carpeta"; : > "$PRUEBAS_RAIZ/otra_carpeta/perdida.sql"
caso "Una prueba en una carpeta que nadie mira: rojo" 1 "otra_carpeta/perdida.sql"
bien "Y tampoco deja arrancar las partes" "$(python3 "$G" parte 1/3 2>/dev/null; echo $?)" "1"
unset PRUEBAS_RAIZ
bien "Las pruebas de verdad, en 3 partes: todas, una vez cada una" "$(for k in 1 2 3; do python3 "$G" parte $k/3; done | sort | md5sum)" "$(python3 "$G" lista | sort | md5sum)"
exit "$mal"
