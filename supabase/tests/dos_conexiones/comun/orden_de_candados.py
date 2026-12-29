#!/usr/bin/env python3
"""¿Alguna función toma un candado fuera de orden, o escribe antes de tenerlo? Lo dice leyendo TODAS las funciones de la base.

Entra por cada puerta (lo que puede llamar la app o un reloj, y lo que la app escribe directo), sigue todas las llamadas y
todos los disparadores, y lleva la cuenta de lo que ya se tomó. Nadie clasifica funciones a mano: aquí solo están escritos
el orden (PASO) y qué candado pide cada tabla (PIDE).

Solo aprueba lo que reconoce (clase Formas): hay una lista corta de maneras de pedir un candado, de tomar una fila y de
escribir. Lo que no está en ella sale en rojo con el nombre de la función, aunque quizá estuviera bien.

Uso: orden_de_candados.py <url de la base> <raíz del repositorio> [lista de funciones con el número de caso a mitad]
"""
import hashlib, collections
import json
import os
import re
import subprocess
import sys

sys.setrecursionlimit(20000)
PASO = {"al final": -1, "primero": 0, "persona": 0, "sitio": 1, "candado": 2, "puesto": 3, "turnos": 4, "foto": 4, "foto suelta": 4, "alerta": 6, "numeracion": 7}
# Dueñas: lo único que toma cada candado. (tipo que queda tomado, posición del dato "esperar" o None)
DUENAS = {"private.post_person_lock": (["persona"], None), "private.site_rows_lock": (["sitio"], None), "private.cover_lock": (["candado", "puesto"], 1),
          "private.sites_lock": (["candado", "puesto"], None), "private.posts_lock": (["puesto"], 1), "private.shift_write_lock": (["turnos"], None),
          "private.next_case_no": (["numeracion"], 1)}
VIGILADAS = {"alerts", "shifts", "shift_events", "shift_coverages", "shift_cover_eta", "post_handovers", "post_holder_ends", "site_posts", "sites", "guard_sites", "supervisor_sites", "guard_temp_assignments"}
FILAS = {"sites": "sitio", "site_posts": "puesto", "alerts": "alerta"}
# Qué hay que tener tomado para escribir en cada tabla.
PIDE = {"shift_coverages": "puesto", "shift_cover_eta": "puesto", "post_handovers": "puesto", "post_holder_ends": "puesto",
        "site_posts": "puesto", "guard_sites": "candado", "supervisor_sites": "candado", "guard_temp_assignments": "candado"}
COBERTURA = ("covered", "cover_arrived", "cover_ended")  # los hechos de shift_events que cambian quién cubre
# Candados propios de otro tema: qué funciones piden cada nombre, y su paso en el orden. "primero": antes que todo. Lo del mapa de un sitio
# (recorridos, entradas y cámaras, contorno) comparte uno: son sus tres puertas de guardar.
TEMAS = {"door:": (("public.door_attempt",), "primero"), "admin-action:": (("public.admin_action_attempt",), "primero"), "dnd:": (("public.report_phone_setup",), "primero"),
         "panic-ticket:": (("private.panic_by_ticket",), "primero"), "beat:": (("private.guard_beat_store",), "primero"), "shift_snapshot:": (("private.shift_snapshot_refresh",), "foto"),
         "patrol-points:": (("public.save_patrol_points", "public.save_site_marks", "public.save_site_outline"), "primero"),
         "guard_track:": (("private.track_store",), "primero")}
# Los únicos disparadores que corren al final de la operación, justo antes de guardarla: en qué tabla y qué función corren.
AL_FINAL = {"trg_alert_number": ("public.alerts", "private.alert_number_last")}
# Tablas de fuera que sí se escriben: cerrar la sesión de una cuenta y la limpieza del historial de relojes. Nada de aquí cuelga de ellas.
AJENAS = {"auth.sessions", "cron.job_run_details"}
# Los relojes que comparten conexión (docs/disenos/relojes-que-comparten-conexion.md): la vuelta corre las revisiones de private.clock_steps, y
# es la única que puede correr algo por su nombre armado, y solo con estas palabras. Cada revisión se lee aparte, como un reloj más.
VUELTA = "private.clock_lap"
Estado = collections.namedtuple("Estado", "puede debe")  # lo que PUEDE tener tomado / lo que SEGURO tiene tomado

ADVISORY = re.compile(r"(pg_catalog\.)?pg_\w*advisory\w*")
LEX = re.compile(r"""\s+|--[^\n]*|\#variable_conflict[ ]+\w+|/\*.*?\*/|(?P<s>[eE]'(?:[^'\\]|\\.|'')*'|'(?:[^']|'')*'|\$(\w*)\$.*?\$\2\$)|(?P<i>(?:[A-Za-z_][\w$]*|"[^"]+")(?:\s*\.\s*(?:[A-Za-z_][\w$]*|"[^"]+"|\*))*)
                     |(?P<n>\d+(?:\.\d+)?)|(?P<o>:=|=>|<>|!=|<=|>=|\|\||::|->>|->|<<|>>|[^\s\w])""", re.S | re.X)


def lexico(texto):
    r = []
    for m in LEX.finditer(texto):
        if m.group("s"): r.append("'" + m.group("s"))
        elif m.group("i"): r.append(re.sub(r'\s*\.\s*', ".", m.group("i")).replace('"', "").lower())
        elif m.group("n") or m.group("o"): r.append(m.group(0))
    return r


def cadena(t):
    return t[2:-1] if t.startswith("''") else None


# ───────── De los renglones de una función a un árbol de sentencias ─────────
class Lector:
    def __init__(self, t): self.t, self.i = t, 0
    def hasta(self, *fines):
        """Junta piezas hasta una de `fines` que no esté dentro de paréntesis ni de un case."""
        n = c = 0; a = self.i
        while self.i < len(self.t):
            x = self.t[self.i]
            if n == 0 and c == 0 and x in fines: break
            if x in "([" and len(x) == 1: n += 1
            elif x in ")]" and len(x) == 1: n -= 1
            elif x == "case": c += 1
            elif x == "end" and c: c -= 1
            self.i += 1
        r = self.t[a:self.i]; self.i += 1
        return r
    def ve(self, k=0): return self.t[self.i + k] if self.i + k < len(self.t) else ""
    def bloque(self, *fines):
        r = []
        while self.i < len(self.t) and self.ve() not in fines:
            s = self.sentencia()
            if s: r.append(s)
        return r
    def sentencia(self):
        x = self.ve()
        if x == ";": self.i += 1; return None
        if x == "<<": self.hasta(">>"); return None
        if x == "declare":
            self.i += 1; r = []
            while self.ve() not in ("begin", ""):
                d = self.hasta(";")
                k = next((j for j, y in enumerate(d) if y in (":=", "default", "=")), None)
                if d: r.append(("dato", d[:k]))
                if d and k is not None and "cursor" not in d: r.append(("simple", [d[0], ":="] + d[k + 1:]))
            return ("bloque", r + [self.sentencia()], [])
        if x == "begin":
            self.i += 1; c = self.bloque("exception", "end"); h = []
            if self.ve() == "exception":
                self.i += 1
                while self.ve() == "when": self.hasta("then"); h.append(self.bloque("when", "end"))
            self.hasta(";"); return ("bloque", c, h)
        if x == "if":
            self.i += 1; ramas = [(self.hasta("then"), self.bloque("elsif", "elseif", "else", "end"))]; otro = []
            while self.ve() in ("elsif", "elseif"): self.i += 1; ramas.append((self.hasta("then"), self.bloque("elsif", "elseif", "else", "end")))
            if self.ve() == "else": self.i += 1; otro = self.bloque("end")
            self.hasta(";"); return ("si", ramas, otro)
        if x == "case":
            self.i += 1; self.hasta("when"); ramas = []
            while True:
                self.hasta("then"); ramas.append((["?"], self.bloque("when", "else", "end")))
                if self.ve() != "when": break
                self.i += 1
            otro = []
            if self.ve() == "else": self.i += 1; otro = self.bloque("end")
            self.hasta(";"); return ("si", ramas, otro)
        if x in ("for", "foreach", "while", "loop"):
            cab = self.hasta("loop"); c = self.bloque("end"); self.hasta(";"); return ("vuelta", cab, c)
        t = self.hasta(";")
        return ("simple", [t[0], ":="] + t[2:] if len(t) > 2 and t[1] == "=" else t)


