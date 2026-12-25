#!/usr/bin/env python3
"""Barrera 1: los chequeos obligatorios corren siempre y son los que la regla de GitHub exige.

Lee ci/chequeos-obligatorios.txt y los flujos de .github/workflows. Falla si un chequeo de la lista:
  - no lo produce ningún trabajo, o lo producen dos (GitHub no sabría cuál mirar);
  - no corre en todo pull request hacia app-login (filtro de rutas, de ramas o de tipo de evento);
  - puede saltarse (condición `if`, o depende de un trabajo que no es obligatorio): un chequeo saltado cuenta como
    aprobado para GitHub;
  - tiene `continue-on-error`, él o uno de sus pasos (nunca saldría en rojo).
Con --ruleset <archivo.json> (la regla tal como la devuelve GitHub) compara además la lista con lo que la regla exige.

Uso: python3 ci/barrera/obligatorios.py [--lista ARCHIVO] [--flujos CARPETA] [--ruleset ARCHIVO.json]
"""
import argparse
import glob
import itertools
import json
import os
import re
import sys

import yaml

# Condiciones `if` de un trabajo obligatorio que se sabe que en un pull request siempre dan "sí".
# Cualquier otra se rechaza: hay que demostrar aquí que no salta el chequeo en un PR.
IF_PERMITIDOS = {
    "${{ !inputs.solo_probar_migraciones }}",  # build: `inputs` está vacío en un pull request
}
# Pasos de un trabajo obligatorio que pueden fallar sin poner el chequeo en rojo, porque no revisan nada.
PASOS_PERMITIDOS = {
    "Publicar registro en la rama ci-logs",  # build: solo guarda el registro; de build cuelgan la migración y la publicación
}
# Un trabajo que depende de otro no obligatorio solo vale si corre SIEMPRE y su primer paso se cae cuando el otro no pasó.
# Se acepta una sola forma: `if: ${{ always() }}` y un primer paso que recibe `needs.<otro>.result` en una variable y empieza
# por `[ "$VARIABLE" = success ] ||` … `exit 1`.
SIEMPRE = "${{ always() }}"
TIPOS_MINIMOS = {"opened", "synchronize", "reopened"}


def leer_lista(ruta):
    exigidos, pendientes = [], []
    for linea in open(ruta, encoding="utf-8"):
        linea = linea.strip()
        if not linea or linea.startswith("#"):
            continue
        if linea.startswith("pendiente:"):
            pendientes.append(linea[len("pendiente:"):].strip())
        else:
            exigidos.append(linea)
    return exigidos, pendientes


def nombres_del_trabajo(clave, trabajo):
    """Nombres con los que el trabajo sale en el PR (uno por combinación de la matriz)."""
    nombre = trabajo.get("name")
    if not nombre:
        return [clave]
    matriz = (trabajo.get("strategy") or {}).get("matrix") or {}
    ejes = {k: v for k, v in matriz.items() if isinstance(v, list)} if isinstance(matriz, dict) else {}
    if "${{" not in nombre or not ejes:
        return [nombre]
    salida = []
    for combo in itertools.product(*ejes.values()):
        valores = dict(zip(ejes.keys(), combo))
        salida.append(re.sub(r"\$\{\{\s*matrix\.([\w-]+)\s*\}\}", lambda m: str(valores.get(m.group(1), m.group(0))), nombre))
    return salida


def como_lista(x):
    if x is None:
        return []
    return x if isinstance(x, list) else [x]


def exige_que_pase(trabajo, necesita):
    """El trabajo corre siempre y su primer paso falla si `necesita` no terminó bien."""
    pasos = trabajo.get("steps") or []
    if str(trabajo.get("if", "")).strip() != SIEMPRE or not pasos or not isinstance(pasos[0], dict) or "if" in pasos[0]:
        return False
    orden = str(pasos[0].get("run", "")).strip()
    return any(re.fullmatch(r"\$\{\{\s*needs\." + re.escape(necesita) + r"\.result\s*\}\}", str(valor).strip())
               and re.fullmatch(r'\[ "\$' + re.escape(var) + r'" = success \] \|\| \{ [^\n]*; exit 1; \}', orden)
               for var, valor in (pasos[0].get("env") or {}).items())


