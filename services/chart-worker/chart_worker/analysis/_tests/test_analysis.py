"""Audio-analysis tests (SPEC §6, §23) on a synthesized click fixture."""

from __future__ import annotations

from pathlib import Path

import pytest

from chart_worker.analysis import AudioAnalysis, AudioAnalysisError, analyze_audio

from .fixtures import synth_click_track


@pytest.fixture(scope="module")
def click_wav(tmp_path_factory: pytest.TempPathFactory) -> Path:
    path = tmp_path_factory.mktemp("audio") / "click_120.wav"
    return synth_click_track(path, bpm=120.0, duration_s=12.0, leading_silence_s=0.3)


def test_analysis_basic_shape(click_wav: Path) -> None:
    a = analyze_audio(click_wav)
    assert isinstance(a, AudioAnalysis)
    # ~12s clip.
    assert 11_500 <= a.duration_ms <= 12_500
    # 120 BPM → close to 120 (allow librosa octave/estimate wobble).
    assert 100.0 <= a.tempo_bpm <= 140.0
    # Leading silence (~300ms) detected as a positive offset.
    assert a.offset_ms > 100
    assert len(a.beat_times_ms) >= 8
    assert len(a.downbeat_times_ms) >= 1
    assert len(a.onset_times_ms) >= 8
    # Band envelopes share one grid.
    assert (
        len(a.band_times_ms)
        == len(a.bass_energy)
        == len(a.mid_energy)
        == len(a.treble_energy)
    )


def test_analysis_times_offset_corrected_and_in_range(click_wav: Path) -> None:
    a = analyze_audio(click_wav)
    content_end = a.duration_ms - a.offset_ms
    for t in a.beat_times_ms + a.onset_times_ms + a.downbeat_times_ms:
        assert 0 <= t <= a.duration_ms
        assert t <= content_end + 1
    # Strengths normalized to 0..1.
    for s in a.onset_strengths + a.beat_strengths:
        assert 0.0 <= s <= 1.0


def test_analysis_sections_tile_content(click_wav: Path) -> None:
    a = analyze_audio(click_wav)
    assert a.sections
    assert a.sections[0].start_ms == 0
    for i in range(1, len(a.sections)):
        # Contiguous, ordered.
        assert a.sections[i].start_ms >= a.sections[i - 1].start_ms
        assert a.sections[i].start_ms == a.sections[i - 1].end_ms


def test_analysis_deterministic(click_wav: Path) -> None:
    a1 = analyze_audio(click_wav)
    a2 = analyze_audio(click_wav)
    assert a1.model_dump() == a2.model_dump()


def test_missing_file_raises() -> None:
    with pytest.raises(AudioAnalysisError):
        analyze_audio("/nonexistent/path/to/audio.wav")
