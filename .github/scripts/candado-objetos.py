#!/usr/bin/env python3
"""Qué objetos de la base crea, cambia o borra una migración, y de quién son.

Lo usa el candado de Condominios (candado-condominio.sh): una migración es de Condominios por lo que TOCA, no por cómo
se llama el archivo (revisión del PR 214, F4). Imprime una línea por objeto: `condo <nombre>` si su nombre empieza por
`condo_` (la regla de nombres del módulo, CLAUDE.md), `otro <nombre>` si no.
Cuenta la definición de objetos: tablas, funciones, vistas, tipos, secuencias, esquemas, y la tabla sobre la que se
pone una política, un disparador o un índice. No cuenta leer o escribir filas (p. ej. `insert into public.permissions`,
que la regla le pide a todo módulo) ni lo que una función hace por dentro.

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


def objetos(sql):
    sql = re.sub(r"/\*.*?\*/", " ", sql, flags=re.S)
    sql = re.sub(r"--[^\n]*", " ", sql).lower()
    vistos = []
    for p in PATRONES:
        for m in p.finditer(sql):
            nombre = re.sub(r"\s+", "", m.group(1)).replace('"', "")
            if nombre not in vistos:
                vistos.append(nombre)
    return vistos


def main():
    try:
        sql = open(sys.argv[1], encoding="utf-8").read()
    except OSError:
        return 0  # archivo borrado en el PR: no define nada
    for nombre in objetos(sql):
        print(("condo " if nombre.split(".")[-1].startswith("condo_") else "otro ") + nombre)
    return 0


if __name__ == "__main__":
    sys.exit(main())