def partir(t, *seps):
    """Separa por `seps` a nivel cero de paréntesis."""
    r, n, a = [], 0, []
    for x in t:
        if n == 0 and x in seps: r.append(a); a = []; continue
        n += (x == "(" or x == "[") - (x == ")" or x == "]"); a.append(x)
    return r + [a]


def cierre(t, i):
    n = 0
    for j in range(i, len(t)):
        n += (t[j] == "(") - (t[j] == ")")
        if n == 0: return j
    return len(t) - 1


# ───────── La base ─────────
class Base:
    def __init__(self, url, raiz):
        def q(s): return json.loads(subprocess.run(["psql", url, "-qAt", "-v", "ON_ERROR_STOP=1", "-c", s], capture_output=True, text=True, check=True).stdout.strip() or "null") or []
        self.f, self.trg, self.ilegible = {}, collections.defaultdict(list), []
        for x in q("""select json_agg(json_build_object('n', n.nspname || '.' || p.proname, 's', p.prosrc, 'k', p.prokind, 'a', coalesce(p.proargnames[1:p.pronargs], '{}'), 'l', l.lanname, 'd', pg_get_function_arguments(p.oid), 'h', split_part(pg_get_functiondef(p.oid), E'\\nAS $', 1),
                       't', p.prorettype = 'trigger'::regtype, 'app', has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute')) order by p.oid)
                     from pg_proc p join pg_namespace n on n.oid = p.pronamespace join pg_language l on l.oid = p.prolang where n.nspname in ('public', 'private') and p.prokind in ('f', 'p') and l.lanname in ('sql', 'plpgsql') and p.prosqlbody is null"""):
            lx = lexico(x["s"]); L = Lector(lx)
            x["c"] = [L.sentencia()] if x["l"] == "plpgsql" else [("simple", y) for y in partir(lx, ";") if y]
            if x["l"] == "plpgsql" and L.i < len(lx): self.ilegible.append((x["n"], "quedó texto sin leer"))
            x["lx"] = lx
            defs = {}
            for d in partir(lexico(x["d"]), ","):
                k = next((j for j, y in enumerate(d) if y == "default"), None)
                if d and k: defs[d[0]] = d[k + 1:]
            x["def"] = defs
            self.f.setdefault(x["n"], []).append(x)
        for x in q("""select json_agg(json_build_object('t', n.nspname || '.' || c.relname, 'g', t.tgname, 'f', pn.nspname || '.' || p.proname, 'k', t.tgtype, 'w', substring(pg_get_triggerdef(t.oid) from 'WHEN \\((.*)\\) EXECUTE'),
                       'c', (select coalesce(json_agg(a.attname), '[]') from pg_attribute a where a.attrelid = t.tgrelid and a.attnum = any(t.tgattr::int2[]))) order by t.tgname)
                     from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace join pg_proc p on p.oid = t.tgfoid join pg_namespace pn on pn.oid = p.pronamespace
                    where not t.tgisinternal and t.tgenabled <> 'D' and n.nspname in ('public', 'private')"""):
            x["w"] = lexico(x["w"]) if x["w"] else None
            if x["f"] in self.f: self.trg[x["t"]].append(x)
            else: self.ilegible.append((x["f"], f"es un disparador de {x['t']} que no se puede leer"))
        self.defecto = collections.defaultdict(dict); self.lleno = set()  # columnas que nunca van vacías
        for x in q("""select json_agg(json_build_object('t', n.nspname || '.' || c.relname, 'c', a.attname, 'd', pg_get_expr(d.adbin, d.adrelid), 'nn', a.attnotnull))
                     from pg_attribute a join pg_class c on c.oid = a.attrelid and c.relkind in ('r', 'p') join pg_namespace n on n.oid = c.relnamespace left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum
                    where a.attnum > 0 and not a.attisdropped and n.nspname in ('public', 'private')"""):
            self.defecto[x["t"]][x["c"]] = lexico(x["d"]) if x["d"] else ["null"]
            if x["nn"]: self.lleno.add((x["t"], x["c"]))
        self.q = q; self.raiz = raiz; self.directo = set()  # lo que la app y las funciones de servidor escriben sin pasar por una función de la base
        for d in ("lib", "supabase/functions"):
            for c, _, fs in os.walk(os.path.join(raiz, d)):
                for n in fs:
                    if n.endswith((".dart", ".ts")):
                        s = open(os.path.join(c, n), encoding="utf-8").read()
                        for m in re.finditer(r"\.from\(\s*['\"](\w+)['\"]\s*\)\s*\.(insert|update|upsert|delete)\(([^;]{0,400})", s):
                            cols = frozenset(re.findall(r"['\"](\w+)['\"]\s*:", m.group(3))); self.directo.add((m.group(1), m.group(2), cols))

    def relojes(self):
        """Toda función que corre un reloj. Un reloj entra solo: nadie le trae un candado ya tomado, aunque la función sea interna.
        Se leen de cron.job, donde las migraciones los dejan programados igual que en la base real (replica/stubs.sql), y de
        private.clock_steps, lo que corre cada reloj compartido. Que cada comando sea una sola función y nada más lo mira Formas."""
        return {x for c in self.comandos() for x in lexico(c) if x in self.f}

    def comandos(self):
        return self.q("select json_agg(c) from (select command c from cron.job union all select 'select private.' || step || '()' from private.clock_steps) x")


