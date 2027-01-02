#!/usr/bin/env python3
"""Barrera 2: una función SQL reescrita no pierde líneas sin que se note.

Para cada migración NUEVA del PR, busca las funciones que vuelve a definir (`create or replace function`) y las compara
con su definición anterior: la última migración anterior que la define con la misma cantidad de parámetros o, si no
hay, la última con el mismo nombre (una función que gana o pierde un parámetro sigue siendo la misma función).
  - Muestra, por función, los trozos que ya no están. Compara palabra por palabra: partir o unir renglones no cuenta.
  - Si un trozo DESAPARECIÓ sin que otro ocupe su lugar (borrado, no cambiado; no cuentan las variables que dejan de
    declararse), o la cabecera perdió `security definer` o `set search_path`, FALLA hasta que la migración lo diga a
    propósito con un comentario:
        -- barrera: quita líneas de public.nombre_de_la_funcion: qué se quitó y por qué
    Motivo: al reescribir una función entera es fácil perder una línea de la versión anterior sin querer (pasó y llegó
    hasta staging, 2026-12). Quien escribe ve aquí la lista exacta de lo que se perdió antes de fusionar.
También falla si el PR cambia, renombra o borra una migración que ya está en la rama base: una migración aplicada no se
vuelve a correr, así que la base real y el repositorio quedarían distintos.

Uso: python3 ci/barrera/funciones_reescritas.py [BASE]   (BASE por defecto: origin/app-login)
"""
import difflib
import os
import re
import subprocess
import sys

DIR = "supabase/migrations"
INICIO = re.compile(r"create\s+(?:or\s+replace\s+)?(?:function|procedure)\s+((?:\"[^\"]+\"|[\w$]+)(?:\s*\.\s*(?:\"[^\"]+\"|[\w$]+))?)\s*\(", re.I)
DOLAR = re.compile(r"\$[A-Za-z_]*\$")
RECONOCE = re.compile(r"--\s*barrera:\s*quita l[ií]neas de\s+([\w.\"$]+)\s*:\s*(.+)", re.I)


def git(*args):
    return subprocess.run(["git", *args], check=True, capture_output=True, text=True).stdout


def sin_comentarios(sql):
    """Quita comentarios `--` y `/* */` de fuera de los cuerpos, para no tomar por función un ejemplo comentado."""
    return re.sub(r"/\*.*?\*/", lambda m: re.sub(r"[^\n]", " ", m.group(0)), sql, flags=re.S)


def cerrar_parentesis(texto, i):
    """Índice justo después del paréntesis que cierra al abierto en texto[i-1]."""
    nivel, en_comillas = 1, False
    while i < len(texto) and nivel:
        c = texto[i]
        if c == "'":
            en_comillas = not en_comillas
        elif not en_comillas:
            nivel += (c == "(") - (c == ")")
        i += 1
    return i


def contar_parametros(args):
    args = args.strip()
    if not args:
        return 0
    nivel, n, en_comillas = 0, 1, False
    for c in args:
        if c == "'":
            en_comillas = not en_comillas
        elif not en_comillas:
            nivel += (c in "([") - (c in ")]")
            n += (c == "," and nivel == 0)
    return n


def funciones(sql):
    """[(nombre, n_parametros, texto completo, línea)] de cada función definida en un archivo SQL."""
    limpio = sin_comentarios(sql)
    salida, pos = [], 0
    while True:
        m = INICIO.search(limpio, pos)
        if not m:
            break
        # Una definición dentro de un comentario de línea no cuenta.
        inicio_linea = limpio.rfind("\n", 0, m.start()) + 1
        if "--" in limpio[inicio_linea:m.start()]:
            pos = m.end()
            continue
        fin_args = cerrar_parentesis(limpio, m.end())
        args = limpio[m.end():fin_args - 1]
        d = DOLAR.search(limpio, fin_args)
        siguiente = INICIO.search(limpio, fin_args)
        if not d or (siguiente and siguiente.start() < d.start()):
            pos = fin_args  # función sin cuerpo entre $$ (p. ej. `language sql return ...`): no se compara
            continue
        cierre = limpio.find(d.group(0), d.end())
        if cierre < 0:
            pos = d.end()
            continue
        fin = limpio.find(";", cierre)
        fin = len(limpio) if fin < 0 else fin + 1
        nombre = re.sub(r"\s+", "", m.group(1)).replace('"', "").lower()
        if "." not in nombre:
            nombre = "public." + nombre
        salida.append((nombre, contar_parametros(args), sql[m.start():fin], sql.count("\n", 0, m.start()) + 1))
        pos = fin
    return salida


