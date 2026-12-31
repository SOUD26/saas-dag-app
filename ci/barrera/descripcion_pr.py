#!/usr/bin/env python3
"""La descripción del PR trae las tres listas que las reglas piden, y cada decisión dice si Isaac la vio.

Por qué (Isaac, 2026-12-24): CLAUDE.md y las reglas del proyecto ya exigían "supuestos", "reglas del contrato con su
prueba" y "decidido por Claude", pero la plantilla del PR no traía esas secciones y ningún chequeo miraba la
descripción: la regla dependía de que alguien se acordara. Aquí deja de depender de eso.

A QUÉ PR APLICA: a todos, salvo que TODO lo que toca sea pruebas o documentos (lista `FUERA`). Se dice qué queda
fuera y no qué entra, para que una carpeta nueva quede cubierta sola (el código nativo del pánico vive en `android/`).

QUÉ EXIGE: tres secciones (títulos `##` o `###`):
  1. "Reglas del contrato que toca y su prueba": cada renglón de lista o de tabla nombra un ARCHIVO DE PRUEBA que
     existe en el repositorio (su ruta; ver `ruta_de_prueba`), o la sección empieza por "No toca ninguna: motivo" y no trae
     ninguna regla en lista o tabla.
  2. "Supuestos y decidido por Claude": solo una lista, sin texto suelto ni subtítulos. CADA punto, también cada
     subpunto, lleva UNA de dos marcas:
        `Isaac lo vio: <enlace>`  (a un mensaje del proyecto en claude.ai o a este repositorio en github.com)
        `no cambia quién puede, a quién le suena ni quién responde`
  3. "Otros arreglos recientes del mismo tema y su causa común": nombra un PR, o dice "Ninguno: motivo".

Y TRES MÁS (Isaac, 2026-12-24: "no quiero parches") si el PR toca la base, las funciones de servidor, el código nativo
o la app (`REGLAS`; de la app solo queda fuera el tema de colores, `ASPECTO`):
  4. "Causa raíz": la causa, y qué otras fallas salen de ella.
  5. "Función dueña de la regla": solo una lista o tabla. Cada renglón nombra lo que decide la regla y existe: una función
     (`private.x` o `public.x`), restricción, política, disparador o índice único que cree alguna migración, o un archivo
     de la app o del servidor (su ruta). O la sección es solo "Ninguna: motivo", que no vale si una migración del PR crea,
     cambia o borra una función, política, restricción o disparador.
  6. "Qué se borró": qué copias de la regla se quitaron, o "Nada: motivo".
Además, ese PR agrega o cambia un archivo de prueba que exista, salvo que "Función dueña" diga "Ninguna: motivo".
Y si cambia una regla (mismo caso), un renglón o párrafo de "Reglas del contrato" dice cuál regla base toca ("regla base N"
o "reglas base N y M"; no hay regla 0 ni tope escrito, la página crece) o "Sin regla base: motivo". Ahí no valen "No toca ninguna" ni
"Función dueña: Ninguna". Se libran los PR que solo tocan Condominios (de una migración lo decide lo que toca, con
`.github/scripts/candado-objetos.py`, no su nombre).

LÍMITE: comprueba la forma (que las listas existan, que cada punto lleve su marca, que la prueba nombrada exista),
NO que sean verdad ni que estén completas. Un enlace inventado con buena forma, una marca puesta donde no corresponde
o un relleno con palabras pasan; y no ve si lo nombrado es de verdad la dueña, si queda otra copia de la regla ni
si se agregó una condición fuera de ella: eso lo descubre el revisor independiente, que abre cada enlace y lee cada marca contra
el contrato. Un PR también puede cambiar este mismo guion: eso también lo mira el revisor.

La descripción es texto ajeno: se lee de un archivo, nunca se ejecuta ni se pasa por la línea de comandos, y nunca se
imprime tal cual (un texto que empiece por `::` daría órdenes al registro de GitHub); de un punto solo se muestran
letras y números.

Uso: descripcion_pr.py --descripcion <archivo.md | evento.json> --archivos <lista de archivos tocados, uno por línea>
     [--raiz <carpeta del repositorio>]   (donde se busca que exista la prueba nombrada; por defecto, la actual)
"""
import argparse
import importlib.util
import json
import os
import re
import sys
import unicodedata

