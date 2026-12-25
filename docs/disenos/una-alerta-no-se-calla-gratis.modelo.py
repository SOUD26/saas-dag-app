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
         cambiar_de_hecho_empieza_de_cero=False):
    """Lo más tarde que puede sonarle a la administración. Estado: (paso, minutos para subir, minutos callada, ya llegó alguien,
    cerrada, ya se corrió la hora una vez en esta alerta). Si el hecho va y viene en menos de 30 minutos o cambia por otro del mismo dueño, la alerta que sigue
    hereda el paso, los minutos y la promesa: es dejar pasar el minuto, no una jugada más."""
    hecho, abierto = {}, set()
    promesas = VOY + (() if puesto_vacio else (LLAMADA,))

    def sube(paso, hora, corrida):      # la hora nueva solo existe si subió por repetir la llamada que confirma
        p = siguiente(paso, oyen)
        return None if p == 2 else (p, fila[p], hora, False, False, corrida)

    def jugadas(e):
        paso, espera, hora, llego, cerrada, corrida = e
        if cerrada:                 # nadie puede tocar una cerrada: vuelve sola
            return
        yield (paso, espera, max(REABRE, hora), llego, True, corrida)   # la cierran con el problema vivo: vuelve a los 30 o a la hora prometida, lo más tarde
        for h in promesas:
            if hora == 0 or h < hora:
                yield (paso, espera, h, llego, False, corrida)      # se compromete, o adelanta la hora
            elif h > hora:
                if h in VOY and not llego and (not corrida or correrla_siempre_gratis):
                    yield (paso, espera, h, llego, False, True)     # la corre por primera vez: callada
                yield sube(paso, 0, corrida)                        # la segunda: suena al siguiente, que decide
                if h == LLAMADA:
                    yield sube(paso, h, corrida)                    # repite la llamada que confirma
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
        if cerrada and cerrar_empieza_de_cero:
            return (primero, fila[primero], 0, False, False, False)
        if cerrada:                 # vuelve con los minutos que ya llevaba; si le tocaba subir, sube uno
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


def silencio_en_administracion(mas_tiempo_callado=False):
    """Con la alerta ya en administración, lo más que puede pasar sin que vuelva a sonar. Estado: (minutos callada, ya llegó alguien,
    cerrada, ya se corrió la hora una vez)."""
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
            if not cerrada:
                sigue += [(h, llego, False, corrida) for h in promesas if h < hora or mas_tiempo_callado]
                if not llego and not corrida:       # la primera vez se corre callada; la segunda suena: corta el silencio
                    sigue += [(h, llego, False, True) for h in VOY if h > hora]
                sigue += [(max(REABRE, hora), llego, True, corrida)] + ([] if llego else [(RESOLVER, True, False, corrida)])
            hecho[e] = max(1 + busca((h - 1, l, c, k)) for h, l, c, k in sigue)
            abierto.discard(e)
        return hecho[e]
    return max(busca((h, False, False, False)) for h in promesas)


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
m = silencio_en_administracion()
print(f'ya en administración, lo más que puede callarse antes de volver a sonar: {m} min')
igual(m < SIN_FIN, True, 'silencio en administración')
igual(silencio_en_administracion(mas_tiempo_callado=True), SIN_FIN, 'la trampa mas_tiempo_callado')
print('TODO BIEN')