PALABRA = re.compile(r"'(?:[^']|'')*'|[a-z_][\w$.%]*|\d+(?:\.\d+)?|<>|<=|>=|!=|:=|\|\||::|[^\s\w]")


def partes(texto):
    """(cabecera, cuerpo) de una función, en palabras sueltas: sin comentarios, sin importar renglones ni sangrado.

    Del cuerpo se quita el bloque `declare` (una variable que deja de declararse no es una regla perdida: si aún se
    usara, la función no correría y lo dirían las pruebas)."""
    texto = re.sub(r"--[^\n]*", "", sin_comentarios(texto)).lower()
    d = DOLAR.search(texto)
    cabecera, cuerpo = texto[:d.start()], texto[d.end():texto.rfind(d.group(0))]
    cuerpo = re.sub(r"^\s*declare\b.*?\bbegin\b", " begin ", cuerpo, count=1, flags=re.S)
    cabecera = re.sub(r"search_path\s+to\b", "search_path =", cabecera)
    return PALABRA.findall(cabecera), PALABRA.findall(cuerpo)


def pesa(trozo):
    """Cuántas palabras de verdad tiene un trozo (no cuentan los signos sueltos)."""
    return sum(1 for t in trozo if re.match(r"[a-z_'\d]", t))


def comparar(antes, ahora):
    """(trozos borrados sin reemplazo, trozos cambiados) entre dos versiones de una función."""
    cab_a, cuerpo_a = partes(antes)
    cab_b, cuerpo_b = partes(ahora)
    borradas, cambiadas = [], []
    # Cabecera: lo que protege a la función no se pierde en silencio.
    ca, cb = " ".join(cab_a), " ".join(cab_b)
    for clave, nombre in (("security definer", "security definer"), ("set search_path", "set search_path")):
        if clave in ca and clave not in cb:
            borradas.append(f"{nombre}   (estaba en la cabecera de la función)")
    # Cuerpo: palabra por palabra, para que partir o unir renglones no cuente como cambio.
    for op, i1, i2, j1, j2 in difflib.SequenceMatcher(None, cuerpo_a, cuerpo_b, autojunk=False).get_opcodes():
        viejo, nuevo = cuerpo_a[i1:i2], cuerpo_b[j1:j2]
        if op == "delete":
            # Una sola palabra (un alias, un `distinct`) se muestra como cambio. Desde dos ya puede ser una condición
            # entera (`and gs.active`): cuenta como borrado.
            if pesa(viejo) >= 2:
                borradas.append(" ".join(viejo))
            elif pesa(viejo) == 1:
                cambiadas.append(" ".join(viejo))
        elif op == "replace":
            # Mucho texto cambiado por casi nada es un borrado con otro nombre.
            if pesa(viejo) >= 8 and pesa(nuevo) * 3 <= pesa(viejo):
                borradas.append(" ".join(viejo) + "   (en su lugar quedó: " + " ".join(nuevo) + ")")
            elif pesa(viejo) >= 1:
                cambiadas.append(" ".join(viejo))
    return borradas, cambiadas