# Lo único que NO obliga a traer las secciones: pruebas y documentos. Todo lo demás obliga.
FUERA = ("docs/", "supabase/tests/", "test/", "e2e/", "auditoria/", "maestro/", "ci/matriz-roles/",
         "android/app/src/test/", "android/app/src/androidTest/", "integration_test/")
# Qué cuenta como prueba al nombrarla (lo decide `ruta_de_prueba`): un archivo de estas carpetas, un guion `…prueba.sh` del
# CI, o un `…_test.ts` junto a su función de servidor. El resto de `supabase/functions/` sigue siendo código.
PRUEBAS = tuple(c for c in FUERA if c != "docs/")
PRUEBA_DE_CI = re.compile(r"^(?:ci|\.github)/(?:[\w.\-]+/)*[\w.\-]*prueba\.sh$")
PRUEBA_DE_FUNCION = re.compile(r"^supabase/functions/[\w\-]+/[\w\-][\w.\-]*_test\.ts$")
# Dónde puede vivir una regla de negocio: obliga además a causa, función dueña y qué se borró.
REGLAS = ("supabase/", "android/", "lib/")
ASPECTO = ("lib/theme.dart",)
CODIGO = ("lib/", "android/app/src/main/", "supabase/functions/")  # un archivo de aquí también puede ser el dueño
FUNCION_SQL = re.compile(r"\b(private|public)\.([a-z_][a-z0-9_]*)")
# Lo demás de la base que también decide reglas. Cada patrón da (nombre entre comillas, nombre suelto).
_N = r"(?:\"([^\"]+)\"|([a-z_][\w$]*))"
CREA_OTRA = [re.compile(p) for p in (
    r"\bcreate\s+policy\s+" + _N + r"\s+on\b",
    r"\bconstraint\s+" + _N + r"\s+(?:check|exclude|unique|primary|foreign)\b",
    r"\bcreate\s+(?:or\s+replace\s+)?(?:constraint\s+)?trigger\s+" + _N + r"\s",
    r"\bcreate\s+unique\s+index\s+(?:concurrently\s+)?(?:if\s+not\s+exists\s+)?" + _N + r"\s+on\b")]
REGLA_SQL = re.compile(
    r"\b(?:create|alter|drop)\s+(?:or\s+replace\s+)?(?:constraint\s+)?(?:function|procedure|policy|trigger)\b"
    r"|\b(?:add|drop|alter)\s+constraint\b|\bconstraint\s+\S+\s+(?:check|exclude|unique)\b"
    r"|\bcheck\s*\(|\bcreate\s+unique\s+index\b|\brow\s+level\s+security\b")
