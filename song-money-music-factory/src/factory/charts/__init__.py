"""Chart generation — reuses the game's ONE deterministic chart engine.

For each configured difficulty (default easy/medium/hard — the shipped game's set)
calls ``chart_worker.generate.charts.generate_chart`` to produce a validated,
content-hashed, 4-lane chart in packages/contracts' schema. Deterministic from
(song_id, difficulty, algorithm_version). Also exposes a normalized
chart-complexity score used by board assignment (difficulty by complexity, not BPM).
"""

from __future__ import annotations

from typing import Any

from chart_worker import ALGORITHM_VERSION
from chart_worker.generate.charts import generate_chart

from ..config import emit_difficulties


def charts_for(song_id: str, analysis: Any) -> dict[str, dict]:
    """Generate every emitted difficulty. Returns {difficulty: chart_dict}."""
    out: dict[str, dict] = {}
    for diff in emit_difficulties():
        chart = generate_chart(
            analysis,
            diff,
            song_id=song_id,
            chart_id=f"{song_id}:{diff}:{ALGORITHM_VERSION}",
            chart_version=1,
        )
        out[diff] = chart.model_dump(exclude_none=True)
    return out


def complexity_score(charts: dict[str, dict]) -> float:
    """Normalized 0..1 chart complexity, driven by the HARD chart's note density
    (notes per second) — the primary difficulty signal for board bands (not BPM).
    ~4 notes/s maps to the top of the scale."""
    ref = charts.get("hard") or charts.get("medium") or next(iter(charts.values()), None)
    if not ref:
        return 0.0
    dur_ms = max(1, int(ref["audio_duration_ms"]))
    nps = (int(ref["note_count"]) * 1000.0) / dur_ms
    return max(0.0, min(1.0, nps / 4.0))


__all__ = ["charts_for", "complexity_score", "ALGORITHM_VERSION"]
