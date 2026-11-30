#!/usr/bin/env python3
"""Render the original After Hours demo. Optional authoring tools: eSpeak NG + FFmpeg.
The shipped recording runs without either program. No samples or downloaded assets are used.
"""
from array import array
from math import sin, cos, pi, exp, tanh
from pathlib import Path
import random
import subprocess
import tempfile
import wave
import xml.etree.ElementTree as ET

RATE = 22050
BEAT = 0.625
BARS = 16
ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "Resources" / "Demo"
NOTE = lambda midi: 440 * 2 ** ((midi - 69) / 12)

# Each entry specifies a bar, a pickup in beats, a lyric and the note lengths in beats.
LINES = [
    (0, 0.1, "Hello night radio.", [0.95, 1.0, 1.8]),
    (1, 0.0, "Can you hear me?", [0.65, 0.55, 1.05, 1.35]),
    (2, 0.0, "Through the static", [1.15, 0.5, 2.15]),
    (3, 0.0, "I hear you.", [0.65, 1.4, 1.6]),
    (4, 0.0, "Meet me by the station.", [0.85, 0.55, 0.55, 0.4, 1.5]),
    (5, 0.0, "Follow the amber light.", [1.0, 0.45, 1.05, 1.3]),
    (6, 0.0, "Call when the rain falls.", [0.75, 0.6, 0.4, 0.95, 1.0]),
    (7, 0.0, "I will stay.", [0.6, 0.8, 2.2]),
    (8, 0.0, "After hours", [1.55, 2.05]),
    (9, 0.0, "we glow in stereo.", [0.55, 1.3, 0.55, 1.55]),
    (10, 0.0, "Every street hums", [1.0, 1.25, 1.55]),
    (11, 0.0, "our secret song.", [0.8, 1.2, 1.85]),
    (12, 0.0, "Are you still there?", [0.55, 0.6, 1.0, 1.6]),
    (13, 0.0, "Under the skyline.", [1.05, 0.55, 2.0]),
    (14, 0.0, "Keep this frequency", [0.95, 0.7, 2.1]),
    (15, 0.0, "close to home.", [1.05, 0.55, 1.95]),
]