CREA_FUNCION = re.compile(r"create\s+(?:or\s+replace\s+)?(?:function|procedure)\s+\"?(private|public)\"?\.\"?([a-z_][a-z0-9_]*)", re.I)
TITULO = re.compile(r"^(#{1,6})\s+(.+?)\s*#*\s*$")  # como GitHub: sin espacio después de # no es un título (#216 …)
MARCA_NO_CAMBIA = "no cambia quien puede, a quien le suena ni quien responde"
VISTO = re.compile(r"isaac lo vio:\s*(?:\[[^\]]*\]\(\s*)?<?(\S+)")
ENLACE_VALIDO = re.compile(r"^https://(?:claude\.ai/[\w\-./?=&%#:~+]+|github\.com/soud26/saas-dag-app/[\w\-./?=&%#:~+]+)$")
SECCIONES = [
    ("contrato", "Reglas del contrato que toca y su prueba", lambda t: "reglas del contrato" in t),
    ("decidido", "Supuestos y decidido por Claude", lambda t: "supuestos" in t and "decidido por claude" in t),
    ("otros", "Otros arreglos recientes del mismo tema y su causa común", lambda t: "otros arreglos" in t and "causa comun" in t),
]
SECCIONES_DE_REGLA = [
    ("causa", "Causa raíz y capas tocadas", lambda t: "causa raiz" in t),
    ("duena", "Función dueña de la regla", lambda t: "funcion duena" in t),
    ("borro", "Qué se borró", lambda t: "que se borro" in t),
]
PUNTO = re.compile(r"^\s*(?:[-*+]|\d+[.)])\s+(.*)$")
FILA = re.compile(r"^\s*\|(.+)\|\s*$")
CASILLA = re.compile(r"^\[[ xX]\]\s*")
RUTA = re.compile(r"[\w.\-]+(?:/[\w.\-*]+)+")
UN_PR = re.compile(r"\bpr\s*#?\d+|#\d+|/pull/\d+")
REGLA_BASE = re.compile(r"\breglas? base #?\s*(\d+(?:\s*(?:,|y|e|a)\s*\d+)*)")  # no hay regla 0
SIN_REGLA_BASE = re.compile(r"sin regla base\s*:(.*)")
CARPETAS_DE_CONDOMINIOS = ("lib/condominio/", "supabase/functions/condo")


def _candado_objetos():
    """El dueño de "de quién es una migración" (CLAUDE.md, Módulos separados)."""
    ruta = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../.github/scripts/candado-objetos.py")
    spec = importlib.util.spec_from_file_location("candado_objetos", ruta)
    modulo = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(modulo)
    return modulo


def solo_condominios(ruta, raiz):
    if not (ruta.startswith("supabase/migrations/") and ruta.endswith(".sql")):
        return ruta.startswith(CARPETAS_DE_CONDOMINIOS)
    candado, archivo = _candado_objetos(), os.path.join(raiz, ruta)
    nombres = candado.objetos(open(archivo, encoding="utf-8", errors="replace").read()) if os.path.isfile(archivo) else []
    return bool(nombres) and all(map(candado.es_de_condominios, nombres))


def llano(texto):
    """Minúsculas, sin tildes, sin letras invisibles y con los espacios juntos: para comparar sin depender de la forma."""
    sin = "".join(c for c in unicodedata.normalize("NFKD", texto)
                  if unicodedata.category(c) not in ("Mn", "Cf", "Cc") or c in "\n\t")
    return re.sub(r"\s+", " ", sin.lower()).strip()


def palabras(texto):
    """Cuántas palabras de verdad trae (tres letras o más), sin marcas de formato ni etiquetas."""
    limpio = re.sub(r"<[^>]*>", " ", llano(texto))
    return len(re.findall(r"[^\W\d_]{3,}", limpio, flags=re.UNICODE))


def muestra(texto):
    """Lo único que se imprime de la descripción: letras, números y espacios, recortado."""
    return re.sub(r"\s+", " ", re.sub(r"[^\w ]", " ", texto, flags=re.UNICODE)).strip()[:70]


def obliga(tocados):
    """True si el PR toca algo que no sea pruebas o documentos."""
    return any(not (t.startswith(FUERA) or t.lower().endswith(".md")) for t in tocados)


def toca_reglas(tocados):
    """True si el PR toca un lugar donde puede vivir una regla de negocio (la base, el servidor o la app)."""
    return any(t.startswith(REGLAS) and not t.startswith(FUERA + ASPECTO) and not t.lower().endswith(".md") for t in tocados)


def leer_descripcion(ruta):
    crudo = open(ruta, encoding="utf-8", errors="replace").read()
    if ruta.endswith(".json"):  # el evento de GitHub: la descripción viene en pull_request.body
        return (json.loads(crudo).get("pull_request") or {}).get("body") or ""
    return crudo


