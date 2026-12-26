"""Synthesized audio fixtures for chart-worker tests (SPEC §23).

Original, deterministic click/tone tracks generated with numpy and written as
WAV via soundfile — no third-party or copyrighted audio. SPEC §23 explicitly
permits synthesized fixtures.
"""

from __future__ import annotations

import os
import subprocess
from pathlib import Path

import numpy as np
import soundfile as sf

FIXTURE_SR = 22_050


def synth_click_track(
    path: str | Path,
    *,
    bpm: float = 120.0,
    duration_s: float = 12.0,
    leading_silence_s: float = 0.3,
    sr: int = FIXTURE_SR,
    seed: int = 1234,
) -> Path:
    """Write a deterministic click track: periodic percussive bursts on a grid.

    A short decaying 1 kHz burst on every beat over a quiet 110 Hz pad, preceded
    by leading silence so tests can exercise offset detection. Fully determined
    by the arguments (fixed seed), so the same call always yields the same file
    and therefore the same analysis + charts.
    """
    out = Path(path)
    rng = np.random.default_rng(seed)
    n = int(round(duration_s * sr))
    t = np.arange(n) / sr
    signal = 0.03 * np.sin(2 * np.pi * 110.0 * t)  # quiet background pad

    beat_period_s = 60.0 / bpm
    burst_len = int(round(0.06 * sr))
    env = np.exp(-np.linspace(0, 8, burst_len))
    burst_t = np.arange(burst_len) / sr
    burst = (0.6 * np.sin(2 * np.pi * 1000.0 * burst_t) * env).astype(np.float64)

    beat = 0
    while True:
        start = leading_silence_s + beat * beat_period_s
        start_idx = int(round(start * sr))
        if start_idx >= n:
            break
        end_idx = min(n, start_idx + burst_len)
        signal[start_idx:end_idx] += burst[: end_idx - start_idx]
        beat += 1

    # A touch of very low deterministic noise keeps the STFT non-degenerate.
    signal += 0.0005 * (rng.standard_normal(n))
    # Enforce true leading silence so offset detection has something to find
    # (the pad + noise otherwise fill the lead-in).
    silence_idx = int(round(leading_silence_s * sr))
    signal[:silence_idx] = 0.0
    signal = np.clip(signal, -1.0, 1.0).astype(np.float32)
    sf.write(str(out), signal, sr, subtype="PCM_16")
    return out


def synth_click_track_ffmpeg(path: str | Path, *, duration_s: float = 12.0) -> Path:
    """Alternative fixture generated via ffmpeg's click source (if available).

    Used only where a test specifically wants the ffmpeg path; returns the
    written file. Raises if ffmpeg is unavailable so the caller can skip.
    """
    out = Path(path)
    ffmpeg = os.environ.get("FFMPEG_PATH", "ffmpeg")
    cmd = [
        ffmpeg,
        "-hide_banner",
        "-loglevel",
        "error",
        "-y",
        "-f",
        "lavfi",
        "-i",
        f"sine=frequency=1000:beep_factor=2:duration={duration_s}:sample_rate={FIXTURE_SR}",
        str(out),
    ]
    subprocess.run(cmd, check=True)
    return out
