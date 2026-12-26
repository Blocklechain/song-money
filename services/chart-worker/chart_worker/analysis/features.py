"""librosa-based audio feature extraction (SPEC §6, pipeline state 8).

``analyze_audio`` turns a transcoded audio file into a deterministic
:class:`AudioAnalysis`. It is the only module here that touches librosa; the
chart generator consumes the plain ``AudioAnalysis`` so it stays a pure
function (determinism + testability, SPEC §6/§23).

Determinism: librosa's beat/onset/STFT routines are deterministic for a given
input array and parameters (no RNG), and we pin the sample rate and all frame
parameters here. Any change to these parameters changes generator output and
therefore MUST be accompanied by an ``ALGORITHM_VERSION`` bump (SPEC §6).
"""

from __future__ import annotations

import logging
import math
from pathlib import Path

import librosa
import numpy as np

from .model import BAND_GRID_MS, AudioAnalysis, Section

log = logging.getLogger("chart_worker.analysis")

# --- Fixed analysis parameters (part of the algorithm identity) --------------
ANALYSIS_SAMPLE_RATE = 22_050
STFT_N_FFT = 2_048
STFT_HOP = 512
RMS_FRAME = 2_048
RMS_HOP = 512
# Silence gate: fraction of peak RMS below which audio counts as leading silence.
SILENCE_PEAK_FRACTION = 0.04
# Spectral band edges (Hz).
BASS_MAX_HZ = 250.0
MID_MAX_HZ = 2_000.0
# Section sizing: group this many beats (≈ 2 bars of 4/4) per coarse section.
BEATS_PER_SECTION = 8
# Float precision for all normalized values (stable serialization).
_ROUND = 6


class AudioAnalysisError(ValueError):
    """Raised when an audio file cannot be analyzed into a valid result."""


def analyze_audio(
    path: str | Path,
    *,
    sample_rate: int = ANALYSIS_SAMPLE_RATE,
) -> AudioAnalysis:
    """Analyze a transcoded audio file into a deterministic feature set.

    Args:
        path: path to a decodable audio file (the pipeline's transcoded master).
        sample_rate: analysis sample rate; pinned by default. Part of the
            algorithm identity — do not vary in production without a version bump.

    Raises:
        AudioAnalysisError: missing/empty/too-short/undecodable audio.
    """
    src = Path(path)
    if not src.is_file():
        raise AudioAnalysisError(f"audio file not found: {src}")

    try:
        y, sr = librosa.load(str(src), sr=sample_rate, mono=True)
    except Exception as exc:  # librosa/soundfile/audioread decode failure
        raise AudioAnalysisError(f"could not decode audio: {src} ({exc})") from exc

    if y is None or y.size == 0:
        raise AudioAnalysisError(f"audio file decoded to empty signal: {src}")

    duration_s = float(y.size) / float(sr)
    duration_ms = int(round(duration_s * 1000.0))
    if duration_ms < 1:
        raise AudioAnalysisError(f"audio too short to analyze: {duration_ms}ms")

    # --- Leading silence (-> Chart.offset_ms) --------------------------------
    offset_ms = _leading_silence_ms(y, sr)
    # Clamp so offset never exceeds the clip (degenerate near-silent inputs).
    offset_ms = max(0, min(offset_ms, max(0, duration_ms - 1)))

    # --- Onset envelope, tempo, beats ----------------------------------------
    onset_env = librosa.onset.onset_strength(y=y, sr=sr, hop_length=STFT_HOP)
    tempo_raw, beat_frames = librosa.beat.beat_track(
        onset_envelope=onset_env, sr=sr, hop_length=STFT_HOP
    )
    tempo_bpm = float(np.atleast_1d(tempo_raw)[0])
    if not math.isfinite(tempo_bpm) or tempo_bpm <= 0.0:
        # Fall back to a sane default so sizing never divides by zero. Silent /
        # beatless inputs legitimately have no tempo.
        tempo_bpm = 120.0

    beat_times_s = librosa.frames_to_time(beat_frames, sr=sr, hop_length=STFT_HOP)
    beat_env_vals = _sample_envelope_at(onset_env, beat_frames)
    env_peak = float(onset_env.max()) if onset_env.size else 0.0

    # --- Onsets + transient strength -----------------------------------------
    onset_frames = librosa.onset.onset_detect(
        onset_envelope=onset_env, sr=sr, hop_length=STFT_HOP, backtrack=False
    )
    onset_times_s = librosa.frames_to_time(onset_frames, sr=sr, hop_length=STFT_HOP)
    onset_env_vals = _sample_envelope_at(onset_env, onset_frames)

    # --- Spectral band envelopes on a fixed grid -----------------------------
    band_times_ms, bass, mid, treble = _band_envelopes(y, sr, duration_ms, offset_ms)

    # --- Offset-correct event times, normalize strengths, sort ---------------
    beat_times_ms, beat_strengths = _corrected_events(
        beat_times_s, beat_env_vals, offset_ms, duration_ms, env_peak
    )
    onset_times_ms, onset_strengths = _corrected_events(
        onset_times_s, onset_env_vals, offset_ms, duration_ms, env_peak
    )
    downbeat_times_ms = _estimate_downbeats(beat_times_ms, beat_strengths)

    sections = _sections(beat_times_ms, beat_strengths, duration_ms, offset_ms)

    analysis = AudioAnalysis(
        duration_ms=duration_ms,
        offset_ms=offset_ms,
        sample_rate=int(sr),
        tempo_bpm=round(tempo_bpm, _ROUND),
        beat_times_ms=beat_times_ms,
        beat_strengths=beat_strengths,
        downbeat_times_ms=downbeat_times_ms,
        onset_times_ms=onset_times_ms,
        onset_strengths=onset_strengths,
        sections=sections,
        band_times_ms=band_times_ms,
        bass_energy=bass,
        mid_energy=mid,
        treble_energy=treble,
    )
    log.info(
        "audio_analyzed",
        extra={
            "duration_ms": duration_ms,
            "offset_ms": offset_ms,
            "tempo_bpm": round(tempo_bpm, 2),
            "beats": len(beat_times_ms),
            "downbeats": len(downbeat_times_ms),
            "onsets": len(onset_times_ms),
            "sections": len(sections),
        },
    )
    return analysis


