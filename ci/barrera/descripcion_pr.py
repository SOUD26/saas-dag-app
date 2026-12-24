#!/usr/bin/env python3
"""La descripción del PR trae las tres listas que las reglas piden, y cada decisión dice si Isaac la vio.

Por qué (Isaac, 2026-12-24): CLAUDE.md y las reglas del proyecto ya exigían "supuestos", "reglas del contrato con su
prueba" y "decidido por Claude", pero la plantilla del PR no traía esas secciones y ningún chequeo miraba la
descripción: la regla dependía de que alguien se acordara. Aquí deja de depender de eso.

Aplica a los PR que tocan `supabase/migrations/`, `supabase/functions/` o `lib/`. Los de solo pruebas o documentos
quedan fuera. Exige tres secciones (títulos `##`), con contenido:
  1. "Reglas del contrato que toca y su prueba"
  2. "Supuestos y decidido por Claude": en lista, y CADA punto con una de dos marcas:
       `Isaac lo vio: <enlace https>`   o   `no cambia quién puede, a quién le suena ni quién responde`
  3. "Otros arreglos recientes del mismo tema y su causa común"

LÍMITE: comprueba que las listas existan y que cada punto lleve su marca, NO que sean verdad ni que estén completas.
Eso sigue siendo trabajo del revisor independiente, que lee estas secciones contra el contrato.

La descripción es texto ajeno: se lee de un archivo, nunca se ejecuta ni se pasa por la línea de comandos, y nunca se
imprime tal cual (un texto que empiece por `::` daría órdenes al registro de GitHub); de un punto solo se muestran
letras y números.

Uso: descripcion_pr.py --descripcion <archivo.md | evento.json> --archivos <lista de archivos tocados, uno por línea>
"""
import argparse
import json
import re
import sys
import unicodedata

CARPETAS = ("supabase/migrations/", "supabase/functions/", "lib/")
MARCA_NO_CAMBIA = "no cambia quien puede, a quien le suena ni quien responde"
MARCA_VISTO = re.compile(r"isaac lo vio:\s*<?https://[^\s<>()\[\]]+")
SECCIONES = [
    ("contrato", "Reglas del contrato que toca y su prueba", lambda t: "reglas del contrato" in t),
    ("decidido", "Supuestos y decidido por Claude", lambda t: "supuestos" in t and "decidido por claude" in t),
    ("otros", "Otros arreglos recientes del mismo tema y su causa común", lambda t: "otros arreglos" in t and "causa comun" in t),
]
PUNTO = re.compile(r"^(?:[-*+]|\d+[.)])\s+(.*)$")


def llano(texto):
    """Minúsculas, sin tildes y con los espacios juntos: para comparar sin depender de cómo se escribió."""
    sin = "".join(c for c in unicodedata.normalize("NFD", texto) if unicodedata.category(c) != "Mn")
    return re.sub(r"\s+", " ", sin.lower()).strip()


def muestra(texto):
    """Lo único que se imprime de la descripción: letras, números y espacios, recortado."""
    return re.sub(r"\s+", " ", re.sub(r"[^\w ]", " ", texto, flags=re.UNICODE)).strip()[:70]


def leer_descripcion(ruta):
    crudo = open(ruta, encoding="utf-8", errors="replace").read()
    if ruta.endswith(".json"):  # el evento de GitHub: la descripción viene en pull_request.body
        return (json.loads(crudo).get("pull_request") or {}).get("body") or ""
    return crudo


def secciones(descripcion):
    """Parte la descripción por títulos `##` (fuera de bloques de código y de comentarios)."""
    texto = re.sub(r"<!--.*?-->", "", descripcion.replace("\r\n", "\n"), flags=re.S)
    halladas, actual, en_codigo = {}, None, False
    for renglon in texto.split("\n"):
        if renglon.lstrip().startswith("```"):
            en_codigo = not en_codigo
        titulo = None if en_codigo else re.match(r"^##(?!#)\s*(.+?)\s*#*\s*$", renglon)
        if titulo:
            t = llano(titulo.group(1))
            actual = next((clave for clave, _, es in SECCIONES if es(t)), None)
            if actual and actual not in halladas:
                halladas[actual] = []
            elif actual:
                actual = None  # título repetido: cuenta solo la primera
        elif re.match(r"^#(?!#)", renglon) and not en_codigo:
            actual = None
        elif actual:
            halladas[actual].append(renglon)
    return halladas


def puntos(renglones):
    """Los puntos de primer nivel de una lista (cada uno con lo que sigue debajo) y el texto suelto de antes."""
    lista, suelto = [], []
    for r in renglones:
        m = PUNTO.match(r)
        if m:
            lista.append(m.group(1))
        elif r.strip() and lista:
            lista[-1] += " " + r.strip()  # continuación o subpunto del punto anterior
        elif r.strip():
            suelto.append(r.strip())
    return lista, suelto


def revisar(descripcion):
    """Devuelve la lista de fallas (textos seguros de imprimir)."""
    fallas = []
    halladas = secciones(descripcion)
    for clave, nombre, _ in SECCIONES:
        if clave not in halladas:
            fallas.append(f'Falta la sección "## {nombre}".')
            continue
        if not llano(" ".join(halladas[clave])):
            fallas.append(f'La sección "## {nombre}" está vacía. Si de verdad no hay nada, se escribe y se dice por qué.')
    if "decidido" in halladas and llano(" ".join(halladas["decidido"])):
        lista, suelto = puntos(halladas["decidido"])
        if not lista:
            fallas.append('"Supuestos y decidido por Claude" tiene que ser una lista (un punto por renglón, con "- ").')
        if suelto and lista:
            fallas.append('"Supuestos y decidido por Claude": hay texto antes de la lista que no es un punto; cada supuesto o decisión va como punto.')
        for i, p in enumerate(lista, 1):
            t = llano(p)
            if MARCA_NO_CAMBIA not in t and not MARCA_VISTO.search(t):
                fallas.append(f'Supuestos y decidido por Claude, punto {i} ("{muestra(p)}…"): le falta la marca. '
                              'Tiene que decir "Isaac lo vio: <enlace https>" o "no cambia quién puede, a quién le suena ni quién responde".')
    return fallas


def main():
    a = argparse.ArgumentParser()
    a.add_argument("--descripcion", required=True)
    a.add_argument("--archivos", required=True)
    o = a.parse_args()
    tocados = [r.strip() for r in open(o.archivos, encoding="utf-8", errors="replace") if r.strip()]
    if not any(t.startswith(CARPETAS) for t in tocados):
        print("Descripción del PR: no aplica (el PR no toca supabase/migrations, supabase/functions ni lib).")
        return 0
    fallas = revisar(leer_descripcion(o.descripcion))
    for f in fallas:
        print(f"::error::Descripción del PR: {f}")
    if fallas:
        print("Cómo arreglarlo: editar la descripción del PR (la plantilla .github/pull_request_template.md trae las tres "
              "secciones). Al guardar, este chequeo corre de nuevo solo.")
        return 1
    print("Descripción del PR: trae las tres secciones y cada supuesto o decisión lleva su marca. "
          "(No se comprueba que sean verdad ni que estén completas: eso lo mira el revisor.)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
