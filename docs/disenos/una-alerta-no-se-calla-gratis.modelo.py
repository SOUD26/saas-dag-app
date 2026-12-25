"""Modelo de la escalera (PR 226). Sin base: solo la tabla y las tres reglas.
Correr: python3 docs/disenos/una-alerta-no-se-calla-gratis.modelo.py   (segundos; termina en "TODO BIEN" o falla)

Recorre todas las jugadas, minuto a minuto, de quienes quieren tener la alerta callada, y calcula lo más que puede tardar
la administración en oírla. Si encuentra un círculo (volver al mismo punto sin subir), se podría callar para siempre.
Cuántas personas sean no importa: la alerta guarda una sola hora, sea de quien sea.
Las trampas quitan una regla cada vez y comprueban que entonces el círculo sí aparece: así se sabe que el modelo lo ve.
"""
import sys
sys.setrecursionlimit(10**6)
FILAS = {                       # minutos que suena cada paso antes de subir: supervisor, monitoreo
    'roja': (8, 10), 'naranja': (16, 20),
    'guarda no responde': (2, 3),
    'tipo inventado': (5, 30),  # una fila más: nada de abajo la nombra
}
PROMESAS, RESOLVER = (1, 15, 45, 60), 15    # "voy" hasta 45 y llamada hasta 60; al llegar, 15 para resolver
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


def peor(fila, oyen=(True, True, True), mas_tiempo_gratis=False, llegar_otra_vez=False, texto_reinicia=False):
    """Lo más tarde que puede sonarle a la administración. Estado: (paso, minutos para subir, minutos de promesa, ya llegó alguien)."""
    hecho, abierto = {}, set()

    def sube(paso, hora):       # la hora nueva solo existe si subió por pedir más tiempo
        p = siguiente(paso, oyen)
        return None if p == 2 else (p, fila[p], hora, False)

    def jugadas(e):
        paso, espera, hora, llego = e
        for h in PROMESAS:
            if hora == 0 or h < hora or mas_tiempo_gratis:
                yield (paso, espera, h, llego)          # se compromete, o adelanta la hora
            elif h > hora:
                yield sube(paso, h)                     # pide más tiempo: no cumplió
        if hora and (not llego or llegar_otra_vez):
            yield (paso, espera, RESOLVER, True)
        if texto_reinicia and not hora:
            yield (paso, fila[paso], 0, llego)

    def minuto(e):
        paso, espera, hora, llego = e
        if hora:
            return (paso, espera, hora - 1, llego) if hora > 1 else sube(paso, 0)
        return (paso, espera - 1, 0, llego) if espera > 1 else sube(paso, 0)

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
    return 0 if primero == 2 else busca((primero, fila[primero], 0, False))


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
    print(f'{nombre}: si nadie la toma suena a los {sin_tocar(fila)}; con todos de acuerdo en callarla, a administración a más tardar a los {m} min')
for trampa in ('mas_tiempo_gratis', 'llegar_otra_vez', 'texto_reinicia'):
    igual(peor(FILAS['roja'], **{trampa: True}), SIN_FIN, 'la trampa ' + trampa)
print('TODO BIEN')
