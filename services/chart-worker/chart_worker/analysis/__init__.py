"""Audio analysis (SPEC §6, pipeline state 8).

librosa-based extraction of tempo, beat grid, onsets + transient strength,
coarse spectral-band energy, duration, leading-silence offset, and coarse
structural sections — as a plain, deterministic :class:`AudioAnalysis` the
chart-generation layer consumes.
"""

from __future__ import annotations

from .features import ANALYSIS_SAMPLE_RATE, AudioAnalysisError, analyze_audio
from .model import BAND_GRID_MS, AudioAnalysis, Section

__all__ = [
    "analyze_audio",
    "AudioAnalysis",
    "AudioAnalysisError",
    "Section",
    "ANALYSIS_SAMPLE_RATE",
    "BAND_GRID_MS",
]