def secciones(descripcion):
    """Parte la descripción por títulos `##` o `###` (fuera de bloques de código y de comentarios).

    Una sección repetida se junta con la primera: lo que diga la segunda también se revisa."""
    texto = re.sub(r"<!--.*?-->", "", descripcion.replace("\r\n", "\n"), flags=re.S)
    halladas, actual, nivel, en_codigo = {}, None, 0, False
    for renglon in texto.split("\n"):
        if renglon.lstrip().startswith("```"):
            en_codigo = not en_codigo
        titulo = None if en_codigo else TITULO.match(renglon)
        if not titulo:
            if actual:
                halladas[actual].append(renglon)
            continue
        n, t = len(titulo.group(1)), llano(titulo.group(2))
        clave = next((c for c, _, es in SECCIONES if es(t)), None) if n in (2, 3) else None
        # Las de regla no se reconocen como subtítulo de otra: ahí esconderían una decisión sin marca.
        if not clave and n in (2, 3) and not (actual and n > nivel):
            clave = next((c for c, _, es in SECCIONES_DE_REGLA if es(t)), None)
        if clave:
            halladas.setdefault(clave, [])
            actual, nivel = clave, n
        elif actual and n > nivel:
            halladas[actual].append(renglon)  # subtítulo dentro de la sección: es parte de ella
        else:
            actual = None
    return halladas


def renglones_de_lista(renglones):
    """Parte una sección en puntos (de cualquier nivel, cada uno con sus renglones de continuación) y texto suelto."""
    lista, suelto, abierto, hueco = [], [], False, False
    for r in renglones:
        m = PUNTO.match(r)
        if m:
            lista.append(CASILLA.sub("", m.group(1)))
            abierto, hueco = True, False
        elif not r.strip():
            hueco = True
        elif abierto and (r[:1] in (" ", "\t") or not hueco) and not TITULO.match(r.lstrip()):
            lista[-1] += " " + r.strip()  # continuación del mismo punto
        else:
            suelto.append(r.strip())
            abierto = False
    return lista, suelto


def marca_de(punto):
    """'visto', 'no-cambia', 'las-dos', 'enlace-malo' o None."""
    t = llano(punto.replace("*", "").replace("`", ""))
    no_cambia = MARCA_NO_CAMBIA in t
    m = VISTO.search(t)
    if m and no_cambia:
        return "las-dos"
    if no_cambia:
        return "no-cambia"
    if not m:
        return None
    enlace = m.group(1).rstrip(">).,;")
    return "visto" if ENLACE_VALIDO.match(enlace) and ".." not in enlace else "enlace-malo"


def sin_marca(punto):
    """El punto sin su marca ni su enlace: lo que queda es lo que se asumió o se decidió."""
    t = llano(punto.replace("*", "").replace("`", "")).replace(MARCA_NO_CAMBIA, " ")
    return re.sub(r"isaac lo vio:\s*\S*(?:\s*\(?<?https://\S+)?", " ", t)


def ruta_de_prueba(ruta):
    """True si por su ruta es un archivo de prueba, exista o no todavía. El único lugar donde se decide."""
    return ".." not in ruta and (ruta.startswith(PRUEBAS) or bool(PRUEBA_DE_CI.match(ruta) or PRUEBA_DE_FUNCION.match(ruta)))


def es_prueba(ruta, raiz):
    """True si la ruta es un archivo de prueba que existe: no vale una carpeta, un documento ni un archivo de la app."""
    ruta = ruta.rstrip(".")
    return ruta_de_prueba(ruta) and os.path.isfile(os.path.join(raiz, ruta))


def filas_de_tabla(renglones):
    """Los renglones de una tabla, sin la cabecera ni la raya."""
    return [f.group(1) for f in map(FILA.match, renglones) if f and not re.match(r"^[\s|:\-]+$", f.group(1))][1:]


