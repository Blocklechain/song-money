"""Chart ``max_score`` computation (SPEC §4, §6; SCORING.md).

``Chart.max_score`` is the denominator for *normalized* comparison across
performances of the same chart (SPEC §4: "normalized so performances on the
same chart compare meaningfully"). The exact judgment windows, per-note points,
and combo curve are finalized by the Godot gameplay agent in Phase 2
(SCORING.md), so algorithm v1 deliberately uses a **fixed normalized ceiling**:

  * a chart with at least one note has ``max_score = MAX_SCORE_CEILING``;
  * an empty chart has ``max_score = 0``.

A perfect, full-combo performance earns the whole ceiling regardless of note
count, which is exactly the normalization SPEC §4 asks for and is consistent
with the sample chart in CHART_FORMAT.md (1_000_000). Phase-2 scoring maps
judged events onto this same ceiling; because the ceiling is constant it does
not change as the chart changes, so it cannot silently diverge from Phase 2.
"""

from __future__ import annotations

# Normalized maximum raw score for any non-empty chart (SPEC §4).
MAX_SCORE_CEILING = 1_000_000


def compute_max_score(note_count: int) -> int:
    """Maximum achievable raw score for a chart with ``note_count`` notes."""
    if note_count < 0:
        raise ValueError("note_count must be >= 0")
    return MAX_SCORE_CEILING if note_count > 0 else 0


__all__ = ["compute_max_score", "MAX_SCORE_CEILING"]
