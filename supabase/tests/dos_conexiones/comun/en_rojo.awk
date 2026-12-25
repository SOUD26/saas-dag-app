# Del informe de orden_de_candados.py deja solo lo que está en rojo, con los caminos de cada falla.
/^(SE MIDE|SEGUNDA ALERTA|OTRA ALERTA|RESUMEN DEL TURNO|INFORME|[0-9]+ funciones)/ { rojo = 0; next }
/^ / { if (rojo) print; next }
{ rojo = 1; print }