def revisar_contrato(renglones, raiz):
    filas = filas_de_tabla(renglones)
    lista, _ = renglones_de_lista([r for r in renglones if not FILA.match(r)])
    def nombra_prueba(renglon):
        return any(es_prueba(p, raiz) for p in RUTA.findall(renglon.replace("\\", "/")))
    # "No toca ninguna: motivo" solo vale como comienzo de la sección y sin ninguna regla en lista o tabla.
    texto = llano(" ".join(renglones).replace("*", "").replace("`", ""))
    ninguna = re.match(r"^(?:[-+]\s+)?no toca ninguna\s*:?(.*)", texto)
    if ninguna and lista and llano(lista[0].replace("*", "").replace("`", "")).startswith("no toca ninguna"):
        lista = lista[1:]
    if ninguna and not filas and not lista:
        return [] if palabras(ninguna.group(1)) >= 3 else ['Reglas del contrato: "No toca ninguna" tiene que decir por qué (No toca ninguna: motivo).']
    que = "no nombra un archivo de prueba que exista en el repositorio (su ruta completa, p. ej. `supabase/tests/una_regla_un_dueno.sql`)"
    if not filas and not lista:
        return [] if nombra_prueba(" ".join(renglones)) else [
            f'Reglas del contrato: {que}. Si no toca ninguna regla, la sección empieza por "No toca ninguna: motivo".']
    return [f'Reglas del contrato, renglón {i} ("{muestra(r)}…"): {que}.'
            for i, r in enumerate(filas + lista, 1) if not nombra_prueba(r)]


def revisar_decidido(renglones):
    lista, suelto = renglones_de_lista(renglones)
    fallas = []
    if not lista:
        fallas.append('"Supuestos y decidido por Claude" tiene que ser una lista (un punto por renglón, con "- ").')
    elif suelto:
        fallas.append(f'"Supuestos y decidido por Claude": hay texto fuera de la lista ("{muestra(suelto[0])}…"). '
                      "En esta sección todo va como punto, con su marca: ni párrafos ni subtítulos.")
    for i, p in enumerate(lista, 1):
        marca = marca_de(p)
        if marca in ("visto", "no-cambia") and palabras(sin_marca(p)) >= 1:
            continue
        motivo = {
            None: 'le falta la marca: "Isaac lo vio: <enlace>" o "no cambia quién puede, a quién le suena ni quién responde". Los subpuntos también la llevan',
            "las-dos": "trae las dos marcas; es una o la otra",
            "enlace-malo": '"Isaac lo vio" tiene que enlazar a un mensaje del proyecto en claude.ai o a este repositorio en github.com (enlace completo, con https)',
        }.get(marca, "trae la marca pero no dice qué se asumió o se decidió")
        fallas.append(f'Supuestos y decidido por Claude, punto {i} ("{muestra(p)}…"): {motivo}.')
    return fallas


def revisar_otros(renglones):
    texto = llano(" ".join(renglones))
    if UN_PR.search(texto):
        return []
    m = re.search(r"ningun[oa]\s*:?(.*)", texto)
    if m and palabras(m.group(1)) >= 3:
        return []
    return ['Otros arreglos recientes: tiene que nombrar al menos un PR (p. ej. "PR 216") o decir "Ninguno: motivo".']


def leer_sql(ruta):
    """Una migración sin comentarios y en minúsculas; vacía si el archivo ya no está."""
    if not os.path.isfile(ruta):
        return ""
    sql = open(ruta, encoding="utf-8", errors="replace").read()
    return re.sub(r"--[^\n]*", " ", re.sub(r"/\*.*?\*/", " ", sql, flags=re.S)).lower()


def cambia_regla_en_la_base(tocados, raiz):
    """True si una migración del PR crea, cambia o borra una función, política, restricción o disparador."""
    return any(REGLA_SQL.search(leer_sql(os.path.join(raiz, t)))
               for t in tocados if t.startswith("supabase/migrations/") and t.endswith(".sql"))


def duenas_de_la_base(raiz):
    """Lo que crea alguna migración y puede decidir una regla: funciones ('esquema.nombre') y, por su nombre,
    políticas, restricciones, disparadores e índices únicos."""
    carpeta, funciones, otras = os.path.join(raiz, "supabase/migrations"), set(), set()
    for nombre in sorted(os.listdir(carpeta)) if os.path.isdir(carpeta) else []:
        if nombre.endswith(".sql"):
            sql = leer_sql(os.path.join(carpeta, nombre))
            funciones |= {f"{e}.{f}" for e, f in CREA_FUNCION.findall(sql)}
            otras |= {a or b for p in CREA_OTRA for a, b in p.findall(sql)}
    return funciones, otras


