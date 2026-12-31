"""Synthesise the two approach/encounter cues that have no recorded source.

Run from any directory with Python 3.12 (stdlib only):
    python godot/assets/audio/prepare_encounter_audio.py

WHY SYNTHESISED. The challenge approach needs a wind ambience and the goose-impact
beat needs a shout. There is no recorded source for either in the repository (the
`YY/` folder holds only the four approved music tracks), and shipping a downloaded
clip would add a file whose licence and provenance could not be audited. Both cues
are therefore generated here from first principles, exactly like the accessibility
earcons in `scripts/a11y_earcons.gd`, so the whole cue set stays reviewable as code.

Outputs (44,100 Hz, stereo, 16-bit signed little-endian PCM):
  * wind_loop.wav   - seamless ~8 s wind bed, played from 1900 m to the goose hit.

`goose_honk.wav` is RETIRED: the goose no longer shouts when the horse wakes her, so
this script no longer produces it and deletes any leftover copy instead.

Both files are written next to their `.import` siblings; run Godot's `--import`
afterwards. This script does NOT launch Godot.
"""

from __future__ import annotations

import math
from pathlib import Path
import random
import struct
import wave

AUDIO_DIR = Path(__file__).resolve().parent
RATE = 44100
CHANNELS = 2

# Import options (Godot's WAV importer enum): 0=Detect, 1=Disabled, 2=Forward.
IMPORT_EDIT_LOOP_FORWARD = 2
IMPORT_EDIT_LOOP_OFF = 0


def _clamp(value: float, low: float, high: float) -> float:
    return low if value < low else (high if value > high else value)


class OnePole:
    """`y += a * (x - y)`; a gentle 6 dB/oct low-pass."""

    def __init__(self) -> None:
        self._y = 0.0

    def step(self, x: float, a: float) -> float:
        self._y += a * (x - self._y)
        return self._y


def _wind_channel(seconds: float, seed: int, gust_phase: float) -> list[float]:
    """One channel of wind: filtered noise with slow, overlapping gusts.

    Built as a sum of a low rumble and a brighter hiss, each amplitude-modulated by
    a DIFFERENT slow LFO so gusts do not pulse in lockstep. That layered, drifting
    movement is what stops filtered noise from reading as a flat tape hiss.
    """
    rng = random.Random(seed)
    count = int(seconds * RATE)
    out: list[float] = []
    rumble = OnePole()
    hiss = OnePole()
    for i in range(count):
        t = i / RATE
        white = rng.uniform(-1.0, 1.0)
        # Slow gust envelopes, deliberately incommensurate periods so the pattern
        # does not repeat audibly inside the loop.
        slow = 0.55 + 0.45 * math.sin(2.0 * math.pi * t / 5.3 + gust_phase)
        fast = 0.70 + 0.30 * math.sin(2.0 * math.pi * t / 1.7 + gust_phase * 1.7)
        low = rumble.step(white, 0.0016) * 6.0
        high = hiss.step(white, 0.070) * 2.4
        out.append((low * slow + high * fast * 0.55) * 0.5)
    return out


def _normalise(samples: list[float], peak: float) -> list[float]:
    current = max((abs(value) for value in samples), default=0.0)
    if current <= 0.0:
        return samples
    scale = peak / current
    return [value * scale for value in samples]


def _crossfade_loop(samples: list[float], fade_seconds: float = 0.75) -> list[float]:
    """Make the buffer loop seamlessly by crossfading its tail into its head.

    Without this the loop point is a step discontinuity, which is audible on every
    repeat as a click. The first `fade` samples are blended with the audio that
    would have followed the end, and the tail is trimmed, so the join is continuous
    in both value and slope.
    """
    fade = int(fade_seconds * RATE)
    if fade * 2 >= len(samples):
        return samples
    head = samples[:fade]
    tail = samples[-fade:]
    blended = [
        tail[i] * (1.0 - i / fade) + head[i] * (i / fade) for i in range(fade)
    ]
    return blended + samples[fade:-fade]


def write_wind() -> tuple[Path, int]:
    seconds = 8.0
    left = _wind_channel(seconds, seed=20261007, gust_phase=0.0)
    # A different seed and LFO phase per channel: identical channels collapse to
    # mono and lose all width, which is the whole point of a wind bed.
    right = _wind_channel(seconds, seed=770231, gust_phase=2.1)
    left = _crossfade_loop(_normalise(left, 0.34))
    right = _crossfade_loop(_normalise(right, 0.34))
    frames = min(len(left), len(right))
    path = AUDIO_DIR / "wind_loop.wav"
    with wave.open(str(path), "wb") as writer:
        writer.setnchannels(CHANNELS)
        writer.setsampwidth(2)
        writer.setframerate(RATE)
        payload = bytearray()
        for i in range(frames):
            payload += struct.pack(
                "<hh",
                int(_clamp(left[i], -1.0, 1.0) * 32767),
                int(_clamp(right[i], -1.0, 1.0) * 32767),
            )
        writer.writeframes(bytes(payload))
    return path, frames