# ───────── Lo único que se acepta ─────────
class Formas:
    """Cada función se parte en sentencias y cada una tiene que ser de una forma conocida. No busca errores: busca lo que conoce,
    y todo lo demás es rojo. Lo que quedó fuera de las sentencias (una declaración rara, una condición de `case`) también."""
    EMPIEZA = {"perform", "select", "insert", "update", "delete", "with", "return", "raise", "null", "get", "for", "foreach", "while", "loop", "continue", "exit", "values"}

    DE_LA_VUELTA = [lexico("execute format('select private.%I()', v_step)"), lexico("set constraints all immediate")]

    def __init__(self, b):
        self.b, self.rojas = b, []
        self.tablas = {x["t"]: x["k"] for x in b.q("select json_agg(json_build_object('t', n.nspname || '.' || c.relname, 'k', c.relkind)) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname in ('public', 'private') and c.relkind in ('r', 'p', 'v', 'm', 'f')")}
        self.cortas = {t.split(".")[1] for t in self.tablas}; self.nombres = {n.split(".")[1] for n in b.f}
        self.cascada = collections.defaultdict(set)
        for x in b.q("select json_agg(json_build_object('h', h.nspname || '.' || c.relname, 'p', p.nspname || '.' || d.relname)) from pg_constraint k join pg_class c on c.oid = k.conrelid join pg_namespace h on h.oid = c.relnamespace join pg_class d on d.oid = k.confrelid join pg_namespace p on p.oid = d.relnamespace where k.contype = 'f' and k.confdeltype not in ('a', 'r')"): self.cascada[x["p"]].add(x["h"])
        for n, xs in sorted(b.f.items()):
            for x in xs: self.n = n; self.funcion(x)
        self.base(); self.app()
        # La definición completa: con el valor de fábrica de sus datos y sus opciones, no solo el cuerpo.
        self.huellas = {n: [hashlib.md5(" ".join(lexico(x["h"]) + x["lx"]).encode()).hexdigest() for x in b.f.get(n, [])] for n in DUENAS}

    def no(self, por, t=()): self.rojas.append((self.n, por + (": " + " ".join(t)[:90] if t else "")))

    def sale(self, c):
        c = [x for x in c if x]
        if not c: return False
        s = c[-1]
        if s[0] == "bloque": return self.sale(s[1]) and all(self.sale(h) for h in s[2])
        if s[0] == "si": return all(self.sale(y) for _, y in s[1]) and self.sale(s[2])
        if s[0] == "vuelta" or not s[1]: return False
        t = s[1]
        return t[0] == "return" and t[1:2] not in (["next"], ["query"]) or t[0] in ("continue", "exit") and "when" not in t or t[0] == "raise" and (len(t) == 1 or t[1] not in ("notice", "warning", "log", "debug", "info"))

    def funcion(self, x):
        
        if re.search(r'(?i)\bu&["\']', x["s"]): self.no("usa letras escritas con código")
        self.vistos = collections.Counter(); self.cola = False; self.sql = x["l"] == "sql"; self.proc = x["k"] == "p"
        for s in x["c"]: self.sentencia(s)
        for t, k in (self.marcas(x["lx"]) - self.vistos).items(): self.no("hay algo en un lugar que no se sabe leer", [t])

    def marcas(self, t):
        """Lo que no puede quedar sin mirar: nombres de la base, filas tomadas y candados a mano."""
        return collections.Counter([x for x in t if re.match(r"(public|private)\.", x) or ADVISORY.fullmatch(x) or x in ("update", "insert", "delete", "execute", "merge", "truncate", "cursor")]
                                   + ["for " + t[i + 1] for i, x in enumerate(t[:-1]) if x == "for" and t[i + 1] in ("update", "no", "share", "key")])

    def varias(self, c, cola):
        c = [y for y in c if y]
        for i, y in enumerate(c): self.sentencia(y, cola and i == len(c) - 1)

    def sentencia(self, s, cola=False):
        """`cola`: es lo último de un bloque que, si algo falla, sigue como si nada. Un candado pedido ahí no cuida nada: si falla,
        lo que viene después corre sin él. (Si no es lo último, lo que cuidaba se deshace con el bloque.)"""
        if s is None: return
        self.cola = cola
        if s[0] == "dato":  # una declaración: nombre y tipo
            t = [x for x in s[1][1:] if x not in ("constant", "not", "null", "%", "rowtype", "type", "[", "]")]
            if len(t) == 1: self.vistos += self.marcas(t)
        elif s[0] == "bloque":
            self.varias(s[1], cola or any(not self.sale(h) for h in s[2]))
            for h in s[2]: self.varias(h, cola)
        elif s[0] == "si":
            for i, (cond, cu) in enumerate(s[1]):
                self.cola = False
                if cond != ["?"]: self.mira(cond, "si", i == 0 and self.sale(cu))
                self.varias(cu, cola)
            self.varias(s[2], cola)
        elif s[0] == "vuelta":
            self.mira(s[1], "vuelta"); self.varias(s[2], cola)
        elif s[1]:
            t = s[1]
            if self.n == VUELTA and t in self.DE_LA_VUELTA: self.vistos += self.marcas(t); return
            if t == ["commit"] and self.proc: return  # un procedimiento guarda lo hecho: suelta todo, no toma nada
            if t[0] not in self.EMPIEZA and not (":=" in t and re.match(r"[a-z_]", t[0])) and not self.sql: self.no("sentencia desconocida", t)
            if self.sql and t[0] not in ("select", "insert", "update", "delete", "with", "values") and t[:2] != ["(", "select"]: self.no("sentencia desconocida", t)
            self.mira(t, "simple")

    def mira(self, t, lugar, sale=False):
        self.vistos += self.marcas(t); ctes = {t[i - 1] if t[i - 1] != ")" else "" for i in range(1, len(t) - 1) if t[i] == "as" and t[i + 1] in ("(", "materialized", "not")} if "with" in t else set()
        if "with" in t: ctes |= {x for i, x in enumerate(t) if i and t[i - 1] in ("with", "recursive", ",")}
        for i, x in enumerate(t):
            sig = t[i + 1] if i + 1 < len(t) else ""; ant = t[i - 1] if i else ""
            if x in ("execute", "call", "merge", "truncate", "copy", "do", "listen", "commit", "rollback", "savepoint", "prepare", "dblink", "dblink_exec", "cursor") and not (x == "do" and sig in ("update", "nothing")) and sig != "" and ant != "." and (x in ("execute", "merge", "truncate", "cursor", "dblink", "dblink_exec") or i == 0): self.no("sentencia desconocida", t[i:])
            if x == "update" and ant not in ("for", "key", "do") or x == "into" and ant == "insert" or x == "from" and ant == "delete":  # escribe
                k = i + 1 + (sig == "only"); tb = t[k] if k < len(t) else ""
                if tb not in AJENAS and self.tablas.get(tb) not in ("r", "p"): self.no("escribe en algo que no es una tabla con su esquema", t[max(0, i - 1):k + 1])
                if x == "from":
                    for h in self.hijas(tb): self.no(f"borrar en {tb} arrastra {h}")
            elif x in ("from", "join") and "." not in sig and sig in self.cortas and sig not in ctes and t[i + 2:i + 3] != ["("] and not self.dentro_de(t, i, ("extract", "substring", "trim", "overlay")): self.no("lee una tabla sin decir su esquema", t[i:i + 2])
            if sig == "(" and "." not in x and x in self.nombres and ant not in ("into", "as", "join", "from", "with", ",") : self.no("llama a una función sin decir su esquema", t[i:i + 2])
            if sig == "(" and re.match(r"(public|private)\.", x) and x not in self.b.f and not (x in self.tablas and ant == "into"): self.no("llama a algo que no se puede leer", [x])
            if x.startswith("cron.") and self.n.split(".")[0] != "cron" and "schedule" in x: self.no("programa un reloj desde una función", [x])
            if ADVISORY.fullmatch(x) and self.n not in DUENAS:
                tema = next((cadena(y) for y in t[i:] if cadena(y)), None)
                if self.n not in TEMAS.get(tema, ((),))[0] or lugar != "simple" or t[0] != "perform" or not x.endswith("pg_advisory_xact_lock"): self.no("pide un candado a mano, sin su dueña", t[i:])
            if x == "for" and sig in ("update", "no", "share", "key"):
                tb, of = filas_tomadas(t, i)
                if not tb or any(self.tablas.get(y) not in ("r", "p") for y, _ in tb) or of and not any(of in (a, y.split(".")[1]) for y, a in tb): self.no("toma filas de algo que no se sabe leer", t[max(0, i - 6):i + 4])
            if x in DUENAS and sig == "(" and self.n not in DUENAS: self.duena(t, i, x, lugar, sale)

    def duena(self, t, i, x, lugar, sale):
        if self.cola: self.no("pide un candado donde, si falla, sigue sin él", t[max(0, i - 3):])
        j = cierre(t, i + 1); a = partir(t[i + 2:j], ","); pos = DUENAS[x][1]
        esp = next((y[2:] for y in a if y[:2] == ["p_wait", "=>"]), a[pos] if pos is not None and len(a) > pos else ["true"])
        if x == "private.next_case_no":  # el número: se guarda en un dato o en la alerta, nada más
            if t[1:3] == [":=", x] and j == len(t) - 1: return
            if t[:3] == ["update", "public.alerts", "set"] and t[i - 2:i] == ["case_no", "="] and t[j + 1:j + 2] in (["where"], [","]): return
        elif esp == ["true"]:  # esperando: una sentencia sola
            if lugar == "simple" and t[0] == "perform" and i == 1 and j == len(t) - 1: return
        else:  # sin esperar (o "según"): lo que sigue a no conseguirlo es salir
            c = t if lugar == "si" else t[2:] if lugar == "simple" and t[0] in ("continue", "exit") and t[1:2] == ["when"] else None
            if c is not None and (lugar != "si" or sale) and any(y[:2] == ["not", x] and cierre(y, 2) == len(y) - 1 for y in partir(c, "or")): return
        self.no("pide un candado de una forma que no está en la lista", t[max(0, i - 3):])

    def dentro_de(self, t, i, fs):
        n = 0
        for j in range(i - 1, -1, -1):
            n += (t[j] == ")") - (t[j] == "(")
            if n < 0: return j > 0 and t[j - 1] in fs
        return False

    def hijas(self, tb, ya=None):
        """Tablas vigiladas que se borran o se vacían solas al borrar en `tb`."""
        ya = ya if ya is not None else set(); r = set()
        for h in self.cascada[tb] - ya:
            ya.add(h)
            if h.split(".")[1] in VIGILADAS: r.add(h)
            r |= set(self.hijas(h, ya))
        return sorted(r)

    def base(self):
        for x in self.b.q("""select json_agg(json_build_object('n', n.nspname || '.' || p.proname, 's', p.prosrc, 'e', n.nspname, 'p', p.prokind not in ('f', 'p') or p.prosqlbody is not null or l.lanname not in ('sql', 'plpgsql')))
                               from pg_proc p join pg_namespace n on n.oid = p.pronamespace join pg_language l on l.oid = p.prolang
                              where n.nspname not in ('pg_catalog', 'information_schema') and n.nspname !~ '^pg_' and not exists (select 1 from pg_depend d where d.objid = p.oid and d.classid = 'pg_proc'::regclass and d.deptype = 'e')"""):
            self.n = x["n"]
            if x["e"] in ("public", "private"):
                if x["p"]: self.no("no es una función ni un procedimiento, o está en un lenguaje que no se lee")
            elif any(y.split(".")[0] in ("public", "private") or y.split(".")[-1] in VIGILADAS for y in lexico(x["s"] or "")): self.no("está fuera de public y private y toca sus tablas o funciones")
        for x in self.b.q("select json_agg(json_build_object('g', t.tgname, 'q', json_build_array(n.nspname || '.' || c.relname, t.tgfoid::regproc::text, t.tginitdeferred))) from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where t.tgdeferrable and not t.tgisinternal and n.nspname in ('public', 'private')"):
            self.n = x["g"]
            if x["q"] != [*AL_FINAL.get(x["g"], ()), True]: self.no("es un disparador que corre al final de la operación, no en su lugar")
        for x in self.b.q("select json_agg(json_build_object('n', rulename, 't', ev_class::regclass::text)) from pg_rewrite r join pg_class c on c.oid = r.ev_class join pg_namespace n on n.oid = c.relnamespace where n.nspname in ('public', 'private') and r.ev_type <> '1'"): self.n = x["t"]; self.no("tiene una regla que reescribe órdenes", [x["n"]])
        for x in self.b.q("""select json_agg(json_build_object('n', n, 'x', x)) from (select 'política ' || polname n, coalesce(pg_get_expr(polqual, polrelid), '') || ' ' || coalesce(pg_get_expr(polwithcheck, polrelid), '') x from pg_policy
                              union all select 'valor de fábrica de ' || adrelid::regclass, pg_get_expr(adbin, adrelid) from pg_attrdef union all select 'restricción ' || conname, pg_get_constraintdef(oid) from pg_constraint where contype = 'c'
                              union all select 'vista ' || c.oid::regclass, pg_get_viewdef(c.oid) from pg_class c join pg_namespace n on n.oid = c.relnamespace where c.relkind in ('v', 'm') and n.nspname in ('public', 'private')) z"""):
            self.n = x["n"]
            if any(y in DUENAS or ADVISORY.fullmatch(y) for y in lexico(x["x"] or "")): self.no("pide un candado")
        compartidos = {f"call {VUELTA}('{x}')" for x in self.b.q("select json_agg(distinct clock) from private.clock_steps")}
        for c in self.b.comandos():
            if c in compartidos: continue
            t = lexico(c.rstrip("; \n")); self.n = "reloj"
            if not (t[:1] in (["select"], ["call"]) and len(t) == 4 and t[1] in self.b.f and t[2:] == ["(", ")"]): self.no("corre algo que no es una sola función sin datos", [c])

    def app(self):
        """La app y las funciones de servidor: la tabla se escribe con su nombre, en la misma orden."""
        for d in ("lib", "supabase/functions"):
            for c, _, fs in os.walk(os.path.join(self.b.raiz, d)):
                for n in fs:
                    if not n.endswith((".dart", ".ts")): continue
                    s = re.sub(r"(?m)^\s*//.*$", "", open(os.path.join(c, n), encoding="utf-8").read()); self.n = os.path.relpath(os.path.join(c, n), self.b.raiz)
                    for m in re.finditer(r"([\w)\]]+)[?!]?\s*\.from\(\s*(['\"]\w+['\"])?([^)]{0,40})\)\s*(\.\w+|.)", s):
                        if m.group(1)[:1].isupper() or m.group(1) == "storage": continue
                        if not m.group(2) or m.group(3).strip(" ,\n") or not m.group(4).startswith("."): self.no("no se sabe qué tabla escribe", [m.group(0)])
                        elif m.group(4) == ".delete":
                            tb = "public." + m.group(2).strip("'\"")
                            for h in self.hijas(tb): self.no(f"borrar en {tb} arrastra {h}")


