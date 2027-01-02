#!/usr/bin/env python3
"""Toda librería que importan las funciones de servidor lleva versión exacta.

Por qué (segunda revisión del PR 214, F5): el CI publica TODAS las funciones en cada envío. Con `supabase-js@2` cada
publicación vuelve a elegir "la última 2.x" de ese día, así que la función del pánico cambiaría de librería al fusionar
un documento, sin que nadie tocara su código. Con versión exacta, subir una librería es un cambio visible en un PR.

Se acepta: `npm:<paquete>@<X.Y.Z>` (con subruta), archivos propios (`./`, `../`) y módulos de Node (`node:`).
No se acepta: versión mayor o rango (`@2`, `@^2.1.0`), sin versión, `jsr:` (deja sin fijar las librerías de las que
depende), direcciones web, `import()` de algo que no sea un texto fijo, ni un mapa de librerías (deno.json,
import_map.json, package.json) con una entrada que no cumpla lo anterior.
Límite conocido: fija la librería y, con `npm:`, las que ella pide con versión exacta; las que pide por rango se
resuelven al publicar (hoy, en supabase-js, solo `iceberg-js`, de almacenamiento).

Uso: python3 ci/barrera/librerias_fijas.py [carpeta]   (por defecto supabase/functions)
"""
import json
import pathlib
import re
import sys

EXACTA = re.compile(r"^npm:(?:@[\w.-]+/)?[\w.-]+@\d+\.\d+\.\d+(?:/[\w./-]*)?$")
PROPIA = re.compile(r"^(?:\.{1,2}/|node:)")
FIJOS = [
    re.compile(r"""\bfrom\s*(["'])([^"']+)\1"""),
    re.compile(r"""\bimport\s*(["'])([^"']+)\1"""),
]
DINAMICO = re.compile(r"\bimport\s*\(\s*([^)]*?)\s*\)")
TEXTO = re.compile(r"""^(["'])([^"'`$]+)\1$""")
CODIGO = {".ts", ".tsx", ".js", ".jsx", ".mjs", ".mts"}
MAPAS = {"deno.json", "deno.jsonc", "import_map.json", "package.json"}


def falla(esp):
    if PROPIA.match(esp) or EXACTA.match(esp):
        return None
    if esp.startswith("jsr:"):
        return "es de jsr: (deja sin fijar las librerías de las que depende); usar npm:<paquete>@<X.Y.Z>"
    if esp.startswith(("http://", "https://")):
        return "viene de una dirección web; usar npm:<paquete>@<X.Y.Z>"
    return "no tiene versión exacta; usar npm:<paquete>@<X.Y.Z>"


def del_codigo(texto):
    texto = re.sub(r"/\*.*?\*/", " ", texto, flags=re.S)
    texto = re.sub(r"^\s*//[^\n]*", " ", texto, flags=re.M)
    for p in FIJOS:
        for m in p.finditer(texto):
            yield m.group(2), falla(m.group(2))
    for m in DINAMICO.finditer(texto):
        t = TEXTO.match(m.group(1))
        if t:
            yield t.group(2), falla(t.group(2))
        else:
            yield f"import({m.group(1)})", "import() de algo que no es un texto fijo: no se puede saber qué versión carga"


def del_mapa(ruta):
    try:
        datos = json.loads(re.sub(r"^\s*//[^\n]*", "", ruta.read_text(encoding="utf-8"), flags=re.M))
    except ValueError:
        yield ruta.name, "no se pudo leer como JSON: no se puede saber qué versiones fija"
        return
    for clave in ("imports", "dependencies", "devDependencies"):
        for nombre, valor in (datos.get(clave) or {}).items():
            if clave == "imports":
                yield f"{nombre} = {valor}", falla(str(valor))
            elif not re.match(r"^\d+\.\d+\.\d+$", str(valor)):
                yield f"{nombre} = {valor}", "no tiene versión exacta (X.Y.Z)"
    if datos.get("scopes"):
        yield "scopes", "mapa por carpetas: no se revisa; poner las librerías en el import de cada archivo"


def main():
    raiz = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "supabase/functions")
    archivos = sorted(a for a in raiz.rglob("*") if a.is_file() and (a.suffix in CODIGO or a.name in MAPAS))
    if not any(a.suffix in CODIGO for a in archivos):
        print(f"::error::No encontré código de funciones en {raiz}: no se revisó nada.")
        return 2
    mal = n = 0
    for a in archivos:
        for esp, motivo in (del_mapa(a) if a.name in MAPAS else del_codigo(a.read_text(encoding="utf-8"))):
            n += 1
            if motivo:
                mal = 1
                print(f"::error file={a}::{a}: `{esp}` {motivo}. Subir una librería se hace en un PR, a propósito.")
    if not mal:
        print(f"Librerías de las funciones de servidor: {n} importaciones, todas con versión exacta o propias.")
    return mal


if __name__ == "__main__":
    sys.exit(main())
