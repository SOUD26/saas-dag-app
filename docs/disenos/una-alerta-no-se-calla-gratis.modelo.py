"""Modelo de la escalera (PR 226). Sin base: solo la tabla y las tres reglas.
Correr: python3 docs/disenos/una-alerta-no-se-calla-gratis.modelo.py   (segundos; termina en "TODO BIEN" o falla)

Recorre todas las jugadas, minuto a minuto, de quienes quieren tener la alerta callada, y calcula lo más que puede tardar
la administración en oírla. Si encuentra un círculo (volver al mismo punto sin subir), se podría callar para siempre.
Cuántas personas sean no importa: la alerta guarda una sola hora, sea de quien sea. Por eso cambiar a quien va por alguien que llega más
tarde es la misma jugada que correr la hora, y la trampa `correrla_siempre_gratis` es también la de turnarse entre dos personas.
Las trampas quitan una regla cada vez y comprueban que entonces el círculo sí aparece: así se sabe que el modelo lo ve.
"""
import sys
sys.setrecursionlimit(10**6)
FILAS = {                       # minutos que suena cada paso antes de subir: supervisor, monitoreo
    'roja': (8, 10), 'naranja': (16, 20),
    'guarda no responde': (2, 3),
    'tipo inventado': (5, 30),  # una fila más: nada de abajo la nombra
    'todo en 60': (60, 60),     # lo más que deja poner la ficha del sitio
}
VOY, RESOLVER = (1, 15, 45), 15     # "voy" hasta 45; al llegar, 15 para resolver
LLAMADA = 60                    # la llamada que confirma. En un puesto vacío no hay, y quien llega ya lo cubre
REABRE = 30                     # minutos que tarda en volver una alerta cerrada con el problema vivo
SIN_FIN = float('inf')


def siguiente(paso, oyen):
    return next((i for i in range(paso + 1, 3) if oyen[i]), 2)


def sin_tocar(fila, oyen=(True, True, True)):
    """Minuto en que empieza a sonarle a cada uno si nadie la toma; None si no puede oír."""
    t, r = 0, []
    for i in range(3):
        r.append(t if oyen[i] else None)
        t += fila[i] if oyen[i] and i < 2 else 0
    return tuple(r)


def peor(fila, oyen=(True, True, True), puesto_vacio=False, correrla_siempre_gratis=False, llegar_otra_vez=False, texto_reinicia=False,
         cerrar_empieza_de_cero=False, ir_y_volver_empieza_de_cero=False,
         cambiar_de_hecho_empieza_de_cero=False, con_la_cerrada_no_suena=False):
    """Lo más tarde que puede sonarle a la administración. Estado: (paso, minutos para subir, minutos callada, ya llegó alguien,
    cerrada, ya se corrió la hora una vez en esta alerta). Cerrada es 'sola' (no va nadie: vuelve a los 30) o 'va' (alguien va a cubrir:
    vale su promesa, igual que abierta). Si el hecho va y viene en menos de 30 minutos o cambia por otro del mismo dueño, la alerta que sigue
    hereda el paso, los minutos y la promesa: es dejar pasar el minuto, no una jugada más."""
    hecho, abierto = {}, set()
    promesas = VOY + (() if puesto_vacio else (LLAMADA,))

    def sube(paso, hora, corrida):      # la hora nueva solo existe si subió por repetir la llamada que confirma
        p = siguiente(paso, oyen)
        return None if p == 2 else (p, fila[p], hora, False, False, corrida)

    def jugadas(e):
        paso, espera, hora, llego, cerrada, corrida = e
        if cerrada and not puesto_vacio:    # sin un puesto que cubrir nadie puede comprometerse con una cerrada: vuelve sola
            return
        if cerrada == 'sola':       # no iba nadie y mandan a alguien: desde ahí vale su promesa
            for h in promesas:
                yield (paso, espera, h, llego, 'va', corrida)
            return
        if not cerrada and hora and puesto_vacio:
            yield (paso, espera, hora, llego, 'va', corrida)        # la cierran con alguien en camino: la promesa sigue
        elif not cerrada:
            yield (paso, espera, REABRE, llego, 'sola', corrida)    # la cierran con el problema vivo: vuelve a los 30
        for h in promesas:
            if hora == 0 or h < hora:
                yield (paso, espera, h, llego, cerrada, corrida)    # se compromete, o adelanta la hora
            elif h > hora:
                if h in VOY and not llego and (not corrida or correrla_siempre_gratis or cerrada and con_la_cerrada_no_suena):
                    yield (paso, espera, h, llego, cerrada, True)   # la corre por primera vez: callada
                yield sube(paso, 0, corrida)                        # la segunda: suena al siguiente, que decide. Si estaba cerrada, vuelve
                if h == LLAMADA:
                    yield sube(paso, h, corrida)                    # repite la llamada que confirma
        if hora:
            yield sube(paso, 0, corrida)                            # avisa que no puede, o deja de poder ir: suena ya
        if hora and not puesto_vacio and (not llego or llegar_otra_vez):
            yield (paso, espera, RESOLVER, True, False, corrida)
        if texto_reinicia and not hora:
            yield (paso, fila[paso], 0, llego, False, corrida)
        if ir_y_volver_empieza_de_cero and not hora:
            yield (primero, fila[primero], 0, False, False, False)
        if cambiar_de_hecho_empieza_de_cero:        # también con alguien en camino: la promesa se pierde
            yield (primero, fila[primero], 0, False, False, False)

    def minuto(e):
        paso, espera, hora, llego, cerrada, corrida = e
        if hora > 1:
            return (paso, espera, hora - 1, llego, cerrada, corrida)
        if cerrada == 'sola' and cerrar_empieza_de_cero:
            return (primero, fila[primero], 0, False, False, False)
        if cerrada == 'sola':       # vuelve con los minutos que ya llevaba; si le tocaba subir, sube uno
            return (paso, espera - REABRE, 0, llego, False, corrida) if espera > REABRE else sube(paso, 0, corrida)
        if hora:
            return sube(paso, 0, corrida)
        return (paso, espera - 1, 0, llego, False, corrida) if espera > 1 else sube(paso, 0, corrida)

    def busca(e):
        if e is None:
            return 0
        if e in abierto:
            return SIN_FIN
        if e not in hecho:
            abierto.add(e)
            v = 0
            for j in [e] + [j for j in jugadas(e) if j != e]:   # a lo más una jugada por minuto; después pasa el minuto
                v = max(v, 0 if j is None else 1 + busca(minuto(j)))
            abierto.discard(e)
            hecho[e] = v
        return hecho[e]

    primero = next((i for i in range(3) if oyen[i]), 2)
    return 0 if primero == 2 else busca((primero, fila[primero], 0, False, False, False))


