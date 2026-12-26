"""Independent chart validator + canonical content-hash (CHART_FORMAT.md).

This is a DELIBERATELY INDEPENDENT reimplementation of the chart validity rules
and the content-hash canonicalization, used by the acceptance test to verify
charts produced by the real worker. Keeping it independent of
``packages/contracts`` and ``chart_worker/schema.py`` means the test actually
checks the output against the spec rather than against the code that produced
it. If this and the contract/worker ever disagree, that is a real finding.

Rules enforced (CHART_FORMAT.md §"Validity rules"):
  1. note_count == len(notes)
  2. lanes == 4; every lane in 0..3
  3. every t_ms >= 0 and t_ms <= audio_duration_ms
  4. for holds, t_ms + d_ms <= audio_duration_ms
  5. notes sorted ascending by t_ms
  6. no duplicate note at the same (t_ms, lane)
  7. content_hash is 64 lowercase hex chars (and matches the canonical hash)
"""

from __future__ import annotations

import hashlib
import json
import re
from typing import Any

LANE_COUNT = 4
DIFFICULTIES = ("easy", "medium", "hard")
_HEX64 = re.compile(r"^[0-9a-f]{64}$")


class ChartInvalid(ValueError):
    """Raised when a chart violates the CHART_FORMAT.md validity rules."""


def canonical_json(chart: dict[str, Any]) -> bytes:
    """Canonical serialization used for the content hash.

    The chart object EXCLUDING ``content_hash``, keys sorted, no insignificant
    whitespace, UTF-8 (CHART_FORMAT.md §"Content hash").
    """
    without_hash = {k: v for k, v in chart.items() if k != "content_hash"}
    return json.dumps(
        without_hash, sort_keys=True, separators=(",", ":"), ensure_ascii=False
    ).encode("utf-8")


def content_hash(chart: dict[str, Any]) -> str:
    return hashlib.sha256(canonical_json(chart)).hexdigest()


def validate_chart(chart: dict[str, Any], *, check_hash: bool = True) -> None:
    """Validate a chart dict; raise ChartInvalid on the first problem found."""
    errors = collect_errors(chart, check_hash=check_hash)
    if errors:
        raise ChartInvalid("; ".join(errors))


def collect_errors(chart: dict[str, Any], *, check_hash: bool = True) -> list[str]:
    errors: list[str] = []

    required = {
        "chart_id",
        "song_id",
        "difficulty",
        "algorithm_version",
        "chart_version",
        "audio_duration_ms",
        "offset_ms",
        "lanes",
        "notes",
        "max_score",
        "note_count",
        "content_hash",
    }
    missing = required - set(chart)
    if missing:
        return [f"missing fields: {sorted(missing)}"]

    difficulty = chart["difficulty"]
    if difficulty not in DIFFICULTIES:
        errors.append(f"difficulty {difficulty!r} not in {DIFFICULTIES}")

    if not isinstance(chart["chart_version"], int) or chart["chart_version"] < 1:
        errors.append("chart_version must be an int >= 1 (versioned)")

    duration = chart["audio_duration_ms"]
    if not isinstance(duration, int) or duration < 1:
        errors.append("audio_duration_ms must be an int >= 1")

    notes = chart["notes"]
    if not isinstance(notes, list):
        return errors + ["notes must be a list"]

    # Rule 1
    if chart["note_count"] != len(notes):
        errors.append(f"note_count ({chart['note_count']}) != len(notes) ({len(notes)})")

    # Rule 2 (lanes field)
    if chart["lanes"] != LANE_COUNT:
        errors.append(f"lanes must be {LANE_COUNT}, got {chart['lanes']}")

    prev_t = -1
    seen: set[tuple[int, int]] = set()
    for i, note in enumerate(notes):
        t = note.get("t_ms")
        lane = note.get("lane")
        kind = note.get("kind")
        d = note.get("d_ms") or 0
        if not isinstance(t, int) or t < 0:
            errors.append(f"note[{i}].t_ms must be int >= 0")
            continue
        # Rule 2 (lane range)
        if not isinstance(lane, int) or not (0 <= lane < LANE_COUNT):
            errors.append(f"note[{i}].lane {lane!r} out of 0..{LANE_COUNT - 1}")
        if kind not in ("tap", "hold"):
            errors.append(f"note[{i}].kind {kind!r} not in (tap, hold)")
        # Rule 3
        if isinstance(duration, int) and t > duration:
            errors.append(f"note[{i}] t_ms {t} past audio_duration_ms {duration}")
        # Rule 4
        if isinstance(duration, int) and t + d > duration:
            errors.append(f"note[{i}] hold end {t + d} past audio_duration_ms {duration}")
        # Rule 5
        if t < prev_t:
            errors.append(f"note[{i}] t_ms {t} < previous {prev_t} (not sorted)")
        prev_t = max(prev_t, t)
        # Rule 6
        if isinstance(lane, int):
            key = (t, lane)
            if key in seen:
                errors.append(f"duplicate note at (t_ms={t}, lane={lane})")
            seen.add(key)

    # Rule 7
    h = chart["content_hash"]
    if not isinstance(h, str) or not _HEX64.match(h):
        errors.append("content_hash must be 64 lowercase hex chars")
    elif check_hash:
        expected = content_hash(chart)
        if h != expected:
            errors.append(f"content_hash mismatch: stored {h} != canonical {expected}")

    return errors
