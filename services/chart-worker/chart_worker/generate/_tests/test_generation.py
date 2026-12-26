"""Chart-generation tests (SPEC §6, §23): determinism, validity, difficulty order.

Runs end-to-end on a synthesized click/tone fixture and on hand-built analyses
that exercise the playability rules directly.
"""

from __future__ import annotations

from pathlib import Path

import pytest

from chart_worker import ALGORITHM_VERSION
from chart_worker.analysis import AudioAnalysis, Section, analyze_audio
from chart_worker.analysis._tests.fixtures import synth_click_track
from chart_worker.generate import (
    ChartGenerationError,
    canonical_json,
    compute_max_score,
    content_hash,
    generate_all_charts,
    generate_chart,
)
from chart_worker.generate.charts import LANES, PROFILES
from chart_worker.schema import Difficulty

SONG_ID = "22222222-2222-4222-8222-222222222222"
CHART_IDS = {
    Difficulty.EASY: "11111111-1111-4111-8111-111111111111",
    Difficulty.MEDIUM: "33333333-3333-4333-8333-333333333333",
    Difficulty.HARD: "44444444-4444-4444-8444-444444444444",
}


@pytest.fixture(scope="module")
def analysis(tmp_path_factory: pytest.TempPathFactory) -> AudioAnalysis:
    wav = tmp_path_factory.mktemp("audio") / "click_120.wav"
    synth_click_track(wav, bpm=120.0, duration_s=14.0, leading_silence_s=0.3)
    return analyze_audio(wav)


# --- validity ----------------------------------------------------------------


def _assert_valid_chart(chart, difficulty: Difficulty) -> None:
    assert chart.lanes == LANES
    assert chart.difficulty == difficulty
    assert chart.note_count == len(chart.notes)
    assert chart.algorithm_version == ALGORITHM_VERSION
    assert chart.chart_version >= 1
    assert len(chart.content_hash) == 64 and chart.content_hash.islower()
    assert chart.max_score == compute_max_score(chart.note_count)

    prev_t = -1
    seen = set()
    for n in chart.notes:
        assert 0 <= n.lane <= LANES - 1  # 4 lanes
        assert 0 <= n.t_ms <= chart.audio_duration_ms  # nothing past the audio
        assert n.t_ms >= prev_t  # sorted
        key = (n.t_ms, n.lane)
        assert key not in seen  # no unintended overlaps
        seen.add(key)
        prev_t = n.t_ms


def test_all_charts_valid(analysis: AudioAnalysis) -> None:
    charts = generate_all_charts(analysis, song_id=SONG_ID, chart_ids=CHART_IDS)
    assert set(charts) == {Difficulty.EASY, Difficulty.MEDIUM, Difficulty.HARD}
    for diff, chart in charts.items():
        _assert_valid_chart(chart, diff)
        assert chart.note_count > 0


def test_spacing_respected(analysis: AudioAnalysis) -> None:
    """No two consecutive distinct-time notes violate the difficulty floor."""
    charts = generate_all_charts(analysis, song_id=SONG_ID, chart_ids=CHART_IDS)
    for diff, chart in charts.items():
        profile = PROFILES[diff]
        floor = profile.burst_min_gap_ms if profile.allow_burst else profile.min_gap_ms
        times = sorted({n.t_ms for n in chart.notes})
        for a, b in zip(times, times[1:]):
            assert b - a >= floor, f"{diff} gap {b - a}ms < floor {floor}ms"


def test_no_long_identical_lane_runs(analysis: AudioAnalysis) -> None:
    charts = generate_all_charts(analysis, song_id=SONG_ID, chart_ids=CHART_IDS)
    for diff, chart in charts.items():
        max_run = PROFILES[diff].max_same_lane_run
        # Consider only single-note rows (chords legitimately reuse a timestamp).
        by_time: dict[int, list[int]] = {}
        for n in chart.notes:
            by_time.setdefault(n.t_ms, []).append(n.lane)
        run = 0
        last = None
        for t in sorted(by_time):
            lanes = by_time[t]
            if len(lanes) != 1:
                run, last = 0, None
                continue
            lane = lanes[0]
            run = run + 1 if lane == last else 1
            last = lane
            assert run <= max_run, f"{diff} same-lane run {run} > {max_run}"


# --- difficulty ordering -----------------------------------------------------


def test_difficulty_note_count_ordering(analysis: AudioAnalysis) -> None:
    charts = generate_all_charts(analysis, song_id=SONG_ID, chart_ids=CHART_IDS)
    easy = charts[Difficulty.EASY].note_count
    medium = charts[Difficulty.MEDIUM].note_count
    hard = charts[Difficulty.HARD].note_count
    assert easy <= medium <= hard, f"ordering violated: {easy}/{medium}/{hard}"


# --- determinism -------------------------------------------------------------


def test_determinism_same_hash(analysis: AudioAnalysis) -> None:
    c1 = generate_chart(
        analysis, Difficulty.HARD, song_id=SONG_ID, chart_id=CHART_IDS[Difficulty.HARD]
    )
    c2 = generate_chart(
        analysis, Difficulty.HARD, song_id=SONG_ID, chart_id=CHART_IDS[Difficulty.HARD]
    )
    assert c1.content_hash == c2.content_hash
    assert c1.model_dump() == c2.model_dump()


def test_determinism_full_pipeline(tmp_path: Path) -> None:
    """Analyze + generate twice from the same file → identical content hash."""
    wav = tmp_path / "click.wav"
    synth_click_track(wav, bpm=128.0, duration_s=10.0)
    h = []
    for _ in range(2):
        a = analyze_audio(wav)
        chart = generate_chart(
            a, Difficulty.MEDIUM, song_id=SONG_ID, chart_id=CHART_IDS[Difficulty.MEDIUM]
        )
        h.append(chart.content_hash)
    assert h[0] == h[1]