def silencio_en_administracion(puesto_vacio=False, mas_tiempo_callado=False):
    """Con la alerta ya en administración, lo más que puede pasar sin que vuelva a sonar. Estado: (minutos callada, ya llegó alguien,
    cerrada, ya se corrió la hora una vez), con cerrada igual que en `peor`."""
    abierto, hecho = set(), {}
    promesas = (1, 15, 45, 60)      # aquí cualquier hora puede ser de hasta una hora

    def busca(e):
        hora, llego, cerrada, corrida = e
        if hora == 0:
            return 0
        if e in abierto:
            return SIN_FIN
        if e not in hecho:
            abierto.add(e)
            sigue = [e]
            if cerrada == 'sola':
                sigue += [(h, llego, 'va', corrida) for h in promesas] if puesto_vacio else []
            else:
                sigue += [(h, llego, cerrada, corrida) for h in promesas if h < hora or mas_tiempo_callado]
                if not llego and not corrida:       # la primera vez se corre callada; la segunda suena: corta el silencio
                    sigue += [(h, llego, cerrada, True) for h in VOY if h > hora]
                if not puesto_vacio:                # con alguien en camino a un puesto, cerrarla no cambia nada
                    sigue += [(REABRE, llego, 'sola', corrida)] + ([] if llego else [(RESOLVER, True, False, corrida)])
            hecho[e] = max(1 + busca((h - 1, l, c, k)) for h, l, c, k in sigue)
            abierto.discard(e)
        return hecho[e]
    return max(busca((h, False, c, False)) for h, c in [(h, False) for h in promesas] + [(REABRE, 'sola')])


def igual(a, b, que):
    if a != b:
        sys.exit(f'MAL: {que}: {a} en vez de {b}')


igual(sin_tocar(FILAS['roja']), (0, 8, 18), 'roja')
igual(sin_tocar(FILAS['naranja']), (0, 16, 36), 'naranja')
igual(sin_tocar(FILAS['guarda no responde']), (0, 2, 5), 'guarda no responde')
igual(sin_tocar(FILAS['roja'], (False, True, True)), (None, 0, 10), 'sin supervisor')
igual(sin_tocar(FILAS['roja'], (False, False, True)), (None, None, 0), 'solo administración')
for nombre, fila in FILAS.items():
    m = peor(fila)
    if m == SIN_FIN:
        sys.exit(f'MAL: {nombre} se puede callar para siempre')
    print(f'{nombre}: si nadie la toma suena a los {sin_tocar(fila)}; con todos de acuerdo en callarla, a administración a más tardar a los {m} min, y si es un puesto vacío a los {peor(fila, puesto_vacio=True)}')
for trampa in ('correrla_siempre_gratis', 'llegar_otra_vez', 'texto_reinicia', 'cerrar_empieza_de_cero',
               'ir_y_volver_empieza_de_cero', 'cambiar_de_hecho_empieza_de_cero'):
    igual(peor(FILAS['roja'], **{trampa: True}), SIN_FIN, 'la trampa ' + trampa)
igual(peor(FILAS['roja'], puesto_vacio=True, con_la_cerrada_no_suena=True), SIN_FIN, 'la trampa con_la_cerrada_no_suena')
m = [silencio_en_administracion(v) for v in (False, True)]
print(f'ya en administración, lo más que puede callarse antes de volver a sonar: {m[0]} min, y si es un puesto vacío {m[1]}')
igual(max(m) < SIN_FIN, True, 'silencio en administración')
igual(silencio_en_administracion(mas_tiempo_callado=True), SIN_FIN, 'la trampa mas_tiempo_callado')
print('TODO BIEN')