def _goose_honk() -> list[float]:
    """One harsh shout: a buzzy, nasal honk with a fast attack.

    A goose's call is not a pure tone. It is built here from a harmonic stack with
    two emphasised formants (the nasal, throaty character), a fast pitch drop, a
    rasp of noise, and a short bright transient at the onset so it cuts through the
    music that is about to start.
    """
    rng = random.Random(4242)
    duration = 0.62
    count = int(duration * RATE)
    out: list[float] = []
    phase = 0.0
    formant_a = OnePole()
    formant_b = OnePole()
    for i in range(count):
        t = i / RATE
        progress = t / duration
        # Pitch: snaps up at the onset then sags, like a real honk.
        if progress < 0.10:
            base = 330.0 + 150.0 * (progress / 0.10)
        else:
            base = 480.0 - 170.0 * ((progress - 0.10) / 0.90) ** 0.7
        phase += base / RATE
        phase %= 1.0
        # Harmonic stack: strong odd harmonics give the buzzy, reedy quality.
        value = 0.0
        for harmonic, weight in ((1, 1.00), (2, 0.55), (3, 0.70), (4, 0.30),
                                 (5, 0.34), (7, 0.16), (9, 0.10)):
            value += weight * math.sin(2.0 * math.pi * phase * harmonic)
        value /= 3.3
        # Two loose formants shape it into something nasal rather than a sawtooth.
        value = 0.65 * value + 0.45 * formant_a.step(value, 0.33) \
            + 0.30 * formant_b.step(value, 0.10)
        value += rng.uniform(-1.0, 1.0) * 0.16
        # Envelope: 12 ms attack, brief hold, then a quick but not abrupt decay.
        if progress < 0.02:
            env = progress / 0.02
        elif progress < 0.30:
            env = 1.0
        else:
            env = max(0.0, 1.0 - ((progress - 0.30) / 0.70) ** 0.85)
        # A touch of tremolo, the "honk-honk" wobble.
        env *= 0.88 + 0.12 * math.sin(2.0 * math.pi * 18.0 * t)
        out.append(value * env)
    return _normalise(out, 0.86)


def write_honk() -> tuple[Path, int]:
    mono = _goose_honk()
    path = AUDIO_DIR / "goose_honk.wav"
    with wave.open(str(path), "wb") as writer:
        writer.setnchannels(CHANNELS)
        writer.setsampwidth(2)
        writer.setframerate(RATE)
        payload = bytearray()
        for value in mono:
            sample = int(_clamp(value, -1.0, 1.0) * 32767)
            payload += struct.pack("<hh", sample, sample)
        writer.writeframes(bytes(payload))
    return path, len(mono)


def write_import(destination: Path, frames: int, loop: bool) -> None:
    """Write a minimal `.import` that pins ONLY the loop configuration.

    The `path`/`uid` fields Godot fills in are deliberately omitted: the imported
    artefact name is a hash Godot computes itself, and guessing it here produced a
    `.import` pointing at a file that does not exist, which Godot then silently
    rewrote on first import. Letting the engine own those fields keeps this script
    honest about the one thing it actually needs to control (looping).
    """
    resource = f"res://assets/audio/{destination.name}"
    loop_mode = IMPORT_EDIT_LOOP_FORWARD if loop else IMPORT_EDIT_LOOP_OFF
    loop_end = frames if loop else -1
    destination.with_suffix(destination.suffix + ".import").write_text(
        '[remap]\n\nimporter="wav"\ntype="AudioStreamWAV"\n\n'
        f'[deps]\n\nsource_file="{resource}"\n\n[params]\n\n'
        'force/8_bit=false\nforce/mono=false\nforce/max_rate=false\n'
        'force/max_rate_hz=44100\nedit/trim=false\nedit/normalize=false\n'
        f'edit/loop_mode={loop_mode}\nedit/loop_begin=0\nedit/loop_end={loop_end}\n'
        'compress/mode=2\n',
        encoding="utf-8",
    )


def main() -> None:
    wind_path, wind_frames = write_wind()
    write_import(wind_path, wind_frames, loop=True)
    print(f"wind_loop.wav : {wind_frames} frames "
          f"({wind_frames / RATE:.3f} s), forward loop [0,{wind_frames})")
    # goose_honk.wav was retired by request: the goose no longer shouts when the
    # horse wakes her, so this generator must not recreate the asset. Any file left
    # over from an older run is removed here rather than silently resurrected.
    retired = AUDIO_DIR / "goose_honk.wav"
    for stale in (retired, retired.with_suffix(retired.suffix + ".import")):
        if stale.exists():
            stale.unlink()
            print(f"removed retired asset: {stale.name}")


if __name__ == "__main__":
    main()