def filas_tomadas(t, i):
    """Tablas a las que se refiere el `for update` (o parecido) que empieza en i, y el alias de `of`."""
    fin = t[i:i + 12]; n = 0; r = []
    for j in range(i - 1, 0, -1):
        n += (t[j] == ")") - (t[j] == "(")
        if n < 0: break
        if n == 0 and t[j] in ("from", "join") and t[j - 1] != "distinct" and t[j + 2:j + 3] != ["("]:
            if "." not in t[j + 1]: return [], None
            r.append((t[j + 1], t[j + 2] if t[j + 2] != "as" else t[j + 3]))
        elif n == 0 and t[j] == "join" or n == 0 and t[j] == "from" and t[j - 1] != "distinct": return [], None
    return r, fin[fin.index("of") + 1] if "of" in fin else None


# ───────── Recorrido ─────────
class Guion:
    def __init__(self, b):
        self.b, self.memo, self.pila, self.n = b, {}, [], 0; self.fallas = {}; self.vistas = collections.defaultdict(set)
        self.lee = self.solo_leen()

    TOMA = {"insert", "update", "delete", "merge", "truncate", "share", "execute", "call"}

    def solo_leen(self):
        """Las que ni ellas ni nada de lo que llaman escriben, toman filas o piden un candado: pasar por ellas no cambia lo que se tiene
        tomado, así que no hace falta recorrerlas otra vez por cada cosa que se les pregunta."""
        def toma(x): return x in self.TOMA or x in DUENAS or ADVISORY.fullmatch(x)
        no = {n for n, xs in self.b.f.items() if n in DUENAS or any(toma(y) for x in xs for y in x["lx"])}
        while True:
            mas = {n for n, xs in self.b.f.items() if n not in no and any(y in no for x in xs for y in x["lx"] + [z for d in x["def"].values() for z in d])}
            if not mas: return set(self.b.f) - no
            no |= mas

    # Valores: ("=", texto) un dato fijo · otro: un nombre que solo es igual a sí mismo
    def val(self, t, e):
        t = [x for x in t]
        while len(t) > 2 and t[0] == "(" and cierre(t, 0) == len(t) - 1: t = t[1:-1]
        while len(t) > 2 and t[-2] == "::": t = t[:-2]
        if len(t) == 1:
            x = t[0]
            if cadena(x) is not None: return ("=", cadena(x))
            if x in ("true", "false", "null"): return ("=", {"true": True, "false": False, "null": None}[x])
            if re.fullmatch(r"\d+", x): return ("=", x)
            if re.match(r"[a-z_]", x): return e["v"].get(x) or ("v", e["f"], x)
        if len(t) > 3 and t[0] == "coalesce" and t[1] == "(" and cierre(t, 1) == len(t) - 1:
            for a in partir(t[2:-1], ","):
                v = self.val(a, e)
                if v != ("=", None): return v if v[0] == "=" else ("?", e["f"], " ".join(t))
            return ("=", None)
        return ("?", e["f"], " ".join(t))

    def cond(self, t, e):
        """True, False o None (no se sabe)."""
        while len(t) > 2 and t[0] == "(" and cierre(t, 0) == len(t) - 1: t = t[1:-1]
        o = partir(t, "or")
        if len(o) > 1:
            r = [self.cond(x, e) for x in o]; return True if True in r else None if None in r else False
        a = []
        for x in partir(t, "and"):  # "between … and …" no se parte
            if a and "between" in a[-1] and "and" not in a[-1]: a[-1] = a[-1] + ["and"] + x
            else: a.append(x)
        if len(a) > 1:
            r = [self.cond(x, e) for x in a]; return False if False in r else None if None in r else True
        if t and t[0] == "not":
            r = self.cond(t[1:], e); return None if r is None else not r
        for k in range(len(t)):
            if t[k] == "is" and sum((x == "(") - (x == ")") for x in t[:k]) == 0:
                resto, neg = t[k + 1:], False
                if resto[:1] == ["not"]: neg, resto = True, resto[1:]
                if resto[:2] == ["distinct", "from"]:
                    u, v = self.val(t[:k], e), self.val(resto[2:], e)
                    r = False if u == v and u[0] != "?" else True if u[0] == v[0] == "=" else None
                elif resto in (["null"], ["true"], ["false"]):
                    u = self.val(t[:k], e); w = {"null": None, "true": True, "false": False}[resto[0]]
                    r = (u[1] is w) if u[0] == "=" else False if u[0] == "propia" and w is None else None
                else: return None
                return None if r is None else r != neg
        for op in ("=", "<>", "!="):
            p = partir(t, op)
            if len(p) == 2:
                u, v = self.val(p[0], e), self.val(p[1], e)
                if u == v and u[0] == "firme": return op == "="
                if u[0] == v[0] == "=" and None not in (u[1], v[1]): return (u[1] == v[1]) == (op == "=")
                return None
        p = partir(t, "in")
        if len(p) == 2:
            neg = p[0][-1:] == ["not"]; u = self.val(p[0][:-1] if neg else p[0], e); l = [self.val(x, e) for x in partir(p[1][1:-1], ",")]
            if u[0] == "=" and u[1] is not None and all(x[0] == "=" for x in l): return (u in l) != neg
            return None
        u = self.val(t, e)
        return bool(u[1]) if u[0] == "=" else None

    def anota(self, clase, que, camino, **k):
        self.fallas.setdefault((clase, camino[-1].split("|")[0]) + que, set()).add(tuple(camino))

    def pide(self, tipo, clave, espera, st, camino):
        c = (tipo, clave); puesto = any(t == "puesto" for t, _ in st.debe)
        if tipo == "foto":  # el resumen de un turno: con su puesto tomado no se cruza con nadie; sin él, solo si no se junta con una alerta
            if not puesto and any(t in ("alerta", "numeracion") and k[0] != "propia" for t, k in st.puede): self.anota("RESUMEN DEL TURNO SIN EL PUESTO", (), camino)
            return Estado(st.puede | {("foto" if puesto else "foto suelta", clave)}, st.debe | {c})
        if tipo == "alerta" and c not in st.debe and espera and not puesto and clave[0] != "propia" and any(t == "foto suelta" for t, _ in st.puede): self.anota("RESUMEN DEL TURNO SIN EL PUESTO", (), camino)
        if c in st.debe: return st
        # La numeración es UN solo candado: pedirlo otra vez no espera a nadie. Los demás son uno por sitio, por puesto o por empresa.
        if espera and tipo not in ("alerta", "numeracion") and any(t == tipo and k[0] != "propia" for t, k in st.debe) or espera and tipo == "puesto" and any(t == "candado" for t, _ in st.debe):
            self.anota("SE MIDE", (tipo,), camino)
        elif espera:
            # una alerta que nació en esta misma llamada no la ve nadie más: no estorba. El puesto se toma dentro del candado del sitio.
            mas = sorted({t for t, k in st.puede if PASO[t] > PASO[tipo] and not (t == "alerta" and k[0] == "propia")}, key=PASO.get)
            if tipo == "alerta" and ("numeracion", "suelta") in st.puede: self.anota("NUMERÓ SIN TOMAR SU ALERTA", (), camino)
            elif tipo == "alerta" and mas: self.anota("OTRA ALERTA DESPUÉS DE NUMERAR", (), camino)
            elif mas: self.anota("ATRÁS", (tipo, "+".join(mas)), camino)
            elif any(t == tipo and k != clave and k[0] != "propia" for t, k in st.puede) and tipo not in ("numeracion",): self.anota("SEGUNDA ALERTA" if tipo == "alerta" else "SEGUNDO", (tipo,), camino)
        return Estado(st.puede | {c}, st.debe | {c})

    def func(self, nombre, args, st, camino):
        """Recorre una función con los datos que se le conocen; devuelve lo que queda tomado."""
        if nombre in self.pila or nombre in self.lee: return st
        puede, debe = st.puede, None
        for x in self.b.f[nombre]:
            v = {}
            for i, a in enumerate(x["a"]):
                w = args.get(a, args.get(i))
                if w is None and a in x["def"]: w = self.val(x["def"][a], {"v": {}, "f": nombre})
                if w is not None: v[a] = w if w[0] in ("=", "propia", "v", "fila", "firme") else ("v", nombre, a)
            v.update({k: w for k, w in args.items() if isinstance(k, str) and (k.startswith(("new.", "old.", "tg_")))})
            clave = (nombre, id(x), frozenset(v.items()), st)
            if clave not in self.memo:
                self.memo[clave] = (None, None); antes = self.fallas; self.fallas = {}
                self.pila.append(nombre); base = camino
                e = {"v": v, "f": nombre, "sale": []}
                fin = self.cuerpo(x["c"], st, e, [nombre])
                fines = e["sale"] + ([fin] if fin else [])
                r = self.une(fines) if fines else None
                self.pila.pop(); prop = self.fallas; self.fallas = antes
                self.memo[clave] = (r, prop)
            r, prop = self.memo[clave]
            for k, cs in (prop or {}).items():
                for c in sorted(cs, key=lambda c: (len(c), c))[:4]: self.fallas.setdefault(k, set()).add(tuple(camino) + c)
            if r is None: continue
            puede = puede | r.puede; debe = r.debe if debe is None else debe & r.debe
        return Estado(puede, st.debe if debe is None else debe)

    def une(self, l): return Estado(frozenset().union(*(x.puede for x in l)), frozenset.intersection(*(x.debe for x in l)))

    def cuerpo(self, c, st, e, cam):
        """None si por aquí siempre se sale antes (return, raise, continue)."""
        for s in c:
            if st is None: return None
            if s is None: continue
            e["lugar"] = id(s)  # la sentencia vive lo que la lectura: su dirección no cambia
            if s[0] == "bloque":
                ini = st; v0 = dict(e["v"]); st = self.cuerpo(s[1], st, e, cam); fin = [st] if st else []
                for h in s[2]:
                    x = self.cuerpo(h, Estado(st.puede if st else ini.puede, ini.debe), e, cam)
                    if x: fin.append(x)
                st = self.une(fin) if fin else None
            elif s[0] == "si":
                fin, cur, vs, cierto = [], st, [], False; v0 = dict(e["v"])
                for cond, cu in s[1]:
                    r = self.cond(cond, e); ant = cur; cur = self.simple(cond, cur, e, cam, True); nolo = Estado(cur.puede, ant.debe) if any(d in DUENAS for d in cond) else cur
                    if r is False: continue
                    e["v"] = dict(v0); x = self.cuerpo(cu, nolo, e, cam)
                    if x: fin.append(x); vs.append(e["v"])
                    e["v"] = dict(v0)
                    if r is True: cierto = True; break
                if not cierto:
                    x = self.cuerpo(s[2], cur, e, cam)
                    if x: fin.append(x); vs.append(e["v"])
                if not fin: return None
                st = self.une(fin)
                e["v"] = {k: vs[0][k] for k in vs[0] if all(w.get(k) == vs[0][k] for w in vs)}
            elif s[0] == "vuelta":
                st = self.simple(s[1], st, e, cam, True); ini = st; ex = e.get("sigue"); e["sigue"] = []
                for _ in range(2):  # la segunda vuelta empieza con lo que dejó tomado la primera
                    x = self.cuerpo(s[2], st, e, cam); v = [y for y in [x, st] + e["sigue"] if y]
                    # lo que tomó esta vuelta es de otra fila en la siguiente, aunque se llame igual
                    st = Estado(frozenset((c, k) if (c, k) in ini.puede or c in ("numeracion", "al final") or k[0] in ("propia", "otra vuelta") else (c, ("otra vuelta", k))
                                          for y in v for c, k in y.puede), ini.debe)
                    for k in list(e["v"]):
                        if any(self.toca(y, k) for y in s[2]) or (s[1][:1] in (["for"], ["foreach"]) and k.split(".")[0] == s[1][1] and k != s[1][1] + ".id"): e["v"].pop(k)
                e["sigue"] = ex
            else:
                t = s[1]
                if not t: continue
                if t[0] == "return" and t[1:2] not in (["query"], ["next"]):
                    st = self.simple(t[1:], st, e, cam); e["sale"].append(st); return None
                if t[0] == "raise" and (len(t) == 1 or t[1] not in ("notice", "warning", "log", "debug", "info")): return None
                if t[0] in ("continue", "exit"):
                    r = True if "when" not in t else self.cond(t[t.index("when") + 1:], e)
                    ant = st
                    if "when" in t: st = self.simple(t[1:], st, e, cam, True)
                    if r is not False and e.get("sigue") is not None: e["sigue"].append(Estado(st.puede, ant.debe) if any(d in DUENAS for d in t) else st)
                    if r is True: return None
                    continue
                st = self.simple(t, st, e, cam)
        return st

    def toca(self, s, k):
        if s is None: return False
        if s[0] == "simple": return s[1][:2] == [k, ":="] or ("into" in s[1] and k.split(".")[0] in s[1])
        if s[0] == "vuelta": return k.split(".")[0] in s[1][:3] or any(self.toca(x, k) for x in s[2])
        if s[0] == "si": return any(self.toca(x, k) for _, c in s[1] for x in c) or any(self.toca(x, k) for x in s[2])
        return any(self.toca(x, k) for x in s[1]) or any(self.toca(x, k) for h in s[2] for x in h)

    def lugar(self, t, e):
        """Dónde está escrito: la sentencia y su texto. Tiene que salir igual cada vez que se pasa por ahí: `t` puede ser un trozo recién
        cortado, y con su dirección de memoria la misma fila parecía otra en cada pasada (el recorrido crecía hasta acabar con la memoria)."""
        return f"{e.get('lugar', 0)}.{hashlib.md5(' '.join(t).encode()).hexdigest()[:8]}"

    def fila(self, t, alias, tabla, e):
        """Con qué se elige la fila: el dato igualado a su id, si lo hay."""
        for i in range(len(t) - 2):
            if t[i] in ("id", f"{alias}.id", f"{tabla}.id", f"public.{tabla}.id") and t[i + 1] == "=" and (i == 0 or t[i - 1] in ("where", "and", "(")):
                j = i + 2
                if j + 1 < len(t) and t[j + 1] == "(": return ("?", e["f"], " ".join(t[j:cierre(t, j + 1) + 1]))
                return self.val([t[j]], e)
            if t[i + 1] == "=" and t[i + 2] in (f"{alias}.id",) and re.match(r"[a-z_]", t[i]): return self.val([t[i]], e)
        return ("?", e["f"], tabla + self.lugar(t, e))

    def simple(self, t, st, e, cam, condicion=False):
        """Una sentencia: primero sus llamadas, después lo que escribe."""
        if not t: return st
        if "case" in t:
            k = t.index("case"); n = 0
            for j in range(k, len(t)):
                n += (t[j] == "case") - (t[j] == "end")
                if n == 0: break
            partes, m, a = [], 0, []
            for x in t[k + 1:j]:
                m += (x in ("(", "case")) - (x in (")", "end"))
                if m == 0 and x in ("when", "then", "else"): partes.append(a); a = [x]
                else: a.append(x)
            partes.append(a); cur = self.simple(partes[0], st, e, cam, True); fin = []; toma = False
            for p in partes[1:]:
                if p[0] == "when": cur = self.simple(p[1:], cur, e, cam, True)
                else: fin.append(self.simple(p[1:], cur, e, cam, True)); toma = toma or p[0] == "else"
            st = self.une(fin + ([] if toma else [cur])); t = t[:k] + ["?"] + t[j + 1:]
        f = e["f"]; escribe = []; i = 0; tomadas = []
        # la fila que se lee de una tabla queda con nombre: a.id = lo que se buscó
        while i < len(t):
            x = t[i]
            if ADVISORY.fullmatch(x):
                tema = next((cadena(y) for y in t[i:] if cadena(y)), None)
                if tema in TEMAS and f in TEMAS[tema][0]: st = self.pide(TEMAS[tema][1], ("v", f, tema), True, st, cam + [f"{f}|{tema}"])
                i += 1; continue
            if t[i + 1:i + 2] == ["("] and x in self.b.f:
                j = cierre(t, i + 1); args = {}
                for k, a in enumerate(partir(t[i + 2:j], ",")):
                    if len(a) > 2 and a[1] == "=>": args[a[0]] = self.val(a[2:], e)
                    elif a: args[k] = self.val(a, e)
                if "tg_fila" in e["v"]: args["tg_fila"] = e["v"]["tg_fila"]
                st = self.simple(t[i + 2:j], st, e, cam, condicion)
                if x in DUENAS and x != f:
                    tipos, pos = DUENAS[x]; nom = self.b.f[x][0]["a"]
                    w = None if pos is None else args.get(pos, args.get(nom[pos])); espera = not (w == ("=", False)); clave = args.get(0, args.get(nom[0], ("?", f, str(i))))
                    if w and w[0] != "=" and w[0] != "?": espera = e["v"].get("p_wait", ("=", True)) != ("=", False)
                    if w and w[0] == "?" and "'panic'" in w[2]: espera = None
                    if not espera and not condicion and x != "private.next_case_no" and t[0] not in ("return",) and ":=" not in t: self.anota("NO MIRA SI LO CONSIGUIÓ", (x,), cam)
                    if x == "private.next_case_no":
                        clave = "con su alerta" if any(tp == "alerta" for tp, _ in st.debe) else "suelta"
                    for tp in tipos: st = self.pide(tp, clave if tp != "puesto" or len(tipos) == 1 else ("sitio", clave), bool(espera), st, cam + [x])
                elif x != f:
                    st = self.func(x, args, st, cam)
                i = j + 1; continue
            if x in ("into", "update", "from") and i + 1 < len(t):
                op = "insert" if x == "into" and i and t[i - 1] == "insert" else "delete" if x == "from" and i and t[i - 1] == "delete" else "update" if x == "update" and t[i - 1:i] not in (["for"], ["key"], ["do"]) else None
                k = i + 1 + (t[i + 1] == "only"); tb = t[k] if k < len(t) else ""
                if op and re.match(r"(public|private)\.", tb): escribe.append((op, tb, i, k))
            i += 1
        # filas que toma con "for update" y parecidos
        for i, x in enumerate(t):
            if x == "for" and i and t[i + 1:i + 2] and t[i + 1] in ("update", "no", "share", "key") and not (t[i + 1] == "key" and False):
                fin = t[i:i + 12]; alias = fin[fin.index("of") + 1] if "of" in fin else None
                espera = not ("nowait" in fin or "skip" in fin); tablas = []
                n = 0
                for j in range(i - 1, 0, -1):
                    n += (t[j] == ")") - (t[j] == "(")
                    if n < 0: break
                    if n == 0 and t[j] in ("from", "join") and "." in t[j + 1] and t[j + 2:j + 3] != ["("]: tablas.append((t[j + 1], t[j + 2] if t[j + 2] != "as" else t[j + 3]))
                for tb, al in tablas:
                    s = tb.split(".")[1]
                    if (alias in (None, al, s)) and s in FILAS:
                        cl = self.fila(t[:i], al, s, e)
                        st = self.pide(FILAS[s], cl, espera, st, cam + [f"{f}|for {' '.join(fin[1:4])} {s}"]); tomadas.append((s, cl))
        for op, tb, i, k in escribe: st = self.escritura(op, tb, t, i, k, st, e, cam)
        # nombres nuevos
        if len(t) > 2 and t[1] == ":=": e["v"][t[0]] = self.val(t[2:], e) if self.val(t[2:], e)[0] != "?" else ("v", f, t[0] + "#" + self.lugar(t, e))
        if "into" in t and "insert" not in t[:1] or "returning" in t:
            j = max((k for k, x in enumerate(t) if x == "into" and t[k - 1] != "insert"), default=None)
            if j is not None:
                dest = []; k = j + 1 + (t[j + 1] == "strict")
                while k < len(t) and re.match(r"[a-z_]", t[k]) and t[k] not in ("from", "using"):
                    dest.append(t[k]); k += 1
                    if t[k:k + 1] != [","]: break
                    k += 1
                propia = [x for x in escribe if x[0] == "insert" and x[1] == "public.alerts"]
                for d in dest: 
                    for q in [q for q in e["v"] if q == d or q.startswith(d + ".")]: e["v"].pop(q)
                if propia and "returning" in t: e["v"][dest[0]] = e["v"][dest[0] + ".id"] = ("propia", f, str(propia[0][2]))
                elif dest and not escribe:
                    fr = [k for k, x in enumerate(t) if x == "from" and "." in t[k + 1]]
                    if fr:
                        k = fr[0]; al = t[k + 2] if k + 2 < len(t) else ""; tb = t[k + 1].split(".")[1]
                        cl = tomadas[0][1] if tomadas else self.fila(t[k:], al, tb, e)
                        h = e["v"].get("tg_fila")  # la misma fila que disparó: lo que se sabe de ella sigue valiendo
                        if h and h[1] == tb and h[2] == cl: e["v"].update({dest[0] + "." + c: w for c, w in h[3]})
                        if cl[0] != "?": e["v"][dest[0] + ".id"] = cl
                        else: e["v"][dest[0] + ".id"] = tomadas[0][1] if tomadas else ("v", f, f"{dest[0]}.id#{self.lugar(t, e)}")
                    else:
                        for d in dest: e["v"][d] = ("v", f, d + "#" + self.lugar(t, e))
        if t[0] == "for" and tomadas: e["v"][t[1] + ".id"] = tomadas[0][1]
        return st

    def escritura(self, op, tb, t, i, k, st, e, cam):
        s = tb.split(".")[1]; f = e["f"]; nuevo = {"tg_op": ("=", op.upper())}; puestas = set(); u = t[k + 1:]
        al = ""
        if op == "insert":
            if u[:1] == ["as"]: u = u[2:]
            if u[:1] == ["("]:
                j = cierre(u, 0); cols = [x[0] for x in partir(u[1:j], ",") if x]; r = u[j + 1:]
                if r[:2] == ["values", "("]: vals = partir(r[2:cierre(r, 1)], ",")
                elif r[:1] == ["select"]: n = Lector(r[1:]); vals = partir(n.hasta("from", "where", "on"), ",")
                else: vals = []
                puestas = set(cols)
                for c, v in zip(cols, vals): nuevo["new." + c] = self.val(v, e)
                for c in cols: nuevo.setdefault("new." + c, ("?", f, "new." + c))
                if cols:
                    for c, d in self.b.defecto[tb].items():
                        if c not in cols: nuevo["new." + c] = self.val(d, {"v": {}, "f": "de fábrica"})
            if s == "alerts": nuevo["new.id"] = ("propia", f, str(i)); nuevo.setdefault("new.case_no", ("=", None))
        else:
            al = u[0] if u and u[0] not in ("set", "where", "as", "using") else u[1] if u[:1] == ["as"] else ""
            if op == "update" and "set" in u:
                n = Lector(u[u.index("set") + 1:]); 
                for a in partir(n.hasta("where", "from", "returning"), ","):
                    if len(a) > 2 and a[1] == "=": puestas.add(a[0]); nuevo["new." + a[0]] = self.val(a[2:], e)
                    elif a and a[0] == "(": puestas |= {x for x in a[1:cierre(a, 0)] if x != ","}
            d = self.fila(u, al, s, e); nuevo["new.id"] = nuevo["old.id"] = d
            if "where" in u:  # lo que exige el where ya se sabe de la fila
                for a in partir(Lector(u[u.index("where") + 1:]).hasta("returning"), "and"):
                    if len(a) == 3 and a[1] == "=" and a[0].split(".")[-1] != "id" and self.val(a[2:], e)[0] == "=":
                        c = a[0].split(".")[-1]; nuevo["old." + c] = self.val(a[2:], e); nuevo.setdefault("new." + c, nuevo["old." + c]); 
        if op == "delete" : nuevo["new.id"] = ("=", None)
        return self.dispara(op, tb, s, nuevo, puestas, st, f, cam, "on conflict do update" if op == "insert" and "conflict" in u and "update" in u[u.index("conflict"):] else "")

    def dispara(self, op, tb, s, nuevo, puestas, st, f, cam, extra=""):
        bit = {"insert": 4, "delete": 8, "update": 16}[op]; g = []
        for x in self.b.trg[tb]:
            if not x["k"] & bit or (op == "update" and x["c"] and not set(x["c"]) & puestas): continue
            v = dict(nuevo)
            e = {"v": v, "f": "nueva fila"}
            if op == "update":  # lo que no se toca queda igual
                for c in set(re.findall(r"\b(?:old|new)\.(\w+)", json.dumps([x["w"]] + [y["s"] for y in self.b.f[x["f"]]]).lower())) - puestas - {"id"} - {k[4:] for k in nuevo if k.startswith("old.")}:
                    v["new." + c] = v["old." + c] = ("firme" if (tb, c) in self.b.lleno else "v", "fila", c)
            if x["w"] and self.cond(x["w"], e) is False: continue
            if x["g"] in AL_FINAL: st = Estado(st.puede | {("al final", x["g"])}, st.debe); continue
            g.append((x, v))
            v["tg_fila"] = ("fila", s, v.get("new.id"), tuple(sorted((c[4:], w) for c, w in v.items() if c.startswith("new.") and w[0] == "=")))
        cl = nuevo.get("new.id", nuevo.get("old.id"))
        if op != "insert" and s in FILAS and cl and cl[0] != "propia":  # escribir una fila que ya existe es tomarla
            st = self.pide(FILAS[s], cl if cl != ("=", None) else ("?", f, s), True, st, cam + [f"{f}|{op} {s}"])
        if op == "insert" and s == "alerts": st = Estado(st.puede | {("alerta", nuevo["new.id"])}, st.debe | {("alerta", nuevo["new.id"])})
        def mira():
            falta = PIDE.get(s)
            if s == "shift_events":
                ev = nuevo.get("new.event", ("?",)); falta = "puesto" if ev[0] != "=" or ev[1] in COBERTURA else None
            if falta and not any(c[0] == falta for c in st.debe):
                self.anota("SE MIDE" if any(c[0] == falta for c in st.puede) else "SIN CANDADO", (falta, f"{op} {s}"), cam + [f"{f}|{op} {s}"])
        if op != "insert": mira()  # cambiar una fila la toma antes que cualquier disparador
        for x, v in g:
            if x["k"] & 2: st = self.func(x["f"], v, st, cam + [f"«{x['g']}»"])
        if op == "insert": mira()
        self.vistas[f].add(s)
        for x, v in g:
            if not x["k"] & 2: st = self.func(x["f"], v, st, cam + [f"«{x['g']}»"])
        return st

    def al_final(self, st, camino):
        """Lo que se apuntó para el final corre aquí, con todo lo que la operación ya tomó. La alerta es una que ella misma escribió: la tiene."""
        for g in sorted(k for t, k in (st.puede if st else ()) if t == "al final"):
            c = ("alerta", ("v", "al final", "id")); f = AL_FINAL[g][1]
            if f in self.b.f: st = self.func(f, {"new.id": c[1]}, Estado(st.puede | {c}, st.debe | {c}), camino + [f"«{g}» al final"])

    def todo(self):
        llamadas = {y for x in self.b.f.values() for z in x for y in lexico(z["s"]) if y in self.b.f and y != z["n"]}
        relojes = self.b.relojes()
        self.puertas = sorted(n for n, x in self.b.f.items() if not x[0]["t"] and (any(y["app"] and n.startswith("public.") for y in x) or n not in llamadas or n in relojes) and n not in DUENAS)
        cero = Estado(frozenset(), frozenset())
        for n in self.puertas: self.al_final(self.func(n, {}, cero, []), [n])
        for tabla, op, cols in sorted(self.b.directo, key=str):
            for o in ({"upsert": ["insert", "update"]}.get(op, [op])):
                nuevo = {"tg_op": ("=", o.upper())}; nuevo.update({"new." + c: ("?", "app", c) for c in cols})
                if o != "insert": nuevo["new.id"] = nuevo["old.id"] = ("v", "app", "id")
                self.al_final(self.dispara(o, "public." + tabla, tabla, nuevo, set(cols), cero, "app", [f"la app: {o} {tabla}"]), [f"la app: {o} {tabla}"])


