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


def numero(patron: str) -> list[int]:
    m = re.search(patron, DUENA)
    if not m:
        raise SystemExit(f"No encuentro {patron} en AlertSound.kt")
    return [int(x) for x in m.groups()]


def timbre(t: float) -> float:
    """Teléfono que timbra: dos notas agudas que se alternan 20 veces por segundo."""
    nota = 1050 if int(t * 40) % 2 else 1320
    return math.sin(2 * math.pi * nota * t) + 0.35 * math.sin(2 * math.pi * nota * 2 * t)


def aviso(t: float) -> float:
    """Tres notas que suben: insiste sin parecer una llamada."""
    nota = (784, 988, 1175)[min(2, int(t / 0.2))]
    return math.sin(2 * math.pi * nota * t) + 0.3 * math.sin(2 * math.pi * nota * 3 * t)


def hacer(nombre: str, segundos: int, suena_ms: int, calla_ms: int, onda) -> None:
    ciclo = HZ * (suena_ms + calla_ms) // 1000
    suena = HZ * suena_ms // 1000
    borde = HZ // 100  # 10 ms de entrada y salida: sin ellos se oye un chasquido
    vuelta = array.array("h")
    for i in range(ciclo):
        v = onda(i / HZ) / 1.35 * min(1.0, i / borde, (suena - i) / borde) if i < suena else 0.0
        vuelta.append(int(max(-1.0, min(1.0, v)) * 31000))
    total = HZ * segundos
    pcm = (vuelta * (total // ciclo + 1))[:total]
    destino = RAIZ / f"res/raw/{nombre}.ogg"
    subprocess.run(
        ["ffmpeg", "-y", "-loglevel", "error", "-f", "s16le", "-ar", str(HZ), "-ac", "1", "-i", "-",
         "-map_metadata", "-1", "-fflags", "+bitexact", "-flags:a", "+bitexact", "-c:a", "libvorbis", "-q:a", "3", str(destino)],
        input=pcm.tobytes(), check=True)
    print(f"{destino.name}: {segundos} s, {destino.stat().st_size // 1024} KB")


if __name__ == "__main__":
    hacer("alerta_roja", *numero(r"RED_SECONDS = (\d+)"), *numero(r"Tone\.RED -> beats\(tone, (\d+), (\d+)\)"), timbre)
    hacer("alerta_naranja", *numero(r"ORANGE_SECONDS = (\d+)"), *numero(r"Tone\.SOS -> beats\(tone, (\d+), (\d+)\)"), aviso)
