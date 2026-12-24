#!/usr/bin/env python3
"""Un PR que cambia una regla trae su diseño, aprobado por un revisor ANTES de programar, y el código no se sale de él.

Por qué (Isaac, 2026-12-24: "para que nunca más pase esto"): el PR 225 dio siete vueltas de revisión, cuatro por la misma
causa, porque el revisor veía el trabajo ya hecho. Aquí el diseño se revisa primero.

A QUÉ PR APLICA (función `exige`):
  - una migración del PR crea, cambia o borra una función, política, restricción o disparador; o
  - toca el servidor (`supabase/functions/`), el código nativo (`android/`) o la app (`lib/`, menos `APP_FUERA`) y la
    sección "Función dueña de la regla" de la descripción nombra alguna dueña (no es solo "Ninguna: motivo").

CÓMO SE HACE: se sube a la rama solo el diseño, `docs/disenos/<tema>.md` (plantilla: `docs/disenos/PLANTILLA.md`). El
revisor lo lee y comenta en el PR un renglón `Diseño: PASA <ruta> <huella>`; la huella la da
`git rev-parse HEAD:docs/disenos/<tema>.md`. Después se programa. La descripción lleva la sección "Diseño aprobado" con la
ruta del diseño y el enlace a cada comentario de aprobación.

QUÉ COMPRUEBA:
  1. El diseño existe y trae causa, función dueña, qué se borra y casos, con las mismas exigencias de la descripción.
  2. Cada caso tiene número (C1, C2…) y nombra un archivo de prueba que existe Y donde aparece ese número.
  3. Cada función, política, restricción, disparador o índice único que las migraciones del PR crean, cambian o borran está
     nombrado en el diseño. Lo que el diseño dice que se borra se borra, o se reescribe, en este PR.
  4. El comentario enlazado existe en este repositorio, lo escribió alguien con permiso en él y dice PASA para ESE texto:
     si el diseño cambia una letra, su huella cambia y hay que aprobarlo otra vez.
  5. La primera aprobación es anterior al primer commit que toca la regla. Un comentario editado cuenta desde que se editó.

QUÉ NO PUEDE VER, y queda como revisión obligatoria del revisor:
  - Quién aprobó: todos los hilos escriben en GitHub con la misma cuenta, así que un comentario del propio constructor se ve igual.
  - Si el diseño es bueno, si faltan casos o si la prueba comprueba de verdad el caso que nombra.
  - La hora de un commit la pone quien lo hace y se puede falsear.
  - Una regla que cambia solo en la app, el servidor o el código nativo y se declara "Ninguna": fuera de la base no hay
    cómo reconocerla. Tampoco una condición agregada dentro de una función que el diseño sí nombra, ni lo que se crea con
    un nombre armado al vuelo (`execute format(…)`).

Todo lo que se lee (descripción, diseño, comentario) es texto ajeno: no se ejecuta ni se imprime tal cual.

Uso: diseno_aprobado.py --descripcion <archivo.md> --archivos <lista> --base <rama base> --numero <n.º de PR>
     [--raiz <carpeta>] [--comentarios <carpeta con <id>.json, para probar sin GitHub>]
"""
import argparse
import datetime
import json
import os
import re
import subprocess
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import descripcion_pr as d  # noqa: E402

# De la app, lo que no es regla de alertas, pánico o turnos. Se dice qué queda fuera: una carpeta nueva entra sola.
APP_FUERA = ("lib/theme.dart", "lib/widgets/", "lib/legal/", "lib/update/", "lib/condominio/", "lib/screens/condo/",
             "lib/screens/gate/", "lib/screens/super/")
# PR que ya estaban programados cuando nació esta regla: necesitan el diseño aprobado, pero no se les exige el punto 5.
YA_PROGRAMADOS = (224, 225, 226)
REPO = "SOUD26/saas-dag-app"
DISENO = re.compile(r"docs/disenos/[\w.\-]+\.md")
COMENTARIO = re.compile(r"https://github\.com/soud26/saas-dag-app/(?:pull|issues)/\d+#issuecomment-(\d+)", re.I)
PASA = re.compile(r"^[\s>*_`-]*dise[nñ]o:[\s*_`]*pasa\b[\s*_`:]*(docs/disenos/[\w.\-]+\.md)[\s*_`:]+([0-9a-f]{40})[\s*_`.]*$", re.I | re.M)
CASO = re.compile(r"\b[Cc]\d+[a-z]?\b")
_N = r"(?:\"([^\"]+)\"|([a-z_][\w$]*))"
FUNCION = re.compile(r"\b(create|alter|drop)\s+(?:or\s+replace\s+)?(?:function|procedure)\s+(?:if\s+exists\s+)?"
                     r"(?:\"?([a-z_]\w*)\"?\s*\.\s*)?\"?([a-z_][\w$]*)\"?")
