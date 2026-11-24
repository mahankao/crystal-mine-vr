"""Create original deterministic stone impacts, a creature roar and loopable tension bed.

Only synthesized oscillators and seeded noise; no third-party audio samples.
Run from any directory. PCM mono 22050 Hz WAV, released with the project.
"""
import math
import random
import struct
import wave
from pathlib import Path

RATE = 22050
OUT = Path(__file__).resolve().parents[1] / "assets" / "audio"
OUT.mkdir(parents=True, exist_ok=True)


def save(name, duration, synth):
    rng = random.Random(783)
    samples = [synth(i / RATE, duration, rng) for i in range(round(duration * RATE))]
    gain = 0.92 / max(1.0, max(abs(s) for s in samples))
    with wave.open(str(OUT / name), "wb") as wav:
        wav.setparams((1, 2, RATE, 0, "NONE", "not compressed"))
        wav.writeframes(b"".join(struct.pack("<h", round(max(-1, min(1, s * gain)) * 32767)) for s in samples))


def step(t, duration, rng):
    attack = min(t * 220, 1)
    thud = math.sin(2 * math.pi * (54 * t + 12 * (1 - math.exp(-9 * t)))) * math.exp(-8 * t)
    crack = rng.uniform(-1, 1) * math.exp(-23 * t)
    rubble = rng.uniform(-1, 1) * math.exp(-6 * t) * (0.3 + 0.7 * math.sin(t * 65) ** 8)
    return attack * (0.8 * thud + 0.5 * crack + 0.3 * rubble) * min(1, (duration-t)*15)


def roar(t, duration, rng):
    envelope = min(1, t * 3) * min(1, (duration - t) * 1.8)
    pitch = 47 * t + 3 * math.sin(t * 2.3)
    voice = sum(math.sin(2 * math.pi * pitch * k) / k for k in range(1, 8))
    return envelope * (0.38 * voice + 0.15 * rng.uniform(-1, 1)) * (0.75 + 0.25 * math.sin(t * 17))


def tension(t, duration, rng):
    # Integer cycle counts over eight seconds ensure a seamless periodic bed.
    phase = 2 * math.pi * t / duration
    pulse = (0.5 + 0.5 * math.cos(phase * 12)) ** 6
    return 0.22 * math.sin(phase * 336) + 0.12 * math.sin(phase * 352) + 0.22 * pulse * math.sin(phase * 448)


save("guardian_step.wav", 0.75, step)
save("guardian_roar.wav", 2.7, roar)
save("guardian_tension.wav", 8, tension)
print("Generated original guardian_step.wav, guardian_roar.wav, guardian_tension.wav")