def revisar(lista, carpeta, ruleset=None):
    errores, avisos = [], []
    exigidos, pendientes = leer_lista(lista)
    todos = exigidos + pendientes
    repetidos = {c for c in todos if todos.count(c) > 1}
    if repetidos:
        errores.append(f"{lista}: nombres repetidos: {', '.join(sorted(repetidos))}")

    # nombre del chequeo -> [(archivo, clave del trabajo, flujo, trabajo)]
    quien = {}
    for archivo in sorted(glob.glob(os.path.join(carpeta, "*.yml")) + glob.glob(os.path.join(carpeta, "*.yaml"))):
        try:
            flujo = yaml.safe_load(open(archivo, encoding="utf-8")) or {}
        except yaml.YAMLError as e:
            errores.append(f"{archivo}: no se puede leer como YAML: {str(e).splitlines()[0]}")
            continue
        for clave, trabajo in (flujo.get("jobs") or {}).items():
            if not isinstance(trabajo, dict) or "uses" in trabajo:
                continue  # un trabajo que llama a otro flujo sale con otro nombre ("a / b"): no puede ser de la lista
            for n in nombres_del_trabajo(clave, trabajo):
                quien.setdefault(n, []).append((archivo, clave, flujo, trabajo))

    for chequeo in todos:
        lugares = quien.get(chequeo, [])
        if not lugares:
            errores.append(f"'{chequeo}': ningún trabajo de {carpeta} produce un chequeo con ese nombre. Un PR lo esperaría para siempre.")
            continue
        # Solo cuentan los flujos que corren en pull request: el mismo nombre en un flujo nocturno no estorba.
        en_pr = []
        for archivo, clave, flujo, trabajo in lugares:
            disparadores = flujo.get("on", flujo.get(True))  # PyYAML lee la clave `on` como True
            if isinstance(disparadores, str):
                disparadores = {disparadores: None}
            elif isinstance(disparadores, list):
                disparadores = {d: None for d in disparadores}
            if isinstance(disparadores, dict) and "pull_request" in disparadores:
                en_pr.append((archivo, clave, disparadores["pull_request"] or {}, flujo, trabajo))
        if not en_pr:
            errores.append(f"'{chequeo}': el flujo que lo produce ({lugares[0][0]}) no corre en pull request.")
            continue
        if len(en_pr) > 1:
            errores.append(f"'{chequeo}': lo producen varios trabajos en pull request ({', '.join(a for a, *_ in en_pr)}). Debe ser uno solo.")
            continue
        archivo, clave, pr, flujo, trabajo = en_pr[0]
        donde = f"'{chequeo}' ({archivo}, trabajo {clave})"
        for filtro in ("paths", "paths-ignore"):
            if filtro in pr:
                errores.append(f"{donde}: el disparador pull_request tiene `{filtro}`. Un PR que no toque esas rutas se quedaría esperando el chequeo para siempre. Quita el filtro.")
        for filtro in ("branches-ignore",):
            if filtro in pr:
                errores.append(f"{donde}: el disparador pull_request tiene `{filtro}`; usa `branches` con app-login.")
        ramas = como_lista(pr.get("branches"))
        if ramas and "app-login" not in ramas:
            errores.append(f"{donde}: el disparador pull_request no incluye la rama app-login (tiene {ramas}).")
        tipos = set(como_lista(pr.get("types")))
        if tipos and not TIPOS_MINIMOS <= tipos:
            errores.append(f"{donde}: `types` no incluye {sorted(TIPOS_MINIMOS - tipos)}: no correría al abrir o actualizar el PR.")
        condicion = trabajo.get("if")
        necesarios = como_lista(trabajo.get("needs"))
        corre_siempre = bool(necesarios) and all(exige_que_pase(trabajo, n) for n in necesarios)
        if condicion is not None and str(condicion).strip() not in IF_PERMITIDOS and not corre_siempre:
            errores.append(f"{donde}: tiene una condición `if` ({str(condicion).strip()[:90]}). Si da \"no\", el chequeo se salta y GitHub lo cuenta como aprobado. Quítala o, si en un PR siempre da \"sí\", agrégala a IF_PERMITIDOS en ci/barrera/obligatorios.py explicando por qué.")
        if trabajo.get("continue-on-error"):
            errores.append(f"{donde}: tiene `continue-on-error`: nunca saldría en rojo.")
        for paso in trabajo.get("steps") or []:
            if isinstance(paso, dict) and paso.get("continue-on-error") and paso.get("name") not in PASOS_PERMITIDOS:
                errores.append(f"{donde}: el paso '{paso.get('name') or paso.get('uses') or paso.get('run', '')[:40]}' tiene `continue-on-error`: si falla, el chequeo sale verde igual. Quítalo o, si el paso no revisa nada, agrégalo a PASOS_PERMITIDOS en ci/barrera/obligatorios.py explicando por qué.")
        for necesita in [] if corre_siempre else necesarios:
            nombres = nombres_del_trabajo(necesita, (flujo.get("jobs") or {}).get(necesita) or {})
            if not all(n in todos for n in nombres):
                errores.append(f"{donde}: depende de `{necesita}`, que no es obligatorio. Si `{necesita}` falla, este chequeo se salta y cuenta como aprobado.")

    if ruleset is not None:
        en_regla = []
        for regla in ruleset.get("rules", []):
            if regla.get("type") == "required_status_checks":
                en_regla += [c.get("context") for c in regla.get("parameters", {}).get("required_status_checks", [])]
        if ruleset.get("enforcement") != "active":
            errores.append(f"La regla de GitHub '{ruleset.get('name')}' no está activa (enforcement = {ruleset.get('enforcement')}).")
        if not en_regla:
            errores.append(f"La regla de GitHub '{ruleset.get('name')}' no exige ningún chequeo.")
        for c in exigidos:
            if c not in en_regla:
                errores.append(f"'{c}' está en {lista} como obligatorio pero la regla de GitHub no lo exige. Alguien lo quitó de la regla, o falta marcarlo como \"pendiente:\".")
        for c in en_regla:
            if c not in todos:
                errores.append(f"La regla de GitHub exige '{c}' y no está en {lista}: nadie vigila que corra en todo PR. Agrégalo a la lista.")
        for c in pendientes:
            if c in en_regla:
                avisos.append(f"'{c}' ya es obligatorio en GitHub: quita \"pendiente:\" de su línea en {lista}.")
            else:
                avisos.append(f"'{c}' corre en todo PR pero la regla de GitHub todavía NO lo exige: un PR puede fusionarse con él en rojo. Falta que Isaac lo agregue a la regla proteger-app-login.")
    return errores, avisos, exigidos, pendientes


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--lista", default="ci/chequeos-obligatorios.txt")
    ap.add_argument("--flujos", default=".github/workflows")
    ap.add_argument("--ruleset")
    a = ap.parse_args()
    ruleset = json.load(open(a.ruleset, encoding="utf-8")) if a.ruleset else None
    errores, avisos, exigidos, pendientes = revisar(a.lista, a.flujos, ruleset)
    for x in avisos:
        print(f"::warning::{x}")
    for x in errores:
        print(f"::error::{x}")
    if errores:
        print(f"Chequeos obligatorios: {len(errores)} problema(s).")
        return 1
    print(f"Chequeos obligatorios OK: {len(exigidos)} exigidos y {len(pendientes)} pendientes de exigir, todos corren en todo PR"
          + (" y la regla de GitHub coincide." if ruleset is not None else " (regla de GitHub sin comparar)."))
    return 0


if __name__ == "__main__":
    sys.exit(main())
