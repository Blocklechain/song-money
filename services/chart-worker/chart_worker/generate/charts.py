"""Quality-aware chart generation layer (SPEC §6, pipeline states 9–11).

This is a *chart-generation layer*, not a raw onset→note dump. It turns an
:class:`AudioAnalysis` into deterministic Easy / Medium / Hard charts that obey
playability rules:

  * **Difficulty intent** — Easy anchors on downbeats at low density; Medium
    adds strong beats + transients at moderate density with a little lane
    movement; Hard uses detailed onsets at higher density with *controlled*
    bursts and occasional simultaneous notes.
  * **Note spacing / reaction time** — a difficulty-specific minimum gap is
    always respected; Hard may tighten to a burst floor only inside a bounded
    burst, so no sequence is physically impossible.
  * **Lane balance / no long runs** — 4 lanes, timbre-correlated preferred lane,
    balanced usage, and a hard cap on consecutive same-lane notes.
  * **No overlaps / nothing past the audio** — at most one note per
    ``(t_ms, lane)``; every note is inside the audio duration.
  * **Determinism** — lane assignment and all tie-breaking use a generator
    seeded from ``(song_id, difficulty, algorithm_version)``, so the same audio
    + algorithm version yields byte-identical charts (identical ``content_hash``).

The entry points (:func:`generate_chart`, :func:`generate_all_charts`) are pure
functions the pipeline calls; they do no I/O.
"""

from __future__ import annotations

import bisect
import hashlib
import logging
from dataclasses import dataclass, field

from .. import ALGORITHM_VERSION
from ..schema import Chart, ChartNote, Difficulty, NoteKind
from ..analysis.model import AudioAnalysis  # model only: keeps generate pure (no librosa)
from .canonical import content_hash
from .scoring import compute_max_score

log = logging.getLogger("chart_worker.generate")

LANES = 4
# Candidates within this window collapse into one event (keep max strength).
_MERGE_WINDOW_MS = 30
# Keep simultaneous-note "chords" special: minimum spacing between them.
_CHORD_MIN_SPACING_MS = 900


class ChartGenerationError(ValueError):
    """Raised when a chart cannot be generated into a valid shape."""


@dataclass(frozen=True, slots=True)
class DifficultyProfile:
    """Tunable playability envelope for one difficulty tier (SPEC §6)."""

    difficulty: Difficulty
    source: str  # "downbeats" | "beats+onsets"
    min_gap_ms: int  # minimum spacing between successive notes (base)
    quiet_stretch: float  # extra gap in quiet sections (fraction of min_gap)
    onset_floor: float  # min normalized onset strength to admit an onset
    max_same_lane_run: int  # max consecutive notes in the same lane
    allow_burst: bool  # Hard: permit tightened spacing inside a bounded burst
    burst_min_gap_ms: int  # min spacing allowed inside a burst
    burst_len: int  # max notes chained in one burst
    burst_strength: float  # min strength for a note to extend a burst
    allow_chords: bool  # permit simultaneous notes
    chord_strength: float  # min strength for a chord


PROFILES: dict[Difficulty, DifficultyProfile] = {
    Difficulty.EASY: DifficultyProfile(
        difficulty=Difficulty.EASY,
        source="downbeats",
        min_gap_ms=400,
        quiet_stretch=0.8,
        onset_floor=1.0,  # unused for downbeat source
        max_same_lane_run=2,
        allow_burst=False,
        burst_min_gap_ms=400,
        burst_len=1,
        burst_strength=2.0,
        allow_chords=False,
        chord_strength=2.0,
    ),
    Difficulty.MEDIUM: DifficultyProfile(
        difficulty=Difficulty.MEDIUM,
        source="beats+onsets",
        min_gap_ms=200,
        quiet_stretch=0.4,
        onset_floor=0.5,
        max_same_lane_run=3,
        allow_burst=False,
        burst_min_gap_ms=200,
        burst_len=1,
        burst_strength=2.0,
        allow_chords=True,
        chord_strength=0.85,
    ),
    Difficulty.HARD: DifficultyProfile(
        difficulty=Difficulty.HARD,
        source="beats+onsets",
        min_gap_ms=130,
        quiet_stretch=0.2,
        onset_floor=0.3,
        max_same_lane_run=3,
        allow_burst=True,
        burst_min_gap_ms=85,
        burst_len=4,
        burst_strength=0.55,
        allow_chords=True,
        chord_strength=0.75,
    ),
}