if __name__ == "__main__":
    b = Base(sys.argv[1], sys.argv[2])
    if os.environ.get("SOLO_RELOJES"): print(*sorted(b.relojes()), sep="\n"); sys.exit()  # para sos_nunca_espera.sh
    g = Guion(b); g.todo(); formas = Formas(b); b.ilegible += sorted(set(formas.rojas))
    print(len(b.f), "funciones,", len(g.puertas), "puertas,", len(b.directo), "escrituras directas")
    for n, por in b.ilegible: print("NO SE PUEDE LEER", n, por)
    for k in sorted(g.fallas, key=str):
        cs = sorted(g.fallas[k], key=lambda c: (len(c), c)); print(*k, f"({len(cs)} caminos)")
        for c in cs[:int(os.environ.get("CAMINOS", 2))]: print("     ", " > ".join(x.split(".", 1)[-1] if "«" not in x else x for x in c))
    SEGUNDA = ("SEGUNDA ALERTA",); RESUMEN = ("RESUMEN DEL TURNO SIN EL PUESTO",)
    malas = len(b.ilegible) + sum(k[0] not in SEGUNDA + RESUMEN + ("SE MIDE",) for k in g.fallas)
    # Lo escrito a mano y con motivo en el diseño. Tiene que ser EXACTO: lo que entra es rojo y lo que sale también, para que se borre de la lista.
    hoy = {"segunda " + k[1] for k in g.fallas if k[0] in SEGUNDA} | {"resumen " + c[0].split("|")[0] for k in g.fallas if k[0] in RESUMEN for c in g.fallas[k]}
    hoy |= {f"mide {k[2]}: " + " > ".join(x.split(".", 1)[-1] if "«" not in x else x for x in c) for k in g.fallas if k[0] == "SE MIDE" for c in g.fallas[k]}
    hoy |= {f"duena {n} {' '.join(h) or 'NO EXISTE'}" for n, h in formas.huellas.items()}
    if len(sys.argv) > 3:
        antes = {x.strip() for x in open(sys.argv[3]) if x.strip() and x[0] != "#"}
        for x in sorted(hoy - antes): print("NO ESTÁ EN LA LISTA:", x)
        for x in sorted(antes - hoy): print("YA NO PASA, SÁQUELA DE LA LISTA:", x)
        malas += len(hoy ^ antes)
    else: print(*sorted(hoy), sep="\n")
    n = collections.Counter(x.split()[0] for x in hoy)
    print("INFORME:", f"fuera de orden, sin reconocer o distinto de la lista: {malas}; se miden al ejecutar: {n['mide']} caminos; toman una segunda alerta: {n['segunda']} funciones; resumen del turno sin el puesto: {n['resumen']} acciones")
    sys.exit(1 if malas else 0)
