"""Audio analysis — reuses the game's ONE deterministic analyzer.

Wraps ``chart_worker.analysis.features.analyze_audio`` (librosa-based tempo/beats/
onsets/downbeats/band energy, offset-corrected) and adds a lightweight key
estimate for the catalog record. Returns the raw AudioAnalysis (for charting) plus
a measured-features dict (spec Phase 5).
"""

from __future__ import annotations

from pathlib import Path
from typing import Any

import librosa
import numpy as np

from chart_worker.analysis.features import analyze_audio

_KEYS = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
# Krumhansl-Schmuckler profiles (normalized at use).
_MAJOR_PROFILE = np.array([6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88])
_MINOR_PROFILE = np.array([6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17])


def estimate_key(path: str | Path, sr: int = 22050) -> str:
    """Estimate musical key via chroma correlation. Best-effort (a key ESTIMATE,
    not ground truth — never presented as certain)."""
    y, _sr = librosa.load(str(path), sr=sr, mono=True)
    if y.size == 0:
        return "C major"
    chroma = librosa.feature.chroma_cqt(y=y, sr=_sr)
    mean = chroma.mean(axis=1)
    if float(mean.sum()) == 0.0:
        return "C major"
    mean = mean / mean.sum()
    best_score, best = -1e9, ("C", "major")
    for i in range(12):
        maj = np.corrcoef(np.roll(_MAJOR_PROFILE, i), mean)[0, 1]
        minr = np.corrcoef(np.roll(_MINOR_PROFILE, i), mean)[0, 1]
        if maj > best_score:
            best_score, best = maj, (_KEYS[i], "major")
        if minr > best_score:
            best_score, best = minr, (_KEYS[i], "minor")
    return f"{best[0]} {best[1]}"


def analyze(path: str | Path) -> tuple[Any, dict[str, Any]]:
    """Return (AudioAnalysis, measured_features_dict)."""
    analysis = analyze_audio(path)
    key = estimate_key(path)
    features = {
        "measured_bpm": float(analysis.tempo_bpm),
        "measured_duration_ms": int(analysis.duration_ms),
        "offset_ms": int(analysis.offset_ms),
        "measured_key": key,
        "onset_count": len(analysis.onset_times_ms),
        "beat_count": len(analysis.beat_times_ms),
        "downbeat_count": len(analysis.downbeat_times_ms),
        "section_count": len(analysis.sections),
        "sample_rate": int(analysis.sample_rate),
    }
    return analysis, features


__all__ = ["analyze", "estimate_key"]