@dataclass(frozen=True, slots=True)
class _Candidate:
    t_ms: int
    strength: float
    is_downbeat: bool


# --- deterministic RNG -------------------------------------------------------


class _SeededRng:
    """Tiny deterministic PRNG (SplitMix64) seeded from a stable key.

    Using our own generator (rather than ``random.Random``) pins behavior across
    Python versions, so ``content_hash`` stays stable for a given
    ``algorithm_version`` regardless of interpreter (SPEC §6 determinism).
    """

    _MASK = (1 << 64) - 1

    def __init__(self, key: str) -> None:
        digest = hashlib.sha256(key.encode("utf-8")).digest()
        self._state = int.from_bytes(digest[:8], "big")

    def _next_u64(self) -> int:
        self._state = (self._state + 0x9E3779B97F4A7C15) & self._MASK
        z = self._state
        z = ((z ^ (z >> 30)) * 0xBF58476D1CE4E5B9) & self._MASK
        z = ((z ^ (z >> 27)) * 0x94D049BB133111EB) & self._MASK
        return (z ^ (z >> 31)) & self._MASK

    def random(self) -> float:
        """Uniform float in [0, 1) with 53 bits of entropy."""
        return (self._next_u64() >> 11) / float(1 << 53)


# --- lookups -----------------------------------------------------------------


@dataclass(slots=True)
class _Signal:
    """Precomputed interpolation helpers over the analysis grids."""

    band_times: tuple[int, ...]
    bass: tuple[float, ...]
    mid: tuple[float, ...]
    treble: tuple[float, ...]
    overall: tuple[float, ...] = field(default=())

    def __post_init__(self) -> None:
        self.overall = tuple(
            (b + m + t) / 3.0 for b, m, t in zip(self.bass, self.mid, self.treble)
        )

    def _at(self, grid: tuple[float, ...], t_ms: int) -> float:
        if not self.band_times:
            return 0.0
        i = bisect.bisect_left(self.band_times, t_ms)
        if i <= 0:
            return grid[0]
        if i >= len(self.band_times):
            return grid[-1]
        return grid[i] if self.band_times[i] == t_ms else grid[i - 1]

    def energy(self, t_ms: int) -> float:
        return self._at(self.overall, t_ms)

    def preferred_lane(self, t_ms: int) -> int:
        """Timbre-correlated preferred lane: bass→0 … treble→3."""
        b = self._at(self.bass, t_ms)
        m = self._at(self.mid, t_ms)
        tr = self._at(self.treble, t_ms)
        total = b + m + tr
        if total <= 0.0:
            return LANES // 2
        # brightness centroid in [0, 2] → lane in [0, 3]
        brightness = (0.0 * b + 1.0 * m + 2.0 * tr) / total
        lane = int(round(brightness / 2.0 * (LANES - 1)))
        return max(0, min(LANES - 1, lane))


# --- candidate building ------------------------------------------------------


def _beat_strength_lookup(analysis: AudioAnalysis) -> dict[int, float]:
    return dict(zip(analysis.beat_times_ms, analysis.beat_strengths, strict=True))


def _build_candidates(analysis: AudioAnalysis, profile: DifficultyProfile) -> list[_Candidate]:
    beat_str = _beat_strength_lookup(analysis)
    downbeats = set(analysis.downbeat_times_ms)
    raw: list[_Candidate] = []

    if profile.source == "downbeats":
        times = analysis.downbeat_times_ms
        # Short clips may have too few downbeats to form a chart; fall back to beats.
        if len(times) < 4:
            times = analysis.beat_times_ms
        for t in times:
            raw.append(_Candidate(t, beat_str.get(t, 0.6), True))
    else:  # beats + onsets
        for t, s in zip(analysis.beat_times_ms, analysis.beat_strengths, strict=True):
            raw.append(_Candidate(t, max(s, 0.5), t in downbeats))
        for t, s in zip(analysis.onset_times_ms, analysis.onset_strengths, strict=True):
            if s >= profile.onset_floor:
                raw.append(_Candidate(t, s, t in downbeats))

    if not raw:
        return []

    raw.sort(key=lambda c: (c.t_ms, -c.strength))
    return _merge_near(raw)