OTRAS = [re.compile(p) for p in (
    r"\b(?:create|alter|drop)\s+policy\s+(?:if\s+exists\s+)?" + _N,
    r"\b(?:create|alter|drop)\s+(?:or\s+replace\s+)?(?:constraint\s+)?trigger\s+(?:if\s+exists\s+)?" + _N,
    r"\b(?:add|drop|alter)\s+constraint\s+(?:if\s+exists\s+)?" + _N,
    r"\bcreate\s+unique\s+index\s+(?:concurrently\s+)?(?:if\s+not\s+exists\s+)?" + _N + r"\s+on\b")]
SECCIONES = [("causa", "Causa raíz", "causa raiz"), ("duena", "Función dueña de la regla", "funcion duena"),
             ("borra", "Qué se borra", "que se borra"), ("casos", "Casos", "casos")]


def partes(texto):
    """Las secciones `##` de un documento, fuera de comentarios y bloques de código: {título llano: renglones}."""
    texto = re.sub(r"<!--.*?-->", "", texto.replace("\r\n", "\n"), flags=re.S)
    halladas, actual, en_codigo = {}, None, False
    for r in texto.split("\n"):
        if r.lstrip().startswith("```"):
            en_codigo = not en_codigo
        t = None if en_codigo else d.TITULO.match(r)
        if t and len(t.group(1)) <= 2:
            actual = d.llano(t.group(2))
            halladas.setdefault(actual, [])
        elif actual is not None:
            halladas[actual].append(r)
    return halladas


def seccion(halladas, nombre):
    """La sección cuyo título contiene `nombre`, o None."""
    return next((v for k, v in halladas.items() if nombre in k), None)


def renglones(lista_o_tabla):
    """Los puntos de una lista y las filas de una tabla (sin su encabezado)."""
    filas = [f.group(1) for f in map(d.FILA.match, lista_o_tabla) if f and not re.match(r"^[\s|:\-]+$", f.group(1))][1:]
    lista, suelto = d.renglones_de_lista([r for r in lista_o_tabla if not d.FILA.match(r)])
    return filas + lista, suelto


def cambios_de_la_base(tocados, raiz):
    """Lo que las migraciones del PR crean, cambian o borran: (funciones 'esquema.nombre', las borradas, lo demás)."""
    funciones, borradas, otras = set(), set(), set()
    for t in tocados:
        if not (t.startswith("supabase/migrations/") and t.endswith(".sql")):
            continue
        sql = d.leer_sql(os.path.join(raiz, t))
        for verbo, esquema, nombre in FUNCION.findall(sql):
            if esquema != "pg_temp":
                funciones.add(f"{esquema or 'public'}.{nombre}")
                if verbo == "drop":
                    borradas.add(f"{esquema or 'public'}.{nombre}")
        otras |= {a or b for p in OTRAS for a, b in p.findall(sql)}
    return funciones, borradas, otras


def de_regla(tocados):
    """Los archivos del PR donde puede vivir una regla (los que obligan a tener el diseño antes)."""
    return [t for t in tocados if t.startswith(d.REGLAS) and not t.startswith(d.FUERA + d.ASPECTO + APP_FUERA)
            and not t.lower().endswith(".md")]


def declara_ninguna(descripcion):
    """True si la descripción dice que el PR no toca ninguna regla ("Ninguna: motivo" y ningún otro renglón)."""
    duena = d.secciones(descripcion).get("duena") or []
    puntos, suelto = renglones(duena)
    todo = puntos + suelto
    return bool(todo) and bool(re.match(r"(?:no toca )?ninguna(?: regla)?\s*:", d.llano(re.sub(r"[*`]", "", todo[0])))) and len(puntos) <= 1


