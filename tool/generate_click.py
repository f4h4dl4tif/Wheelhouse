#!/usr/bin/env python3
"""Synthesizes the original click-wheel tick used by Wheelhouse.

A short, damped two-mode resonance with a sub-millisecond noise transient,
modelled loosely on a small plastic detent. Fully procedural: no samples.
Usage: python3 tool/generate_click.py assets/sounds/click.wav
"""
import math, random, struct, sys, wave

RATE = 44100
def synth(duration=0.012):
    random.seed(7)
    n = int(RATE * duration)
    out = []
    for i in range(n):
        t = i / RATE
        transient = (random.random() * 2 - 1) * math.exp(-t * 4200) * 0.55
        body = (math.sin(2 * math.pi * 3150 * t) * 0.45 +
                math.sin(2 * math.pi * 5200 * t) * 0.2) * math.exp(-t * 900)
        out.append(max(-1.0, min(1.0, transient + body)))
    # 1 ms fade-out to avoid a DC click at the tail.
    fade = int(RATE * 0.001)
    for k in range(fade):
        out[-1 - k] *= k / fade
    return out

def main(path):
    samples = synth()
    with wave.open(path, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE)
        w.writeframes(b"".join(struct.pack("<h", int(s * 32767 * 0.8)) for s in samples))

if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "assets/sounds/click.wav")
