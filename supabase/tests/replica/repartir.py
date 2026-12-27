#!/usr/bin/env python3
"""Qué pruebas de la base hay, cuáles corre cada parte, y que al final hayan corrido todas, una sola vez.

El chequeo `todas-las-pruebas` corre en varias partes a la vez, cada una con su propia base. Aquí vive la única lista:
`correr_todo.sh` la pide para saber qué correr, y el trabajo final compara contra ella lo que cada parte dice que corrió.

  repartir.py lista                  todas las pruebas, una por línea, en el orden en que corren
  repartir.py parte 2/3              solo las de la parte 2 de 3
  repartir.py revisar <carpeta> 3    lee parte-1.txt a parte-3.txt (lo que anotó cada parte) y sale en rojo si falta una
                                     parte, si una prueba no corrió, corrió dos veces, no pasó o no existe

El reparto es siempre el mismo para los mismos archivos: de la más larga a la más corta, cada una a la parte con menos
tiempo. Una prueba nueva entra sola.
"""
import glob
import os
import sys

RAIZ = os.environ.get("PRUEBAS_RAIZ") or os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CRUCE = "replica/cruce_a_la_vez.sh"
# Lo que está en supabase/tests y no es una prueba de la réplica. Lo que no esté aquí ni en la lista es rojo: así una prueba
# puesta en una carpeta que nadie mira no se pierde en silencio.
NO_SON_PRUEBAS = {
    "replica/stubs.sql", "replica/correr_todo.sh", "replica/repartir_prueba.sh",
    "replica/con_telefono.sql",  # la usan otras pruebas: le da la app abierta a cada persona que se crea
    "replica/guardar_hecho.sh",  # guarda el resultado de hecho_antes_y_despues.sql
    "replica/demo-viva-2026-12-25.sql",  # de dónde parte demo_viva.sql
    "numeracion_casos_sin_bloqueo.sh",  # corre en su propio chequeo, numeracion-casos
}
AYUDAS = "dos_conexiones/comun/"
SIN_MEDIR = 3


class Mal(Exception):
    pass


def nombres(patron):
    return sorted(os.path.relpath(p, RAIZ) for p in glob.glob(os.path.join(RAIZ, patron), recursive=True))


def lista():
    todas = nombres("*.sql") + nombres("dos_conexiones/*.sh") + [n for n in nombres(CRUCE)]
    if not todas:
        raise Mal("no encontré ninguna prueba en supabase/tests")
    sueltas = [n for n in nombres("**/*.sql") + nombres("**/*.sh")
               if n not in todas and n not in NO_SON_PRUEBAS and not n.startswith(AYUDAS)]
    if sueltas:
        raise Mal("están en supabase/tests y ninguna parte las corre: " + ", ".join(sueltas)
                  + ". Una prueba va en supabase/tests/*.sql o en dos_conexiones/*.sh; si es una ayuda, se anota en NO_SON_PRUEBAS")
    return todas


def tiempos():
    t = {}
    for renglon in open(os.path.join(RAIZ, "replica/tiempos.txt"), encoding="utf-8"):
        if renglon.strip() and not renglon.startswith("#"):
            seg, nombre = renglon.split()
            t[nombre] = int(seg)
    return t


def repartir(todas, partes):
    t = tiempos()
    carga, de = [0] * partes, {}
    for n in sorted(todas, key=lambda n: (-t.get(n, SIN_MEDIR), n)):
        k = carga.index(min(carga))
        carga[k] += t.get(n, SIN_MEDIR)
        de[n] = k + 1
    return de


def revisar(carpeta, partes):
    todas, t, fallas, vistas, avisos = lista(), tiempos(), [], {}, []
    for k in range(1, partes + 1):
        ruta = os.path.join(carpeta, f"parte-{k}.txt")
        if not os.path.isfile(ruta):
            fallas.append(f"la parte {k} no entregó qué corrió: se cayó, se canceló o no arrancó")
            continue
        total = 0
        for renglon in open(ruta, encoding="utf-8"):
            nombre, seg, como = renglon.rstrip("\n").split("\t")
            total += int(seg)
            vistas.setdefault(nombre, []).append(k)
            if como not in ("PASA", "OMITIDA"):
                fallas.append(f"{nombre} no pasó (parte {k})")
            if max(int(seg), t.get(nombre, SIN_MEDIR)) >= 60 and not 0.5 <= int(seg) / max(t.get(nombre, SIN_MEDIR), 1) <= 2:
                avisos.append(f"{nombre} tardó {seg} s y en tiempos.txt dice {t.get(nombre, 'nada')}: conviene actualizarlo")
        print(f"parte {k}: {sum(k in v for v in vistas.values())} pruebas, {total} s")
    for n in todas:
        if len(vistas.get(n, [])) != 1:
            fallas.append(f"{n} " + ("no corrió en ninguna parte" if n not in vistas else f"corrió {len(vistas[n])} veces (partes {vistas[n]})"))
    fallas += [f"{n} corrió y no está en la lista de pruebas" for n in vistas if n not in todas]
    for a in avisos:
        print(f"::notice::{a}")
    if fallas:
        raise Mal("; ".join(fallas))
    print(f"Las {len(todas)} pruebas corrieron una sola vez cada una y pasaron, en {partes} partes.")


def main(a):
    if a == ["lista"]:
        print("\n".join(lista()))
    elif len(a) == 2 and a[0] == "parte":
        k, partes = (int(x) for x in a[1].split("/"))
        if not 1 <= k <= partes:
            raise Mal(f"no existe la parte {a[1]}")
        todas = lista()
        de = repartir(todas, partes)
        print("\n".join(n for n in todas if de[n] == k))
    elif len(a) == 3 and a[0] == "revisar":
        revisar(a[1], int(a[2]))
    else:
        raise Mal("uso: repartir.py lista | parte K/N | revisar CARPETA N")


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except Mal as e:
        print(f"::error::Pruebas de la base: {e}.", file=sys.stderr)
        sys.exit(1)