def exige(tocados, descripcion, raiz):
    if d.cambia_regla_en_la_base(tocados, raiz):
        return True
    return bool(de_regla(tocados)) and not declara_ninguna(descripcion)


def nombrado(nombre, texto):
    return re.search(r"(?<![\w$])" + re.escape(nombre) + r"(?![\w$])", texto) is not None


def revisar_casos(lineas, raiz):
    puntos, _ = renglones(lineas)
    if not puntos:
        return ['Diseño, "Casos": tiene que ser una lista o tabla, un caso por renglón, con su número (C1, C2…) y su prueba.']
    fallas, vistos = [], set()
    for i, p in enumerate(puntos, 1):
        numero = CASO.search(p)
        pruebas = [x for x in d.RUTA.findall(p.replace("\\", "/")) if d.es_prueba(x, raiz)]
        n = numero.group(0) if numero else ""
        if not numero:
            fallas.append(f'Diseño, "Casos", renglón {i} ("{d.muestra(p)}…"): le falta su número (C1, C2…).')
        elif n.lower() in vistos:
            fallas.append(f'Diseño, "Casos", renglón {i}: el número {n} está repetido.')
        elif not pruebas:
            fallas.append(f'Diseño, caso {n}: no nombra un archivo de prueba que exista (su ruta completa).')
        elif not any(nombrado(n, open(os.path.join(raiz, x.rstrip(".")), encoding="utf-8", errors="replace").read()) for x in pruebas):
            fallas.append(f"Diseño, caso {n}: la prueba nombrada no menciona {n}. El caso tiene que estar en la prueba, con su número.")
        vistos.add(n.lower())
    return fallas


def revisar_diseno(texto, tocados, raiz):
    halladas, fallas = partes(texto), []
    lineas = {clave: seccion(halladas, llano) for clave, _, llano in SECCIONES}
    for clave, nombre, _ in SECCIONES:
        if lineas[clave] is None or d.palabras(" ".join(lineas[clave])) < 1:
            fallas.append(f'El diseño no trae la sección "## {nombre}", o está vacía.')
    if fallas:
        return fallas
    fallas += ["Diseño, " + f for f in d.revisar_causa(lineas["causa"]) + d.revisar_duena(lineas["duena"], raiz, True)
               + d.revisar_borro(lineas["borra"])]
    fallas += revisar_casos(lineas["casos"], raiz)
    funciones, _, otras = cambios_de_la_base(tocados, raiz)
    visible = re.sub(r"<!--.*?-->", "", texto, flags=re.S).lower()
    for n in sorted(funciones) + sorted(otras):
        if not nombrado(n, visible):
            fallas.append(f"Una migración del PR toca `{d.muestra(n) if ' ' in n else n}` y el diseño aprobado no lo nombra. "
                          "Lo que no está en el diseño se agrega ahí y se aprueba antes de programarlo.")
    borra = " ".join(lineas["borra"]).lower()
    for e, f in sorted(set(d.FUNCION_SQL.findall(borra))):
        if f"{e}.{f}" not in funciones:
            fallas.append(f"El diseño dice que `{e}.{f}` se borra o se quita, y ninguna migración de este PR la toca.")
    for ruta in sorted({x.rstrip(".") for x in d.RUTA.findall(" ".join(lineas["borra"])) if x.startswith(d.CODIGO)}):
        if ruta not in tocados:
            fallas.append(f"El diseño dice que se quita algo de `{ruta}`, y este PR no toca ese archivo.")
    return fallas


def git(raiz, *orden):
    return subprocess.run(["git", "-C", raiz, *orden], capture_output=True, text=True, check=False).stdout.strip()


def hora(texto):
    return datetime.datetime.fromisoformat(texto.replace("Z", "+00:00"))


def leer_comentario(numero, carpeta):
    """El comentario de este repositorio, o None si GitHub no lo tiene. Cualquier otro error detiene el chequeo."""
    if carpeta:
        ruta = os.path.join(carpeta, numero + ".json")
        return json.load(open(ruta, encoding="utf-8")) if os.path.isfile(ruta) else None
    r = subprocess.run(["gh", "api", f"repos/{REPO}/issues/comments/{numero}"], capture_output=True, text=True, check=False)
    if r.returncode == 0:
        return json.loads(r.stdout)
    if "HTTP 404" in r.stderr:
        return None
    raise SystemExit("::error::GitHub no entregó el comentario de aprobación; repetir el chequeo.")


