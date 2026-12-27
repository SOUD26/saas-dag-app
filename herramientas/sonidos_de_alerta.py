#!/usr/bin/env python3
"""Hace los sonidos de la alerta roja y de la naranja (android/app/src/main/res/raw).

La duración y el ritmo salen de su dueña, `AlertSoundRule` en AlertSound.kt: para cambiarlos se cambia el número allá y
se corre esto. AlertSoundTest falla si los archivos no duran lo que dice la dueña.

Uso, desde la raíz del repositorio (necesita ffmpeg): python3 herramientas/sonidos_de_alerta.py
"""
import array
import math
import pathlib
import re
import subprocess

RAIZ = pathlib.Path(__file__).resolve().parent.parent / "android/app/src/main"
DUENA = (RAIZ / "kotlin/com/saasdag/saas_dag_app/AlertSound.kt").read_text(encoding="utf-8")
HZ = 22050
PICO = 1.42  # lo más alto que llega la suma de las tres ondas del timbre de la roja
# Lo fuerte que sonaba el timbre de la roja de la versión 1685 (LUFS, la medida que imita al oído). El nuevo no puede sonar
# más bajo. AlertVolumeTest lee lo medido, que queda anotado dentro del archivo.
FUERZA_MINIMA = {"alerta_roja": -5.9}


def numero(patron: str) -> list[int]:
    m = re.search(patron, DUENA)
    if not m:
        raise SystemExit(f"No encuentro {patron} en AlertSound.kt")
    return [int(x) for x in m.groups()]


def timbre(t: float) -> float:
    """Timbre digital: tres notas que suben, dos veces por segundo. Lo eligió Isaac entre dos muestras (26 dic 2026)."""
    paso, dura = 0.165, 0.16  # segundos
    n = int(t / paso)
    d = t - n * paso
    if n > 5 or d >= dura:
        return 0.0
    nota = (1175, 1568, 2093)[n % 3]
    v = sum(fuerza * math.sin(2 * math.pi * nota * k * d) * math.exp(-d * 3 * (1 + 0.35 * (k - 1)))
            for k, fuerza in ((1, 1.0), (2, 0.5), (3, 0.3)))
    # Se redondean las puntas para que la nota entera suene fuerte, y no solo su golpe inicial.
    return math.tanh(1.8 * v / PICO) * min(1.0, d / 0.004, (dura - d) / 0.02)


def aviso(t: float) -> float:
    """Tres notas que suben: insiste sin parecer una llamada."""
    nota = (784, 988, 1175)[min(2, int(t / 0.2))]
    return (math.sin(2 * math.pi * nota * t) + 0.3 * math.sin(2 * math.pi * nota * 3 * t)) / 1.35


def fuerza(archivo: pathlib.Path) -> float:
    dicho = subprocess.run(
        ["ffmpeg", "-hide_banner", "-nostats", "-i", str(archivo), "-af", "ebur128=framelog=quiet", "-f", "null", "-"],
        capture_output=True, text=True, check=True).stderr
    return float(re.findall(r"I:\s+(-?[\d.]+) LUFS", dicho)[-1])


def hacer(nombre: str, segundos: int, suena_ms: int, calla_ms: int, onda) -> None:
    ciclo = HZ * (suena_ms + calla_ms) // 1000
    suena = HZ * suena_ms // 1000
    borde = HZ // 100  # 10 ms de entrada y salida: sin ellos se oye un chasquido
    vuelta = array.array("h")
    for i in range(ciclo):
        v = onda(i / HZ) * min(1.0, i / borde, (suena - i) / borde) if i < suena else 0.0
        vuelta.append(int(max(-1.0, min(1.0, v)) * 31000))
    total = HZ * segundos
    pcm = (vuelta * (total // ciclo + 1))[:total]
    destino = RAIZ / f"res/raw/{nombre}.ogg"
    guardar(pcm, destino)
    if nombre in FUERZA_MINIMA:
        medida = fuerza(destino)
        if medida < FUERZA_MINIMA[nombre]:
            raise SystemExit(f"{nombre} suena a {medida} LUFS, más bajo que antes ({FUERZA_MINIMA[nombre]})")
        guardar(pcm, destino, "-metadata", f"FUERZA_LUFS={medida}")
    print(f"{destino.name}: {segundos} s, {destino.stat().st_size // 1024} KB, {fuerza(destino)} LUFS")


def guardar(pcm: array.array, destino: pathlib.Path, *nota: str) -> None:
    subprocess.run(
        ["ffmpeg", "-y", "-loglevel", "error", "-f", "s16le", "-ar", str(HZ), "-ac", "1", "-i", "-",
         "-map_metadata", "-1", *nota, "-fflags", "+bitexact", "-flags:a", "+bitexact", "-c:a", "libvorbis", "-q:a", "3", str(destino)],
        input=pcm.tobytes(), check=True)


if __name__ == "__main__":
    hacer("alerta_roja", *numero(r"RED_SECONDS = (\d+)"), *numero(r"Tone\.RED -> beats\(tone, (\d+), (\d+)\)"), timbre)
    hacer("alerta_naranja", *numero(r"ORANGE_SECONDS = (\d+)"), *numero(r"Tone\.SOS -> beats\(tone, (\d+), (\d+)\)"), aviso)
