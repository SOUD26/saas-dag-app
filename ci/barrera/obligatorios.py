#!/usr/bin/env python3
"""Barrera 1: los chequeos obligatorios corren siempre y son los que la regla de GitHub exige.

Lee ci/chequeos-obligatorios.txt y los flujos de .github/workflows. Falla si un chequeo de la lista:
  - no lo produce ningún trabajo, o lo producen dos (GitHub no sabría cuál mirar);
  - no corre en todo pull request hacia app-login (filtro de rutas, de ramas o de tipo de evento);
  - puede saltarse (condición `if`, o depende de un trabajo que no es obligatorio): un chequeo saltado cuenta como
    aprobado para GitHub;
  - puede quedar verde sin haber probado: un paso con una condición que lo salta, `continue-on-error`, otro intérprete, una
    tubería que se traga la falla, una matriz que no corre completa, una acción o una variable que no está en su lista… en él, en un trabajo del que depende o en una acción del
    repositorio que use (`queda_verde_sin_probar`, la única que lo decide).
La lista de formas de saltarse un chequeo, y las que este guion no ve, está en docs/ci-y-entorno.md.
Y falla si cualquier trabajo se salta pasos por «ya pasó» sin estar en PUEDEN_SALTAR o escrito de otra forma
(`salto_mal_escrito`), o si cambió la acción que lo decide (`accion_cambiada`).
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
# Pasos de un trabajo obligatorio que no revisan nada: los únicos que pueden saltarse en un PR o fallar sin ponerlo en rojo.
# Cada uno con su archivo, su trabajo y lo que se le perdona, tal cual, y una sola vez por trabajo. Agregar uno es decir que,
# si no corre, no se deja de probar nada: lo mira el revisor.
SI_FALLO = {"if": "failure()"}
NO_REVISAN = {
    ("build.yml", "build"): {
        # solo al publicar: en un PR no se firma
        "Llave de firma propia (secretos de GitHub; la llave NO está en el repo)": {"if": "github.event_name != 'pull_request'"},
        # copia el error a la página del PR
        "Mostrar el error exacto": SI_FALLO,
        # solo al publicar
        "Guardar carpetas android/web generadas": {"if": "success() && github.event_name != 'pull_request'"},
        # guarda el registro; de build cuelgan la migración y la publicación
        "Publicar registro en la rama ci-logs": {"if": "always() && steps.ya.outputs.paso != 'true'", "continue-on-error": True},
    },
    ("simulacro-local.yml", "local"): {"Registro de Supabase local si falló": SI_FALLO},
    ("matriz-local.yml", "matriz-local"): {"Registro de Supabase local si falló": SI_FALLO},
}
# Acciones de otros que puede usar un chequeo obligatorio, con su versión y lo que se les puede pasar. `checkout` no lleva `ref`
# ni `repository`: probaría un código que no es el del PR.
ACCIONES = {
    "actions/checkout@v4": {"fetch-depth"},
    "actions/setup-node@v4": {"node-version"},
    "actions/cache@v4": {"path", "key", "restore-keys"},
    "actions/cache/restore@v4": {"path", "key"},
    "actions/cache/save@v4": {"path", "key"},
    "actions/upload-artifact@v4": {"name", "path", "if-no-files-found", "overwrite", "retention-days"},
    "actions/download-artifact@v4": {"pattern", "merge-multiple", "path"},
    "denoland/setup-deno@v2": {"deno-version"},
    "subosito/flutter-action@v2": {"channel", "flutter-version", "cache"},
    "supabase/setup-cli@v1": {"version"},
}
# De esas, las que solo guardan archivos: saltárselas no deja nada sin probar. (Lo que anota «ya pasó» lo mira `salto_mal_escrito`.)
SOLO_GUARDAN = {"actions/upload-artifact@v4", "actions/cache/save@v4"}
# Las propias se escriben así, y se leen por dentro.
ACCION_PROPIA = re.compile(r"\./\.github/actions/[\w-]+")
# Variables que puede recibir un chequeo obligatorio: solo las que leen nuestros guiones. Otra podría cambiar cómo corre la
# prueba sin que se note (BASH_ENV, SHELLOPTS=noexec, NODE_OPTIONS=--test-name-pattern…).
VARIABLES = {
    "ANDROID_KEYSTORE_BASE64", "ANDROID_KEYSTORE_PASSWORD", "ANDROID_KEY_ALIAS", "LOGS_BRANCH",  # build
    "RAMA", "BASE", "ETIQUETA", "GH_TOKEN", "NUMERO",  # candado-condominio y barrera
    "PGURL", "PGHOST", "PGPORT", "PGPASSWORD", "PARTE", "PARTES", "ANOTAR",  # pruebas de la base
    "CON_FUNCIONES", "MATRIZ_LOCAL", "CATALOGO", "VERIFICAR_FRENO",  # matriz-local
    "E2E_OUT", "E2E_BASE", "JWT_EXP", "SIMULACRO_PRIMERO", "SUPABASE_INTERNAL_IMAGE_REGISTRY",  # simulacro-local
}
# Un chequeo obligatorio puede depender de un trabajo que no lo es solo si toda falla de ese trabajo llega hasta él:
#   1. el obligatorio corre SIEMPRE y su primer paso se cae cuando el otro no pasó, escrito de una sola forma (`exige_que_pase`);
#   2. el otro trabajo no se traga sus fallas ni depende a su vez de otro (`por_que_no_llega`): no hay cadena que revisar.
SIEMPRE = "${{ always() }}"
# Lo único que puede traer ese trabajo y ese primer paso. Todo lo demás (otro intérprete, contenedor, variables del trabajo…)
# puede hacer que la orden no corra o no se caiga, así que se rechaza sin tener que adivinar cada truco.
CLAVES_TRABAJO = {"name", "needs", "if", "runs-on", "timeout-minutes", "permissions", "steps"}
CLAVES_PASO = {"name", "env", "run"}
INTERPRETES = {"bash", "sh"}
# Lo único que puede traer un trabajo obligatorio, uno del que depende y cualquiera de sus pasos. Una clave que no esté aquí se
# rechaza: hay que saber antes si con ella el chequeo puede quedar verde sin probar (`container`, por ejemplo, cambia el intérprete).
CLAVES_OBLIGATORIO = {"name", "needs", "if", "runs-on", "timeout-minutes", "permissions", "strategy", "env", "services", "defaults", "steps", "continue-on-error"}
CLAVES_DE_PASO = {"name", "id", "if", "uses", "with", "run", "env", "shell", "working-directory", "timeout-minutes", "continue-on-error"}
MAQUINAS = {"ubuntu-latest"}
# Un trabajo largo puede saltarse sus pasos si ya pasó completo con el mismo código (ci/ya-paso.sh), escrito de una sola forma.
YA_PASO = "./.github/actions/ya-paso"
# Los únicos que pueden, y con qué nombre anota cada uno. Un trabajo que mira algo fuera del código (como `barrera`, que lee
# la descripción y los comentarios del PR) no puede estar aquí.
PUEDEN_SALTAR = {
    ("build.yml", "build"): "build",
    ("simulacro-local.yml", "local"): "local-${{ matrix.jwt }}",
    ("pruebas-sql.yml", "pruebas-en-partes"): "sql-${{ matrix.parte }}",
}
CORRE = "steps.ya.outputs.paso != 'true'"
EN_PR = "github.event_name == 'pull_request'"
FUERA_DE_PR = "github.event_name != 'pull_request'"
ANOTA = {
    "if": "steps.ya.outputs.anotar == 'true'",
    "uses": "actions/cache/save@v4",
    "with": {"path": "${{ runner.temp }}/ya-paso", "key": "${{ steps.ya.outputs.llave }}"},
}
# Qué condición puede llevar cada paso según dónde está. Después de anotar no corre nada en un PR que pueda ser una prueba:
# si fallara, lo anotado ya diría que pasó.
# Condiciones con las que un paso corre en todo PR mientras nada haya fallado antes. Con cualquier otra se puede saltar.
IF_CORRE = {"", EN_PR, "always()", "!cancelled()"}
IF_YA_PASO = {CORRE, f"{EN_PR} && {CORRE}", f"always() && {CORRE}", "steps.ya.outputs.anotar == 'true'"}
IF_ANTES_DE_YA = {"", EN_PR, FUERA_DE_PR}
IF_ANTES_DE_ANOTAR = {CORRE, f"{EN_PR} && {CORRE}", f"always() && {CORRE}", "always()", "!cancelled()", "failure()", FUERA_DE_PR}
IF_DESPUES = {"failure()", FUERA_DE_PR, f"success() && {FUERA_DE_PR}"}
# La acción, cable por cable. Lo único que no está es la orden de `decide`: esa la corre ci/barrera/ya_paso_prueba.sh.
ACCION = {
    "inputs": {"trabajo": {"required": True}},
    "outputs": {
        "paso": {"value": "${{ steps.decide.outputs.paso }}"},
        "anotar": {"value": "${{ steps.decide.outputs.anotar }}"},
        "llave": {"value": "${{ steps.huella.outputs.llave }}"},
    },
    "runs": {"using": "composite", "steps": [
        {"id": "huella", "shell": "bash", "run": 'bash ci/ya-paso.sh "$TRABAJO"',
         "env": {"TRABAJO": "${{ inputs.trabajo }}", "EVENTO": "${{ github.event_name }}", "INTENTO": "${{ github.run_attempt }}"}},
        {"id": "antes", "if": "${{ steps.huella.outputs.buscar == 'true' }}", "uses": "actions/cache/restore@v4",
         "with": {"path": "${{ runner.temp }}/ya-paso", "key": "${{ steps.huella.outputs.llave }}"}},
        {"id": "decide", "shell": "bash",
         "env": {"ENCONTRADO": "${{ steps.antes.outputs.cache-hit }}", "SOLO_DOCUMENTOS": "${{ steps.huella.outputs.solo_documentos }}",
                 "LLAVE": "${{ steps.huella.outputs.llave }}"}},
    ]},
}
TIPOS_MINIMOS = {"opened", "synchronize", "reopened"}
# Disparadores cuyo resultado GitHub no toma en cuenta para un PR ("Troubleshooting required status checks"), y el que solo sirve
# para llamar a un flujo desde otro. Cualquier otro se da por contado.
NO_CUENTAN = {"workflow_dispatch", "schedule", "workflow_call"}
RAMAS_PUBLICADAS = {"app-login", "main"}  # un `push` a estas no cae en el commit de un PR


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
    """Nombres con los que el trabajo sale en el PR (uno por combinación de la matriz). Lo que no se puede calcular queda como `${{ … }}`."""
    estrategia = trabajo.get("strategy") if isinstance(trabajo.get("strategy"), dict) else {}
    matriz = estrategia.get("matrix")
    nombre = str(trabajo.get("name") or clave)
    if not matriz:
        return [nombre]
    if not isinstance(matriz, dict) or "include" in matriz or not all(isinstance(v, list) for v in matriz.values()):
        return [nombre if trabajo.get("name") else nombre + " (${{ matrix }})"]
    ejes = {k: v for k, v in matriz.items() if k != "exclude"}
    salida = []
    for combo in itertools.product(*ejes.values()):
        valores = dict(zip(ejes.keys(), combo))
        salida.append(re.sub(r"\$\{\{\s*matrix\.([\w-]+)\s*\}\}", lambda m: str(valores.get(m.group(1), m.group(0))), nombre)
                      if trabajo.get("name") else f"{nombre} ({', '.join(map(str, combo))})")
    return salida


def podria_llamarse(nombre, chequeo):
    """Un nombre con algo que solo GitHub calcula podría salir igual al de un chequeo obligatorio."""
    partes = re.split(r"\$\{\{.*?\}\}", nombre, flags=re.S)
    return len(partes) > 1 and bool(re.fullmatch(".*".join(map(re.escape, partes)), chequeo, flags=re.S))


def como_lista(x):
    if x is None:
        return []
    return x if isinstance(x, list) else [x]


def disparadores_de(flujo):
    d = flujo.get("on", flujo.get(True))  # PyYAML lee la clave `on` como True
    return d if isinstance(d, dict) else {x: None for x in como_lista(d)}


def cuentan_en_un_pr(flujo):
    """Disparadores del flujo cuyo resultado GitHub tomaría en cuenta para fusionar un PR."""
    d = disparadores_de(flujo)
    push = d.get("push") or {}
    fuera = {"push"} if "tags" not in push and push.get("branches") and set(como_lista(push["branches"])) <= RAMAS_PUBLICADAS else set()
    return set(d) - NO_CUENTAN - fuera


def sin_llaves(condicion):
    """La condición de un `if` sin su `${{ }}`, que en un `if` se puede escribir o no."""
    m = re.fullmatch(r"\$\{\{\s*(.*?)\s*\}\}", str(condicion).strip(), flags=re.S)
    return m.group(1) if m else str(condicion).strip()


def como_se_llama(paso):
    return paso.get("name") or paso.get("uses") or str(paso.get("run", ""))[:40]


def variables_ajenas(de):
    env = de.get("env") or {}
    malas = sorted(str(k) for k in env if k not in VARIABLES) if isinstance(env, dict) else ["una expresión"]
    return [f"pone en `env` algo que no está en VARIABLES ({', '.join(malas)}): podría cambiar cómo corre la prueba, o que no corra. Si la lee un guion nuestro, agrégala en ci/barrera/obligatorios.py."] if malas else []


def accion_no_aceptada(paso, raiz, vistas):
    """Por qué el `uses` de un paso no se acepta. Una acción de otros, solo de la lista; una propia, escrita de una forma y leída por dentro."""
    usa = str(paso["uses"])
    if usa == YA_PASO:
        return []  # la compara entera `accion_cambiada`
    if ACCION_PROPIA.fullmatch(usa):
        return [f"es una acción propia: {m}" for m in accion_sin_probar(usa, raiz, vistas)]
    if usa not in ACCIONES:
        return [f"usa `{usa}`, que no está en ACCIONES (ci/barrera/obligatorios.py). Una acción propia se escribe `./.github/actions/nombre`; una de otros se agrega a la lista, con su versión."]
    de_mas = set(paso.get("with") or {}) - ACCIONES[usa] if isinstance(paso.get("with") or {}, dict) else {"una expresión"}
    return [f"le pasa a `{usa}` algo que no está en ACCIONES ({', '.join(sorted(map(str, de_mas)))}): podría probar otra cosa."] if de_mas else []


def pasos_sin_probar(pasos, no_revisan, corre, shell, raiz, vistas):
    """Por qué alguno de estos pasos, de un trabajo o de una acción del repositorio, podría no probar y quedar verde."""
    motivos = []
    if not isinstance(pasos, list) or not pasos or not all(isinstance(p, dict) for p in pasos):
        return ["no tiene pasos que se puedan leer."]
    nombres = [p.get("name") for p in pasos]
    motivos += [f"hay varios pasos que se llaman '{n}', que está en NO_REVISAN: solo puede haber uno." for n in no_revisan if nombres.count(n) > 1]
    for paso in pasos:
        cual, falta = como_se_llama(paso), "Quítalo o, si el paso no revisa nada, agrégalo a NO_REVISAN en ci/barrera/obligatorios.py explicando por qué."
        ajenas = set(paso) - CLAVES_DE_PASO
        if ajenas:
            motivos.append(f"el paso '{cual}' trae algo que no se conoce ({', '.join(sorted(map(str, ajenas)))}): no se sabe si con eso puede quedar verde sin probar.")
        si = sin_llaves(paso["if"]) or "vacía" if "if" in paso else ""
        perdona = no_revisan.get(paso.get("name"), {})
        if si not in corre | {perdona.get("if", "")} and paso.get("uses") not in SOLO_GUARDAN:
            motivos.append(f"el paso '{cual}' tiene una condición con la que se puede saltar en un PR (`{si}`), y un paso saltado no pone el chequeo en rojo. {falta}")
        if paso.get("continue-on-error") and paso["continue-on-error"] is not perdona.get("continue-on-error"):
            motivos.append(f"el paso '{cual}' tiene `continue-on-error`: si falla, el chequeo sale verde igual. {falta}")
        if "shell" in paso and paso["shell"] not in INTERPRETES:
            motivos.append(f"el paso '{cual}' corre con otro intérprete (`shell: {paso['shell']}`): la orden podría no ejecutarse y salir verde.")
        # `prueba | tee registro` da el resultado de `tee`, salvo con `shell: bash` escrito, que trae pipefail. No se interpreta el
        # texto: si trae `|`, aunque sea entre comillas o en una nota, se pide `shell: bash`, que no estorba.
        if "|" in str(paso.get("run", "")).replace("||", "") and paso.get("shell", shell) != "bash":
            motivos.append(f"el paso '{cual}' usa una tubería (`|`) sin `shell: bash`: si falla lo de la izquierda, sale verde igual. Ponle `shell: bash`.")
        motivos += [f"el paso '{cual}' {m}" for m in variables_ajenas(paso)]
        if "uses" in paso:
            motivos += [f"el paso '{cual}' {m}" for m in accion_no_aceptada(paso, raiz, vistas)]
    return motivos


def accion_sin_probar(usa, raiz, vistas):
    """Lo mismo, dentro de una acción del repositorio: sus pasos también se saltan y se tragan fallas."""
    if usa in vistas:
        return []
    accion = None
    for nombre in ("action.yml", "action.yaml"):
        try:
            accion = yaml.safe_load(open(os.path.join(raiz, usa, nombre), encoding="utf-8"))
            break
        except (OSError, yaml.YAMLError):
            pass
    corre = accion.get("runs") if isinstance(accion, dict) else None
    if not isinstance(corre, dict) or corre.get("using") != "composite":
        return ["no se puede leer, o no es una lista de pasos (`using: composite`): no se ve si puede quedar verde sin probar."]
    return pasos_sin_probar(corre.get("steps"), {}, IF_CORRE, None, raiz, vistas | {usa})


def matriz_incompleta(trabajo):
    """Por qué la matriz podría correr menos combinaciones de las que se leen."""
    if "strategy" not in trabajo:
        return []
    matriz = (trabajo["strategy"] or {}).get("matrix") if isinstance(trabajo["strategy"], dict) else None
    if not isinstance(matriz, dict) or not matriz or {"include", "exclude"} & set(matriz) or not all(
            isinstance(v, list) and v and all(isinstance(x, (str, int)) and "${{" not in str(x) for x in v) for v in matriz.values()):
        return ["la matriz tiene que ser listas de valores escritos, sin `include`, `exclude` ni expresiones: si no, una combinación podría no correr sin que se note."]
    return []


def queda_verde_sin_probar(archivo, clave, trabajo, flujo, raiz):
    """Por qué el trabajo podría salir verde sin haber probado lo suyo. Vale igual para un obligatorio y para uno del que depende."""
    motivos = []
    aqui = (os.path.basename(archivo), clave)
    ajenas = set(trabajo) - CLAVES_OBLIGATORIO
    if ajenas:
        motivos.append(f"trae algo que no se conoce ({', '.join(sorted(map(str, ajenas)))}): no se sabe si con eso puede quedar verde sin probar.")
    if str(trabajo.get("runs-on", "")) not in MAQUINAS:
        motivos.append("no corre en `ubuntu-latest`: en otra máquina el intérprete puede ser otro.")
    if trabajo.get("continue-on-error"):
        motivos.append("tiene `continue-on-error`: nunca saldría en rojo.")
    shell = None
    for lugar, de in (("el flujo", flujo), ("el trabajo", trabajo)):
        suyo = ((de.get("defaults") or {}).get("run") or {}).get("shell")
        if suyo is not None and suyo not in INTERPRETES:
            motivos.append(f"{lugar} cambia el intérprete de todos los pasos (`defaults.run.shell: {suyo}`): las órdenes podrían no ejecutarse y salir verde.")
        shell = suyo or shell
        motivos += [f"{lugar} {m}" for m in variables_ajenas(de)]
    motivos += matriz_incompleta(trabajo)
    salta = aqui in PUEDEN_SALTAR and any(isinstance(p, dict) and str(p.get("uses", "")).rstrip("/") == YA_PASO for p in trabajo.get("steps") or [])
    return motivos + pasos_sin_probar(trabajo.get("steps"), NO_REVISAN.get(aqui, {}), IF_CORRE | (IF_YA_PASO if salta else set()), shell, raiz, set())


def accion_cambiada(ruta):
    """Por qué la acción que decide el salto no está conectada como se espera. Un cable suelto deja verde lo que no se probó."""
    try:
        accion = yaml.safe_load(open(ruta, encoding="utf-8"))
        accion = {k: v for k, v in accion.items() if k not in ("name", "description")}
        for parte in ("inputs", "outputs"):
            accion[parte] = {k: {x: y for x, y in v.items() if x != "description"} for k, v in accion[parte].items()}
        decide = accion["runs"]["steps"][-1]
        orden = decide.pop("run")
    except (OSError, yaml.YAMLError, AttributeError, KeyError, IndexError, TypeError) as e:
        return [f"{ruta}: no se puede leer la acción que decide el salto ({type(e).__name__})."]
    if accion != ACCION or "${{" in orden:
        return [f"{ruta}: cambió cómo se conecta la acción que decide el salto. Si es a propósito, cambia también ACCION en ci/barrera/obligatorios.py: ahí se ve qué queda distinto."]
    return []


def salto_mal_escrito(archivo, clave, trabajo):
    """Por qué el salto por «ya pasó con este mismo código» podría dejar sin correr una prueba que sí hacía falta."""
    pasos = [p for p in trabajo.get("steps") or [] if isinstance(p, dict)]
    anota_como = PUEDEN_SALTAR.get((os.path.basename(archivo), clave))
    usa = [i for i, p in enumerate(pasos) if str(p.get("uses", "")).rstrip("/") == YA_PASO]
    if anota_como is None:
        texto = json.dumps(trabajo, ensure_ascii=False, default=str)
        if "ya-paso" in texto or "probado-" in texto:
            return ["usa el salto por «ya pasó» y no está en PUEDEN_SALTAR (ci/barrera/obligatorios.py): podría quedar verde sin probar, o anotar por otro."]
        return []
    if not usa:
        return [] if "ya-paso" not in json.dumps(trabajo, default=str) else [f"nombra el salto sin usar {YA_PASO}."]
    motivos = []
    ya = pasos[usa[0]]
    if len(usa) > 1 or set(ya) - {"name", "id", "uses", "with"} or ya.get("id") != "ya" or sum(p.get("id") == "ya" for p in pasos) != 1:
        motivos.append(f"usa {YA_PASO} mal: va una sola vez, con `id: ya` y sin `if`.")
    if ya.get("with") != {"trabajo": anota_como}:
        motivos.append(f"tiene que anotar con el nombre `{anota_como}` (PUEDEN_SALTAR).")
    matriz = (trabajo.get("strategy") or {}).get("matrix") or {}
    if not isinstance(matriz, dict) or set(matriz) != set(re.findall(r"\$\{\{ matrix\.([\w-]+) \}\}", anota_como)):
        motivos.append("el nombre con que anota tiene que llevar cada valor de la matriz: si no, una combinación que pasó haría saltar a otra que no corrió.")
    anota = [i for i, p in enumerate(pasos) if str(p.get("uses", "")).startswith("actions/cache/save")]
    if len(anota) != 1 or {**{k: v for k, v in pasos[anota[0]].items() if k != "name"}, "if": sin_llaves(pasos[anota[0]].get("if", ""))} != ANOTA:
        motivos.append("tiene que anotar que pasó una sola vez, con el paso «Anotar que pasó» copiado de otro trabajo.")
        return motivos
    for i, p in enumerate(pasos):
        if i in (usa[0], anota[0]):
            continue
        cual, si = como_se_llama(p), sin_llaves(p.get("if", ""))
        if i < usa[0]:
            if si not in IF_ANTES_DE_YA:
                motivos.append(f"el paso '{cual}', antes de decidir el salto, tiene una condición que no se acepta (`{si}`).")
        elif i < anota[0]:
            if si not in IF_ANTES_DE_ANOTAR:
                motivos.append(f"el paso '{cual}' tiene que llevar `if: ${{{{ {CORRE} }}}}` (tiene: {si or 'nada'}).")
        elif si not in IF_DESPUES and p.get("name") not in NO_REVISAN.get((os.path.basename(archivo), clave), {}):
            motivos.append(f"el paso '{cual}' va después de anotar que pasó: si es una prueba y falla, ya quedó anotada como buena. Muévelo antes de «Anotar que pasó».")
    return motivos


def exige_que_pase(trabajo, necesita, flujo):
    """El trabajo corre siempre y su primer paso se cae si `necesita` no terminó bien."""
    pasos = trabajo.get("steps") or []
    if str(trabajo.get("if", "")).strip() != SIEMPRE or not pasos or not isinstance(pasos[0], dict):
        return False
    if set(trabajo) - CLAVES_TRABAJO or set(pasos[0]) - CLAVES_PASO or "defaults" in flujo or "env" in flujo:
        return False
    variables = pasos[0].get("env") or {}
    if not isinstance(variables, dict) or len(variables) != 1:
        return False
    (var, valor), = variables.items()
    # Entre las llaves, un solo echo (texto y la misma variable, sin órdenes adentro) y exit 1. Nada más.
    dentro = r'echo (?:"(?:[^"`$\\\n]|\$' + re.escape(var) + r'\b)*"|[\w ]+)'
    return bool(re.fullmatch(r"[A-Z]+", var)
                and re.fullmatch(r"\$\{\{ *needs\." + re.escape(necesita) + r"\.result *\}\}", str(valor).strip())
                and re.fullmatch(r'\[ "\$' + var + r'" = success \] \|\| \{ ' + dentro + r"; exit 1; \}", str(pasos[0].get("run", "")).strip()))


def por_que_no_llega(archivo, clave, flujo, raiz):
    """Por qué una falla de `clave`, el trabajo del que depende un obligatorio, podría no verse en su resultado."""
    trabajo = (flujo.get("jobs") or {}).get(clave)
    if not isinstance(trabajo, dict) or "uses" in trabajo:
        return [f"`{clave}` no existe o llama a otro flujo: no se puede ver si sus fallas salen en rojo."]
    motivos = [f"`{clave}`: {m}" for m in queda_verde_sin_probar(archivo, clave, trabajo, flujo, raiz)]
    if "needs" in trabajo:
        motivos.append(f"`{clave}`, que a su vez depende de otro (`needs`). No se acepta una cadena: el de en medio puede correr aunque falle el anterior y tapar esa falla. Quítale `needs`.")
    return motivos


def revisar(lista, carpeta, ruleset=None, raiz="."):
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
            if isinstance(trabajo, dict):  # todos, también los que no son obligatorios: podrían anotar por uno que sí
                errores += [f"{archivo}, trabajo {clave}: {m}" for m in salto_mal_escrito(archivo, clave, trabajo)]
            if not isinstance(trabajo, dict) or "uses" in trabajo:
                continue  # un trabajo que llama a otro flujo sale con otro nombre ("a / b"): no puede ser de la lista
            for n in nombres_del_trabajo(clave, trabajo):
                quien.setdefault(n, []).append((archivo, clave, flujo, trabajo))

    for nombre, lugares in quien.items():
        parecidos = [c for c in todos if podria_llamarse(nombre, c)]
        for archivo, clave, flujo, _ in lugares if parecidos else []:
            if cuentan_en_un_pr(flujo):
                errores.append(f"{archivo}, trabajo {clave}: su nombre (`{nombre}`) solo lo calcula GitHub y podría salir igual a '{parecidos[0]}', que es obligatorio: uno taparía al otro. Escríbelo de forma que se pueda leer.")

    for chequeo in todos:
        lugares = quien.get(chequeo, [])
        if not lugares:
            errores.append(f"'{chequeo}': ningún trabajo de {carpeta} produce un chequeo con ese nombre. Un PR lo esperaría para siempre.")
            continue
        # Solo cuentan los flujos que corren en pull request: el mismo nombre en un flujo nocturno no estorba.
        en_pr = []
        for archivo, clave, flujo, trabajo in lugares:
            disparadores = disparadores_de(flujo)
            if "pull_request" in disparadores:
                en_pr.append((archivo, clave, disparadores["pull_request"] or {}, flujo, trabajo))
        if not en_pr:
            errores.append(f"'{chequeo}': el flujo que lo produce ({lugares[0][0]}) no corre en pull request.")
            continue
        if len(en_pr) > 1:
            errores.append(f"'{chequeo}': lo producen varios trabajos en pull request ({', '.join(a for a, *_ in en_pr)}). Debe ser uno solo.")
            continue
        archivo, clave, pr, flujo, trabajo = en_pr[0]
        donde = f"'{chequeo}' ({archivo}, trabajo {clave})"
        for otro, su_clave, su_flujo, _ in lugares:
            de_mas = cuentan_en_un_pr(su_flujo) - {"pull_request"}
            if de_mas:
                errores.append(f"'{chequeo}': {otro}, trabajo {su_clave}, también lo produce con {', '.join(f'`{d}`' for d in sorted(de_mas))}. GitHub contaría ese resultado para el PR, aunque ahí se salten los pasos que son solo de un PR. Quita ese disparador o, si es `push`, limítalo a app-login y main.")
        for filtro in sorted(set(pr) - {"branches", "types"}):
            errores.append(f"{donde}: el disparador pull_request tiene `{filtro}`. Un PR que quede fuera se quedaría esperando el chequeo para siempre. Quita el filtro.")
        ramas = como_lista(pr.get("branches"))
        if ramas and "app-login" not in ramas:
            errores.append(f"{donde}: el disparador pull_request no incluye la rama app-login (tiene {ramas}).")
        tipos = set(como_lista(pr.get("types")))
        if tipos and not TIPOS_MINIMOS <= tipos:
            errores.append(f"{donde}: `types` no incluye {sorted(TIPOS_MINIMOS - tipos)}: no correría al abrir o actualizar el PR.")
        condicion = trabajo.get("if")
        necesarios = como_lista(trabajo.get("needs"))
        corre_siempre = bool(necesarios) and all(exige_que_pase(trabajo, n, flujo) for n in necesarios)
        if str(condicion).strip() == SIEMPRE and necesarios and not corre_siempre:
            errores.append(f"{donde}: depende de {', '.join(f'`{n}`' for n in necesarios)} y corre siempre, pero no está escrito de la única forma que se acepta. Copia el trabajo `todas-las-pruebas` de .github/workflows/pruebas-sql.yml: depende de un solo trabajo y su primer paso, sin nada más que name, env y run, se cae si ese trabajo no pasó.")
            necesarios = []
        elif condicion is not None and str(condicion).strip() not in IF_PERMITIDOS and not corre_siempre:
            errores.append(f"{donde}: tiene una condición `if` ({str(condicion).strip()[:90]}). Si da \"no\", el chequeo se salta y GitHub lo cuenta como aprobado. Quítala o, si en un PR siempre da \"sí\", agrégala a IF_PERMITIDOS en ci/barrera/obligatorios.py explicando por qué.")
        errores += [f"{donde}: {m}" for m in queda_verde_sin_probar(archivo, clave, trabajo, flujo, raiz)]
        if corre_siempre:
            errores += [f"{donde}: depende de {m}" for n in necesarios for m in por_que_no_llega(archivo, n, flujo, raiz)]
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
    ap.add_argument("--accion", default=".github/actions/ya-paso/action.yml")
    ap.add_argument("--raiz", default=".", help="carpeta del repositorio, donde están las acciones propias")
    ap.add_argument("--ruleset")
    a = ap.parse_args()
    ruleset = json.load(open(a.ruleset, encoding="utf-8")) if a.ruleset else None
    errores, avisos, exigidos, pendientes = revisar(a.lista, a.flujos, ruleset, a.raiz)
    errores += accion_cambiada(a.accion)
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