def revisar_causa(renglones):
    if palabras(" ".join(renglones)) >= 6:
        return []
    return ["Causa raíz: tiene que decir cuál es la causa y qué otras fallas salen de ella, no solo un título."]


def motivo_de_ninguna(renglones):
    """El motivo, si la sección entera es un solo renglón "Ninguna: motivo"; si no, None."""
    todo = [r for r in renglones if r.strip()]
    solo = PUNTO.sub(r"\1", todo[0]) if len(todo) == 1 else ""
    m = re.match(r"(?:no toca )?ninguna(?: regla)?\s*:(.*)", llano(solo.replace("*", "").replace("`", "")))
    return m.group(1) if m else None


def revisar_duena(renglones, raiz, regla_en_la_base, existe=True):
    """`existe=False`: basta con que cada renglón nombre una dueña, aunque todavía no esté creada (un diseño)."""
    motivo = motivo_de_ninguna(renglones)
    if motivo is not None:
        if regla_en_la_base:
            return ['Función dueña: "Ninguna" no vale: una migración de este PR crea, cambia o borra una función, política, '
                    "restricción o disparador. Nombre la dueña de esa regla."]
        return [] if palabras(motivo) >= 3 else ['Función dueña: "Ninguna" tiene que decir por qué (Ninguna: motivo).']
    filas = filas_de_tabla(renglones)
    lista, suelto = renglones_de_lista([r for r in renglones if not FILA.match(r)])
    if suelto:
        return [f'Función dueña: hay texto fuera de la lista ("{muestra(suelto[0])}…"). Cada regla va en su renglón con su '
                'dueña; si el PR no toca ninguna, la sección es solo "Ninguna: motivo".']
    funciones, otras = duenas_de_la_base(raiz)

    def nombra_duena(renglon):
        r = renglon.lower()
        rutas = [x.rstrip(".") for x in RUTA.findall(renglon.replace("\\", "/")) if x.startswith(CODIGO) and ".." not in x]
        if not existe:
            return bool(rutas or FUNCION_SQL.search(r) or re.search(r'[a-z0-9$]_[\w$]|"[^"]+"', r))
        if any(f"{e}.{f}" in funciones for e, f in FUNCION_SQL.findall(r)):
            return True
        # Un nombre corriente ("visitas") no cuenta: tiene que llevar guion bajo, o ir entre comillas si lleva espacios.
        if any(n in otras for n in re.findall(r"[a-z0-9$]*_[\w$]*", r)) or any(n in otras for n in re.findall(r'"([^"]+)"', r)):
            return True
        return any(os.path.isfile(os.path.join(raiz, x)) for x in rutas)
    que = ("no nombra una dueña que exista: una función (p. ej. `private.cover_excess`), restricción, política o disparador "
           "que cree alguna migración, o un archivo de la app o del servidor (su ruta completa)")
    return [f'Función dueña, renglón {i} ("{muestra(r)}…"): {que}.'
            for i, r in enumerate(filas + lista, 1) if not nombra_duena(r)]


def revisar_borro(renglones):
    texto = re.sub(r"\b(?:nada|ningun[oa]?|que|borr\w*)\b", " ", llano(" ".join(renglones)))
    if palabras(texto) >= 3:
        return []
    return ['Qué se borró: tiene que decir qué copias de la regla se quitaron, o por qué no se borra nada (Nada: motivo).']


def revisar_prueba_nueva(descripcion, tocados, raiz):
    """Quien cambia código donde viven reglas trae la prueba: agrega o cambia al menos un archivo de prueba (Isaac, 2026-12-29:
    el que corrige una falla escribe su prueba). Se libra solo el que dice "Ninguna: motivo" en "Función dueña"."""
    if motivo_de_ninguna(secciones(descripcion).get("duena") or []) or any(es_prueba(t, raiz) for t in tocados):
        return []
    return ["El PR cambia código donde viven reglas y no agrega ni cambia ninguna prueba. Suma la prueba de lo que cambia (la que "
            "sale en rojo sin el arreglo); si es de turnos, alertas o pánico y es un recorrido, anótalo en ci/recorridos.txt."]