def revisar(base):
    errores, informe = [], []
    estado = git("diff", "--name-status", "--no-renames", f"{base}...HEAD", "--", DIR).splitlines()
    nuevas = []
    for linea in estado:
        st, ruta = linea.split("\t", 1)
        if not ruta.endswith(".sql"):
            continue
        if st == "A":
            nuevas.append(ruta)
        else:
            que = {"M": "cambia", "D": "borra o renombra"}.get(st, "toca")
            errores.append(f"::error file={ruta}::Este PR {que} una migración que ya está en {base}. Una migración aplicada no se vuelve a correr: la base real quedaría distinta del repositorio. Deja ese archivo como está y pon el cambio en una migración nueva.")
    if not nuevas:
        return errores, ["Sin migraciones nuevas: no hay funciones que comparar."]

    todas = sorted(f for f in os.listdir(DIR) if f.endswith(".sql"))
    cache = {}

    def defs(archivo):
        if archivo not in cache:
            cache[archivo] = funciones(open(os.path.join(DIR, archivo), encoding="utf-8").read())
        return cache[archivo]

    for ruta in sorted(nuevas):
        archivo = os.path.basename(ruta)
        texto = open(ruta, encoding="utf-8").read()
        reconocidas = {re.sub(r'"', "", m.group(1)).lower(): m.group(2).strip() for m in RECONOCE.finditer(texto)}
        reconocidas = {(k if "." in k else "public." + k): v for k, v in reconocidas.items()}
        anteriores = [f for f in todas if f < archivo]
        vistas_aqui = {}
        for nombre, n, cuerpo, linea in defs(archivo):
            previa = vistas_aqui.get((nombre, n))  # redefinida dos veces en el mismo archivo: contra la de arriba
            origen = archivo
            n_antes = n
            if previa is None:
                for f in reversed(anteriores):
                    cand = [c for (nm, k, c, _l) in defs(f) if nm == nombre and k == n]
                    if cand:
                        previa, origen = cand[-1], f
                        break
            if previa is None:
                # Sin versión con la misma cantidad de parámetros: es la misma función con un parámetro de más o de
                # menos (lo habitual), así que se compara con la última del mismo nombre. Darla por "nueva" dejaba
                # pasar sin mirar justo las reescrituras más grandes (revisión del PR 214, F3).
                mismas = [(k, c) for (nm, k), c in vistas_aqui.items() if nm == nombre]
                if mismas:
                    n_antes, previa = mismas[-1]
                else:
                    for f in reversed(anteriores):
                        cand = [(k, c) for (nm, k, c, _l) in defs(f) if nm == nombre]
                        if cand:
                            (n_antes, previa), origen = cand[-1], f
                            break
            vistas_aqui[(nombre, n)] = cuerpo
            if previa is None:
                continue  # ninguna función con ese nombre antes: es nueva, nada que perder
            borradas, cambiadas = comparar(previa, cuerpo)
            if not borradas and not cambiadas:
                continue
            firma = "" if n_antes == n else f"; tenía {n_antes} parámetro(s) y ahora {n}"
            informe.append(f"### `{nombre}` reescrita en `{archivo}` (antes: `{origen}`{firma})")
            if borradas:
                informe.append(f"Trozos que DESAPARECIERON ({len(borradas)}):\n```sql\n" + "\n".join(borradas) + "\n```")
            if cambiadas:
                informe.append(f"Trozos cambiados por otros ({len(cambiadas)}; así estaban antes):\n```sql\n" + "\n".join(cambiadas[:60]) + ("\n…" if len(cambiadas) > 60 else "") + "\n```")
            if borradas:
                motivo = reconocidas.get(nombre, "")
                if len(motivo) >= 10:
                    informe.append(f"Quitadas a propósito, según la migración: _{motivo}_")
                else:
                    muestra = " | ".join(x[:160] for x in borradas[:3])[:420]
                    errores.append(
                        f"::error file={ruta},line={linea}::{nombre}: al reescribirla desaparecieron {len(borradas)} trozo(s) de la versión anterior ({origen}{firma}): {muestra}"
                        f"{' …' if len(borradas) > 3 else ''}. Si fue un descuido, devuélvelo. Si es a propósito, dilo en la migración con un comentario: "
                        f"-- barrera: quita líneas de {nombre}: <qué se quitó y por qué>")
    if not informe:
        informe.append("Las migraciones nuevas no quitan ni cambian nada de funciones que ya existían.")
    return errores, informe


def main():
    base = sys.argv[1] if len(sys.argv) > 1 else "origin/app-login"
    errores, informe = revisar(base)
    texto = "## Funciones SQL reescritas en este PR\n\n" + "\n\n".join(informe) + "\n"
    print(texto)
    resumen = os.environ.get("GITHUB_STEP_SUMMARY")
    if resumen:
        with open(resumen, "a", encoding="utf-8") as f:
            f.write(texto)
    for e in errores:
        print(e)
    return 1 if errores else 0


if __name__ == "__main__":
    sys.exit(main())