def _merge_near(cands: list[_Candidate]) -> list[_Candidate]:
    """Collapse candidates within ``_MERGE_WINDOW_MS`` into one (max strength)."""
    merged: list[_Candidate] = []
    for c in cands:
        if merged and c.t_ms - merged[-1].t_ms <= _MERGE_WINDOW_MS:
            prev = merged[-1]
            merged[-1] = _Candidate(
                prev.t_ms,
                max(prev.strength, c.strength),
                prev.is_downbeat or c.is_downbeat,
            )
        else:
            merged.append(c)
    return merged


def _select_by_spacing(
    cands: list[_Candidate],
    profile: DifficultyProfile,
    signal: _Signal,
) -> list[_Candidate]:
    """Enforce spacing / density; keep musical structure (SPEC §6)."""
    kept: list[_Candidate] = []
    burst = 0
    for c in cands:
        if not kept:
            kept.append(c)
            continue
        # Quiet passages require a larger gap, so charts breathe with the music.
        local_e = signal.energy(c.t_ms)
        required = int(round(profile.min_gap_ms * (1.0 + (1.0 - local_e) * profile.quiet_stretch)))
        gap = c.t_ms - kept[-1].t_ms
        if gap >= required:
            kept.append(c)
            burst = 0
        elif (
            profile.allow_burst
            and gap >= profile.burst_min_gap_ms
            and c.strength >= profile.burst_strength
            and burst < profile.burst_len - 1
        ):
            kept.append(c)
            burst += 1
        # otherwise: too close → drop (keeps spacing playable)
    return kept


# --- lane assignment ---------------------------------------------------------


def _pick_lane(
    pref: int,
    last_lane: int | None,
    run_len: int,
    counts: list[int],
    rng: _SeededRng,
    max_run: int,
    exclude: int | None = None,
) -> int:
    """Pick a lane favoring the preferred (timbre) lane, balanced, no long runs."""
    best_lane = 0
    best_score = float("-inf")
    for lane in range(LANES):
        if lane == exclude:
            continue
        score = 0.0
        if lane == pref:
            score += 2.0
        score -= counts[lane] * 0.15  # balance usage across lanes
        if lane == last_lane:
            score -= 0.5  # mild anti-repeat
            if run_len >= max_run:
                score -= 100.0  # forbid exceeding the same-lane run cap
        score += rng.random() * 0.5  # deterministic jitter (seeded)
        if score > best_score:
            best_score = score
            best_lane = lane
    return best_lane


def _assign_lanes(
    selected: list[_Candidate],
    profile: DifficultyProfile,
    signal: _Signal,
    rng: _SeededRng,
) -> list[ChartNote]:
    """Assign lanes + optional chords deterministically."""
    notes: list[ChartNote] = []
    last_lane: int | None = None
    run_len = 0
    counts = [0] * LANES
    last_chord_t = -(10**9)

    for c in selected:
        pref = signal.preferred_lane(c.t_ms)
        lane = _pick_lane(pref, last_lane, run_len, counts, rng, profile.max_same_lane_run)
        notes.append(ChartNote(t_ms=c.t_ms, lane=lane, kind=NoteKind.TAP))
        counts[lane] += 1
        run_len = run_len + 1 if lane == last_lane else 1
        last_lane = lane

        # Occasional chord: a strong moment, well spaced from the last chord.
        if (
            profile.allow_chords
            and c.strength >= profile.chord_strength
            and c.t_ms - last_chord_t >= _CHORD_MIN_SPACING_MS
        ):
            second = _pick_lane(
                (pref + 2) % LANES, last_lane, 1, counts, rng, profile.max_same_lane_run,
                exclude=lane,
            )
            notes.append(ChartNote(t_ms=c.t_ms, lane=second, kind=NoteKind.TAP))
            counts[second] += 1
            last_chord_t = c.t_ms
            # A chord resets the single-lane run bookkeeping.
            last_lane = None
            run_len = 0

    return notes