def test_different_difficulty_different_hash(analysis: AudioAnalysis) -> None:
    easy = generate_chart(
        analysis, Difficulty.EASY, song_id=SONG_ID, chart_id=CHART_IDS[Difficulty.EASY]
    )
    hard = generate_chart(
        analysis, Difficulty.HARD, song_id=SONG_ID, chart_id=CHART_IDS[Difficulty.HARD]
    )
    assert easy.content_hash != hard.content_hash


def test_seed_depends_on_song_id(analysis: AudioAnalysis) -> None:
    """Different songs get different seeded lane assignments (not identical)."""
    a = generate_chart(
        analysis, Difficulty.HARD, song_id=SONG_ID, chart_id=CHART_IDS[Difficulty.HARD]
    )
    other_song = "55555555-5555-4555-8555-555555555555"
    b = generate_chart(
        analysis, Difficulty.HARD, song_id=other_song, chart_id=CHART_IDS[Difficulty.HARD]
    )
    # Same timings (same audio) but lane sequences differ by seed.
    assert [n.t_ms for n in a.notes] == [n.t_ms for n in b.notes]
    assert [n.lane for n in a.notes] != [n.lane for n in b.notes]


# --- canonical hash ----------------------------------------------------------


def test_content_hash_matches_canonical(analysis: AudioAnalysis) -> None:
    chart = generate_chart(
        analysis, Difficulty.EASY, song_id=SONG_ID, chart_id=CHART_IDS[Difficulty.EASY]
    )
    payload = chart.model_dump(exclude_none=True)
    payload.pop("content_hash")
    payload["difficulty"] = chart.difficulty.value
    payload["notes"] = [
        {k: v for k, v in n.items()} for n in payload["notes"]
    ]
    assert content_hash(payload) == chart.content_hash


def test_canonical_json_is_sorted_and_compact() -> None:
    payload = {
        "song_id": "s",
        "chart_id": "c",
        "difficulty": "easy",
        "algorithm_version": "1.0.0",
        "chart_version": 1,
        "audio_duration_ms": 1000,
        "offset_ms": 0,
        "lanes": 4,
        "max_score": 0,
        "note_count": 1,
        "notes": [{"t_ms": 10, "lane": 2, "kind": "tap", "d_ms": None}],
    }
    raw = canonical_json(payload).decode("utf-8")
    assert " " not in raw  # compact
    # keys sorted at top level
    assert raw.index('"algorithm_version"') < raw.index('"song_id"')
    # d_ms dropped for a tap
    assert "d_ms" not in raw


# --- input validation --------------------------------------------------------


def test_missing_song_id_raises(analysis: AudioAnalysis) -> None:
    with pytest.raises(ChartGenerationError):
        generate_chart(analysis, Difficulty.EASY, song_id="", chart_id="c")


def test_missing_difficulty_in_all_raises(analysis: AudioAnalysis) -> None:
    with pytest.raises(ChartGenerationError):
        generate_all_charts(
            analysis,
            song_id=SONG_ID,
            chart_ids={Difficulty.EASY: "x"},  # missing medium/hard
        )


# --- hand-built analysis: exercises rules without librosa --------------------


def _dense_analysis(duration_ms: int = 20_000) -> AudioAnalysis:
    """A fast, dense synthetic analysis for rule stress tests (no audio I/O)."""
    beats = tuple(range(0, duration_ms, 250))  # 240 BPM-ish grid
    beat_str = tuple(1.0 if i % 4 == 0 else 0.7 for i in range(len(beats)))
    downbeats = tuple(beats[i] for i in range(0, len(beats), 4))
    onsets = tuple(range(0, duration_ms, 125))  # even denser onsets
    onset_str = tuple(0.9 if i % 2 == 0 else 0.6 for i in range(len(onsets)))
    grid = tuple(range(0, duration_ms + 50, 50))
    bass = tuple((i % 7) / 6.0 for i in range(len(grid)))
    mid = tuple((i % 5) / 4.0 for i in range(len(grid)))
    treble = tuple((i % 3) / 2.0 for i in range(len(grid)))
    sections = (
        Section(index=0, start_ms=0, end_ms=duration_ms // 2, energy=0.8),
        Section(index=1, start_ms=duration_ms // 2, end_ms=duration_ms, energy=0.3),
    )
    return AudioAnalysis(
        duration_ms=duration_ms,
        offset_ms=0,
        sample_rate=22_050,
        tempo_bpm=240.0,
        beat_times_ms=beats,
        beat_strengths=beat_str,
        downbeat_times_ms=downbeats,
        onset_times_ms=onsets,
        onset_strengths=onset_str,
        sections=sections,
        band_times_ms=grid,
        bass_energy=bass,
        mid_energy=mid,
        treble_energy=treble,
    )


def test_dense_input_still_valid_and_ordered() -> None:
    a = _dense_analysis()
    charts = generate_all_charts(a, song_id=SONG_ID, chart_ids=CHART_IDS)
    for diff, chart in charts.items():
        _assert_valid_chart(chart, diff)
    assert (
        charts[Difficulty.EASY].note_count
        <= charts[Difficulty.MEDIUM].note_count
        <= charts[Difficulty.HARD].note_count
    )


def test_notes_never_past_duration() -> None:
    a = _dense_analysis(duration_ms=8_000)
    chart = generate_chart(
        a, Difficulty.HARD, song_id=SONG_ID, chart_id=CHART_IDS[Difficulty.HARD]
    )
    assert all(n.t_ms <= a.duration_ms for n in chart.notes)
