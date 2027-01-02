#!/usr/bin/env bash
# ORDEN ÚNICO DE CANDADOS, leído y medido (docs/disenos/candado-del-puesto.md, C126 y C133; docs/modulos-y-turnos.md).
# C126: comun/orden_de_candados.py lee TODAS las funciones de la base y dice cuáles toman un candado hacia atrás, escriben sin
#   tenerlo o lo piden de una manera que no reconoce. Lo que se acepta a mano está en comun/candados_lista.txt, y es exacto.
#   El caso C23 de docs/disenos/numero-de-caso.md son los cambios malos zz60 a zz64 y trg_alert_number: número a mitad de la acción
#   y todo lo que corre al final.
#   Se comprueba a sí mismo: con cambios malos puestos a propósito en una copia, cada uno tiene que salir en rojo con su nombre.
# C133: el espía (comun/espia.sql) anota en otra copia cada candado que toma cada acción al ejecutarse. Tiene que pasar por
#   todos los caminos que el guion no puede decidir leyendo.
# C25 de docs/disenos/estancias-en-el-puesto.md: el candado de la persona es el paso 0 del mismo orden. Sus cambios malos son zz70 y zz71.
# C16 de docs/disenos/relojes-que-comparten-conexion.md: cada revisión de private.clock_steps se lee como un reloj más, y el único texto armado que
#   se acepta es el de private.clock_lap, con esas palabras exactas. Sus cambios malos son zz80 a zz82 y "private.clock_lap sentencia desconocida".
# C34 de docs/disenos/la-puerta-del-cuaderno.md: la puerta del cuaderno (public.note_send) se lee como una más, y el espía la mide en la sección 8 de
#   comun/espia_puertas.sh. Sus cambios malos son los de note_turn (el freno que espera) y note_key_issue (otra que pide sus lugares).
# C82 de docs/disenos/la-app-sube-por-la-puerta.md: un case con su dato fijo se lee como un if y corre solo su rama. Cambio malo zz72, cambio correcto bien03.
# Uso: orden_de_candados.sh <url de la base de pruebas>. No escribe en ella: trabaja en copias que borra al terminar.
#   SOLO_LEER=1  solo la lectura de C126 sobre la base, sin copias (medio minuto)
set -u
DB="${1:?falta la url de la base}"
. "$(dirname "$0")/comun/preparar.sh"
lee() { CAMINOS=999 python3 "$COMUN/orden_de_candados.py" "$1" "$RAIZ" "$COMUN/candados_lista.txt"; }  # base

lee "$DB" > "$TMP/hoy"; bien=$?
t "C126 $(grep '^INFORME' "$TMP/hoy" | sed 's/^INFORME: //')" "$([ "$bien" = 0 ] && echo 1)"
[ "$bien" = 0 ] || r="$r"$'\n'"$(awk -f "$COMUN/en_rojo.awk" "$TMP/hoy" | grep -v '^ ' | cut -c1-220 | head -40)"
[ -n "${SOLO_LEER:-}" ] && { echo "INFORME:$r"; exit; }

# ── El guion, contra cambios malos ──
copia candados_falsos "$COMUN/cambios_falsos.sql"; F1="$COPIA"
copia candados_nuestras "$COMUN/cambios_falsos_en_las_nuestras.sql"; F2="$COPIA"
lee "$F1" > "$TMP/f1"; lee "$F2" > "$TMP/f2"  # una después de la otra: juntas piden más de 13 GB y la máquina mata a una
revisa() {  # archivo de cambios, informe
  awk -f "$COMUN/en_rojo.awk" "$2" > "$2.rojo"
  sed -nE 's/^ *-- falso: (.*) · (.*)/\1~\2/p' "$COMUN/$1" > "$TMP/esperados"
  local quien que n=0 verdes=""
  while IFS='~' read -r quien que; do n=$((n+1)); grep -qF -- "$quien" "$2.rojo" || verdes="$verdes [$quien: $que]"; done < "$TMP/esperados"
  t "C126 $n cambios malos ($1) salen en rojo con su nombre$verdes" "$([ "$n" -gt 5 ] && [ -z "$verdes" ] && echo 1)"
}
revisa cambios_falsos.sql "$TMP/f1"; revisa cambios_falsos_en_las_nuestras.sql "$TMP/f2"
t "C126 los cambios correctos no salen en rojo" "$(grep -qE 'bien0[23]' "$TMP/f1.rojo" || echo 1)"

# ── El espía ──
copia candados_espia "$COMUN/montaje.sql" "$COMUN/espia.sql"; E="$COPIA"
bash "$COMUN/espia_puertas.sh" "$E" > "$TMP/espia" 2>&1
t "C133 cada acción de la matriz, cada reloj y las situaciones raras corren sin error $(head -c 400 "$TMP/espia")" "$([ -s "$TMP/espia" ] || echo 1)"
m="$(psql "$E" -qAt -c "select distinct puerta || ' ' || veredicto || ' ' || camino from espia.vio where veredicto in ('ATRÁS', 'SIN CANDADO')")"
t "C133 ninguna toma un candado hacia atrás ni escribe sin tenerlo $(head -c 400 <<<"$m")" "$([ -z "$m" ] && echo 1)"
python3 "$COMUN/espia_caminos.py" "$E" "$TMP/hoy" > "$TMP/caminos"; fin="$(tail -1 "$TMP/caminos")"
t "C133 pasaron por todos los caminos que el guion no puede decidir leyendo: $fin $(grep FALTA "$TMP/caminos" | head -5 | tr -s ' ' | tr '\n' ';')" "$(grep -qE '^[1-9][0-9]* caminos, 0 sin' <<<"$fin" && echo 1)"
# ¿Y el espía nota un cambio malo que solo se ve al ejecutar? Cuatro que no, y uno correcto que no puede señalar.
falso() {  # nombre, qué hace, qué tiene que decir
  psql "$E" -qAt -c "select cruces.montar('cambia_sitio:$1', 1)" >/dev/null
  psql "$E" -qAt -c "begin; set local espia.puerta = '$1'; do \$\$ declare c cruces.caso; begin select * into c from cruces.caso where pareja = 'cambia_sitio:$1'; $2 end \$\$; commit;" >"$TMP/falso" 2>&1
  local v; v="$(psql "$E" -qAt -c "select coalesce(string_agg(distinct veredicto, ' y ' order by veredicto), 'nada') from espia.vio where puerta = '$1' and veredicto in ('ATRÁS', 'SIN CANDADO')")"
  t "C133 el espía ante $1: $v $(grep -m1 ERROR "$TMP/falso")" "$([ "$v" = "$3" ] && ! grep -q ERROR "$TMP/falso" && echo 1)"
}
falso dos_sitios_al_reves "perform private.cover_lock(greatest(c.s, c.s2)); perform private.cover_lock(least(c.s, c.s2));" "ATRÁS"
falso escribe_con_texto_armado "execute format('update public.guard_sites set active = active where site_id = %L', c.s);" "SIN CANDADO"
falso puesto_antes_que_sitio "update public.site_posts set name = name where id = c.p1; perform private.cover_lock(c.s);" "ATRÁS"
falso numero_antes_que_puesto "perform private.next_case_no(c.co); perform private.posts_lock(array[c.p1]);" "ATRÁS"
falso uno_correcto "perform private.cover_lock(c.s); update public.guard_sites set active = active where site_id = c.s;" "nada"
echo "INFORME:$r"
