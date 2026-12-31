#!/usr/bin/env python3
"""En qué carril va un cambio sin migración. El único lugar donde se decide, mirando el código y no lo que diga quien
construyó. Rápido (sin diseño previo) es solo textos y aspecto; todo lo demás, y ante la duda, rojo.

Es rápido si CADA archivo de regla que toca cumple todo:
  - está en la lista corta `RAPIDOS` (lo nuevo y lo no nombrado, rojo), existía antes y sigue existiendo;
  - quitando comentarios y espacios, es la misma lista de piezas de código, y cada pieza que cambia es:
    un texto de pantalla (no vacío, fuera de botones, sin intercambiarse con otro; lo que va en `${…}` no cambia),
    una medida dentro de un rango y en una pieza de pantalla, un ícono, un grosor de letra o un color sólido;
  - y lo cambiado es el valor entero de un argumento, y no está dentro de una condición (`?`, `if`, `switch`, `&&`, `||`).

LÍMITE: no sabe qué significa un texto. Cambiar un mensaje por uno falso pasa; lo mira quien revisa.
"""
import re

# Pantallas y piezas sin turnos, alertas, pánico, GPS ni permisos. Sumar una es cambiar esta regla: se revisa como tal.
RAPIDOS = frozenset((
    "lib/widgets/brand.dart",
    "lib/widgets/ring_avatar.dart",
    "lib/screens/admin/client_form.dart",
    "lib/screens/admin/profile_gaps_card.dart",
    "lib/screens/super/company_form.dart",
    "lib/screens/sites/visitor_companies.dart",
))
CLAVES_DE_TEXTO = {"title", "subtitle", "labelText", "hintText", "helperText", "tooltip", "semanticLabel",
                   "semanticsLabel", "emptyText"}
# medida → (mínimo, máximo, piezas de pantalla donde vale)
MEDIDAS = {"fontSize": (10, 40, ("TextStyle",)), "size": (14, 64, ("Icon",)), "iconSize": (14, 64, ("Icon", "IconButton")),
           "elevation": (0, 24, ("Card", "Material")), "spacing": (0, 48, ("Wrap", "Row", "Column")),
           "runSpacing": (0, 48, ("Wrap",)), "letterSpacing": (0, 4, ("TextStyle",)), "thickness": (1, 8, ("Divider",))}
CAJAS = {"EdgeInsets": (0, 48), "BorderRadius": (0, 48), "Radius": (0, 48)}
BOTON = re.compile(r"Button|Chip|MenuItem|Action|Segment|Tab$|Radio|Checkbox|Switch")
PIEZA = re.compile(r"(?P<hueco>\s+|//[^\n]*)|(?P<bloque>/\*)|(?P<texto>r?(?:'''|\"\"\"|'|\"))|(?P<numero>0[xX][0-9a-fA-F]+|\d+(?:\.\d+)?)"
                   r"|(?P<nombre>[A-Za-z_$][\w$]*)|(?P<otro>.)", re.S)


def _bloque(s, i):
    """Salta un comentario `/* … */`, que en Dart puede llevar otros dentro."""
    hondo = 1
    while hondo:
        m = re.compile(r"/\*|\*/").search(s, i)
        if not m:
            return len(s)
        hondo += 1 if m.group() == "/*" else -1
        i = m.end()
    return i


def _texto(s, i, comilla, crudo):
    """Desde dentro de un texto: (dónde termina, las expresiones `$x` y `${…}` que lleva)."""
    expresiones = []
    while i < len(s):
        if s.startswith(comilla, i):
            return i + len(comilla), tuple(expresiones)
        if not crudo and s[i] == "\\":
            i += 2
            continue
        if not crudo and s[i] == "$":
            if s.startswith("${", i):
                fin, hondo = i + 2, 1
                while fin < len(s) and hondo:
                    m = PIEZA.match(s, fin)
                    if m.lastgroup == "texto":
                        fin, _ = _texto(s, m.end(), m.group().lstrip("r"), m.group().startswith("r"))
                        continue
                    if m.lastgroup == "bloque":
                        fin = _bloque(s, m.end())
                        continue
                    hondo += {"{": 1, "}": -1}.get(m.group(), 0)
                    fin = m.end()
                expresiones.append(s[i:fin])
                i = fin
                continue
            m = re.compile(r"\$[A-Za-z_]\w*").match(s, i)
            if m:
                expresiones.append(m.group())
                i = m.end()
                continue
        i += 1
    return len(s), tuple(expresiones)


def piezas(s):
    """El código como lista de (clase, valor). Los textos seguidos ('a' 'b') cuentan como uno."""
    salida, i = [], 0
    while i < len(s):
        m = PIEZA.match(s, i)
        i, clase = m.end(), m.lastgroup
        if clase == "bloque":
            i = _bloque(s, i)
        elif clase == "texto":
            inicio = m.start()
            i, dentro = _texto(s, i, m.group().lstrip("r"), m.group().startswith("r"))
            if salida and salida[-1][0] == "texto":
                _, antes, otras = salida[-1]
                salida[-1] = ("texto", antes + s[inicio:i], otras + dentro)
            else:
                salida.append(("texto", s[inicio:i], dentro))
        elif clase != "hueco":
            salida.append((clase, m.group(), ()))
    return salida


