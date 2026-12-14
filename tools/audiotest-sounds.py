#!/usr/bin/env python3
"""Writes the tones /audiotest plays into sounds/audiotest/ (16-bit PCM mono WAV, 22050 Hz; git-ignored).

    tools/audiotest-sounds.py        (make audiotest-sounds)
"""
import math
import os
import struct
import wave

RATE = 22050
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "sounds", "audiotest")
# name: (frequency in Hz, seconds)
TONES = {
    "ding": (880, 0.35),
    "tone2": (440, 2),
    "tone10": (392, 10),
    "tone30": (330, 30),
    "tone60": (262, 60),
    "line1": (523, 2),
    "line2": (659, 2),
}


def write(name, freq, seconds):
    n = int(RATE * seconds)
    edge = int(RATE * 0.02)  # 20 ms fade in and out, so no click
    frames = bytearray()
    for i in range(n):
        k = min(1.0, i / edge, (n - 1 - i) / edge)
        frames += struct.pack("<h", int(0.25 * k * 32767 * math.sin(2 * math.pi * freq * i / RATE)))
    with wave.open(os.path.join(OUT, name + ".wav"), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(bytes(frames))


os.makedirs(OUT, exist_ok=True)
for name, (freq, seconds) in TONES.items():
    write(name, freq, seconds)
print(f"wrote {len(TONES)} tones to {os.path.normpath(OUT)}")