def revisar_regla_base(renglones, tocados, raiz):
    """Quien cambia una regla dice cuál regla base toca, o por qué ninguna. Que cada renglón nombre una prueba que
    exista ya lo mira `revisar_contrato`; que sea verdad lo mira el revisor."""
    de_reglas = [t for t in tocados if toca_reglas([t])]
    if all(solo_condominios(t, raiz) for t in de_reglas):
        return []
    lista, suelto = renglones_de_lista([r for r in renglones if not FILA.match(r)])
    numeros = []
    for r in filas_de_tabla(renglones) + lista + suelto:
        t = llano(r.replace("*", "").replace("`", "").replace("|", " "))
        numeros += [int(n) for lote in REGLA_BASE.findall(t) for n in re.findall(r"\d+", lote)]
        sin = SIN_REGLA_BASE.search(t)
        if sin and palabras(RUTA.sub(" ", sin.group(1))) >= 3:
            return []
    if numeros and all(numeros):
        return []
    return ['Reglas del contrato: este PR cambia una regla. Hay que decir cuál ("regla base 17: '
            '`supabase/tests/una_regla_un_dueno.sql`") o, si ninguna de las reglas base la trata, "Sin regla base: motivo" '
            "con su prueba."]


def revisar(descripcion, raiz=".", con_regla=False, regla_en_la_base=False):
    """Devuelve la lista de fallas (textos seguros de imprimir)."""
    fallas = []
    halladas = secciones(descripcion)
    for clave, nombre, _ in SECCIONES + (SECCIONES_DE_REGLA if con_regla else []):
        if clave not in halladas:
            fallas.append(f'Falta la sección "## {nombre}".')
        elif palabras(" ".join(halladas[clave])) < (1 if clave == "duena" else 2):
            fallas.append(f'La sección "## {nombre}" está vacía. Si de verdad no hay nada, se escribe y se dice por qué.')
        elif clave == "contrato":
            fallas += revisar_contrato(halladas[clave], raiz)
        elif clave == "decidido":
            fallas += revisar_decidido(halladas[clave])
        elif clave == "causa":
            fallas += revisar_causa(halladas[clave])
        elif clave == "duena":
            fallas += revisar_duena(halladas[clave], raiz, regla_en_la_base)
        elif clave == "borro":
            fallas += revisar_borro(halladas[clave])
        else:
            fallas += revisar_otros(halladas[clave])
    return fallas


def main():
    a = argparse.ArgumentParser()
    a.add_argument("--descripcion", required=True)
    a.add_argument("--archivos", required=True)
    a.add_argument("--raiz", default=".")
    o = a.parse_args()
    tocados = [r.strip() for r in open(o.archivos, encoding="utf-8", errors="replace") if r.strip()]
    if not obliga(tocados):
        print("Descripción del PR: no aplica (el PR solo toca pruebas o documentos).")
        return 0
    con_regla = toca_reglas(tocados)
    descripcion = leer_descripcion(o.descripcion)
    fallas = revisar(descripcion, o.raiz, con_regla, cambia_regla_en_la_base(tocados, o.raiz))
    if con_regla:
        fallas += revisar_prueba_nueva(descripcion, tocados, o.raiz)
        fallas += revisar_regla_base(secciones(descripcion).get("contrato") or [], tocados, o.raiz)
    for f in fallas:
        print(f"::error::Descripción del PR: {f}")
    if fallas:
        print("Cómo arreglarlo: editar la descripción del PR (la plantilla .github/pull_request_template.md trae las "
              "secciones). Al guardar, este chequeo corre de nuevo solo.")
        return 1
    print("Descripción del PR: trae las tres secciones y cada supuesto o decisión lleva su marca"
          + ("; y la causa, la función dueña y qué se borró. " if con_regla else ". ") +
          "(No se comprueba que sean verdad ni que estén completas: eso lo mira el revisor.)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