# --- helpers -----------------------------------------------------------------


def _leading_silence_ms(y: np.ndarray, sr: int) -> int:
    """First time (ms) the signal rises above a fraction of its peak RMS."""
    rms = librosa.feature.rms(y=y, frame_length=RMS_FRAME, hop_length=RMS_HOP)[0]
    if rms.size == 0:
        return 0
    peak = float(rms.max())
    if peak <= 0.0:
        return 0
    threshold = peak * SILENCE_PEAK_FRACTION
    above = np.flatnonzero(rms > threshold)
    if above.size == 0:
        return 0
    first_frame = int(above[0])
    t_s = float(librosa.frames_to_time(first_frame, sr=sr, hop_length=RMS_HOP))
    return max(0, int(round(t_s * 1000.0)))


def _sample_envelope_at(env: np.ndarray, frames: np.ndarray) -> np.ndarray:
    """Envelope values at the given frame indices (clamped to range)."""
    if env.size == 0 or frames.size == 0:
        return np.zeros(frames.size, dtype=float)
    idx = np.clip(frames.astype(int), 0, env.size - 1)
    return env[idx]


def _corrected_events(
    times_s: np.ndarray,
    strengths: np.ndarray,
    offset_ms: int,
    duration_ms: int,
    env_peak: float,
) -> tuple[tuple[int, ...], tuple[float, ...]]:
    """Offset-correct times to ms, normalize strengths 0..1, drop OOB, sort.

    A note/beat time is measured from the offset-corrected audio start
    (SPEC/CHART_FORMAT: ``t_ms`` is "from the start of offset-corrected audio").
    """
    if times_s.size == 0:
        return (), ()
    times_ms = np.round(times_s * 1000.0).astype(int) - int(offset_ms)
    norm = (
        np.clip(strengths / env_peak, 0.0, 1.0)
        if env_peak > 0.0
        else np.zeros(strengths.size, dtype=float)
    )
    pairs: list[tuple[int, float]] = []
    for t, s in zip(times_ms.tolist(), norm.tolist(), strict=True):
        if t < 0 or t > duration_ms:
            continue
        pairs.append((int(t), round(float(s), _ROUND)))
    pairs.sort(key=lambda p: p[0])
    if not pairs:
        return (), ()
    out_t, out_s = zip(*pairs, strict=True)
    return tuple(out_t), tuple(out_s)


def _estimate_downbeats(
    beat_times_ms: tuple[int, ...],
    beat_strengths: tuple[float, ...],
) -> tuple[int, ...]:
    """Estimate 4/4 downbeats: pick the beat phase with the most accent energy.

    librosa has no built-in downbeat tracker; assuming common 4/4 time, we
    choose the phase ``p`` in 0..3 whose beats ``[p::4]`` carry the most onset
    strength, then take those as downbeats. Deterministic.
    """
    n = len(beat_times_ms)
    if n == 0:
        return ()
    if n < 4:
        # Too few beats to infer a phase; treat each beat as an anchor.
        return beat_times_ms
    best_phase = 0
    best_score = -1.0
    for phase in range(4):
        score = float(sum(beat_strengths[phase::4]))
        if score > best_score:
            best_score = score
            best_phase = phase
    return tuple(beat_times_ms[best_phase::4])


