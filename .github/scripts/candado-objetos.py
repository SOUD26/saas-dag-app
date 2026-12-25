#!/usr/bin/env python3
"""Qué objetos de la base crea, cambia o borra una migración, y de quién son.

Lo usa el candado de Condominios (candado-condominio.sh): una migración es de Condominios por lo que TOCA, no por cómo
se llama el archivo (revisión del PR 214, F4). Imprime una línea por objeto: `condo <nombre>` si su nombre empieza por
`condo_` (la regla de nombres del módulo, CLAUDE.md), `otro <nombre>` si no.
Cuenta la definición de objetos: tablas, funciones, vistas, tipos, secuencias, esquemas, y la tabla sobre la que se
pone una política, un disparador o un índice. Cuenta también (segunda revisión del PR 214, F7) sobre qué objeto se da
o se quita un permiso (`grant`/`revoke`; `public.*` si es "todas las tablas del esquema", `permisos-por-defecto` si
son los del esquema), TODOS los nombres de un `drop` o un `truncate` con lista, y las tablas que se suman o quitan de
una publicación (tiempo real). No cuenta leer o escribir filas (p. ej. `insert into public.permissions`, que la regla
le pide a todo módulo).

Uso: python3 .github/scripts/candado-objetos.py <archivo.sql>
"""
import re
import sys

N = r'(?:"[^"]+"|[\w$]+)(?:\s*\.\s*(?:"[^"]+"|[\w$]+))?'
PATRONES = [
    re.compile(r"\b(?:create|alter|drop)\s+(?:or\s+replace\s+)?(?:(?:temp|temporary|unlogged|materialized|recursive|foreign)\s+)*"
               r"(?:table|function|procedure|view|type|sequence|aggregate|domain|schema)\s+(?:if\s+(?:not\s+)?exists\s+)?(?:only\s+)?(" + N + ")"),
    re.compile(r"\b(?:create|alter|drop)\s+policy\s+(?:if\s+exists\s+)?(?:\"[^\"]+\"|[\w$]+)\s+on\s+(?:only\s+)?(" + N + ")"),
    re.compile(r"\b(?:create|alter|drop)\s+(?:or\s+replace\s+)?(?:constraint\s+)?trigger\s+(?:if\s+exists\s+)?(?:\"[^\"]+\"|[\w$]+)\b[^;]*?\bon\s+(?:only\s+)?(" + N + ")"),
    re.compile(r"\bcreate\s+(?:unique\s+)?index\s+(?:concurrently\s+)?(?:if\s+not\s+exists\s+)?(?:(?:\"[^\"]+\"|[\w$]+)\s+)?on\s+(?:only\s+)?(" + N + ")"),
    re.compile(r"\bdrop\s+index\s+(?:concurrently\s+)?(?:if\s+exists\s+)?(" + N + ")"),
]
# Órdenes que aceptan una LISTA de objetos: el grupo es la lista entera, hasta el fin de la orden.
CLASES = r"(?:table|function|procedure|routine|view|type|sequence|aggregate|domain|schema|index)"
LISTAS = [
    re.compile(r"\bdrop\s+(?:(?:materialized|foreign)\s+)?" + CLASES + r"\s+(?:concurrently\s+)?(?:if\s+exists\s+)?([^;]+)"),
    re.compile(r"\btruncate\s+(?:table\s+)?(?:only\s+)?([^;]+)"),
    re.compile(r"\balter\s+publication\s+(?:\"[^\"]+\"|[\w$]+)\s+(?:add|drop|set)\s+table\s+(?:only\s+)?([^;]+)"),
]
# grant/revoke <qué> on [clase] <lista> to/from <quién>. Sin `on` es dar un rol a otro: no toca un objeto.
PERMISO = re.compile(r"\b(?:grant|revoke)\b[^;]*?\bon\s+([^;]*?)\s+(?:to|from)\b")
TODO_EL_ESQUEMA = re.compile(r"^all\s+(?:tables|functions|procedures|routines|sequences)\s+in\s+schema\s+(.*)$", re.S)
POR_DEFECTO = re.compile(r"^(?:tables|functions|routines|sequences|types|schemas)$")
CLASE_AL_INICIO = re.compile(r"^(?:foreign\s+)?" + CLASES + r"\s+(?=\S)")
NOMBRE_AL_INICIO = re.compile(r"\s*(?:only\s+)?(" + N + ")")


def partes(lista):
    """Parte una lista por las comas de fuera de los paréntesis: `a(int, text), b(uuid)` son dos."""
    hondo, actual, salida = 0, "", []
    for c in lista:
        if c == "(":
            hondo += 1
        elif c == ")":
            hondo -= 1
        if c == "," and hondo == 0:
            salida.append(actual)
            actual = ""
        else:
            actual += c
    return salida + [actual]


def nombres(lista):
    for parte in partes(lista):
        m = NOMBRE_AL_INICIO.match(parte)
        if m:
            yield m.group(1)


def de_permiso(sobre):
    """Los objetos de `grant ... on <sobre> to ...`."""
    sobre = sobre.strip()
    if POR_DEFECTO.match(sobre):  # alter default privileges ... grant ... on tables to ...
        return ["permisos-por-defecto"]
    m = TODO_EL_ESQUEMA.match(sobre)
    if m:
        return [n + ".*" for n in nombres(m.group(1))]
    if re.match(r"^schema\s", sobre):
        return [n + ".*" for n in nombres(sobre[len("schema"):])]
    return list(nombres(CLASE_AL_INICIO.sub("", sobre, count=1)))


def objetos(sql):
    # Un `--` o `/*` dentro de un texto entre comillas no es un comentario, ni un apóstrofo en un comentario abre un texto.
    sql = re.sub(r"('(?:[^']|'')*')|--[^\n]*|/\*.*?\*/", lambda m: m.group(1) or " ", sql, flags=re.S).lower()
    vistos = []
    for p in PATRONES:
        for m in p.finditer(sql):
            nombre = re.sub(r"\s+", "", m.group(1)).replace('"', "")
            if nombre not in vistos:
                vistos.append(nombre)
    hallados = [n for p in LISTAS for m in p.finditer(sql) for n in nombres(m.group(1))]
    hallados += [n for m in PERMISO.finditer(sql) for n in de_permiso(m.group(1))]
    for n in hallados:
        nombre = re.sub(r"\s+", "", n).replace('"', "")
        if nombre not in vistos:
            vistos.append(nombre)
    return vistos


def es_de_condominios(nombre):
    """`condo_x`, `esquema.condo_x`, y el esquema entero `condo_x.*`."""
    trozos = nombre.split(".")
    propio = trozos[0] if trozos[-1] == "*" else trozos[-1]
    return propio.startswith("condo_")


def main():
    try:
        sql = open(sys.argv[1], encoding="utf-8").read()
    except OSError:
        return 0  # archivo borrado en el PR: no define nada
    for nombre in objetos(sql):
        print(("condo " if es_de_condominios(nombre) else "otro ") + nombre)
    return 0


if __name__ == "__main__":
    sys.exit(main())