def render():
    OUT.mkdir(parents=True, exist_ok=True)
    size = round(RATE * BEAT * 4 * BARS)
    left = array("f", [0]) * size
    right = array("f", [0]) * size
    rng = random.Random(841)
    temp = tempfile.TemporaryDirectory()
    scratch = Path(temp.name)

    def mix(at, length, synth, pan=0.5):
        start = round(at * RATE)
        gain_l, gain_r = cos(pan * pi / 2), sin(pan * pi / 2)
        for j in range(max(0, min(size - start, round(length * RATE)))):
            value = synth(j / RATE)
            left[start + j] += gain_l * value
            right[start + j] += gain_r * value

    for bar in range(BARS):
        chord = [(50, 53, 57, 60, 64), (46, 53, 57, 60, 65),
                 (48, 52, 55, 59, 62), (45, 52, 55, 59, 64)][bar % 4]
        start = bar * 4 * BEAT
        for i, midi in enumerate(chord):
            f = NOTE(midi)
            def pad(t):
                envelope = min(1, t / 0.12, max(0, (2.55 - t) / 0.28))
                return 0.047 * envelope * (sin(2 * pi * f * t) + 0.30 * sin(2 * pi * f * 1.003 * t))
            mix(start, 2.55, pad, 0.16 + (i % 3) * 0.34)
        for eighth in range(8):
            offset = eighth * BEAT / 2 + (0.016 if eighth % 2 else 0)
            at = start + offset
            if eighth in [0, 4, 7]:
                mix(at, 0.28, lambda t: 0.52 * exp(-17 * t) * sin(2 * pi * (44 * t + 4.5 * (1 - exp(-38 * t)))))
            if eighth in [2, 6]:
                mix(at, 0.16, lambda t: 0.18 * exp(-26 * t) * rng.uniform(-1, 1) + 0.15 * exp(-34*t)*sin(2*pi*169*t))
            last = [0]
            def hat(t):
                noise = rng.uniform(-1, 1)
                high = noise - last[0]
                last[0] = noise
                return 0.087 * exp(-t * (75 if eighth % 2 else 130)) * high
            mix(at, 0.08, hat, 0.61)
            if eighth in [0, 3, 4, 6]:
                f = NOTE(chord[0] - 12 + (7 if eighth == 6 else 0))
                mix(at, 0.35, lambda t: min(1, t/0.009)*exp(-8*t)*(0.29*sin(2*pi*f*t) + 0.065*sin(4*pi*f*t)))
            if bar >= 4 and eighth % 2:
                f = NOTE(chord[(bar + eighth) % 5] + 12)
                def bell(t):
                    return min(1, t/0.01)*0.09*exp(-9*t)*sin(2*pi*f*t + 1.35*exp(-11*t)*sin(2*pi*f*2*t))
                mix(at, 0.5, bell, 0.21 if eighth % 4 == 1 else 0.8)

    tt = ET.Element("tt", {"xmlns": "http://www.w3.org/ns/ttml", "xml:lang": "en"})
    div = ET.SubElement(ET.SubElement(tt, "body"), "div")
    for bar, pickup, line, lengths in LINES:
        words = line.split()
        assert len(words) == len(lengths)
        p = ET.SubElement(div, "p")
        beat = bar * 4 + pickup
        for i, (word, count) in enumerate(zip(words, lengths)):
            start, length = BEAT * beat, BEAT * count
            span = ET.SubElement(p, "span", {"begin": f"{start:.4f}s", "end": f"{start+length:.4f}s"})
            span.text = word
            if i + 1 < len(words):
                span.tail = " "
            wav = scratch / "voice.wav"
            subprocess.run(["espeak", "-v", "en-us", "-p", str(35 + [4, 7, 0, 3][(bar+i)%4]),
                            "-s", "132", "-z", "-w", str(wav), word.strip(".,?!")], check=True)
            with wave.open(str(wav), "rb") as inp:
                assert inp.getframerate() == RATE and inp.getsampwidth() == 2
                samples = array("h", inp.readframes(inp.getnframes()))
            while samples and abs(samples[-1]) < 55:
                samples.pop()
            onset = next((j for j, x in enumerate(samples) if abs(x) > 80), 0)
            samples = samples[max(0, onset - 20):]
            playback_length = min(length*0.95, max(length*0.67, len(samples)/RATE))
            speed = len(samples) / max(1, playback_length * RATE)
            previous = 0
            voice = array("f")
            for j in range(round(playback_length * RATE)):
                k = min(len(samples)-1, int(j*speed))
                sample = samples[k] / 32768 if samples else 0
                # A close-miked radio envelope with a quiet, short stereo echo.
                previous = 0.80 * previous + 0.20 * sample
                voice.append(tanh((sample - 0.58 * previous) * 2.7) * 0.36 *
                             min(1, j/35, (playback_length * RATE-j)/140))
            for delay, level, pan in [(0, 1, .5), (.111, .17, .81), (.224, .085, .24)]:
                mix(start + delay, len(voice)/RATE, lambda t: voice[min(len(voice)-1, round(t*RATE))] * level, pan)
            beat += count
    ET.ElementTree(tt).write(OUT / "after-hours.ttml", encoding="utf-8", xml_declaration=True)
    pcm = array("h")
    for i in range(size):
        fade = min(1, i / (RATE*.018), (size-i)/(RATE*.22))
        pcm.extend(round(28000 * tanh(v * 1.5) * fade) for v in (left[i], right[i]))
    raw = scratch / "master.wav"
    with wave.open(str(raw), "wb") as out:
        out.setparams((2, 2, RATE, len(pcm)//2, "NONE", "not compressed"))
        out.writeframes(pcm.tobytes())
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", str(raw), "-c:a", "aac", "-b:a", "128k",
                    "-metadata", "title=After Hours", "-metadata", "artist=Cadence Studio",
                    "-metadata", "album=Night Transmissions", "-movflags", "+faststart",
                    str(OUT / "after-hours.m4a")], check=True)
    temp.cleanup()

if __name__ == "__main__":
    render()