def _llamadas(p, i):
    """Las llamadas que encierran la pieza `i`, de adentro hacia afuera: [(nombre completo, abre paréntesis)], y si en
    el camino hay una condición (`?`, `if`, `switch`, `&&`, `||`)."""
    nombres, condicion, hondo, hermanos = [], False, 0, False
    for j in range(i - 1, -1, -1):
        v = p[j][1]
        if v in (")", "]", "}"):
            hondo += 1
        elif v in ("(", "[", "{"):
            if hondo:
                hondo -= 1
                continue
            hermanos = False
            if v == "(" and j:
                nombre = p[j - 1][1]
                if j >= 3 and p[j - 2][1] == ".":
                    nombre = p[j - 3][1] + "." + nombre
                nombres.append((nombre, j))
        elif not hondo:
            if v in (",", ";"):
                hermanos = True
            elif not hermanos and (v in ("?", "if", "else", "switch", "case") or (v in ("&", "|") and j and p[j - 1][1] == v)):
                condicion = True
    return nombres, condicion


def _con_hijo(p, abre):
    """True si la llamada que abre en `abre` recibe `child:`."""
    hondo = 0
    for j in range(abre, len(p)):
        v = p[j][1]
        hondo += 1 if v in ("(", "[", "{") else -1 if v in (")", "]", "}") else 0
        if not hondo:
            return False
        if hondo == 1 and v == "child":
            return True
    return False


def _en_rango(valor, desde, hasta):
    return not valor.lower().startswith("0x") and desde <= float(valor) <= hasta


def _de_aspecto(a, b, p, i, hay_gravedad):
    """True si cambiar la pieza `i` de `a` a `b` es solo texto o aspecto."""
    antes = [x[1] for x in p[max(0, i - 2):i]]
    nombres, condicion = _llamadas(p, i)
    # Lo cambiado tiene que ser el valor entero del argumento: en `n > 5` o `c == Colors.red` es regla, no aspecto.
    inicio = i - 2 if a[0] == "nombre" else i
    entero = inicio > 0 and p[inicio - 1][1] in ("(", ",", ":") and i + 1 < len(p) and p[i + 1][1] in (",", ")", "]", "}")
    if a[0] != b[0] or condicion or not entero:
        return False
    llamada, abre = nombres[0] if nombres else ("", 0)
    clave = antes[0] if len(antes) == 2 and antes[1] == ":" else None
    if a[0] == "texto":
        pantalla = (clave in CLAVES_DE_TEXTO and llamada[:1].isupper()) or antes == ["Text", "("]
        boton = any(BOTON.search(n) for n, _ in nombres)
        return pantalla and not boton and a[2] == b[2] and re.search(r"[^\W_]|\$", b[1][1:-1]) is not None
    if a[0] == "numero":
        if llamada == "Color":  # `Color(0xAARRGGBB)` sólido; `Color.fromARGB` y compañía, rojo
            return not hay_gravedad and re.fullmatch(r"0[xX][fF]{2}[0-9a-fA-F]{6}", b[1]) is not None
        caja = CAJAS.get(llamada.split(".")[0])
        if caja:
            return _en_rango(b[1], *caja)
        if llamada == "SizedBox" and clave in ("width", "height"):
            return not _con_hijo(p, abre) and _en_rango(b[1], 2, 64)
        desde, hasta, piezas_validas = MEDIDAS.get(clave, (0, -1, ()))
        return llamada.split(".")[0] in piezas_validas and _en_rango(b[1], desde, hasta)
    if a[0] == "nombre" and len(antes) == 2 and antes[1] == ".":
        if antes[0] in ("Icons", "FontWeight"):
            return True
        translucido = any(x == "transparent" or re.fullmatch(r"(black|white)\d+", x) for x in (a[1], b[1]))
        return antes[0] == "Colors" and not hay_gravedad and not translucido
    return False


def solo_aspecto(antes, despues):
    a, b = piezas(antes), piezas(despues)
    if len(a) != len(b):
        return False
    hay_gravedad = "severity" in antes.lower() or "severity" in despues.lower()
    cambiadas = [(i, x, y) for i, (x, y) in enumerate(zip(a, b)) if x != y]
    viejos = {x[1] for _, x, _ in cambiadas if x[0] == "texto"}
    if any(y[0] == "texto" and y[1] in viejos for _, _, y in cambiadas):  # intercambiados
        return False
    return all(_de_aspecto(x, y, b, i, hay_gravedad) for i, x, y in cambiadas)


def rapido(archivos, antes, despues):
    """`archivos`: los de regla que toca el PR. `antes`/`despues`: ruta → contenido, o None si no estaba o ya no está."""
    for ruta in archivos:
        if ruta not in RAPIDOS:
            return False
        viejo, nuevo = antes(ruta), despues(ruta)
        if viejo is None or nuevo is None or not solo_aspecto(viejo, nuevo):
            return False
    return True