def _finalize_notes(notes: list[ChartNote], duration_ms: int) -> list[ChartNote]:
    """Sort by (t_ms, lane), drop out-of-range, dedupe exact (t_ms, lane)."""
    clean = [n for n in notes if 0 <= n.t_ms <= duration_ms]
    clean.sort(key=lambda n: (n.t_ms, n.lane))
    out: list[ChartNote] = []
    seen: set[tuple[int, int]] = set()
    for n in clean:
        key = (n.t_ms, n.lane)
        if key in seen:
            continue  # no unintended overlaps
        seen.add(key)
        out.append(n)
    return out


# --- public API --------------------------------------------------------------


def generate_chart(
    analysis: AudioAnalysis,
    difficulty: Difficulty | str,
    *,
    song_id: str,
    chart_id: str,
    chart_version: int = 1,
    algorithm_version: str = ALGORITHM_VERSION,
) -> Chart:
    """Generate one deterministic, validated chart from an analysis (SPEC §6).

    Pure function: same ``analysis`` + same ids + same ``algorithm_version`` ⇒
    byte-identical chart and ``content_hash``.

    Raises:
        ChartGenerationError: on invalid inputs.
    """
    diff = Difficulty(difficulty)
    if not song_id:
        raise ChartGenerationError("song_id is required")
    if not chart_id:
        raise ChartGenerationError("chart_id is required")
    if chart_version < 1:
        raise ChartGenerationError("chart_version must be >= 1")

    profile = PROFILES[diff]
    signal = _Signal(
        band_times=analysis.band_times_ms,
        bass=analysis.bass_energy,
        mid=analysis.mid_energy,
        treble=analysis.treble_energy,
    )
    rng = _SeededRng(f"{song_id}|{diff.value}|{algorithm_version}")

    candidates = _build_candidates(analysis, profile)
    selected = _select_by_spacing(candidates, profile, signal)
    notes = _assign_lanes(selected, profile, signal, rng)
    notes = _finalize_notes(notes, analysis.duration_ms)

    note_count = len(notes)
    max_score = compute_max_score(note_count)

    payload = {
        "chart_id": chart_id,
        "song_id": song_id,
        "difficulty": diff.value,
        "algorithm_version": algorithm_version,
        "chart_version": chart_version,
        "audio_duration_ms": analysis.duration_ms,
        "offset_ms": analysis.offset_ms,
        "lanes": LANES,
        "notes": [n.model_dump(exclude_none=True) for n in notes],
        "max_score": max_score,
        "note_count": note_count,
    }
    digest = content_hash(payload)

    try:
        chart = Chart(**payload, content_hash=digest)
    except Exception as exc:  # pydantic validation = the schema contract
        raise ChartGenerationError(f"generated chart failed validation: {exc}") from exc

    log.info(
        "chart_generated",
        extra={
            "song_id": song_id,
            "difficulty": diff.value,
            "chart_version": chart_version,
            "algorithm_version": algorithm_version,
            "note_count": note_count,
            "content_hash": digest,
        },
    )
    return chart


def generate_all_charts(
    analysis: AudioAnalysis,
    *,
    song_id: str,
    chart_ids: dict[Difficulty | str, str],
    chart_version: int = 1,
    algorithm_version: str = ALGORITHM_VERSION,
) -> dict[Difficulty, Chart]:
    """Generate Easy, Medium, and Hard charts (pipeline states 9–11).

    ``chart_ids`` maps each difficulty to the DB-assigned chart id. All three
    difficulties must be supplied.
    """
    resolved: dict[Difficulty, str] = {}
    for key, value in chart_ids.items():
        resolved[Difficulty(key)] = value
    missing = [d for d in (Difficulty.EASY, Difficulty.MEDIUM, Difficulty.HARD) if d not in resolved]
    if missing:
        raise ChartGenerationError(
            f"chart_ids missing difficulties: {[d.value for d in missing]}"
        )

    return {
        diff: generate_chart(
            analysis,
            diff,
            song_id=song_id,
            chart_id=resolved[diff],
            chart_version=chart_version,
            algorithm_version=algorithm_version,
        )
        for diff in (Difficulty.EASY, Difficulty.MEDIUM, Difficulty.HARD)
    }


__all__ = [
    "generate_chart",
    "generate_all_charts",
    "ChartGenerationError",
    "DifficultyProfile",
    "PROFILES",
    "LANES",
]
