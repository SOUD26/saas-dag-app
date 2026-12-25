#!/usr/bin/env bash
# TEMPORAL: repite C29 y C30 para ver con qué error dejan de esperar. Se borra antes de fusionar.
set -u; A=supabase/tests/replica
sed '/^# Las .sql se deshacen solas/,$d' $A/correr_todo.sh > $A/zz_molde.sh; echo 'nueva; echo molde listo' >> $A/zz_molde.sh
sed -i 's#^NO_SON_PRUEBAS = {#NO_SON_PRUEBAS = { "replica/zz_molde.sh",#' $A/repartir.py
bash $A/zz_molde.sh || exit 1
DB="${PGURL%/*}/replica_pruebas"
sed '/^# ── C31/,/^# ── C34/d' supabase/tests/dos_conexiones/numero_ocupado.sh | sed '/^nueva; ocupa 2/,/^t "C34 el reloj/d' > supabase/tests/dos_conexiones/zz_n.sh
python3 -c "
import time,sys
a=time.time()-time.monotonic(); r=time.clock_gettime(time.CLOCK_MONOTONIC_RAW)-time.monotonic(); u=time.monotonic()
while True:
    time.sleep(.02); n=time.monotonic(); b=time.time()-n
    if abs(b-a)>.005 or n-u>.3: print('SALTO', time.strftime('%H:%M:%S'), 'pared', round((b-a)*1000), 'ms; pausa', round((n-u)*1000), 'ms', flush=True)
    a=b; u=n
" & 
psql "$PGURL" -qAt -c "alter system set log_lock_waits = on" -c "select pg_reload_conf()" >/dev/null
fin=$(( $(date +%s) + ${SEG:-900} )); n=0
while [ $(date +%s) -lt $fin ]; do n=$((n+1)); echo "vuelta $n $(date +%H:%M:%S)"; bash supabase/tests/dos_conexiones/zz_n.sh "$DB" 2>&1 | grep -oE "^C(29 el latido|30 suben).*|INFORME: FALLA.*" | sed -E 's/, y la alerta nace.*:|\): .*:/ :/' ; done
kill %1; exit 0
