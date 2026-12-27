"""Quality control (spec Phase 7).

Automatic checks that flag/reject obviously-bad audio: silence, clipping,
abnormal/short duration, excessive silence, and near-duplicates via an audio
fingerprint. These do NOT guarantee musical quality or copyright clearance — they
are a safety net, and the human pilot review is the real gate. Thresholds are
configurable via env.
"""

from __future__ import annotations

import hashlib
import os
from pathlib import Path
from typing import Any

import librosa
import numpy as np
import soundfile as sf


def _f(env: str, default: float) -> float:
    return float(os.environ.get(env, default))


def fingerprint(path: str | Path, sr: int = 22050) -> str:
    """A compact perceptual-ish fingerprint: quantized mean chroma + MFCC. Equal
    audio → equal hash; similar audio → similar leading hex (for near-dup checks)."""
    y, _sr = librosa.load(str(path), sr=sr, mono=True)
    if y.size == 0:
        return "0" * 64
    chroma = librosa.feature.chroma_cqt(y=y, sr=_sr).mean(axis=1)
    mfcc = librosa.feature.mfcc(y=y, sr=_sr, n_mfcc=13).mean(axis=1)
    vec = np.concatenate([chroma, mfcc])
    q = np.round(vec, 2)
    return hashlib.sha256(q.tobytes()).hexdigest()


def check_audio(path: str | Path, *, expected_min_s: float, expected_max_s: float) -> dict[str, Any]:
    """Run QC on a WAV. Returns {passed, flags, metrics, fingerprint}."""
    src = Path(path)
    flags: list[str] = []
    if not src.is_file() or src.stat().st_size == 0:
        return {"passed": False, "flags": ["corrupted_or_missing"], "metrics": {}, "fingerprint": ""}
    try:
        y, sr = sf.read(str(src), always_2d=True)
    except Exception:
        return {"passed": False, "flags": ["undecodable"], "metrics": {}, "fingerprint": ""}

    mono = y.mean(axis=1).astype(np.float32)
    n = mono.size
    dur_s = n / float(sr) if sr else 0.0
    peak = float(np.max(np.abs(mono))) if n else 0.0
    rms = float(np.sqrt(np.mean(mono ** 2))) if n else 0.0
    clipped_frac = float(np.mean(np.abs(mono) >= 0.999)) if n else 1.0

    # Silence regions: fraction of 50ms windows below a quiet RMS floor.
    win = max(1, int(0.05 * sr))
    quiet = 0
    windows = 0
    for i in range(0, n - win, win):
        windows += 1
        if float(np.sqrt(np.mean(mono[i:i + win] ** 2))) < 0.01:
            quiet += 1
    silence_frac = (quiet / windows) if windows else 1.0

    metrics = {
        "duration_s": round(dur_s, 2), "peak": round(peak, 4),
        "rms": round(rms, 4), "clipped_frac": round(clipped_frac, 4),
        "silence_frac": round(silence_frac, 4), "sample_rate": int(sr),
    }

    if rms < _f("QC_MIN_RMS", 0.01):
        flags.append("silent_or_near_silent")
    if clipped_frac > _f("QC_MAX_CLIP_FRAC", 0.01):
        flags.append("excessive_clipping")
    if dur_s < max(expected_min_s * 0.5, _f("QC_MIN_DURATION_S", 20.0)):
        flags.append("abnormally_short")
    if dur_s < expected_min_s - 5 or dur_s > expected_max_s + 10:
        flags.append("duration_out_of_range")
    if silence_frac > _f("QC_MAX_SILENCE_FRAC", 0.35):
        flags.append("excessive_silence")

    fp = fingerprint(src)
    passed = len(flags) == 0
    return {"passed": passed, "flags": flags, "metrics": metrics, "fingerprint": fp}


def is_near_duplicate(fp: str, existing: list[str], *, prefix_bits: int = 16) -> bool:
    """Flag a near-duplicate if the fingerprint exactly matches, or shares a long
    leading-hex prefix with, an existing fingerprint."""
    if not fp:
        return False
    pref = fp[: prefix_bits // 4]
    return any(e == fp or (e and e[: prefix_bits // 4] == pref) for e in existing)


__all__ = ["check_audio", "fingerprint", "is_near_duplicate"]