def revisar_aprobacion(lineas, ruta, tocados, o):
    ids = list(dict.fromkeys(COMENTARIO.findall(" ".join(lineas))))
    if not ids:
        return ['"Diseño aprobado": falta el enlace al comentario del revisor en GitHub (…/pull/N#issuecomment-…).']
    huella = git(o.raiz, "rev-parse", f"HEAD:{ruta}")
    # Todas las versiones de ese diseño en la rama: una aprobación vieja vale para saber cuándo se aprobó por primera vez.
    versiones = {git(o.raiz, "rev-parse", f"{c}:{ruta}") for c in git(o.raiz, "log", "--format=%H", "HEAD", "--", ruta).split()}
    aprobadas, fallas = [], []
    for n in ids:
        c = leer_comentario(n, o.comentarios)
        if c is None:
            fallas.append(f"El comentario {n} no existe en este repositorio.")
        elif c.get("author_association") not in ("OWNER", "MEMBER", "COLLABORATOR"):
            fallas.append(f"El comentario {n} es de alguien sin permiso en el repositorio: no vale como aprobación.")
        else:
            aprobadas += [(h.lower(), hora(c["updated_at"])) for r, h in PASA.findall(c.get("body") or "")
                          if r == ruta and h.lower() in versiones]
    if fallas:
        return fallas
    if not any(h == huella for h, _ in aprobadas):
        return [f"Ningún comentario enlazado aprueba el diseño como está ahora. El revisor escribe en un renglón: "
                f"Diseño: PASA {ruta} {huella}"]
    if o.numero in YA_PROGRAMADOS:
        return []
    fechas = git(o.raiz, "log", "--no-merges", "--format=%aI", f"{o.base}..HEAD", "--", *de_regla(tocados)).split()
    primera = min((hora(f) for f in fechas), default=None)
    aprobado = min(h for _, h in aprobadas)
    if primera and primera < aprobado:
        return [f"Se programó antes de aprobar el diseño: el primer commit que toca la regla es de {primera.isoformat()} y la "
                f"primera aprobación es de {aprobado.isoformat()}."]
    return []


def main():
    a = argparse.ArgumentParser()
    a.add_argument("--descripcion", required=True)
    a.add_argument("--archivos", required=True)
    a.add_argument("--base", required=True)
    a.add_argument("--numero", type=int, required=True)
    a.add_argument("--raiz", default=".")
    a.add_argument("--comentarios")
    o = a.parse_args()
    tocados = [r.strip() for r in open(o.archivos, encoding="utf-8", errors="replace") if r.strip()]
    descripcion = d.leer_descripcion(o.descripcion)
    if not exige(tocados, descripcion, o.raiz):
        print("Diseño aprobado: no aplica (el PR no cambia una regla de la base ni declara una en la app o el servidor).")
        return 0
    lineas = seccion(partes(descripcion), "diseno aprobado")
    rutas = list(dict.fromkeys(DISENO.findall(" ".join(lineas or []))))
    if lineas is None or len(rutas) != 1:
        fallas = ['Este PR cambia una regla: la descripción necesita la sección "## Diseño aprobado" con la ruta de UN diseño '
                  "(docs/disenos/<tema>.md) y el enlace al comentario del revisor que lo aprobó antes de programar."]
    elif rutas[0].endswith("/PLANTILLA.md") or not os.path.isfile(os.path.join(o.raiz, rutas[0])):
        fallas = [f"El diseño {rutas[0]} no existe en la rama."]
    else:
        texto = open(os.path.join(o.raiz, rutas[0]), encoding="utf-8", errors="replace").read()
        fallas = revisar_diseno(texto, tocados, o.raiz) + revisar_aprobacion(lineas, rutas[0], tocados, o)
    for f in fallas:
        print(f"::error::{f}")
    if fallas:
        print("Cómo se hace: docs/contrato-y-revision.md, sección 9.")
        return 1
    print("Diseño aprobado: existe, está aprobado tal como está y el código no se sale de él. "
          "(No se comprueba quién lo aprobó ni si es bueno: eso lo mira el revisor.)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
