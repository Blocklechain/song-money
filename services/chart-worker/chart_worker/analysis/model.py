"""Audio-analysis result model (SPEC §6).

The output of ``analyze_audio`` — the single, deterministic feature set the
chart-generation layer consumes. Deliberately decoupled from any audio library
so the generator is pure and unit-testable without librosa/ffmpeg: generation
takes an ``AudioAnalysis`` in and emits charts out.

All times are integer milliseconds and all strengths/energies are floats in
``[0, 1]`` (normalized), rounded to a stable precision so the structure
serializes identically across runs. Frozen pydantic models give runtime
validation for free.
"""

from __future__ import annotations

from pydantic import BaseModel, ConfigDict, Field, model_validator

# Grid resolution (ms) of the coarse spectral-band envelopes. Lane assignment
# and the Phase-5 visualizer data model both sample this grid (SPEC §7).
BAND_GRID_MS = 50


class Section(BaseModel):
    """A coarse structural section of the track (SPEC §6: sections where practical).

    Sections are contiguous, ordered, non-overlapping, and cover ``[0, duration]``.
    ``energy`` (0..1) lets the generator make quiet passages breathe and loud
    passages busier, so charts feel intentionally designed rather than uniform.
    """

    model_config = ConfigDict(frozen=True)

    index: int = Field(ge=0)
    start_ms: int = Field(ge=0)
    end_ms: int = Field(ge=0)
    energy: float = Field(ge=0.0, le=1.0)

    @model_validator(mode="after")
    def _ordered(self) -> "Section":
        if self.end_ms < self.start_ms:
            raise ValueError("section end_ms < start_ms")
        return self


class AudioAnalysis(BaseModel):
    """Deterministic feature extraction for one transcoded audio file (SPEC §6).

    Everything the chart generator needs: tempo, the beat grid, estimated
    downbeats, onsets with transient strength, coarse structural sections, a
    leading-silence offset, and coarse spectral-band envelopes on a fixed grid.

    Invariants (validated):
      * ``onset_times_ms`` and ``onset_strengths`` are equal length.
      * ``beat_times_ms`` and ``beat_strengths`` are equal length.
      * the band-energy envelopes share one ``band_times_ms`` grid.
      * time arrays are non-decreasing.
    """

    model_config = ConfigDict(frozen=True)

    # Transcoded audio duration (SPEC: Chart.audio_duration_ms is this value).
    duration_ms: int = Field(ge=1)
    # Leading silence before musical content; becomes Chart.offset_ms. >= 0 in v1.
    offset_ms: int = Field(ge=0)
    # Sample rate the analysis actually ran at (provenance / reproducibility).
    sample_rate: int = Field(ge=1)
    # Estimated global tempo in BPM (>0). Informational + section sizing.
    tempo_bpm: float = Field(gt=0.0)

    # Beat grid and per-beat onset strength (normalized 0..1), offset-corrected.
    beat_times_ms: tuple[int, ...]
    beat_strengths: tuple[float, ...]
    # Estimated downbeats (subset / phase of the beat grid), offset-corrected.
    downbeat_times_ms: tuple[int, ...]

    # Detected onsets and their transient strength (normalized 0..1),
    # offset-corrected and sorted ascending.
    onset_times_ms: tuple[int, ...]
    onset_strengths: tuple[float, ...]

    # Coarse structural sections covering the whole track.
    sections: tuple[Section, ...]

    # Coarse spectral-band envelopes on a fixed ``BAND_GRID_MS`` grid, each
    # normalized 0..1. Used for timbre-correlated lane assignment + visualizers.
    band_times_ms: tuple[int, ...]
    bass_energy: tuple[float, ...]
    mid_energy: tuple[float, ...]
    treble_energy: tuple[float, ...]

    @model_validator(mode="after")
    def _consistent(self) -> "AudioAnalysis":
        if len(self.onset_times_ms) != len(self.onset_strengths):
            raise ValueError("onset_times_ms / onset_strengths length mismatch")
        if len(self.beat_times_ms) != len(self.beat_strengths):
            raise ValueError("beat_times_ms / beat_strengths length mismatch")
        band_len = len(self.band_times_ms)
        if not (
            band_len == len(self.bass_energy) == len(self.mid_energy) == len(self.treble_energy)
        ):
            raise ValueError("band envelopes must share the band_times_ms grid length")
        if self.offset_ms > self.duration_ms:
            raise ValueError("offset_ms past duration_ms")
        _assert_sorted(self.beat_times_ms, "beat_times_ms")
        _assert_sorted(self.downbeat_times_ms, "downbeat_times_ms")
        _assert_sorted(self.onset_times_ms, "onset_times_ms")
        _assert_sorted(self.band_times_ms, "band_times_ms")
        return self


def _assert_sorted(values: tuple[int, ...], name: str) -> None:
    for i in range(1, len(values)):
        if values[i] < values[i - 1]:
            raise ValueError(f"{name} must be non-decreasing")


__all__ = ["AudioAnalysis", "Section", "BAND_GRID_MS"]
