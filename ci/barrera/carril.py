#!/usr/bin/env python3
"""En qué carril va un cambio sin migración. El único lugar donde se decide, mirando el código y no lo que diga quien
construyó. Rápido (sin diseño previo) es solo textos y aspecto; todo lo demás, y ante la duda, rojo.

Es rápido si CADA archivo de regla que toca cumple todo:
  - es un `.dart` de `lib/` que ya existía y sigue existiendo, fuera de las partes delicadas (`DELICADO`);
  - quitando comentarios y espacios, es la misma lista de piezas de código, y cada pieza que cambia es un texto de
    pantalla (`Text('…')`, `title:`, `label:`…; lo que va en `${…}` no cambia), una medida (márgenes, letra,
    redondeo), un ícono, un grosor de letra o un color (no en archivos que hablen de `severity`: ahí el color es regla).

LÍMITE: no sabe qué significa un texto. Cambiar un mensaje fuera de las partes delicadas por uno falso pasa; lo mira
quien revisa. Lo nuevo, lo borrado y lo movido va siempre en rojo.
"""
import re

# Partes donde hasta un texto va por el carril rojo: pánico, alertas, avisos, sesión, turnos y puestos, rondas,
# llegada y GPS, cola sin señal, quién puede.
DELICADO = re.compile(
    r"^lib/(?:alerts|panic|push|auth|entry_qr|models|util|screens/(?:guard|gate|monitor|supervisor))/"
    r"|(?:alert|panic|sos|shift|turno|post|puesto|guard|patrol|round|cover|relief|phone|session|access|permi|push|"
    r"locat|gps|entry|duty|call|case|monitor|supervisor|auth|login|role|main|ronda|escalat|emergency|gate|terms|"
    r"version|config|supabase|modules|vista_ven)[^/]*\.dart$")
CLAVES_DE_TEXTO = {"title", "subtitle", "label", "labelText", "hintText", "helperText", "tooltip", "semanticLabel",
                   "semanticsLabel", "emptyText"}
MEDIDAS = {"fontSize", "size", "iconSize", "elevation", "spacing", "runSpacing", "letterSpacing", "thickness"}
CAJAS = {"EdgeInsets", "BorderRadius", "Radius"}  # todo número dentro de `EdgeInsets.x(…)` es una medida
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


def _llamada(p, i):
    """El nombre antes del paréntesis que encierra la pieza `i` (`EdgeInsets` para `EdgeInsets.all(`), o ''."""
    hondo = 0
    for j in range(i - 1, -1, -1):
        v = p[j][1]
        if v in (")", "]", "}"):
            hondo += 1
        elif v in ("(", "[", "{"):
            if hondo:
                hondo -= 1
                continue
            if v != "(" or j < 1:
                return ""
            return p[j - 3][1] if j >= 3 and p[j - 2][1] == "." else p[j - 1][1]
    return ""


def _de_aspecto(a, b, p, i, hay_gravedad):
    """True si cambiar la pieza `i` de `a` a `b` es solo texto o aspecto."""
    antes = [x[1] for x in p[max(0, i - 2):i]]
    if a[0] != b[0]:
        return False
    if a[0] == "texto":
        clave = len(antes) == 2 and antes[1] == ":" and antes[0] in CLAVES_DE_TEXTO
        return a[2] == b[2] and (clave or antes == ["Text", "("])
    if a[0] == "numero":
        llamada = _llamada(p, i)
        if llamada == "Color":
            return not hay_gravedad
        if llamada in CAJAS:
            return True
        clave = antes[0] if len(antes) == 2 and antes[1] == ":" else None
        return clave in MEDIDAS or (llamada == "SizedBox" and clave in ("width", "height"))
    if a[0] == "nombre" and len(antes) == 2 and antes[1] == ".":
        if antes[0] in ("Icons", "FontWeight"):
            return True
        return antes[0] == "Colors" and not hay_gravedad and "transparent" not in (a[1], b[1])
    return False


def solo_aspecto(antes, despues):
    a, b = piezas(antes), piezas(despues)
    if len(a) != len(b):
        return False
    hay_gravedad = "severity" in antes or "severity" in despues
    return all(x == y or _de_aspecto(x, y, b, i, hay_gravedad) for i, (x, y) in enumerate(zip(a, b)))


def rapido(archivos, antes, despues):
    """`archivos`: los de regla que toca el PR. `antes`/`despues`: ruta → contenido, o None si no estaba o ya no está."""
    for ruta in archivos:
        if not (ruta.startswith("lib/") and ruta.endswith(".dart")) or DELICADO.search(ruta):
            return False
        viejo, nuevo = antes(ruta), despues(ruta)
        if viejo is None or nuevo is None or not solo_aspecto(viejo, nuevo):
            return False
    return True