def _sections(
    beat_times_ms: tuple[int, ...],
    beat_strengths: tuple[float, ...],
    duration_ms: int,
    offset_ms: int,
) -> tuple[Section, ...]:
    """Coarse sections: groups of ``BEATS_PER_SECTION`` beats tagged by energy.

    Falls back to equal-time windows when there is no usable beat grid.
    ``energy`` is the mean onset strength over the section, normalized 0..1.
    """
    content_start = 0  # beat/onset times are already offset-corrected
    content_end = max(1, duration_ms - offset_ms)

    if len(beat_times_ms) >= BEATS_PER_SECTION:
        raw: list[tuple[int, int, float]] = []
        for start in range(0, len(beat_times_ms), BEATS_PER_SECTION):
            group_times = beat_times_ms[start : start + BEATS_PER_SECTION]
            group_str = beat_strengths[start : start + BEATS_PER_SECTION]
            if not group_times:
                continue
            s_ms = group_times[0]
            energy = float(sum(group_str) / len(group_str))
            raw.append((s_ms, s_ms, energy))
        if raw:
            return _finalize_sections(raw, content_end)

    # Fallback: four equal-time windows with flat energy.
    n = 4
    win = max(1, content_end // n)
    raw = [(i * win, i * win, 0.5) for i in range(n)]
    return _finalize_sections(raw, content_end)


def _finalize_sections(
    raw: list[tuple[int, int, float]],
    content_end: int,
) -> tuple[Section, ...]:
    """Close section boundaries so they tile ``[0, content_end]`` and clamp energy."""
    out: list[Section] = []
    for i, (start_ms, _, energy) in enumerate(raw):
        s = max(0, start_ms) if i > 0 else 0
        end = raw[i + 1][0] if i + 1 < len(raw) else content_end
        end = max(s, min(end, content_end))
        out.append(
            Section(
                index=i,
                start_ms=s,
                end_ms=end,
                energy=round(max(0.0, min(1.0, energy)), _ROUND),
            )
        )
    return tuple(out)


def _band_envelopes(
    y: np.ndarray,
    sr: int,
    duration_ms: int,
    offset_ms: int,
) -> tuple[tuple[int, ...], tuple[float, ...], tuple[float, ...], tuple[float, ...]]:
    """Coarse bass/mid/treble energy on a fixed ``BAND_GRID_MS`` grid (0..1).

    Times are offset-corrected to match note times. Each band is normalized by
    its own peak so lane mapping compares relative brightness, not absolute level.
    """
    stft = np.abs(librosa.stft(y, n_fft=STFT_N_FFT, hop_length=STFT_HOP))
    freqs = librosa.fft_frequencies(sr=sr, n_fft=STFT_N_FFT)
    frame_times_s = librosa.frames_to_time(
        np.arange(stft.shape[1]), sr=sr, hop_length=STFT_HOP
    )

    bass_bins = freqs < BASS_MAX_HZ
    mid_bins = (freqs >= BASS_MAX_HZ) & (freqs < MID_MAX_HZ)
    treble_bins = freqs >= MID_MAX_HZ

    bass_env = stft[bass_bins, :].sum(axis=0) if bass_bins.any() else np.zeros(stft.shape[1])
    mid_env = stft[mid_bins, :].sum(axis=0) if mid_bins.any() else np.zeros(stft.shape[1])
    treble_env = (
        stft[treble_bins, :].sum(axis=0) if treble_bins.any() else np.zeros(stft.shape[1])
    )

    content_end = max(1, duration_ms - offset_ms)
    grid_ms = np.arange(0, content_end + BAND_GRID_MS, BAND_GRID_MS, dtype=int)
    frame_times_ms = frame_times_s * 1000.0 - float(offset_ms)

    def resample(env: np.ndarray) -> tuple[float, ...]:
        if env.size == 0:
            return tuple(0.0 for _ in grid_ms)
        peak = float(env.max())
        norm = env / peak if peak > 0.0 else np.zeros_like(env)
        sampled = np.interp(grid_ms.astype(float), frame_times_ms, norm, left=0.0, right=0.0)
        return tuple(round(float(v), _ROUND) for v in np.clip(sampled, 0.0, 1.0))

    return (
        tuple(int(v) for v in grid_ms.tolist()),
        resample(bass_env),
        resample(mid_env),
        resample(treble_env),
    )


__all__ = ["analyze_audio", "AudioAnalysisError", "ANALYSIS_SAMPLE_RATE"]
