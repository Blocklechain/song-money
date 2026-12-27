"""Deterministic procedural-synth backend — the OFFLINE engine.

This is NOT a music model. It synthesizes a real, rhythmically-structured
instrumental WAV from pure math (drums + bassline + a melodic hook, arranged with
an intro/build/main/outro) so the ENTIRE pipeline — analysis, charting, QC,
encoding, upload, assignment — runs and is testable end-to-end with no heavy model
and no network. Output is deterministic from the spec's seed.

It makes no claim to musical quality; it exists so the factory is verifiable
without ACE-Step. Swap in the ACE-Step backend for real catalog audio.
"""

from __future__ import annotations

from pathlib import Path

import numpy as np
import soundfile as sf

from ..generation.spec import TrackSpec
from .base import MusicBackend

SR = 44100
_NOTE_SEMITONE = {"C": 0, "C#": 1, "D": 2, "D#": 3, "E": 4, "F": 5,
                  "F#": 6, "G": 7, "G#": 8, "A": 9, "A#": 10, "B": 11}
_MAJOR = (0, 2, 4, 5, 7, 9, 11)
_MINOR = (0, 2, 3, 5, 7, 8, 10)


def _midi_hz(midi: float) -> float:
    return 440.0 * (2.0 ** ((midi - 69) / 12.0))


def _parse_key(key: str) -> tuple[int, tuple[int, ...]]:
    parts = key.split()
    root = _NOTE_SEMITONE.get(parts[0], 0)
    scale = _MINOR if (len(parts) > 1 and parts[1].lower().startswith("min")) else _MAJOR
    return root, scale


def _env(n: int, attack: int, decay: int) -> np.ndarray:
    e = np.ones(n, dtype=np.float32)
    a = min(attack, n)
    d = min(decay, n)
    if a:
        e[:a] = np.linspace(0.0, 1.0, a, dtype=np.float32)
    if d:
        e[-d:] *= np.linspace(1.0, 0.0, d, dtype=np.float32)
    return e


def _place(buf: np.ndarray, at: int, sig: np.ndarray) -> None:
    end = min(at + sig.size, buf.size)
    if end > at:
        buf[at:end] += sig[: end - at]


class FallbackBackend(MusicBackend):
    name = "fallback-procedural"
    version = "1.0.0"

    def load(self) -> None:  # nothing to load
        return

    def unload(self) -> None:
        return

    def generate(self, spec: TrackSpec, out_path: Path) -> Path:
        rng = np.random.default_rng(spec.seed & 0xFFFFFFFF)
        bpm = max(40, int(spec.target_bpm))
        total = int(spec.duration_s * SR)
        beat = 60.0 / bpm
        beat_n = int(beat * SR)
        eighth_n = beat_n // 2
        buf = np.zeros(total, dtype=np.float32)

        root, scale = _parse_key(spec.musical_key)
        bass_root = 36 + root            # low octave
        lead_notes = [60 + root + s for s in scale]  # one octave of the scale

        n_beats = int(total / beat_n)
        # Arrangement phases: intro (drums+bass), build (+arp lighter), main (all),
        # outro (fade). Keeps clean start/end + energy change (spec Phase 1).
        intro_end = max(4, n_beats // 8)
        outro_start = n_beats - max(4, n_beats // 8)

        for b in range(n_beats):
            t0 = b * beat_n
            phase_main = intro_end <= b < outro_start
            phase_build = b < intro_end
            # Kick every beat.
            k = int(0.06 * SR)
            tt = np.arange(k) / SR
            kick = (np.sin(2 * np.pi * 55 * tt) * np.exp(-tt * 32)).astype(np.float32)
            _place(buf, t0, kick * 0.9)
            # Snare on beats 2 & 4.
            if b % 4 in (1, 3):
                s = int(0.08 * SR)
                noise = rng.standard_normal(s).astype(np.float32)
                snare = noise * _env(s, 2, s) * np.exp(-np.arange(s) / SR * 18)
                _place(buf, t0, snare * 0.4)
            # Hi-hats on eighths (present from the build onward).
            if not phase_build or b % 2 == 0:
                for e in (0, 1):
                    h = int(0.03 * SR)
                    hn = rng.standard_normal(h).astype(np.float32)
                    hat = hn * np.exp(-np.arange(h) / SR * 80)
                    _place(buf, t0 + e * eighth_n, hat * 0.18)
            # Bass note per beat (root / fifth walk).
            deg = scale[(b % len(scale))]
            bass_midi = bass_root + (deg if phase_main else 0)
            bn = beat_n
            bt = np.arange(bn) / SR
            bass = np.sin(2 * np.pi * _midi_hz(bass_midi) * bt).astype(np.float32)
            bass *= _env(bn, int(0.01 * SR), int(0.05 * SR))
            _place(buf, t0, bass * 0.3)
            # Melodic hook: arpeggiate the scale on eighths during build+main.
            if not (b < 2 or b >= outro_start):
                for e in range(2):
                    note = lead_notes[int(rng.integers(0, len(lead_notes)))]
                    ln = eighth_n
                    lt = np.arange(ln) / SR
                    # Two detuned saw-ish partials for a brighter lead.
                    lead = (np.sin(2 * np.pi * _midi_hz(note) * lt)
                            + 0.5 * np.sin(2 * np.pi * _midi_hz(note + 12) * lt)).astype(np.float32)
                    lead *= _env(ln, int(0.004 * SR), int(0.04 * SR))
                    amp = 0.22 if phase_main else 0.14
                    _place(buf, t0 + e * eighth_n, lead * amp)

        # Global fade in/out for a clean start/end (minimal silence).
        fade = int(0.15 * SR)
        buf[:fade] *= np.linspace(0.0, 1.0, fade, dtype=np.float32)
        buf[-fade:] *= np.linspace(1.0, 0.0, fade, dtype=np.float32)

        # Normalize to a safe peak (headroom; QC checks clipping).
        peak = float(np.max(np.abs(buf))) or 1.0
        buf = (buf / peak) * 0.89
        stereo = np.stack([buf, buf], axis=1)

        out_path.parent.mkdir(parents=True, exist_ok=True)
        sf.write(str(out_path), stereo, SR, subtype="PCM_16")
        return out_path
